"""Confined read-only worktree file viewer for Living Settlement Hub."""

from __future__ import annotations

import hashlib
import html
import json
import os
import stat
from pathlib import Path
from typing import Any, Callable
from urllib.parse import quote

from aiohttp import web

from hub.auth import (
    AuthManager,
    build_frame_ancestors_sources,
    require_valid_host,
)
from hub.registry import Registry
from hub.worktrees import WorktreeManager

MAX_RAW_FILE_BYTES = 2 * 1024 * 1024  # 2 MiB
MAX_HTML_PREVIEW_BYTES = 1 * 1024 * 1024  # 1 MiB
MAX_DIR_ENTRIES = 2000

_FORBIDDEN_RAW_TOKENS = ("%2e%2e", "%5c", "%00")

_COMMON_STYLE = """
:root { color-scheme: dark; }
* { box-sizing: border-box; }
body {
  margin: 0;
  padding: 1rem 1.25rem;
  background: #0b111a;
  color: #edf4fc;
  font-family: system-ui, -apple-system, Segoe UI, Roboto, sans-serif;
  line-height: 1.45;
}
a { color: #38bdf8; text-decoration: none; }
a:hover { text-decoration: underline; }
header {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 0.75rem;
  padding-bottom: 0.75rem;
  margin-bottom: 0.9rem;
  border-bottom: 1px solid #1e2d42;
}
.crumbs { font-size: 0.95rem; font-weight: 600; word-break: break-all; }
.meta { color: #94a3b8; font-size: 0.85rem; display: flex; gap: 0.75rem; align-items: center; flex-wrap: wrap; }
.pill {
  background: #162233;
  border: 1px solid #263a54;
  border-radius: 999px;
  padding: 0.15rem 0.6rem;
  font-size: 0.8rem;
  color: #cbd5e1;
}
table.dir-table {
  width: 100%;
  border-collapse: collapse;
  font-size: 0.9rem;
}
table.dir-table th, table.dir-table td {
  text-align: left;
  padding: 0.4rem 0.6rem;
  border-bottom: 1px solid #172334;
}
table.dir-table th { color: #94a3b8; font-weight: 600; font-size: 0.8rem; text-transform: uppercase; letter-spacing: 0.04em; }
table.dir-table td.size { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; color: #94a3b8; text-align: right; white-space: nowrap; }
table.dir-table td.kind { color: #94a3b8; width: 4.5rem; }
table.code-table {
  width: 100%;
  border-collapse: collapse;
  font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  font-size: 0.84rem;
  background: #0f1724;
  border: 1px solid #1e2d42;
  border-radius: 6px;
}
table.code-table td.ln {
  user-select: none;
  color: #64748b;
  text-align: right;
  padding: 0.05rem 0.75rem 0.05rem 0.5rem;
  width: 1%;
  white-space: nowrap;
  border-right: 1px solid #1e2d42;
  vertical-align: top;
}
table.code-table td.src {
  padding: 0.05rem 0.75rem;
  white-space: pre-wrap;
  word-break: break-word;
}
.card {
  background: #0f1724;
  border: 1px solid #1e2d42;
  border-radius: 8px;
  padding: 1rem 1.2rem;
  max-width: 48rem;
}
.empty { color: #94a3b8; font-style: italic; padding: 1rem 0; }
"""


class FileViewerError(Exception):
    """Structured confinement or I/O error mapped directly to an HTTP response."""

    def __init__(self, status: int, reason: str, detail: str = "") -> None:
        super().__init__(detail or reason)
        self.status = status
        self.reason = reason
        self.detail = detail or reason


def _embed_headers(
    *,
    hub_port: int,
    lan: bool,
    request_host: str | None,
    csp: str | None = None,
) -> dict[str, str]:
    fa = f"frame-ancestors {build_frame_ancestors_sources(hub_port, lan=lan, request_host=request_host)}"
    effective_csp = csp if csp is not None else f"default-src 'none'; style-src 'unsafe-inline'; {fa}"
    return {
        "Cross-Origin-Resource-Policy": "cross-origin",
        "Cross-Origin-Embedder-Policy": "credentialless",
        "Content-Security-Policy": effective_csp,
        "X-Content-Type-Options": "nosniff",
        "Cache-Control": "no-store",
    }


