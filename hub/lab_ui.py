"""On-demand lab UI process manager, idle reaper, and per-lab HTTP + WebSocket reverse proxy."""

from __future__ import annotations

import asyncio
import html
import json
import logging
import mimetypes
import os
import signal
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable
from urllib.parse import quote, urlsplit

import aiohttp
from aiohttp import WSMsgType, web

from hub.auth import (
    LOOPBACK_HOSTS,
    SESSION_COOKIE_NAME,
    AuthManager,
    _parse_host_header,
    build_frame_ancestors_sources,
    is_same_origin_request,
    require_same_origin,
    require_valid_host,
    rewrite_csp_frame_ancestors,
)
from hub.file_viewer import FileViewerError, make_file_viewer_handler, resolve_worktree_path
from hub.registry import Registry, RepoEntry
from hub.terminal import (
    TerminalManager,
    VendorXtermAssets,
    make_terminal_handlers,
    make_vendor_xterm_handler,
)
from hub.worktrees import HubOperationError, WorktreeManager

LOGGER = logging.getLogger("settlement_hub.lab_ui")

DEFAULT_LAB_IDLE_TIMEOUT_SEC = 900.0
DEFAULT_LAB_STARTUP_TIMEOUT_SEC = 15.0
MAX_LAB_LOG_BYTES = 512 * 1024  # 512 KiB per process launch
MAX_PROXY_REQUEST_BYTES = 16 * 1024 * 1024  # 16 MiB
MAX_PROXY_RESPONSE_BYTES = 64 * 1024 * 1024  # 64 MiB
PROXY_REQUEST_TIMEOUT_SEC = 60.0

LAB_ENV_ALLOWLIST = ("PATH", "HOME", "LANG", "LC_ALL", "PYTHONUTF8", "UV_CACHE_DIR")

HOP_BY_HOP_HEADERS = frozenset(
    {
        "connection",
        "keep-alive",
        "proxy-authenticate",
        "proxy-authorization",
        "te",
        "trailers",
        "transfer-encoding",
        "upgrade",
    }
)

SAFE_HTTP_METHODS = frozenset({"GET", "HEAD", "OPTIONS"})

STRIP_PROXY_REQUEST_HEADERS = HOP_BY_HOP_HEADERS | frozenset(
    {
        "host",
        "cookie",
        "authorization",
        "content-length",
        "origin",
        "referer",
    }
)

STRIP_PROXY_WS_HEADERS = frozenset(
    {
        *STRIP_PROXY_REQUEST_HEADERS,
        "sec-websocket-key",
        "sec-websocket-version",
        "sec-websocket-extensions",
        "sec-websocket-accept",
        "sec-websocket-protocol",
    }
)

STRIP_PROXY_RESPONSE_HEADERS = HOP_BY_HOP_HEADERS | frozenset(
    {
        "content-length",
        "x-frame-options",
        "content-security-policy",
        "cross-origin-resource-policy",
        "cross-origin-embedder-policy",
    }
)

STATIC_MIME_OVERRIDES = {
    ".html": "text/html; charset=utf-8",
    ".htm": "text/html; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".mjs": "text/javascript; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".json": "application/json; charset=utf-8",
    ".wasm": "application/wasm",
    ".svg": "image/svg+xml",
    ".png": "image/png",
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".webp": "image/webp",
    ".ico": "image/x-icon",
    ".txt": "text/plain; charset=utf-8",
    ".glb": "model/gltf-binary",
}


def _guess_static_content_type(path: Path) -> str:
    ext = path.suffix.lower()
    if ext in STATIC_MIME_OVERRIDES:
        return STATIC_MIME_OVERRIDES[ext]
    guessed, _ = mimetypes.guess_type(path.name)
    return guessed or "application/octet-stream"


def _build_lab_env() -> dict[str, str]:
    env: dict[str, str] = {"PYTHONDONTWRITEBYTECODE": "1"}
    for key in LAB_ENV_ALLOWLIST:
        val = os.environ.get(key)
        if val is not None:
            env[key] = val
    return env


def _connection_header_tokens(headers: Any) -> set[str]:
    tokens: set[str] = set()
    for val in headers.getall("Connection", []):
        for part in val.split(","):
            name = part.strip().lower()
            if name:
                tokens.add(name)
    return tokens


def _is_websocket_upgrade(request: web.BaseRequest) -> bool:
    raw = request.headers.get("Upgrade", "")
    return "websocket" in {tok.strip().lower() for tok in raw.split(",") if tok.strip()}


def _is_hub_reserved_path(path: str) -> bool:
    return (
        path in ("/files", "/term", "/static/vendor/xterm")
        or path.startswith(("/files/", "/term/", "/static/vendor/xterm/"))
    )


def _open_private_log_file(path: Path) -> Any:
    """Open a lab log file safely with O_NOFOLLOW and 0600 permissions on POSIX."""
    if path.is_symlink():
        raise PermissionError(f"Refusing to write symlinked lab log: {path.name}")
    if os.name != "nt":
        nofollow = getattr(os, "O_NOFOLLOW", 0)
        flags = os.O_WRONLY | os.O_CREAT | os.O_TRUNC | nofollow
        fd = os.open(str(path), flags, 0o600)
        try:
            os.fchmod(fd, 0o600)
            return os.fdopen(fd, "wb")
        except BaseException:
            os.close(fd)
            raise
    return path.open("wb")


def _browse_host_for(request_host: str | None, fallback_host: str, scheme: str) -> str:
    if request_host:
        parsed = _parse_host_header(request_host.strip(), scheme)
        if parsed is not None:
            hostname, _ = parsed
            return f"[{hostname}]" if ":" in hostname else hostname
    if fallback_host in ("0.0.0.0", "::", ""):
        return "127.0.0.1"
    if ":" in fallback_host and not fallback_host.startswith("["):
        return f"[{fallback_host}]"
    return fallback_host


