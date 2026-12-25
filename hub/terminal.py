"""Vendored SHA-256-pinned xterm.js assets and owner-only POSIX PTY terminal."""

from __future__ import annotations

import asyncio
import codecs
import hashlib
import hmac
import html
import json
import logging
import os
import shutil
import signal
import struct
import subprocess
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable
from urllib.parse import quote

from aiohttp import WSMsgType, web

try:
    import fcntl
    import pty
    import termios
except ImportError:  # pragma: no cover - non-POSIX platforms (Windows)
    fcntl = None  # type: ignore[assignment]
    pty = None  # type: ignore[assignment]
    termios = None  # type: ignore[assignment]

from hub.auth import (
    AuthManager,
    build_frame_ancestors_sources,
    require_same_origin,
    require_valid_host,
)
from hub.json_guard import MAX_HUB_JSON_DEPTH, JsonDepthError, loads_bounded
from hub.registry import Registry
from hub.worktrees import WorktreeManager

LOGGER = logging.getLogger("settlement_hub.terminal")

VENDOR_XTERM_DIR = Path(__file__).resolve().parent / "static" / "vendor" / "xterm"
VENDOR_MANIFEST_NAME = "VENDOR" + "_MANIFEST.json"
VENDOR_MANIFEST_SCHEMA = "living-settlement-hub/vendor-manifest/1"

HAS_POSIX_PTY = (
    os.name == "posix"
    and pty is not None
    and fcntl is not None
    and termios is not None
)

MAX_TERMINAL_SESSIONS = 8
MAX_INPUT_FRAME_BYTES = 65536
# Cap incoming WS frame buffering well below aiohttp's 4 MiB default while
# accommodating worst-case 6x (\uXXXX) JSON escaping for MAX_INPUT_FRAME_BYTES
# plus control-envelope overhead (~385 KiB).
MAX_WS_FRAME_BYTES = MAX_INPUT_FRAME_BYTES * 6 + 1024
_MAX_DEPTH_DROP_WARNINGS = 3
MIN_COLS = 10
MAX_COLS = 400
MIN_ROWS = 5
MAX_ROWS = 200
DEFAULT_COLS = 80
DEFAULT_ROWS = 24
WS_SEND_TIMEOUT_SEC = 5.0

NON_POSIX_NOTICE = (
    "Interactive browser PTY requires Linux, macOS, WSL2, or the dev container. "
    "Open the repository worktree in a local terminal or browse files via the read-only file viewer."
)

_FORBIDDEN_RAW_VENDOR_TOKENS = ("%2e%2e", "%5c", "%00", "%2f")


@dataclass(frozen=True)
class VendorFile:
    filename: str
    data: bytes
    content_type: str
    sha256: str


@dataclass(frozen=True)
class VendorXtermAssets:
    manifest_path: Path
    manifest: dict[str, Any]
    files: dict[str, VendorFile]