def _json_headers() -> dict[str, str]:
    return {
        "Cross-Origin-Resource-Policy": "cross-origin",
        "Cross-Origin-Embedder-Policy": "credentialless",
        "X-Content-Type-Options": "nosniff",
        "Cache-Control": "no-store",
    }


def _raw_file_headers() -> dict[str, str]:
    return {
        "Cross-Origin-Resource-Policy": "cross-origin",
        "Cross-Origin-Embedder-Policy": "credentialless",
        "Content-Security-Policy": "default-src 'none'; sandbox",
        "X-Content-Type-Options": "nosniff",
        "Cache-Control": "no-store",
    }


def _check_raw_url_path(raw_path: str) -> None:
    path_only = raw_path.split("?", 1)[0].lower()
    for token in _FORBIDDEN_RAW_TOKENS:
        if token in path_only:
            raise FileViewerError(403, "forbidden_path", "forbidden encoded path sequence")


def resolve_worktree_path(
    worktree_root: Path,
    raw_rel_path: str,
    *,
    raw_url_path: str = "",
) -> tuple[Path, tuple[str, ...]]:
    """Resolve `raw_rel_path` strictly inside `worktree_root`, blocking traversal, .git, and symlink escapes."""
    if raw_url_path:
        _check_raw_url_path(raw_url_path)

    if "\x00" in raw_rel_path or "\r" in raw_rel_path or "\n" in raw_rel_path:
        raise FileViewerError(403, "forbidden_path", "control characters are forbidden in paths")
    if "\\" in raw_rel_path:
        raise FileViewerError(403, "forbidden_path", "backslashes are forbidden in paths")
    if raw_rel_path.startswith("/"):
        raise FileViewerError(403, "forbidden_path", "absolute paths are forbidden")

    root_real = worktree_root.resolve()
    trimmed = raw_rel_path[:-1] if raw_rel_path.endswith("/") else raw_rel_path
    if not trimmed:
        return root_real, ()

    parts = trimmed.split("/")
    for part in parts:
        if not part or part in (".", ".."):
            raise FileViewerError(403, "forbidden_path", "invalid path segment")
        if part.lower() == ".git":
            raise FileViewerError(403, "forbidden_path", "access to .git is forbidden")

    current = root_real
    for part in parts:
        current = current / part
        try:
            if current.is_symlink() or current.exists():
                step_resolved = current.resolve(strict=False)
                if not step_resolved.is_relative_to(root_real):
                    raise FileViewerError(403, "path_escape", "path escapes worktree root")
                rel_step = step_resolved.relative_to(root_real).parts
                if any(seg.lower() == ".git" for seg in rel_step):
                    raise FileViewerError(403, "forbidden_path", "resolved path enters .git")
        except FileViewerError:
            raise
        except (RuntimeError, OSError) as exc:
            raise FileViewerError(403, "path_resolution_error", "unable to resolve path safely") from exc

    try:
        resolved = current.resolve(strict=True)
    except FileNotFoundError as exc:
        if current.is_symlink():
            raise FileViewerError(403, "path_escape", "dangling or escaping symlink blocked") from exc
        raise FileViewerError(404, "not_found", "path not found") from exc
    except (RuntimeError, OSError) as exc:
        raise FileViewerError(403, "path_resolution_error", "unable to resolve path safely") from exc

    if not resolved.is_relative_to(root_real):
        raise FileViewerError(403, "path_escape", "resolved path escapes worktree root")

    rel_resolved = resolved.relative_to(root_real).parts
    if any(seg.lower() == ".git" for seg in rel_resolved):
        raise FileViewerError(403, "forbidden_path", "resolved path enters .git")

    return resolved, tuple(parts)