def _rewrite_upstream_location(
    location: str,
    *,
    upstream_port: int,
    lab_scheme: str,
    lab_host_header: str | None,
) -> str:
    if not location or not lab_host_header:
        return location
    try:
        parsed = urlsplit(location)
    except ValueError:
        return location
    if parsed.scheme in ("http", "https") and parsed.hostname in ("127.0.0.1", "localhost") and parsed.port == upstream_port:
        path = parsed.path or "/"
        query = f"?{parsed.query}" if parsed.query else ""
        frag = f"#{parsed.fragment}" if parsed.fragment else ""
        return f"{lab_scheme}://{lab_host_header}{path}{query}{frag}"
    return location


def _render_cli_workbench_html(
    entry: RepoEntry,
    *,
    is_owner: bool,
    fallback_reason: str | None = None,
) -> str:
    repo_id = entry.id
    safe_url_id = quote(repo_id, safe="")
    term_src = f"/term/{safe_url_id}"
    files_src = f"/files/{safe_url_id}"
    mode_label = "CLI Workbench (Fallback)" if fallback_reason else "CLI Workbench"
    banner_html = ""
    if fallback_reason:
        banner_html = (
            '<div class="banner">'
            f"<strong>Lab UI fell back to CLI Workbench:</strong> {html.escape(fallback_reason)}"
            "</div>"
        )

    if is_owner:
        term_pane = (
            '<section class="pane">'
            f'<div class="pane-head"><span>Terminal</span><a href="{html.escape(term_src, quote=True)}" target="_blank" rel="noopener">Pop out</a></div>'
            f'<iframe src="{html.escape(term_src, quote=True)}" title="Terminal"></iframe>'
            "</section>"
        )
    else:
        term_pane = (
            '<section class="pane">'
            '<div class="pane-head"><span>Terminal</span><span class="pill">Owner Only</span></div>'
            '<div class="notice">Interactive terminal access requires owner authentication. '
            "Spectator sessions can inspect worktree files in read-only mode.</div>"
            "</section>"
        )

    files_pane = (
        '<section class="pane">'
        f'<div class="pane-head"><span>Worktree Files (Read-Only)</span><a href="{html.escape(files_src, quote=True)}" target="_blank" rel="noopener">Pop out</a></div>'
        f'<iframe src="{html.escape(files_src, quote=True)}" title="Worktree Files"></iframe>'
        "</section>"
    )

    return (
        "<!DOCTYPE html>\n"
        '<html lang="en">\n'
        "<head>\n"
        '  <meta charset="utf-8">\n'
        f"  <title>{html.escape(entry.title)} - {html.escape(mode_label)}</title>\n"
        "  <style>\n"
        "    :root { color-scheme: dark; }\n"
        "    * { box-sizing: border-box; }\n"
        "    html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #0b111a; color: #edf4fc; font-family: system-ui, sans-serif; }\n"
        "    .wrap { display: flex; flex-direction: column; width: 100%; height: 100%; }\n"
        "    .topbar { display: flex; align-items: center; justify-content: space-between; gap: 0.75rem; padding: 0.5rem 0.9rem; background: #101928; border-bottom: 1px solid #1e2d42; }\n"
        "    .pill { background: #162233; border: 1px solid #263a54; border-radius: 999px; padding: 0.15rem 0.6rem; font-size: 0.78rem; color: #cbd5e1; }\n"
        "    .banner { padding: 0.5rem 0.9rem; background: #2b1d12; border-bottom: 1px solid #92400e; color: #fde68a; font-size: 0.85rem; }\n"
        "    .grid { flex: 1 1 auto; display: grid; grid-template-columns: 1.15fr 0.85fr; gap: 0.5rem; padding: 0.5rem; min-height: 0; }\n"
        "    @media (max-width: 900px) { .grid { grid-template-columns: 1fr; grid-template-rows: 1fr 1fr; } }\n"
        "    .pane { display: flex; flex-direction: column; border: 1px solid #1e2d42; border-radius: 6px; overflow: hidden; background: #0f1724; min-height: 0; }\n"
        "    .pane-head { display: flex; align-items: center; justify-content: space-between; padding: 0.35rem 0.65rem; background: #132033; border-bottom: 1px solid #1e2d42; font-size: 0.82rem; font-weight: 600; }\n"
        "    .pane-head a { color: #38bdf8; text-decoration: none; font-weight: 500; }\n"
        "    .pane iframe { flex: 1 1 auto; width: 100%; height: 100%; border: 0; background: #0b111a; }\n"
        "    .notice { padding: 1.2rem; color: #94a3b8; font-size: 0.9rem; line-height: 1.5; }\n"
        "  </style>\n"
        "</head>\n"
        "<body>\n"
        '  <div class="wrap">\n'
        '    <div class="topbar">\n'
        f'      <div><strong>{html.escape(entry.title)}</strong> <span class="pill">{html.escape(repo_id)}</span></div>\n'
        f'      <div><span class="pill">{html.escape(mode_label)}</span></div>\n'
        "    </div>\n"
        f"    {banner_html}\n"
        '    <div class="grid">\n'
        f"      {term_pane}\n"
        f"      {files_pane}\n"
        "    </div>\n"
        "  </div>\n"
        "</body>\n"
        "</html>\n"
    )


@dataclass
class _LabState:
    entry: RepoEntry
    effective_ui_kind: str
    bound_port: int | None = None
    running: bool = False
    fallback_reason: str | None = None
    last_activity: float = 0.0
    proc: asyncio.subprocess.Process | None = None
    log_task: asyncio.Task[None] | None = None
    runner: web.AppRunner | None = None
    site: web.TCPSite | None = None
    lock: asyncio.Lock = field(default_factory=asyncio.Lock)