def load_vendor_xterm_assets(vendor_dir: Path = VENDOR_XTERM_DIR) -> VendorXtermAssets:
    """Load and SHA-256-verify vendored xterm.js assets from VENDOR_MANIFEST.json (fail-closed)."""
    root_real = vendor_dir.resolve()
    manifest_path = root_real / VENDOR_MANIFEST_NAME
    if not manifest_path.is_file() or manifest_path.is_symlink():
        raise RuntimeError(f"Missing vendored xterm manifest: {VENDOR_MANIFEST_NAME}")

    try:
        manifest = json.loads(manifest_path.read_text(encoding="ascii"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise RuntimeError(f"Invalid vendored xterm manifest: {exc}") from exc

    if not isinstance(manifest, dict) or manifest.get("schema") != VENDOR_MANIFEST_SCHEMA:
        raise RuntimeError("Unsupported vendored xterm manifest schema")
    if manifest.get("license") != "MIT":
        raise RuntimeError("Vendored xterm manifest must declare MIT license")

    raw_files = manifest.get("files")
    if not isinstance(raw_files, dict) or not raw_files:
        raise RuntimeError("Vendored xterm manifest has empty 'files' mapping")

    required_files = {"xterm.js", "xterm.css", "addon-fit.js", "LICENSE"}
    missing_req = sorted(required_files - set(raw_files.keys()))
    if missing_req:
        raise RuntimeError(f"Vendored xterm manifest missing required files: {missing_req}")

    loaded: dict[str, VendorFile] = {}
    for fname, meta in raw_files.items():
        if (
            not isinstance(fname, str)
            or not fname
            or "/" in fname
            or "\\" in fname
            or ".." in fname
            or "\x00" in fname
            or fname == VENDOR_MANIFEST_NAME
        ):
            raise RuntimeError(f"Invalid filename in vendored xterm manifest: {fname!r}")
        if not isinstance(meta, dict):
            raise RuntimeError(f"Invalid metadata for vendored file {fname!r}")
        expected_sha = meta.get("sha256")
        ctype = meta.get("content_type")
        if not isinstance(expected_sha, str) or len(expected_sha) != 64:
            raise RuntimeError(f"Invalid sha256 for vendored file {fname!r}")
        if not isinstance(ctype, str) or not ctype:
            raise RuntimeError(f"Invalid content_type for vendored file {fname!r}")

        candidate = root_real / fname
        if candidate.is_symlink():
            raise RuntimeError(f"Refusing symlinked vendored asset: {fname!r}")
        resolved = candidate.resolve()
        if not resolved.is_relative_to(root_real) or not resolved.is_file():
            raise RuntimeError(f"Missing vendored xterm asset: {fname!r}")

        data = resolved.read_bytes()
        actual_sha = hashlib.sha256(data).hexdigest()
        if not hmac.compare_digest(actual_sha, expected_sha.lower()):
            raise RuntimeError(
                f"SHA-256 mismatch for vendored asset {fname!r}: expected {expected_sha}, got {actual_sha}"
            )
        loaded[fname] = VendorFile(
            filename=fname,
            data=data,
            content_type=ctype,
            sha256=actual_sha,
        )

    return VendorXtermAssets(manifest_path=manifest_path, manifest=manifest, files=loaded)


def _vendor_headers(content_type: str | None = None) -> dict[str, str]:
    headers = {
        "Cross-Origin-Resource-Policy": "cross-origin",
        "Cross-Origin-Embedder-Policy": "credentialless",
        "X-Content-Type-Options": "nosniff",
        "Cache-Control": "public, max-age=86400",
    }
    if content_type:
        headers["Content-Type"] = content_type
    return headers


def make_vendor_xterm_handler(assets: VendorXtermAssets) -> Callable[[web.Request], Any]:
    """Create an aiohttp handler serving strictly allowlisted vendored xterm.js files."""

    async def handle_vendor_xterm(request: web.Request) -> web.Response:
        raw_path_lower = request.raw_path.split("?", 1)[0].lower()
        for tok in _FORBIDDEN_RAW_VENDOR_TOKENS:
            if tok in raw_path_lower:
                return web.Response(
                    status=404,
                    text='{"error": "not_found"}',
                    content_type="application/json",
                    headers=_vendor_headers(),
                )

        filename = request.match_info.get("filename", "")
        vfile = assets.files.get(filename)
        if vfile is None:
            return web.Response(
                status=404,
                text='{"error": "not_found"}',
                content_type="application/json",
                headers=_vendor_headers(),
            )
        return web.Response(
            status=200,
            body=vfile.data,
            headers=_vendor_headers(vfile.content_type),
        )

    return handle_vendor_xterm


def _clamp_size(cols: Any, rows: Any) -> tuple[int, int] | None:
    if (
        not isinstance(cols, int)
        or isinstance(cols, bool)
        or not isinstance(rows, int)
        or isinstance(rows, bool)
    ):
        return None
    clamped_cols = max(MIN_COLS, min(MAX_COLS, cols))
    clamped_rows = max(MIN_ROWS, min(MAX_ROWS, rows))
    return clamped_cols, clamped_rows


def _choose_posix_shell() -> list[str]:
    bash = shutil.which("bash")
    if bash:
        return [bash, "--noprofile", "--norc"]
    sh = shutil.which("sh") or "/bin/sh"
    return [sh]


def _build_pty_env(repo_id: str, worktree_path: Path) -> dict[str, str]:
    safe_path = os.environ.get("PATH", "/usr/local/bin:/usr/bin:/bin")
    return {
        "PATH": safe_path,
        "HOME": str(worktree_path),
        "TERM": "xterm-256color",
        "COLORTERM": "truecolor",
        "LANG": "C.UTF-8",
        "LC_ALL": "C.UTF-8",
        "PYTHONDONTWRITEBYTECODE": "1",
        "PS1": f"[{repo_id}] \\w\\$ ",
    }


def _set_pty_winsize(fd: int, cols: int, rows: int) -> None:
    if fcntl is None or termios is None:
        return
    winsize = struct.pack("HHHH", rows, cols, 0, 0)
    try:
        fcntl.ioctl(fd, termios.TIOCSWINSZ, winsize)
    except OSError:
        pass


class PosixPtySession:
    """Manages one POSIX PTY shell process bound to an authenticated owner WebSocket."""

    def __init__(
        self,
        *,
        repo_id: str,
        worktree_path: Path,
        ws: web.WebSocketResponse,
        loop: asyncio.AbstractEventLoop,
        on_activity: Callable[[], None] | None = None,
    ) -> None:
        self.repo_id = repo_id
        self.worktree_path = worktree_path
        self.ws = ws
        self._loop = loop
        self._on_activity = on_activity

        self._master_fd: int | None = None
        self._proc: subprocess.Popen[bytes] | None = None
        self._reader_attached = False
        self._closed = False
        self._out_queue: asyncio.Queue[bytes | None] = asyncio.Queue(maxsize=256)
        self._decoder = codecs.getincrementaldecoder("utf-8")(errors="replace")
        self._writer_task: asyncio.Task[None] | None = None
        self._dropped_depth_frames = 0

    @property
    def pid(self) -> int | None:
        return self._proc.pid if self._proc is not None else None

    def start(self) -> None:
        if not HAS_POSIX_PTY or pty is None or fcntl is None or termios is None:
            raise RuntimeError("POSIX PTY support is unavailable on this platform")

        master_fd, slave_fd = pty.openpty()
        _set_pty_winsize(slave_fd, DEFAULT_COLS, DEFAULT_ROWS)

        shell_argv = _choose_posix_shell()
        env = _build_pty_env(self.repo_id, self.worktree_path)

        def _attach_ctty() -> None:
            # stdin (fd 0) is already dup2'd to slave_fd after setsid() in _posixsubprocess.
            fcntl.ioctl(0, termios.TIOCSCTTY, 0)

        try:
            proc = subprocess.Popen(
                shell_argv,
                cwd=str(self.worktree_path),
                env=env,
                stdin=slave_fd,
                stdout=slave_fd,
                stderr=slave_fd,
                start_new_session=True,
                close_fds=True,
                preexec_fn=_attach_ctty,
            )
        except BaseException:
            os.close(master_fd)
            raise
        finally:
            try:
                os.close(slave_fd)
            except OSError:
                pass

        self._master_fd = master_fd
        self._proc = proc
        try:
            os.set_blocking(master_fd, False)
            self._loop.add_reader(master_fd, self._on_master_readable)
            self._reader_attached = True
            self._writer_task = asyncio.create_task(self._pump_output(), name=f"pty_out_{self.repo_id}")
        except BaseException:
            if self._reader_attached and self._master_fd is not None:
                try:
                    self._loop.remove_reader(self._master_fd)
                except Exception:
                    pass
                self._reader_attached = False
            if self._master_fd is not None:
                fd = self._master_fd
                self._master_fd = None
                try:
                    os.close(fd)
                except OSError:
                    pass
            raise

    def _signal_eof(self) -> None:
        if self._reader_attached and self._master_fd is not None:
            try:
                self._loop.remove_reader(self._master_fd)
            except Exception:
                pass
            self._reader_attached = False
        if self._out_queue.full():
            try:
                self._out_queue.get_nowait()
            except asyncio.QueueEmpty:
                pass
        try:
            self._out_queue.put_nowait(None)
        except asyncio.QueueFull:
            pass

    def _on_master_readable(self) -> None:
        if self._closed or self._master_fd is None:
            return
        try:
            chunk = os.read(self._master_fd, 4096)
        except BlockingIOError:
            return
        except OSError:
            self._signal_eof()
            return
        if not chunk:
            self._signal_eof()
            return
        if self._on_activity is not None:
            self._on_activity()
        if self._out_queue.full():
            try:
                self._out_queue.get_nowait()
            except asyncio.QueueEmpty:
                pass
        try:
            self._out_queue.put_nowait(chunk)
        except asyncio.QueueFull:
            pass

    async def _pump_output(self) -> None:
        try:
            while True:
                item = await self._out_queue.get()
                if item is None:
                    tail = self._decoder.decode(b"", final=True)
                    if tail and not self.ws.closed:
                        await asyncio.wait_for(self.ws.send_str(tail), timeout=WS_SEND_TIMEOUT_SEC)
                    break
                text = self._decoder.decode(item, final=False)
                if text and not self.ws.closed:
                    await asyncio.wait_for(self.ws.send_str(text), timeout=WS_SEND_TIMEOUT_SEC)
        except (asyncio.CancelledError, ConnectionResetError, RuntimeError, asyncio.TimeoutError):
            pass
        finally:
            if not self.ws.closed:
                try:
                    await asyncio.wait_for(self.ws.close(code=1000, message=b"shell exited"), timeout=1.0)
                except Exception:
                    pass

    async def write_input(self, data: bytes) -> None:
        if self._closed or self._master_fd is None or not data:
            return
        if self._on_activity is not None:
            self._on_activity()
        view = memoryview(data[:MAX_INPUT_FRAME_BYTES])
        offset = 0
        deadline = time.monotonic() + 2.0
        while offset < len(view) and not self._closed and self._master_fd is not None:
            try:
                written = os.write(self._master_fd, view[offset:])
                if written <= 0:
                    break
                offset += written
            except BlockingIOError:
                if time.monotonic() >= deadline:
                    break
                await asyncio.sleep(0.01)
            except OSError:
                break

    def resize(self, cols: Any, rows: Any) -> bool:
        clamped = _clamp_size(cols, rows)
        if clamped is None or self._closed or self._master_fd is None:
            return False
        _set_pty_winsize(self._master_fd, clamped[0], clamped[1])
        return True

    async def handle_ws_loop(self) -> None:
        async for msg in self.ws:
            if msg.type == WSMsgType.TEXT:
                raw = msg.data
                handled_control = False
                drop_frame = False
                if raw.startswith("{"):
                    # Frames starting with '{' may be xterm.js JSON control envelopes
                    # ({"type": "input"|"resize", ...}) or ordinary shell text such as
                    # "{ echo hi; }". Shallow non-JSON text falls through to PTY stdin
                    # for plain-text WS compatibility, whereas frames exceeding
                    # MAX_HUB_JSON_DEPTH (closed or unclosed) are dropped without
                    # flooding PTY stdin or terminating the active shell session.
                    try:
                        parsed = loads_bounded(raw)
                    except JsonDepthError:
                        parsed = None
                        drop_frame = True
                        self._dropped_depth_frames += 1
                        if (
                            self._dropped_depth_frames <= _MAX_DEPTH_DROP_WARNINGS
                            or self._dropped_depth_frames % 100 == 0
                        ):
                            LOGGER.warning(
                                "Dropped deeply nested JSON frame on terminal ws for %s "
                                "(bytes=%d, max_depth=%d, dropped_count=%d)",
                                self.repo_id,
                                len(raw.encode("utf-8", errors="ignore")),
                                MAX_HUB_JSON_DEPTH,
                                self._dropped_depth_frames,
                            )
                    except (ValueError, RecursionError):
                        parsed = None
                    if isinstance(parsed, dict):
                        mtype = parsed.get("type")
                        if mtype == "input" and isinstance(parsed.get("data"), str):
                            await self.write_input(parsed["data"].encode("utf-8", errors="replace"))
                            handled_control = True
                        elif mtype == "resize":
                            self.resize(parsed.get("cols"), parsed.get("rows"))
                            handled_control = True
                if not handled_control and not drop_frame:
                    await self.write_input(raw.encode("utf-8", errors="replace"))
            elif msg.type == WSMsgType.BINARY:
                await self.write_input(msg.data)
            elif msg.type == WSMsgType.ERROR:
                ws_exc = self.ws.exception()
                LOGGER.warning(
                    "Terminal ws error for %s (close_code=%s, error=%s)",
                    self.repo_id,
                    self.ws.close_code,
                    type(ws_exc).__name__ if ws_exc is not None else "unknown",
                )
                break
            elif msg.type == WSMsgType.CLOSE:
                break

    async def close(self) -> None:
        if self._closed:
            return
        self._closed = True

        if self._reader_attached and self._master_fd is not None:
            try:
                self._loop.remove_reader(self._master_fd)
            except Exception:
                pass
            self._reader_attached = False

        if self._master_fd is not None:
            fd = self._master_fd
            self._master_fd = None
            try:
                os.close(fd)
            except OSError:
                pass

        if self._writer_task is not None and not self._writer_task.done():
            self._writer_task.cancel()
            try:
                await self._writer_task
            except asyncio.CancelledError:
                pass
            except Exception:
                pass

        proc = self._proc
        self._proc = None
        if proc is not None:
            await self._terminate_and_reap(proc)

        if not self.ws.closed:
            try:
                await asyncio.wait_for(self.ws.close(code=1001, message=b"terminal closed"), timeout=1.0)
            except Exception:
                pass

    @staticmethod
    async def _terminate_and_reap(proc: subprocess.Popen[bytes]) -> None:
        if proc.poll() is not None:
            return

        def _signal_group(sig: int) -> None:
            if os.name != "nt" and proc.pid:
                try:
                    os.killpg(proc.pid, sig)
                    return
                except ProcessLookupError:
                    return
                except PermissionError:
                    pass
            try:
                proc.send_signal(sig)
            except ProcessLookupError:
                pass

        for sig, wait_sec in (
            (signal.SIGHUP, 0.2),
            (signal.SIGTERM, 0.4),
            (signal.SIGKILL, 1.0),
        ):
            if proc.poll() is not None:
                return
            _signal_group(sig)
            deadline = time.monotonic() + wait_sec
            while time.monotonic() < deadline:
                if proc.poll() is not None:
                    return
                await asyncio.sleep(0.02)

        if proc.poll() is None:
            try:
                await asyncio.to_thread(proc.wait, 1.0)
            except Exception:
                pass


class TerminalManager:
    """Tracks active owner PTY sessions and enforces concurrency limits and clean teardown."""

    def __init__(
        self,
        *,
        max_sessions: int = MAX_TERMINAL_SESSIONS,
        posix_pty_enabled: bool | None = None,
    ) -> None:
        self.max_sessions = int(max_sessions)
        self.posix_pty_enabled = HAS_POSIX_PTY if posix_pty_enabled is None else bool(posix_pty_enabled)
        self._active: set[PosixPtySession] = set()
        self._pending_slots: int = 0

    @property
    def active_count(self) -> int:
        return len(self._active) + self._pending_slots

    def try_reserve_slot(self) -> bool:
        if self.active_count >= self.max_sessions:
            return False
        self._pending_slots += 1
        return True

    def release_pending_slot(self) -> None:
        if self._pending_slots > 0:
            self._pending_slots -= 1

    def register(self, session: PosixPtySession) -> None:
        if self._pending_slots > 0:
            self._pending_slots -= 1
        self._active.add(session)

    def unregister(self, session: PosixPtySession) -> None:
        self._active.discard(session)

    async def close_all(self) -> None:
        sessions = list(self._active)
        self._active.clear()
        for sess in sessions:
            try:
                await sess.close()
            except Exception:
                LOGGER.exception("Error closing terminal session for %s", sess.repo_id)


def _render_terminal_html(repo_id: str, repo_title: str, *, posix_pty_enabled: bool) -> str:
    safe_id_url = quote(repo_id, safe="")
    files_href = f"/files/{safe_id_url}"
    escaped_title = html.escape(repo_title)
    escaped_id = html.escape(repo_id)

    if not posix_pty_enabled:
        return (
            "<!DOCTYPE html>\n"
            '<html lang="en">\n'
            "<head>\n"
            '  <meta charset="utf-8">\n'
            f"  <title>{escaped_title} - Terminal Unavailable</title>\n"
            "  <style>\n"
            "    :root { color-scheme: dark; }\n"
            "    body { margin: 0; padding: 1.5rem; background: #0b111a; color: #edf4fc; font-family: system-ui, sans-serif; line-height: 1.5; }\n"
            "    a { color: #38bdf8; }\n"
            "    .card { max-width: 44rem; background: #0f1724; border: 1px solid #1e2d42; border-radius: 8px; padding: 1.25rem; }\n"
            "    code { background: #162233; padding: 0.15rem 0.4rem; border-radius: 4px; }\n"
            "  </style>\n"
            "</head>\n"
            "<body>\n"
            '  <div class="card">\n'
            f"    <h2>{escaped_title} (<code>{escaped_id}</code>)</h2>\n"
            f"    <p>{html.escape(NON_POSIX_NOTICE)}</p>\n"
            "    <p>To run interactive commands on Windows, open this repository's isolated worktree in PowerShell, Windows Terminal, or WSL2/dev container.</p>\n"
            f'    <p><a href="{html.escape(files_href, quote=True)}">Open Read-Only Worktree File Viewer</a></p>\n'
            "  </div>\n"
            "</body>\n"
            "</html>\n"
        )

    js_repo_id = json.dumps(repo_id, ensure_ascii=True).replace("<", "\\u003c")
    return (
        "<!DOCTYPE html>\n"
        '<html lang="en">\n'
        "<head>\n"
        '  <meta charset="utf-8">\n'
        f"  <title>{escaped_title} - Terminal</title>\n"
        '  <link rel="stylesheet" href="/static/vendor/xterm/xterm.css">\n'
        "  <style>\n"
        "    :root { color-scheme: dark; }\n"
        "    * { box-sizing: border-box; }\n"
        "    html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #0b111a; color: #edf4fc; font-family: system-ui, sans-serif; overflow: hidden; }\n"
        "    .layout { display: flex; flex-direction: column; width: 100%; height: 100%; }\n"
        "    .bar { display: flex; align-items: center; justify-content: space-between; gap: 0.75rem; padding: 0.45rem 0.85rem; background: #101928; border-bottom: 1px solid #1e2d42; font-size: 0.85rem; }\n"
        "    .bar-left, .bar-right { display: flex; align-items: center; gap: 0.6rem; }\n"
        "    .badge { padding: 0.15rem 0.55rem; border-radius: 999px; background: #162233; border: 1px solid #263a54; color: #cbd5e1; font-size: 0.78rem; }\n"
        "    .badge.ok { border-color: #16a34a; color: #86efac; }\n"
        "    .badge.err { border-color: #dc2626; color: #fca5a5; }\n"
        "    button, a.btn { background: #162233; color: #edf4fc; border: 1px solid #2b4260; border-radius: 5px; padding: 0.25rem 0.65rem; font-size: 0.8rem; cursor: pointer; text-decoration: none; }\n"
        "    button:hover, a.btn:hover { background: #1d2d44; }\n"
        "    #terminal-wrap { flex: 1 1 auto; width: 100%; height: 100%; padding: 0.35rem; overflow: hidden; }\n"
        "    #terminal { width: 100%; height: 100%; }\n"
        "  </style>\n"
        "</head>\n"
        "<body>\n"
        '  <div class="layout">\n'
        '    <div class="bar">\n'
        '      <div class="bar-left">\n'
        f"        <strong>{escaped_title}</strong>\n"
        f'        <span class="badge">{escaped_id}</span>\n'
        '        <span id="status" class="badge">Connecting...</span>\n'
        "      </div>\n"
        '      <div class="bar-right">\n'
        '        <button id="reconnect" type="button">Reconnect</button>\n'
        f'        <a class="btn" href="{html.escape(files_href, quote=True)}">Files</a>\n'
        "      </div>\n"
        "    </div>\n"
        '    <div id="terminal-wrap"><div id="terminal"></div></div>\n'
        "  </div>\n"
        '  <script src="/static/vendor/xterm/xterm.js"></script>\n'
        '  <script src="/static/vendor/xterm/addon-fit.js"></script>\n'
        "  <script>\n"
        "  (function () {\n"
        f"    const REPO_ID = {js_repo_id};\n"
        '    const statusEl = document.getElementById("status");\n'
        '    const reconnectBtn = document.getElementById("reconnect");\n'
        '    const container = document.getElementById("terminal");\n'
        "    const TermCtor = window.Terminal;\n"
        "    const FitCtor = (window.FitAddon && window.FitAddon.FitAddon) || window.FitAddon;\n"
        "    const term = new TermCtor({\n"
        "      cursorBlink: true,\n"
        '      fontFamily: "ui-monospace, SFMono-Regular, Menlo, Consolas, monospace",\n'
        "      fontSize: 13,\n"
        '      theme: { background: "#0b111a", foreground: "#edf4fc", cursor: "#38bdf8" }\n'
        "    });\n"
        "    const fitAddon = FitCtor ? new FitCtor() : null;\n"
        "    if (fitAddon) { term.loadAddon(fitAddon); }\n"
        "    term.open(container);\n"
        "    let ws = null;\n"
        "    function setStatus(text, cls) {\n"
        "      statusEl.textContent = text;\n"
        '      statusEl.className = "badge" + (cls ? " " + cls : "");\n'
        "    }\n"
        "    function sendResize() {\n"
        "      if (fitAddon) { try { fitAddon.fit(); } catch (_) {} }\n"
        "      if (ws && ws.readyState === WebSocket.OPEN) {\n"
        '        ws.send(JSON.stringify({ type: "resize", cols: term.cols, rows: term.rows }));\n'
        "      }\n"
        "    }\n"
        "    function connect() {\n"
        "      if (ws && (ws.readyState === WebSocket.OPEN || ws.readyState === WebSocket.CONNECTING)) {\n"
        "        ws.close();\n"
        "      }\n"
        '      setStatus("Connecting...", "");\n'
        '      const proto = location.protocol === "https:" ? "wss://" : "ws://";\n'
        '      const url = proto + location.host + "/term/" + encodeURIComponent(REPO_ID) + "/ws";\n'
        "      const sock = new WebSocket(url);\n"
        "      ws = sock;\n"
        '      sock.addEventListener("open", function () {\n'
        "        if (sock !== ws) return;\n"
        '        setStatus("Connected", "ok");\n'
        "        sendResize();\n"
        "        term.focus();\n"
        "      });\n"
        '      sock.addEventListener("message", function (ev) {\n'
        "        if (sock !== ws) return;\n"
        '        if (typeof ev.data === "string") { term.write(ev.data); }\n'
        "      });\n"
        '      sock.addEventListener("close", function (ev) {\n'
        "        if (sock !== ws) return;\n"
        '        setStatus("Disconnected (" + ev.code + ")", "err");\n'
        "        if (ev.reason) { term.writeln(\"\\r\\n[\" + ev.reason + \"]\"); }\n"
        "      });\n"
        '      sock.addEventListener("error", function () {\n'
        "        if (sock !== ws) return;\n"
        '        setStatus("Connection Error", "err");\n'
        "      });\n"
        "    }\n"
        "    const MAX_INPUT_CHUNK_CHARS = 8192;\n"
        "    term.onData(function (data) {\n"
        "      if (!ws || ws.readyState !== WebSocket.OPEN || !data) return;\n"
        "      for (let i = 0; i < data.length; ) {\n"
        "        let end = Math.min(i + MAX_INPUT_CHUNK_CHARS, data.length);\n"
        "        if (end < data.length) {\n"
        "          const lastCode = data.charCodeAt(end - 1);\n"
        "          if (lastCode >= 0xD800 && lastCode <= 0xDBFF) {\n"
        "            end -= 1;\n"
        "            if (end === i) { end = i + 2; }\n"
        "          }\n"
        "        }\n"
        '        ws.send(JSON.stringify({ type: "input", data: data.slice(i, end) }));\n'
        "        i = end;\n"
        "      }\n"
        "    });\n"
        "    reconnectBtn.addEventListener(\"click\", connect);\n"
        "    window.addEventListener(\"resize\", sendResize);\n"
        "    if (window.ResizeObserver) {\n"
        "      new ResizeObserver(sendResize).observe(container);\n"
        "    }\n"
        "    connect();\n"
        "  })();\n"
        "  </script>\n"
        "</body>\n"
        "</html>\n"
    )


def _attach_embed_error_headers(exc: web.HTTPException) -> None:
    exc.headers["Cross-Origin-Resource-Policy"] = "cross-origin"
    exc.headers["Cross-Origin-Embedder-Policy"] = "credentialless"
    exc.headers["X-Content-Type-Options"] = "nosniff"


def _json_error(status: int, error: str, detail: str = "", extra: dict[str, Any] | None = None) -> web.Response:
    body: dict[str, Any] = {"error": error}
    if detail:
        body["detail"] = detail
    if extra:
        body.update(extra)
    return web.Response(
        status=status,
        text=json.dumps(body, sort_keys=True, ensure_ascii=True, allow_nan=False),
        content_type="application/json",
        headers={
            "Cross-Origin-Resource-Policy": "cross-origin",
            "Cross-Origin-Embedder-Policy": "credentialless",
            "X-Content-Type-Options": "nosniff",
            "Cache-Control": "no-store",
        },
    )


def make_terminal_handlers(
    *,
    auth: AuthManager,
    registry: Registry,
    worktrees: WorktreeManager,
    terminals: TerminalManager,
    hub_port_getter: Callable[[], int],
    lan: bool,
    loopback_only: bool,
    bound_port_getter: Callable[[], int | None],
    allowed_repo_id: str | None = None,
    on_activity: Callable[[str], None] | None = None,
) -> tuple[Callable[[web.Request], Any], Callable[[web.Request], Any]]:
    """Build (handle_terminal_page, handle_terminal_ws) handlers."""

    async def handle_terminal_page(request: web.Request) -> web.Response:
        try:
            require_valid_host(
                request,
                loopback_only=loopback_only,
                bound_port=bound_port_getter(),
            )
            auth.require_auth(request, owner_only=True)
        except web.HTTPException as exc:
            _attach_embed_error_headers(exc)
            raise

        repo_id = request.match_info.get("repo_id", "")
        if allowed_repo_id is not None and repo_id != allowed_repo_id:
            return _json_error(404, "unknown_repo", "repository does not belong to this lab port")
        entry = registry.get(repo_id)
        if entry is None:
            return _json_error(404, "unknown_repo", f"unknown repository {repo_id!r}")

        if on_activity is not None:
            on_activity(repo_id)

        fa = build_frame_ancestors_sources(
            hub_port_getter(),
            lan=lan,
            request_host=request.headers.get("Host"),
        )
        headers = {
            "Cross-Origin-Resource-Policy": "cross-origin",
            "Cross-Origin-Embedder-Policy": "credentialless",
            "Content-Security-Policy": (
                "default-src 'self'; script-src 'self' 'unsafe-inline'; "
                "style-src 'self' 'unsafe-inline'; connect-src 'self' ws: wss:; "
                f"frame-ancestors {fa}"
            ),
            "X-Content-Type-Options": "nosniff",
            "Cache-Control": "no-store",
        }
        body = _render_terminal_html(
            repo_id,
            entry.title,
            posix_pty_enabled=terminals.posix_pty_enabled,
        )
        return web.Response(
            status=200,
            text=body,
            content_type="text/html",
            charset="utf-8",
            headers=headers,
        )

    async def handle_terminal_ws(request: web.Request) -> web.StreamResponse:
        try:
            require_same_origin(
                request,
                require_origin=False,
                loopback_only=loopback_only,
                bound_port=bound_port_getter(),
            )
            principal = auth.require_auth(request, owner_only=True)
            if principal.via == "cookie":
                require_same_origin(
                    request,
                    require_origin=True,
                    loopback_only=loopback_only,
                    bound_port=bound_port_getter(),
                )
        except web.HTTPException as exc:
            _attach_embed_error_headers(exc)
            raise

        repo_id = request.match_info.get("repo_id", "")
        if allowed_repo_id is not None and repo_id != allowed_repo_id:
            return _json_error(404, "unknown_repo", "repository does not belong to this lab port")
        entry = registry.get(repo_id)
        if entry is None:
            return _json_error(404, "unknown_repo", f"unknown repository {repo_id!r}")

        if not terminals.posix_pty_enabled:
            is_ws_upgrade = "websocket" in {
                tok.strip().lower() for tok in request.headers.get("Upgrade", "").split(",") if tok.strip()
            }
            if is_ws_upgrade:
                ws_unavail = web.WebSocketResponse()
                ws_unavail.headers["Cross-Origin-Resource-Policy"] = "cross-origin"
                ws_unavail.headers["Cross-Origin-Embedder-Policy"] = "credentialless"
                await ws_unavail.prepare(request)
                notice = f"{NON_POSIX_NOTICE}\r\nRead-only files: /files/{quote(repo_id, safe='')}\r\n"
                await ws_unavail.send_str(notice)
                await ws_unavail.close(
                    code=4000,
                    message=b"Interactive browser PTY requires Linux, macOS, WSL2, or the dev container",
                )
                return ws_unavail
            return _json_error(
                501,
                "posix_pty_unavailable",
                NON_POSIX_NOTICE,
                extra={"files_url": f"/files/{quote(repo_id, safe='')}"},
            )

        wt_path = await worktrees.ensure_worktree(repo_id)
        if wt_path is None or not wt_path.is_dir():
            return _json_error(409, "repo_unavailable", f"repository {repo_id!r} worktree is unavailable")

        if not terminals.try_reserve_slot():
            return _json_error(
                429,
                "terminal_session_limit_reached",
                f"maximum concurrent terminal sessions ({terminals.max_sessions}) reached",
            )

        ws = web.WebSocketResponse(heartbeat=30.0, max_msg_size=MAX_WS_FRAME_BYTES)
        ws.headers["Cross-Origin-Resource-Policy"] = "cross-origin"
        ws.headers["Cross-Origin-Embedder-Policy"] = "credentialless"
        try:
            await ws.prepare(request)
        except BaseException:
            terminals.release_pending_slot()
            raise

        loop = asyncio.get_running_loop()
        session = PosixPtySession(
            repo_id=repo_id,
            worktree_path=wt_path,
            ws=ws,
            loop=loop,
            on_activity=(lambda: on_activity(repo_id)) if on_activity is not None else None,
        )
        try:
            session.start()
        except Exception as exc:
            terminals.release_pending_slot()
            await session.close()
            LOGGER.warning("Failed to spawn PTY for %s: %s", repo_id, exc)
            if not ws.closed:
                await ws.close(code=1011, message=b"failed to start terminal")
            return ws
        except BaseException:
            terminals.release_pending_slot()
            await session.close()
            raise

        terminals.register(session)
        try:
            await session.handle_ws_loop()
        finally:
            terminals.unregister(session)
            await session.close()
        return ws

    return handle_terminal_page, handle_terminal_ws