def _read_regular_file_bounded(resolved: Path, max_bytes: int) -> tuple[bytes, int, bool]:
    """Safely read a regular file without following final symlinks, returning (data, total_size, truncated)."""
    nofollow = getattr(os, "O_NOFOLLOW", 0)
    nonblock = getattr(os, "O_NONBLOCK", 0)
    try:
        if os.name != "nt":
            fd = os.open(str(resolved), os.O_RDONLY | nofollow | nonblock)
            try:
                st = os.fstat(fd)
                if not stat.S_ISREG(st.st_mode):
                    raise FileViewerError(403, "forbidden_file_type", "target is not a regular file")
                total_size = int(st.st_size)
                with os.fdopen(fd, "rb") as fh:
                    fd = -1
                    chunk = fh.read(max_bytes + 1)
            finally:
                if fd >= 0:
                    os.close(fd)
        else:
            st = resolved.stat()
            if not stat.S_ISREG(st.st_mode):
                raise FileViewerError(403, "forbidden_file_type", "target is not a regular file")
            total_size = int(st.st_size)
            with resolved.open("rb") as fh:
                chunk = fh.read(max_bytes + 1)
    except FileViewerError:
        raise
    except OSError as exc:
        raise FileViewerError(403, "unreadable_file", "unable to read file") from exc

    if len(chunk) > max_bytes:
        return chunk[:max_bytes], max(total_size, len(chunk)), True
    return chunk, max(total_size, len(chunk)), False


def _decode_utf8_text(data: bytes) -> str | None:
    if b"\x00" in data:
        return None
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        return None


def _format_size(num: int | None) -> str:
    if num is None:
        return "-"
    if num < 1024:
        return f"{num} B"
    if num < 1024 * 1024:
        return f"{num / 1024.0:.1f} KiB"
    return f"{num / (1024.0 * 1024.0):.2f} MiB"


def _quote_rel_url(repo_id: str, parts: tuple[str, ...]) -> str:
    base = f"/files/{quote(repo_id, safe='')}"
    if not parts:
        return base
    return base + "/" + "/".join(quote(p, safe="") for p in parts)


def _render_breadcrumbs(repo_id: str, parts: tuple[str, ...]) -> str:
    links: list[str] = [f'<a href="{html.escape(_quote_rel_url(repo_id, ()), quote=True)}">{html.escape(repo_id)}</a>']
    for idx, part in enumerate(parts):
        sub = parts[: idx + 1]
        href = _quote_rel_url(repo_id, sub)
        links.append(f'<a href="{html.escape(href, quote=True)}">{html.escape(part)}</a>')
    return " / ".join(links)


def _list_directory_entries(worktree_root: Path, resolved_dir: Path, repo_id: str) -> tuple[list[dict[str, Any]], bool]:
    entries: list[dict[str, Any]] = []
    truncated = False
    try:
        with os.scandir(resolved_dir) as it:
            raw_items = list(it)
    except OSError as exc:
        raise FileViewerError(403, "unreadable_directory", "unable to list directory") from exc

    for item in raw_items:
        name = item.name
        if name.lower() == ".git" or name in (".", ".."):
            continue
        item_path = Path(item.path)
        try:
            target = item_path.resolve(strict=True)
        except (RuntimeError, OSError):
            continue
        if not target.is_relative_to(worktree_root):
            continue
        rel_target_parts = target.relative_to(worktree_root).parts
        if any(seg.lower() == ".git" for seg in rel_target_parts):
            continue
        try:
            st = target.stat()
        except OSError:
            continue
        is_dir = stat.S_ISDIR(st.st_mode)
        is_reg = stat.S_ISREG(st.st_mode)
        if not is_dir and not is_reg:
            continue

        rel_logical = item_path.relative_to(worktree_root).parts
        entries.append(
            {
                "name": name,
                "kind": "dir" if is_dir else "file",
                "size": None if is_dir else int(st.st_size),
                "rel_path": "/".join(rel_logical),
                "href": _quote_rel_url(repo_id, rel_logical) + ("/" if is_dir else ""),
            }
        )

    entries.sort(key=lambda e: (0 if e["kind"] == "dir" else 1, e["name"].lower(), e["name"]))
    if len(entries) > MAX_DIR_ENTRIES:
        entries = entries[:MAX_DIR_ENTRIES]
        truncated = True
    return entries, truncated