class LabProcessManager:
    """Manages on-demand lab processes, idle reaping, and dedicated per-lab HTTP+WS listeners."""

    def __init__(
        self,
        *,
        registry: Registry,
        auth: AuthManager,
        worktrees: WorktreeManager,
        terminals: TerminalManager,
        vendor_assets: VendorXtermAssets,
        data_dir: Path,
        host: str,
        lan: bool,
        hub_port_getter: Callable[[], int],
        idle_timeout_sec: float = DEFAULT_LAB_IDLE_TIMEOUT_SEC,
        startup_timeout_sec: float = DEFAULT_LAB_STARTUP_TIMEOUT_SEC,
        bind_lab_ports: bool = False,
        ephemeral_lab_ports: bool = False,
    ) -> None:
        self.registry = registry
        self.auth = auth
        self.worktrees = worktrees
        self.terminals = terminals
        self.vendor_assets = vendor_assets
        self.data_dir = data_dir.resolve()
        self.logs_dir = self.data_dir / "logs"
        self.logs_dir.mkdir(parents=True, exist_ok=True)
        self.host = host
        self.lan = bool(lan)
        self.hub_port_getter = hub_port_getter
        self.idle_timeout_sec = float(idle_timeout_sec)
        self.startup_timeout_sec = float(startup_timeout_sec)
        self.max_proxy_response_bytes = MAX_PROXY_RESPONSE_BYTES
        self.bind_lab_ports = bool(bind_lab_ports)
        self.ephemeral_lab_ports = bool(ephemeral_lab_ports)
        self._loopback_only = (not self.lan) and (self.host.strip().lower().strip("[]") in LOOPBACK_HOSTS)
        self._allow_non_loopback_ancestors = not self._loopback_only

        self._states: dict[str, _LabState] = {
            entry.id: _LabState(entry=entry, effective_ui_kind=entry.ui.kind)
            for entry in registry.repos
        }
        self._http_client: aiohttp.ClientSession | None = None
        self._reaper_task: asyncio.Task[None] | None = None
        self._stop_event = asyncio.Event()
        self._active_ws: set[web.WebSocketResponse] = set()

    def _get_state(self, repo_id: str) -> _LabState:
        state = self._states.get(repo_id)
        if state is None:
            raise HubOperationError(404, "unknown_repo", f"unknown repository {repo_id!r}")
        return state

    def mark_activity(self, repo_id: str) -> None:
        state = self._states.get(repo_id)
        if state is not None:
            state.last_activity = time.monotonic()

    def get_bound_port(self, repo_id: str) -> int:
        state = self._get_state(repo_id)
        return state.bound_port if state.bound_port is not None else state.entry.ui.hub_port

    def get_lab_status(
        self,
        repo_id: str,
        *,
        scheme: str = "http",
        request_host: str | None = None,
    ) -> dict[str, Any]:
        state = self._get_state(repo_id)
        # Reconcile exited command process if it died since last check (never during locked start/stop)
        if not state.lock.locked() and state.proc is not None and state.proc.returncode is not None:
            rc = state.proc.returncode
            state.running = False
            if state.fallback_reason is None:
                state.effective_ui_kind = "cli"
                state.fallback_reason = f"lab process exited unexpectedly (code {rc})"

        actual_port = state.bound_port if state.bound_port is not None else state.entry.ui.hub_port
        browse_host = _browse_host_for(request_host, self.host, scheme)
        return {
            "repo_id": state.entry.id,
            "configured_ui_kind": state.entry.ui.kind,
            "effective_ui_kind": state.effective_ui_kind,
            "hub_port": actual_port,
            "lab_url": f"{scheme}://{browse_host}:{actual_port}/",
            "terminal_url": f"/term/{quote(state.entry.id, safe='')}",
            "files_url": f"/files/{quote(state.entry.id, safe='')}",
            "running": state.running,
            "fallback_reason": state.fallback_reason,
        }

    def get_repo_lab_fields(
        self,
        repo_id: str,
        *,
        scheme: str = "http",
        request_host: str | None = None,
    ) -> dict[str, Any]:
        status = self.get_lab_status(repo_id, scheme=scheme, request_host=request_host)
        return {
            "hub_port": status["hub_port"],
            "lab_port": status["hub_port"],
            "ui_kind": status["configured_ui_kind"],
            "effective_ui_kind": status["effective_ui_kind"],
            "lab_url": status["lab_url"],
            "terminal_url": status["terminal_url"],
            "files_url": status["files_url"],
        }

    def _ensure_http_client(self) -> aiohttp.ClientSession:
        if self._http_client is None or self._http_client.closed:
            self._http_client = aiohttp.ClientSession(
                auto_decompress=False,
                cookie_jar=aiohttp.DummyCookieJar(),
            )
        return self._http_client

    async def start(self) -> None:
        """Start per-lab listeners (if enabled) and the background idle reaper."""
        self._stop_event.clear()
        self._ensure_http_client()
        if self.bind_lab_ports:
            try:
                for state in self._states.values():
                    await self._start_lab_site(state)
            except Exception:
                await self.stop_all()
                raise
        if self._reaper_task is None or self._reaper_task.done():
            self._reaper_task = asyncio.create_task(self._reaper_loop(), name="settlement_hub_lab_reaper")

    async def stop_all(self) -> None:
        """Stop idle reaper, all per-lab listeners, all spawned lab processes, and HTTP client."""
        self._stop_event.set()
        reaper = self._reaper_task
        self._reaper_task = None
        if reaper is not None and not reaper.done():
            reaper.cancel()
            try:
                await reaper
            except asyncio.CancelledError:
                pass

        for ws in list(self._active_ws):
            self._active_ws.discard(ws)
            if not ws.closed:
                try:
                    await asyncio.wait_for(ws.close(code=1001, message=b"server shutdown"), timeout=1.0)
                except Exception:
                    pass

        for state in self._states.values():
            runner = state.runner
            state.runner = None
            state.site = None
            state.bound_port = None
            if runner is not None:
                try:
                    await runner.cleanup()
                except Exception:
                    LOGGER.exception("Error stopping lab HTTP listener for %s", state.entry.id)

        for state in self._states.values():
            async with state.lock:
                await self._stop_process_unlocked(state)

        if self._http_client is not None and not self._http_client.closed:
            await self._http_client.close()
        self._http_client = None

    async def _start_lab_site(self, state: _LabState) -> None:
        lab_app = self._create_lab_app(state)
        runner = web.AppRunner(lab_app, access_log=None)
        await runner.setup()
        target_port = 0 if self.ephemeral_lab_ports else state.entry.ui.hub_port
        site = web.TCPSite(runner, host=self.host, port=target_port)
        try:
            await site.start()
        except Exception:
            await runner.cleanup()
            raise

        actual_port = target_port
        server = getattr(site, "_server", None)
        sockets = getattr(server, "sockets", None) if server is not None else None
        if sockets:
            sockname = sockets[0].getsockname()
            if isinstance(sockname, (tuple, list)) and len(sockname) >= 2:
                actual_port = int(sockname[1])
        state.bound_port = actual_port
        state.runner = runner
        state.site = site
        LOGGER.info("Lab listener for %s bound on %s:%d", state.entry.id, self.host, actual_port)

    async def _reaper_loop(self) -> None:
        poll_interval = min(10.0, max(0.05, self.idle_timeout_sec / 4.0))
        try:
            while not self._stop_event.is_set():
                try:
                    await asyncio.wait_for(self._stop_event.wait(), timeout=poll_interval)
                    break
                except asyncio.TimeoutError:
                    pass
                now = time.monotonic()
                for state in self._states.values():
                    if state.proc is None:
                        continue
                    if state.lock.locked():
                        continue
                    async with state.lock:
                        proc = state.proc
                        if proc is None:
                            continue
                        if proc.returncode is not None:
                            rc = proc.returncode
                            await self._stop_process_unlocked(state)
                            state.effective_ui_kind = "cli"
                            state.fallback_reason = f"lab process exited unexpectedly (code {rc})"
                            continue
                        if now - state.last_activity >= self.idle_timeout_sec:
                            LOGGER.info(
                                "Stopping idle lab process for %s (idle %.2fs >= %.2fs)",
                                state.entry.id,
                                now - state.last_activity,
                                self.idle_timeout_sec,
                            )
                            await self._stop_process_unlocked(state)
        except asyncio.CancelledError:
            raise

    async def _drain_lab_logs(self, repo_id: str, stream: asyncio.StreamReader | None) -> None:
        if stream is None:
            return
        log_path = self.logs_dir / f"lab-{repo_id}.log"
        written = 0
        truncated_noted = False
        try:
            with _open_private_log_file(log_path) as fh:
                while True:
                    chunk = await stream.read(4096)
                    if not chunk:
                        break
                    text = chunk.decode("utf-8", errors="replace")
                    safe_bytes = self.auth.redact_text(text).encode("utf-8")
                    if written < MAX_LAB_LOG_BYTES:
                        remaining = MAX_LAB_LOG_BYTES - written
                        fh.write(safe_bytes[:remaining])
                        fh.flush()
                        written += min(len(safe_bytes), remaining)
                        if len(safe_bytes) > remaining and not truncated_noted:
                            fh.write(b"\n[log output capped]\n")
                            fh.flush()
                            truncated_noted = True
                    elif not truncated_noted:
                        fh.write(b"\n[log output capped]\n")
                        fh.flush()
                        truncated_noted = True
        except asyncio.CancelledError:
            raise
        except Exception:
            LOGGER.debug("Lab log drainer exited for %s", repo_id)

    async def _stop_process_unlocked(self, state: _LabState) -> None:
        proc = state.proc
        log_task = state.log_task
        try:
            if proc is not None:
                if proc.returncode is None:
                    if os.name != "nt" and proc.pid:
                        try:
                            os.killpg(proc.pid, signal.SIGTERM)
                        except ProcessLookupError:
                            pass
                        except PermissionError:
                            try:
                                proc.terminate()
                            except ProcessLookupError:
                                pass
                    else:
                        try:
                            proc.terminate()
                        except ProcessLookupError:
                            pass
                    try:
                        await asyncio.wait_for(proc.wait(), timeout=2.0)
                    except asyncio.TimeoutError:
                        if os.name != "nt" and proc.pid:
                            try:
                                os.killpg(proc.pid, signal.SIGKILL)
                            except ProcessLookupError:
                                pass
                            except PermissionError:
                                try:
                                    proc.kill()
                                except ProcessLookupError:
                                    pass
                        else:
                            try:
                                proc.kill()
                            except ProcessLookupError:
                                pass
                        try:
                            await asyncio.wait_for(proc.wait(), timeout=2.0)
                        except asyncio.TimeoutError:
                            pass
                else:
                    try:
                        await asyncio.wait_for(proc.wait(), timeout=1.0)
                    except asyncio.TimeoutError:
                        pass

            if log_task is not None and not log_task.done():
                log_task.cancel()
                try:
                    await log_task
                except asyncio.CancelledError:
                    pass
                except Exception:
                    pass
        finally:
            state.proc = None
            state.log_task = None
            state.running = False

    async def ensure_command_running(self, repo_id: str, *, force_retry: bool = False) -> bool:
        """Lazily start and health-check a `ui.kind == 'command'` lab process, falling back to CLI on failure."""
        state = self._get_state(repo_id)
        entry = state.entry
        if entry.ui.kind != "command":
            return False

        async with state.lock:
            state.last_activity = time.monotonic()
            if state.proc is not None:
                if state.proc.returncode is None:
                    state.running = True
                    state.effective_ui_kind = "command"
                    return True
                rc = state.proc.returncode
                await self._stop_process_unlocked(state)
                if not force_retry:
                    state.effective_ui_kind = "cli"
                    state.fallback_reason = f"lab process exited unexpectedly (code {rc})"
                    return False

            if not force_retry and state.effective_ui_kind == "cli" and state.fallback_reason is not None:
                return False

            state.effective_ui_kind = "command"
            state.fallback_reason = None

            wt_path = await self.worktrees.ensure_worktree(repo_id)
            if wt_path is None or not wt_path.is_dir():
                state.effective_ui_kind = "cli"
                state.fallback_reason = "repository worktree is unavailable"
                return False

            argv = list(entry.ui.command or ())
            if not argv or entry.ui.upstream_port is None:
                state.effective_ui_kind = "cli"
                state.fallback_reason = "invalid lab command configuration"
                return False

            kwargs: dict[str, Any] = {}
            if os.name != "nt":
                kwargs["start_new_session"] = True

            try:
                proc = await asyncio.create_subprocess_exec(
                    *argv,
                    cwd=str(wt_path),
                    env=_build_lab_env(),
                    stdin=asyncio.subprocess.DEVNULL,
                    stdout=asyncio.subprocess.PIPE,
                    stderr=asyncio.subprocess.STDOUT,
                    **kwargs,
                )
            except OSError as exc:
                state.effective_ui_kind = "cli"
                state.fallback_reason = f"failed to start lab command: {exc.strerror or type(exc).__name__}"
                return False

            state.proc = proc
            try:
                state.log_task = asyncio.create_task(
                    self._drain_lab_logs(repo_id, proc.stdout),
                    name=f"lab_log_{repo_id}",
                )

                health_path = entry.ui.health_path or "/"
                health_url = f"http://127.0.0.1:{entry.ui.upstream_port}{health_path}"
                client = self._ensure_http_client()
                deadline = time.monotonic() + self.startup_timeout_sec

                while time.monotonic() < deadline:
                    if proc.returncode is not None:
                        break
                    remaining = max(0.05, deadline - time.monotonic())
                    try:
                        timeout = aiohttp.ClientTimeout(total=min(1.0, remaining))
                        async with client.get(health_url, timeout=timeout, allow_redirects=False) as resp:
                            await resp.content.read(65536)
                            if 200 <= resp.status < 400:
                                state.running = True
                                state.effective_ui_kind = "command"
                                state.fallback_reason = None
                                state.last_activity = time.monotonic()
                                return True
                    except (aiohttp.ClientError, asyncio.TimeoutError, OSError):
                        pass
                    await asyncio.sleep(0.08)
            except BaseException:
                await self._stop_process_unlocked(state)
                raise

            rc = proc.returncode
            await self._stop_process_unlocked(state)
            state.effective_ui_kind = "cli"
            if rc is not None:
                state.fallback_reason = f"lab process exited before ready (code {rc})"
            else:
                state.fallback_reason = f"lab health check timed out after {self.startup_timeout_sec:.1f}s"
            return False

    async def start_lab(
        self,
        repo_id: str,
        *,
        scheme: str = "http",
        request_host: str | None = None,
    ) -> dict[str, Any]:
        state = self._get_state(repo_id)
        if state.entry.ui.kind == "command":
            await self.ensure_command_running(repo_id, force_retry=True)
        else:
            state.last_activity = time.monotonic()
        return self.get_lab_status(repo_id, scheme=scheme, request_host=request_host)

    async def stop_lab(
        self,
        repo_id: str,
        *,
        scheme: str = "http",
        request_host: str | None = None,
    ) -> dict[str, Any]:
        state = self._get_state(repo_id)
        async with state.lock:
            await self._stop_process_unlocked(state)
            if state.entry.ui.kind == "command":
                state.effective_ui_kind = "command"
                state.fallback_reason = None
        return self.get_lab_status(repo_id, scheme=scheme, request_host=request_host)

    def _create_lab_app(self, state: _LabState) -> web.Application:
        repo_id = state.entry.id

        def _bound_port_getter() -> int | None:
            return state.bound_port or state.entry.ui.hub_port

        @web.middleware
        async def _lab_security_middleware(request: web.Request, handler: Any) -> web.StreamResponse:
            hub_port = self.hub_port_getter()
            req_host = request.headers.get("Host")
            is_raw_files = (
                request.path.startswith("/files/")
                and request.query.get("raw", "").lower() in ("1", "true", "yes")
            )

            def _apply_mandatory_headers(resp: web.StreamResponse) -> web.StreamResponse:
                if not resp.prepared:
                    resp.headers["Cross-Origin-Resource-Policy"] = "cross-origin"
                    resp.headers["Cross-Origin-Embedder-Policy"] = "credentialless"
                    resp.headers.pop("X-Frame-Options", None)
                    if not is_raw_files:
                        resp.headers["Content-Security-Policy"] = rewrite_csp_frame_ancestors(
                            resp.headers.get("Content-Security-Policy"),
                            hub_port=hub_port,
                            lan=self._allow_non_loopback_ancestors,
                            request_host=req_host,
                        )
                return resp

            try:
                require_valid_host(
                    request,
                    loopback_only=self._loopback_only,
                    bound_port=_bound_port_getter(),
                )
                principal = self.auth.require_auth(request, owner_only=False)
                is_ws = _is_websocket_upgrade(request)
                is_mutation = request.method.upper() not in SAFE_HTTP_METHODS
                if (is_mutation or is_ws) and principal.role != "owner":
                    raise web.HTTPForbidden(
                        text='{"error": "owner_role_required"}',
                        content_type="application/json",
                    )
                if is_mutation or is_ws:
                    require_same_origin(
                        request,
                        require_origin=(principal.via == "cookie"),
                        loopback_only=self._loopback_only,
                        bound_port=_bound_port_getter(),
                    )
                state.last_activity = time.monotonic()
                resp = await handler(request)
                return _apply_mandatory_headers(resp)
            except web.HTTPException as exc:
                _apply_mandatory_headers(exc)
                raise

        app = web.Application(
            middlewares=[_lab_security_middleware],
            client_max_size=MAX_PROXY_REQUEST_BYTES + 65536,
        )

        handle_vendor = make_vendor_xterm_handler(self.vendor_assets)
        handle_term_page, handle_term_ws = make_terminal_handlers(
            auth=self.auth,
            registry=self.registry,
            worktrees=self.worktrees,
            terminals=self.terminals,
            hub_port_getter=self.hub_port_getter,
            lan=self._allow_non_loopback_ancestors,
            loopback_only=self._loopback_only,
            bound_port_getter=_bound_port_getter,
            allowed_repo_id=repo_id,
            on_activity=self.mark_activity,
        )
        handle_files = make_file_viewer_handler(
            auth=self.auth,
            registry=self.registry,
            worktrees=self.worktrees,
            hub_port_getter=self.hub_port_getter,
            lan=self._allow_non_loopback_ancestors,
            loopback_only=self._loopback_only,
            bound_port_getter=_bound_port_getter,
            allowed_repo_id=repo_id,
        )

        app.router.add_get("/static/vendor/xterm/{filename:.*}", handle_vendor)
        app.router.add_get("/term/{repo_id}", handle_term_page)
        app.router.add_get("/term/{repo_id}/ws", handle_term_ws)
        app.router.add_get("/files/{repo_id}", handle_files)
        app.router.add_get("/files/{repo_id}/", handle_files)
        app.router.add_get("/files/{repo_id}/{rel_path:.*}", handle_files)

        async def _handle_lab_root(request: web.Request) -> web.StreamResponse:
            if _is_hub_reserved_path(request.path):
                if request.method.upper() not in ("GET", "HEAD"):
                    return web.Response(
                        status=405,
                        text='{"error": "method_not_allowed"}',
                        content_type="application/json",
                        headers={"Allow": "GET, HEAD"},
                    )
                return web.Response(
                    status=404,
                    text='{"error": "not_found"}',
                    content_type="application/json",
                )
            return await self._dispatch_lab_request(state, request)

        app.router.add_route("*", "/", _handle_lab_root)
        app.router.add_route("*", "/{tail:.*}", _handle_lab_root)
        return app

    async def _dispatch_lab_request(self, state: _LabState, request: web.Request) -> web.StreamResponse:
        principal = self.auth.require_auth(request, owner_only=False)
        kind = state.entry.ui.kind
        if kind == "static":
            return await self._handle_static_lab(state, request, is_owner=(principal.role == "owner"))
        if kind == "command":
            return await self._handle_command_lab(state, request, is_owner=(principal.role == "owner"))
        return self._serve_cli_workbench(state, request, is_owner=(principal.role == "owner"))

    def _serve_cli_workbench(
        self,
        state: _LabState,
        request: web.Request,
        *,
        is_owner: bool,
        banner_reason: str | None = None,
    ) -> web.Response:
        effective_reason = banner_reason if banner_reason is not None else state.fallback_reason
        if request.method.upper() not in ("GET", "HEAD"):
            return web.Response(
                status=503 if effective_reason else 405,
                text=json.dumps(
                    {
                        "error": "cli_workbench_read_only",
                        "effective_ui_kind": "cli",
                        "fallback_reason": effective_reason,
                    },
                    sort_keys=True,
                    ensure_ascii=True,
                ),
                content_type="application/json",
            )
        body = _render_cli_workbench_html(
            state.entry,
            is_owner=is_owner,
            fallback_reason=effective_reason,
        )
        fa = build_frame_ancestors_sources(
            self.hub_port_getter(),
            lan=self._allow_non_loopback_ancestors,
            request_host=request.headers.get("Host"),
        )
        return web.Response(
            status=200,
            text=body,
            content_type="text/html",
            charset="utf-8",
            headers={
                "Cross-Origin-Resource-Policy": "cross-origin",
                "Cross-Origin-Embedder-Policy": "credentialless",
                "Content-Security-Policy": (
                    "default-src 'none'; style-src 'unsafe-inline'; frame-src 'self'; "
                    f"frame-ancestors {fa}"
                ),
                "X-Content-Type-Options": "nosniff",
                "Cache-Control": "no-store",
            },
        )

    async def _handle_static_lab(
        self,
        state: _LabState,
        request: web.Request,
        *,
        is_owner: bool,
    ) -> web.StreamResponse:
        if request.method.upper() not in ("GET", "HEAD"):
            return web.Response(
                status=405,
                text='{"error": "method_not_allowed"}',
                content_type="application/json",
            )

        wt_path = await self.worktrees.ensure_worktree(state.entry.id)
        if wt_path is None or not wt_path.is_dir():
            return web.Response(
                status=404,
                text='{"error": "worktree_unavailable"}',
                content_type="application/json",
            )

        wt_real = wt_path.resolve()
        static_dir = state.entry.ui.static_dir or "."
        try:
            if static_dir == ".":
                static_root = wt_real
            else:
                static_root, _ = resolve_worktree_path(wt_real, static_dir)
        except FileViewerError as exc:
            if request.match_info.get("tail", "") == "":
                return self._serve_cli_workbench(state, request, is_owner=is_owner)
            return web.Response(
                status=exc.status,
                text=json.dumps({"error": exc.reason, "detail": exc.detail}, sort_keys=True, ensure_ascii=True),
                content_type="application/json",
            )

        if not static_root.is_dir():
            if not request.match_info.get("tail", "").strip("/"):
                return self._serve_cli_workbench(state, request, is_owner=is_owner)
            return web.Response(
                status=404,
                text='{"error": "not_found"}',
                content_type="application/json",
            )

        tail = request.match_info.get("tail", "")
        try:
            resolved, _ = resolve_worktree_path(static_root, tail, raw_url_path=request.raw_path)
            if not resolved.is_relative_to(wt_real):
                raise FileViewerError(403, "path_escape", "resolved static file escapes worktree")
            if resolved.is_dir():
                if tail.strip("/"):
                    idx_rel = f"{tail.rstrip('/')}/index.html"
                else:
                    idx_rel = state.entry.ui.static_index or "index.html"
                resolved, _ = resolve_worktree_path(static_root, idx_rel)
                if not resolved.is_relative_to(wt_real):
                    raise FileViewerError(403, "path_escape", f"resolved {idx_rel} escapes worktree")
        except FileViewerError as exc:
            if exc.status == 404 and not tail.strip("/"):
                return self._serve_cli_workbench(state, request, is_owner=is_owner)
            return web.Response(
                status=exc.status,
                text=json.dumps({"error": exc.reason, "detail": exc.detail}, sort_keys=True, ensure_ascii=True),
                content_type="application/json",
            )

        if not resolved.is_file():
            return web.Response(
                status=404,
                text='{"error": "not_found"}',
                content_type="application/json",
            )

        resp = web.FileResponse(path=resolved)
        resp.headers["Content-Type"] = _guess_static_content_type(resolved)
        resp.headers["X-Content-Type-Options"] = "nosniff"
        return resp

    async def _handle_command_lab(
        self,
        state: _LabState,
        request: web.Request,
        *,
        is_owner: bool,
    ) -> web.StreamResponse:
        if not is_owner:
            # Spectators must never trigger lazy subprocess startup on a stopped command lab.
            if not (state.running and state.proc is not None and state.proc.returncode is None):
                return self._serve_cli_workbench(
                    state,
                    request,
                    is_owner=False,
                    banner_reason="Lab process is stopped; only the hub owner can start on-demand lab UIs.",
                )
        else:
            ok = await self.ensure_command_running(state.entry.id, force_retry=False)
            if not ok:
                return self._serve_cli_workbench(state, request, is_owner=True)

        if _is_websocket_upgrade(request):
            return await self._proxy_websocket(state, request)
        return await self._proxy_http(state, request, is_owner=is_owner)

    @staticmethod
    def _abort_request_transport(request: web.BaseRequest) -> None:
        transport = getattr(request, "transport", None)
        if transport is not None and not transport.is_closing():
            try:
                transport.close()
            except Exception:
                pass

    async def _proxy_http(
        self,
        state: _LabState,
        request: web.Request,
        *,
        is_owner: bool,
    ) -> web.StreamResponse:
        upstream_port = state.entry.ui.upstream_port
        if upstream_port is None:
            return self._serve_cli_workbench(state, request, is_owner=is_owner)

        # Read bounded request body
        body_chunks: list[bytes] = []
        total_req = 0
        if request.method.upper() not in ("GET", "HEAD"):
            async for chunk in request.content.iter_chunked(65536):
                total_req += len(chunk)
                if total_req > MAX_PROXY_REQUEST_BYTES:
                    return web.Response(
                        status=413,
                        text='{"error": "payload_too_large"}',
                        content_type="application/json",
                    )
                body_chunks.append(chunk)
        req_body = b"".join(body_chunks) if body_chunks else None

        extra_hop = _connection_header_tokens(request.headers)
        fwd_headers: list[tuple[str, str]] = []
        for k, v in request.headers.items():
            kl = k.lower()
            if kl in STRIP_PROXY_REQUEST_HEADERS or kl in extra_hop:
                continue
            fwd_headers.append((k, v))
        fwd_headers.append(("Host", f"127.0.0.1:{upstream_port}"))
        # Rewrite validated same-origin browser Origin to match upstream Host for upstream CSRF checks.
        if is_same_origin_request(
            request,
            require_origin=True,
            loopback_only=self._loopback_only,
            bound_port=state.bound_port or state.entry.ui.hub_port,
        ):
            fwd_headers.append(("Origin", f"http://127.0.0.1:{upstream_port}"))

        raw_path = request.raw_path if request.raw_path.startswith("/") else f"/{request.raw_path}"
        upstream_url = f"http://127.0.0.1:{upstream_port}{raw_path}"
        client = self._ensure_http_client()
        timeout = aiohttp.ClientTimeout(total=PROXY_REQUEST_TIMEOUT_SEC)
        out: web.StreamResponse | None = None

        try:
            async with client.request(
                request.method,
                upstream_url,
                headers=fwd_headers,
                data=req_body,
                allow_redirects=False,
                timeout=timeout,
            ) as up_resp:
                state.last_activity = time.monotonic()
                if (
                    up_resp.content_length is not None
                    and up_resp.content_length > self.max_proxy_response_bytes
                ):
                    return web.Response(
                        status=502,
                        text=json.dumps(
                            {"error": "upstream_response_too_large"},
                            sort_keys=True,
                            ensure_ascii=True,
                        ),
                        content_type="application/json",
                    )

                up_hop = _connection_header_tokens(up_resp.headers)
                out = web.StreamResponse(status=up_resp.status, reason=up_resp.reason)
                csp_policies: list[str] = []
                for k, v in up_resp.headers.items():
                    kl = k.lower()
                    if kl == "content-security-policy":
                        csp_policies.append(v)
                        continue
                    if kl in STRIP_PROXY_RESPONSE_HEADERS or kl in up_hop:
                        continue
                    if kl == "set-cookie":
                        cookie_name = v.split("=", 1)[0].strip().lower()
                        if cookie_name == SESSION_COOKIE_NAME.lower():
                            continue
                    if kl == "location":
                        v = _rewrite_upstream_location(
                            v,
                            upstream_port=upstream_port,
                            lab_scheme=request.scheme,
                            lab_host_header=request.headers.get("Host"),
                        )
                    out.headers.add(k, v)

                existing_csp = ", ".join(csp_policies) if csp_policies else None
                out.headers["Cross-Origin-Resource-Policy"] = "cross-origin"
                out.headers["Cross-Origin-Embedder-Policy"] = "credentialless"
                out.headers["Content-Security-Policy"] = rewrite_csp_frame_ancestors(
                    existing_csp,
                    hub_port=self.hub_port_getter(),
                    lan=self._allow_non_loopback_ancestors,
                    request_host=request.headers.get("Host"),
                )

                await out.prepare(request)
                if request.method.upper() != "HEAD" and up_resp.status not in (204, 304):
                    sent = 0
                    async for chunk in up_resp.content.iter_chunked(65536):
                        sent += len(chunk)
                        if sent > self.max_proxy_response_bytes:
                            self._abort_request_transport(request)
                            return out
                        state.last_activity = time.monotonic()
                        await out.write(chunk)
                await out.write_eof()
                return out
        except (aiohttp.ClientError, asyncio.TimeoutError, OSError, ConnectionResetError) as exc:
            if out is not None and out.prepared:
                LOGGER.warning("Upstream HTTP stream interrupted mid-response for %s: %s", state.entry.id, exc)
                self._abort_request_transport(request)
                return out
            LOGGER.warning("Upstream HTTP proxy error for %s: %s", state.entry.id, exc)
            async with state.lock:
                if state.proc is not None and state.proc.returncode is not None:
                    rc = state.proc.returncode
                    await self._stop_process_unlocked(state)
                    state.effective_ui_kind = "cli"
                    state.fallback_reason = f"lab process exited unexpectedly (code {rc})"
                    if request.method.upper() in ("GET", "HEAD") and request.path == "/":
                        return self._serve_cli_workbench(state, request, is_owner=is_owner)
            return web.Response(
                status=502,
                text=json.dumps({"error": "upstream_bad_gateway"}, sort_keys=True, ensure_ascii=True),
                content_type="application/json",
            )

    async def _proxy_websocket(self, state: _LabState, request: web.Request) -> web.StreamResponse:
        upstream_port = state.entry.ui.upstream_port
        if upstream_port is None:
            return web.Response(status=502, text='{"error": "upstream_unavailable"}', content_type="application/json")

        extra_hop = _connection_header_tokens(request.headers)
        fwd_headers: list[tuple[str, str]] = []
        for k, v in request.headers.items():
            kl = k.lower()
            if kl in STRIP_PROXY_WS_HEADERS or kl in extra_hop:
                continue
            fwd_headers.append((k, v))

        raw_protocols = request.headers.get("Sec-WebSocket-Protocol", "")
        protocols = tuple(p.strip() for p in raw_protocols.split(",") if p.strip())

        raw_path = request.raw_path if request.raw_path.startswith("/") else f"/{request.raw_path}"
        upstream_url = f"ws://127.0.0.1:{upstream_port}{raw_path}"
        client = self._ensure_http_client()

        try:
            upstream_ws = await client.ws_connect(
                upstream_url,
                headers=fwd_headers,
                protocols=protocols,
                heartbeat=30.0,
                timeout=aiohttp.ClientWSTimeout(ws_close=10.0),
            )
        except (aiohttp.ClientError, asyncio.TimeoutError, OSError) as exc:
            LOGGER.warning("Upstream WS proxy connect failed for %s: %s", state.entry.id, exc)
            return web.Response(
                status=502,
                text='{"error": "upstream_ws_unavailable"}',
                content_type="application/json",
            )

        selected_protocols = (upstream_ws.protocol,) if upstream_ws.protocol else ()
        downstream_ws = web.WebSocketResponse(protocols=selected_protocols, heartbeat=30.0)
        downstream_ws.headers["Cross-Origin-Resource-Policy"] = "cross-origin"
        downstream_ws.headers["Cross-Origin-Embedder-Policy"] = "credentialless"
        try:
            await downstream_ws.prepare(request)
        except BaseException:
            await upstream_ws.close()
            raise

        self._active_ws.add(downstream_ws)

        async def _c2u() -> None:
            async for msg in downstream_ws:
                state.last_activity = time.monotonic()
                if msg.type == WSMsgType.TEXT:
                    await upstream_ws.send_str(msg.data)
                elif msg.type == WSMsgType.BINARY:
                    await upstream_ws.send_bytes(msg.data)
                elif msg.type in (WSMsgType.CLOSE, WSMsgType.CLOSING, WSMsgType.CLOSED, WSMsgType.ERROR):
                    break

        async def _u2c() -> None:
            async for msg in upstream_ws:
                state.last_activity = time.monotonic()
                if msg.type == WSMsgType.TEXT:
                    await downstream_ws.send_str(msg.data)
                elif msg.type == WSMsgType.BINARY:
                    await downstream_ws.send_bytes(msg.data)
                elif msg.type in (WSMsgType.CLOSE, WSMsgType.CLOSING, WSMsgType.CLOSED, WSMsgType.ERROR):
                    break

        t_c2u = asyncio.create_task(_c2u(), name=f"ws_c2u_{state.entry.id}")
        t_u2c = asyncio.create_task(_u2c(), name=f"ws_u2c_{state.entry.id}")
        try:
            await asyncio.wait({t_c2u, t_u2c}, return_when=asyncio.FIRST_COMPLETED)
        finally:
            for task in (t_c2u, t_u2c):
                if not task.done():
                    task.cancel()
            await asyncio.gather(t_c2u, t_u2c, return_exceptions=True)
            self._active_ws.discard(downstream_ws)
            if not upstream_ws.closed:
                try:
                    await asyncio.wait_for(upstream_ws.close(), timeout=1.0)
                except Exception:
                    pass
            if not downstream_ws.closed:
                try:
                    await asyncio.wait_for(downstream_ws.close(), timeout=1.0)
                except Exception:
                    pass
        return downstream_ws