def _render_directory_html(
    repo_id: str,
    repo_title: str,
    parts: tuple[str, ...],
    entries: list[dict[str, Any]],
    *,
    truncated: bool,
    is_owner: bool,
) -> str:
    crumbs = _render_breadcrumbs(repo_id, parts)
    json_href = _quote_rel_url(repo_id, parts) + "?format=json"
    term_link = (
        f'<a class="pill" href="/term/{html.escape(quote(repo_id, safe=""), quote=True)}">Open Terminal</a>'
        if is_owner
        else '<span class="pill">Read-Only</span>'
    )
    rows: list[str] = []
    if parts:
        parent_href = _quote_rel_url(repo_id, parts[:-1])
        rows.append(
            '<tr><td class="kind">dir</td>'
            f'<td><a href="{html.escape(parent_href, quote=True)}">..</a></td>'
            '<td class="size">-</td></tr>'
        )
    for item in entries:
        label = item["name"] + ("/" if item["kind"] == "dir" else "")
        rows.append(
            f'<tr><td class="kind">{html.escape(item["kind"])}</td>'
            f'<td><a href="{html.escape(item["href"], quote=True)}">{html.escape(label)}</a></td>'
            f'<td class="size">{html.escape(_format_size(item["size"]))}</td></tr>'
        )
    body_table = (
        '<table class="dir-table"><thead><tr><th>Type</th><th>Name</th><th style="text-align:right">Size</th></tr></thead>'
        f'<tbody>{"".join(rows)}</tbody></table>'
        if rows
        else '<p class="empty">Directory is empty.</p>'
    )
    trunc_note = (
        f'<p class="meta">Showing first {MAX_DIR_ENTRIES} entries.</p>' if truncated else ""
    )
    return (
        "<!DOCTYPE html>\n"
        '<html lang="en">\n'
        "<head>\n"
        '  <meta charset="utf-8">\n'
        f"  <title>{html.escape(repo_title)} - Files</title>\n"
        f"  <style>{_COMMON_STYLE}</style>\n"
        "</head>\n"
        "<body>\n"
        "  <header>\n"
        f'    <div class="crumbs">{crumbs}</div>\n'
        "    <div class=\"meta\">\n"
        f'      <span class="pill">{len(entries)} entries</span>\n'
        f'      <a class="pill" href="{html.escape(json_href, quote=True)}">JSON</a>\n'
        f"      {term_link}\n"
        "    </div>\n"
        "  </header>\n"
        f"  {trunc_note}\n"
        f"  {body_table}\n"
        "</body>\n"
        "</html>\n"
    )


def _render_text_file_html(
    repo_id: str,
    repo_title: str,
    parts: tuple[str, ...],
    text: str,
    size_bytes: int,
) -> str:
    crumbs = _render_breadcrumbs(repo_id, parts)
    parent_href = _quote_rel_url(repo_id, parts[:-1])
    raw_href = _quote_rel_url(repo_id, parts) + "?raw=1"
    lines = text.splitlines()
    if not lines and text == "":
        code_html = '<p class="empty">(empty file)</p>'
    else:
        tr_list = [
            f'<tr><td class="ln">{idx}</td><td class="src">{html.escape(line, quote=True)}</td></tr>'
            for idx, line in enumerate(lines, start=1)
        ]
        code_html = f'<table class="code-table"><tbody>{"".join(tr_list)}</tbody></table>'

    return (
        "<!DOCTYPE html>\n"
        '<html lang="en">\n'
        "<head>\n"
        '  <meta charset="utf-8">\n'
        f"  <title>{html.escape(parts[-1])} - {html.escape(repo_title)}</title>\n"
        f"  <style>{_COMMON_STYLE}</style>\n"
        "</head>\n"
        "<body>\n"
        "  <header>\n"
        f'    <div class="crumbs">{crumbs}</div>\n'
        '    <div class="meta">\n'
        f'      <span class="pill">{len(lines)} lines</span>\n'
        f'      <span class="pill">{html.escape(_format_size(size_bytes))}</span>\n'
        f'      <a class="pill" href="{html.escape(raw_href, quote=True)}">Raw</a>\n'
        f'      <a class="pill" href="{html.escape(parent_href, quote=True)}">Back to Directory</a>\n'
        "    </div>\n"
        "  </header>\n"
        f"  {code_html}\n"
        "</body>\n"
        "</html>\n"
    )


def _render_metadata_file_html(
    repo_id: str,
    repo_title: str,
    parts: tuple[str, ...],
    size_bytes: int,
    *,
    reason: str,
    sha256_prefix: str | None = None,
) -> str:
    crumbs = _render_breadcrumbs(repo_id, parts)
    parent_href = _quote_rel_url(repo_id, parts[:-1])
    raw_href = _quote_rel_url(repo_id, parts) + "?raw=1"
    raw_link = (
        f'<a class="pill" href="{html.escape(raw_href, quote=True)}">Download Raw</a>'
        if size_bytes <= MAX_RAW_FILE_BYTES
        else '<span class="pill">Exceeds 2 MiB raw cap</span>'
    )
    digest_line = (
        f"<p><strong>SHA-256 (prefix):</strong> <code>{html.escape(sha256_prefix)}</code></p>"
        if sha256_prefix
        else ""
    )
    return (
        "<!DOCTYPE html>\n"
        '<html lang="en">\n'
        "<head>\n"
        '  <meta charset="utf-8">\n'
        f"  <title>{html.escape(parts[-1])} - {html.escape(repo_title)}</title>\n"
        f"  <style>{_COMMON_STYLE}</style>\n"
        "</head>\n"
        "<body>\n"
        "  <header>\n"
        f'    <div class="crumbs">{crumbs}</div>\n'
        '    <div class="meta">\n'
        f'      <span class="pill">{html.escape(_format_size(size_bytes))}</span>\n'
        f"      {raw_link}\n"
        f'      <a class="pill" href="{html.escape(parent_href, quote=True)}">Back to Directory</a>\n'
        "    </div>\n"
        "  </header>\n"
        '  <div class="card">\n'
        f"    <p><strong>File:</strong> {html.escape(parts[-1])}</p>\n"
        f"    <p><strong>Size:</strong> {size_bytes} bytes ({html.escape(_format_size(size_bytes))})</p>\n"
        f"    <p><strong>Preview status:</strong> {html.escape(reason)}</p>\n"
        f"    {digest_line}\n"
        "  </div>\n"
        "</body>\n"
        "</html>\n"
    )


def _json_error(status: int, error: str, detail: str = "") -> web.Response:
    payload: dict[str, Any] = {"error": error}
    if detail:
        payload["detail"] = detail
    return web.Response(
        status=status,
        text=json.dumps(payload, sort_keys=True, ensure_ascii=True, allow_nan=False),
        content_type="application/json",
        headers=_json_headers(),
    )


def make_file_viewer_handler(
    *,
    auth: AuthManager,
    registry: Registry,
    worktrees: WorktreeManager,
    hub_port_getter: Callable[[], int],
    lan: bool,
    loopback_only: bool,
    bound_port_getter: Callable[[], int | None],
    allowed_repo_id: str | None = None,
) -> Callable[[web.Request], Any]:
    """Create an aiohttp handler serving confined read-only worktree directory and file views."""

    async def handle_files(request: web.Request) -> web.StreamResponse:
        try:
            require_valid_host(
                request,
                loopback_only=loopback_only,
                bound_port=bound_port_getter(),
            )
            principal = auth.require_auth(request, owner_only=False)
        except web.HTTPException as exc:
            exc.headers["Cross-Origin-Resource-Policy"] = "cross-origin"
            exc.headers["Cross-Origin-Embedder-Policy"] = "credentialless"
            exc.headers["X-Content-Type-Options"] = "nosniff"
            raise

        repo_id = request.match_info.get("repo_id", "")
        if allowed_repo_id is not None and repo_id != allowed_repo_id:
            return _json_error(404, "unknown_repo", "repository does not belong to this lab port")

        entry = registry.get(repo_id)
        if entry is None:
            return _json_error(404, "unknown_repo", f"unknown repository {repo_id!r}")

        wt_path = await worktrees.ensure_worktree(repo_id)
        if wt_path is None or not wt_path.is_dir():
            return _json_error(404, "worktree_unavailable", f"worktree for {repo_id!r} is unavailable")

        raw_rel_path = request.match_info.get("rel_path", "")
        try:
            resolved, parts = resolve_worktree_path(
                wt_path,
                raw_rel_path,
                raw_url_path=request.raw_path,
            )
        except FileViewerError as exc:
            return _json_error(exc.status, exc.reason, exc.detail)

        hub_port = hub_port_getter()
        req_host = request.headers.get("Host")

        if resolved.is_dir():
            try:
                entries, truncated = _list_directory_entries(wt_path.resolve(), resolved, repo_id)
            except FileViewerError as exc:
                return _json_error(exc.status, exc.reason, exc.detail)

            if request.query.get("format", "").lower() == "json":
                payload = {
                    "repo_id": repo_id,
                    "path": "/".join(parts),
                    "truncated": truncated,
                    "entries": entries,
                }
                return web.Response(
                    status=200,
                    text=json.dumps(payload, sort_keys=True, ensure_ascii=True, allow_nan=False),
                    content_type="application/json",
                    headers=_json_headers(),
                )

            body = _render_directory_html(
                repo_id,
                entry.title,
                parts,
                entries,
                truncated=truncated,
                is_owner=(principal.role == "owner"),
            )
            return web.Response(
                status=200,
                text=body,
                content_type="text/html",
                charset="utf-8",
                headers=_embed_headers(hub_port=hub_port, lan=lan, request_host=req_host),
            )

        if not resolved.is_file():
            return _json_error(403, "forbidden_file_type", "target is neither a regular file nor directory")

        raw_mode = request.query.get("raw", "").lower() in ("1", "true", "yes")
        if raw_mode:
            try:
                data, total_size, truncated = _read_regular_file_bounded(resolved, MAX_RAW_FILE_BYTES)
            except FileViewerError as exc:
                return _json_error(exc.status, exc.reason, exc.detail)
            if truncated or total_size > MAX_RAW_FILE_BYTES:
                return web.Response(
                    status=413,
                    text=json.dumps(
                        {"error": "file_too_large", "detail": f"raw file exceeds {MAX_RAW_FILE_BYTES} bytes"},
                        sort_keys=True,
                        ensure_ascii=True,
                    ),
                    content_type="application/json",
                    headers=_raw_file_headers(),
                )
            is_text = _decode_utf8_text(data) is not None
            ctype = "text/plain; charset=utf-8" if is_text else "application/octet-stream"
            hdrs = _raw_file_headers()
            hdrs["Content-Type"] = ctype
            return web.Response(status=200, body=data, headers=hdrs)

        # Default HTML preview (<= 1 MiB UTF-8 text, else safe metadata summary)
        try:
            data, total_size, truncated = _read_regular_file_bounded(resolved, MAX_HTML_PREVIEW_BYTES)
        except FileViewerError as exc:
            return _json_error(exc.status, exc.reason, exc.detail)

        if truncated or total_size > MAX_HTML_PREVIEW_BYTES:
            body = _render_metadata_file_html(
                repo_id,
                entry.title,
                parts,
                total_size,
                reason=f"File exceeds {MAX_HTML_PREVIEW_BYTES} byte inline preview limit.",
            )
        else:
            decoded = _decode_utf8_text(data)
            if decoded is not None:
                body = _render_text_file_html(repo_id, entry.title, parts, decoded, total_size)
            else:
                digest_prefix = hashlib.sha256(data).hexdigest()[:16]
                body = _render_metadata_file_html(
                    repo_id,
                    entry.title,
                    parts,
                    total_size,
                    reason="Binary or non-UTF-8 file; inline text preview omitted.",
                    sha256_prefix=digest_prefix,
                )

        return web.Response(
            status=200,
            text=body,
            content_type="text/html",
            charset="utf-8",
            headers=_embed_headers(hub_port=hub_port, lan=lan, request_host=req_host),
        )

    return handle_files
