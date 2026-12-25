#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = [
#   "aiohttp>=3.10,<4",
# ]
# ///
"""Local Settlement Hub: static COOP/COEP server, API, WebSocket bus, and git worktree sync.

Usage:
  uv run --no-project hub/settlement_hub.py --workspace .. [flags]
"""

from __future__ import annotations

import argparse
import asyncio
import json
import logging
import math
import mimetypes
import re
import signal
import sys
import webbrowser
from dataclasses import dataclass
from pathlib import Path
from typing import Any

_HUB_DIR = Path(__file__).resolve().parent
_REPO_ROOT = _HUB_DIR.parent
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from aiohttp import WSMsgType, web  # noqa: E402

from hub.auth import (  # noqa: E402
    LOOPBACK_HOSTS,
    SESSION_COOKIE_NAME,
    AuthManager,
    AuthPrincipal,
    ensure_private_dir,
    is_valid_host_header,
    require_same_origin,
    require_valid_host,
    resolve_data_dir,
)
from hub.file_viewer import make_file_viewer_handler  # noqa: E402
from hub.json_guard import JsonDepthError, loads_bounded  # noqa: E402
from hub.lab_ui import (  # noqa: E402
    DEFAULT_LAB_IDLE_TIMEOUT_SEC,
    DEFAULT_LAB_STARTUP_TIMEOUT_SEC,
    LabProcessManager,
)
from hub.registry import DEFAULT_REGISTRY_PATH, Registry, load_registry  # noqa: E402
from hub.storage import (  # noqa: E402
    MAX_SAVE_BYTES,
    MAX_SQLITE_INT,
    HubStorage,
    PayloadTooLargeError,
    StorageValidationError,
    utc_now_iso,
)
from hub.terminal import (  # noqa: E402
    TerminalManager,
    VendorXtermAssets,
    load_vendor_xterm_assets,
    make_terminal_handlers,
    make_vendor_xterm_handler,
)
from hub.worktrees import (  # noqa: E402
    MAX_ARTIFACT_REQUEST_BYTES,
    MAX_PROMOTION_BYTES,
    MAX_SESSION_BODY_BYTES,
    HubOperationError,
    WorktreeManager,
)

LOGGER = logging.getLogger("settlement_hub")
HUB_VERSION = "1"
WS_SEND_TIMEOUT_SEC = 5.0
# Cap client frames on the server-push /api/events WebSocket well below aiohttp's
# 4 MiB default (clients do not send payloads on this read-only event stream).
MAX_EVENTS_WS_FRAME_BYTES = 16 * 1024

APP_CONFIG = web.AppKey("hub_config", "HubConfig")
APP_AUTH = web.AppKey("hub_auth", AuthManager)
APP_STORAGE = web.AppKey("hub_storage", HubStorage)
APP_REGISTRY = web.AppKey("hub_registry", Registry)
APP_WORKTREES = web.AppKey("hub_worktrees", WorktreeManager)
APP_BUS = web.AppKey("hub_bus", "EventBus")
APP_VENDOR = web.AppKey("hub_vendor", VendorXtermAssets)
APP_TERMINALS = web.AppKey("hub_terminals", TerminalManager)
APP_LABS = web.AppKey("hub_labs", LabProcessManager)
APP_EFFECTIVE_PORT = web.AppKey("hub_effective_port", list)

COI_HEADERS = {
    "Cross-Origin-Opener-Policy": "same-origin",
    "Cross-Origin-Embedder-Policy": "credentialless",
    "Cross-Origin-Resource-Policy": "same-origin",
    "X-Content-Type-Options": "nosniff",
}

API_HEADERS = {
    "Cache-Control": "no-store",
    "Cross-Origin-Resource-Policy": "same-origin",
    "X-Content-Type-Options": "nosniff",
}

ANTHRO_POLICY_HEADERS = {
    "Cache-Control": "no-store",
    "Cross-Origin-Resource-Policy": "cross-origin",
    "X-Content-Type-Options": "nosniff",
}

SPECTATOR_CSP = (
    "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; "
    "img-src 'self' data:; connect-src 'self'; object-src 'none'; "
    "frame-ancestors 'none'; base-uri 'self'"
)

SPECTATOR_HEADERS = {
    "Content-Security-Policy": SPECTATOR_CSP,
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "no-referrer",
    "Cache-Control": "no-store",
    "Cross-Origin-Resource-Policy": "same-origin",
}

SPECTATOR_STATIC_DIR = (_HUB_DIR / "static").resolve()

MIME_OVERRIDES = {
    ".html": "text/html; charset=utf-8",
    ".htm": "text/html; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".mjs": "text/javascript; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".json": "application/json; charset=utf-8",
    ".wasm": "application/wasm",
    ".pck": "application/octet-stream",
    ".xml": "application/xml; charset=utf-8",
    ".svg": "image/svg+xml",
    ".png": "image/png",
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".webp": "image/webp",
    ".ico": "image/x-icon",
    ".txt": "text/plain; charset=utf-8",
    ".glb": "model/gltf-binary",
}

FALLBACK_INDEX_HTML = """<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>Living Settlement Hub</title>
  <script src="/hub.js"></script>
  <style>
    body { font-family: system-ui, sans-serif; background: #0b111a; color: #edf4fc; margin: 2rem; line-height: 1.5; }
    code { background: #162233; padding: 0.15rem 0.4rem; border-radius: 4px; }
    a { color: #38bdf8; }
  </style>
</head>
<body>
  <h1>Living Settlement Hub</h1>
  <p>The hub server is running, but the web build directory does not contain an exported <code>index.html</code> yet.</p>
  <p>Export the Godot web bundle with <code>./tools/export_all.sh</code> or pass <code>--web-dir &lt;dir&gt;</code>.</p>
  <p>Liveness endpoint: <a href="/api/health">/api/health</a></p>
</body>
</html>
"""


@dataclass(frozen=True)
class HubConfig:
    workspace_dir: Path
    data_dir: Path
    registry_path: Path
    web_dir: Path
    host: str = "127.0.0.1"
    port: int = 8700
    lan: bool = False
    spectators: bool = False
    push: bool = False
    open_browser: bool = False
    watch_interval: float = 5.0
    start_watcher: bool = True
    lab_idle_timeout: float = DEFAULT_LAB_IDLE_TIMEOUT_SEC
    lab_startup_timeout: float = DEFAULT_LAB_STARTUP_TIMEOUT_SEC
    bind_lab_ports: bool = False
    ephemeral_lab_ports: bool = False
    posix_pty_enabled: bool | None = None
    sim_repo_dir: Path | None = None


class EventBus:
    """Broadcasts JSON events to all authenticated WebSocket clients with bounded send timeout."""

    def __init__(self, *, send_timeout: float = WS_SEND_TIMEOUT_SEC) -> None:
        self._clients: set[web.WebSocketResponse] = set()
        self._send_timeout = float(send_timeout)

    def register(self, ws: web.WebSocketResponse) -> None:
        self._clients.add(ws)

    def unregister(self, ws: web.WebSocketResponse) -> None:
        self._clients.discard(ws)

    @property
    def client_count(self) -> int:
        return len(self._clients)

    async def publish(self, event_type: str, payload: dict[str, Any]) -> None:
        if not self._clients:
            return
        message = json.dumps(
            {
                "type": event_type,
                "ts": utc_now_iso(),
                **payload,
            },
            sort_keys=True,
            ensure_ascii=True,
            allow_nan=False,
        )
        stale: list[web.WebSocketResponse] = []
        for ws in list(self._clients):
            if ws.closed:
                stale.append(ws)
                continue
            try:
                await asyncio.wait_for(ws.send_str(message), timeout=self._send_timeout)
            except Exception:
                stale.append(ws)
        for ws in stale:
            self._clients.discard(ws)
            if not ws.closed:
                try:
                    await asyncio.wait_for(ws.close(code=1008, message=b"slow consumer"), timeout=1.0)
                except Exception:
                    pass

    async def close_all(self) -> None:
        for ws in list(self._clients):
            self._clients.discard(ws)
            if not ws.closed:
                try:
                    await asyncio.wait_for(ws.close(code=1001, message=b"server shutdown"), timeout=1.0)
                except Exception:
                    pass


def _json_response(payload: Any, *, status: int = 200, headers: dict[str, str] | None = None) -> web.Response:
    text = json.dumps(payload, sort_keys=True, ensure_ascii=True, allow_nan=False)
    return web.Response(
        status=status,
        text=text,
        content_type="application/json",
        headers=headers or API_HEADERS,
    )


async def _json_response_async(
    payload: Any, *, status: int = 200, headers: dict[str, str] | None = None
) -> web.Response:
    text = await asyncio.to_thread(
        json.dumps,
        payload,
        sort_keys=True,
        ensure_ascii=True,
        allow_nan=False,
    )
    return web.Response(
        status=status,
        text=text,
        content_type="application/json",
        headers=headers or API_HEADERS,
    )


def _error_response(
    status: int,
    error: str,
    detail: str = "",
    *,
    headers: dict[str, str] | None = None,
) -> web.Response:
    body: dict[str, Any] = {"error": error}
    if detail:
        body["detail"] = detail
    return _json_response(body, status=status, headers=headers)


def _parse_json_body(raw: bytes) -> tuple[Any, web.Response | None]:
    """Decode and parse a small UTF-8 JSON request body via loads_bounded()."""
    try:
        return loads_bounded(raw.decode("utf-8")), None
    except JsonDepthError as exc:
        return None, _error_response(400, "invalid_json", str(exc))
    except (UnicodeDecodeError, ValueError, RecursionError):
        return None, _error_response(400, "invalid_json", "request body must be valid UTF-8 JSON")


def _loopback_only_for(cfg: HubConfig) -> bool:
    return (not cfg.lan) and (cfg.host.strip().lower().strip("[]") in LOOPBACK_HOSTS)


def _enforce_origin(request: web.Request, *, require_origin: bool) -> None:
    cfg = request.app[APP_CONFIG]
    require_same_origin(
        request,
        require_origin=require_origin,
        loopback_only=_loopback_only_for(cfg),
        bound_port=cfg.port,
    )


def _require_auth_with_origin(request: web.Request, *, owner_only: bool) -> AuthPrincipal:
    """Check Host/Sec-Fetch-Site/Origin, authenticate, and require Origin on cookie sessions."""
    _enforce_origin(request, require_origin=False)
    principal = request.app[APP_AUTH].require_auth(request, owner_only=owner_only)
    if principal.via == "cookie":
        _enforce_origin(request, require_origin=True)
    return principal


@web.middleware
async def _host_guard_middleware(request: web.Request, handler: Any) -> web.StreamResponse:
    transport = getattr(request, "transport", None)
    if transport is not None:
        try:
            sockname = transport.get_extra_info("sockname")
        except Exception:
            sockname = None
        if isinstance(sockname, (tuple, list)) and len(sockname) >= 2:
            if isinstance(sockname[1], int) and not isinstance(sockname[1], bool) and sockname[1] > 0:
                request.app[APP_EFFECTIVE_PORT][0] = sockname[1]

    if request.path.startswith("/api/"):
        cfg = request.app[APP_CONFIG]
        require_valid_host(
            request,
            loopback_only=_loopback_only_for(cfg),
            bound_port=cfg.port,
        )
    return await handler(request)


async def _read_bounded_body(request: web.Request, max_bytes: int) -> bytes:
    chunks: list[bytes] = []
    total = 0
    async for chunk in request.content.iter_chunked(65536):
        total += len(chunk)
        if total > max_bytes:
            raise PayloadTooLargeError(f"request body exceeds {max_bytes} bytes")
        chunks.append(chunk)
    return b"".join(chunks)


async def handle_health(_request: web.Request) -> web.Response:
    return _json_response(
        {
            "ok": True,
            "service": "living-settlement-hub",
            "version": HUB_VERSION,
        }
    )


async def handle_auth_status(request: web.Request) -> web.Response:
    auth = request.app[APP_AUTH]
    cfg = request.app[APP_CONFIG]
    wt = request.app[APP_WORKTREES]
    principal = auth.authenticate_request(request)
    sim_sha = (await wt.resolve_sim_sha()) or ""
    return _json_response(
        {
            "authenticated": principal is not None,
            "role": principal.role if principal is not None else None,
            "spectators_enabled": auth.spectators_enabled,
            "push_enabled": cfg.push,
            "sim_sha": sim_sha,
        }
    )


async def handle_auth_login(request: web.Request) -> web.Response:
    has_cookie = SESSION_COOKIE_NAME in request.cookies
    _enforce_origin(request, require_origin=has_cookie)
    auth = request.app[APP_AUTH]
    try:
        raw = await _read_bounded_body(request, 8192)
    except PayloadTooLargeError:
        return _error_response(413, "payload_too_large")
    body, err_resp = _parse_json_body(raw)
    if err_resp is not None:
        return err_resp
    if not isinstance(body, dict) or not isinstance(body.get("token"), str):
        return _error_response(400, "token_required")

    role = auth.verify_raw_token(body["token"].strip())
    if role is None:
        return _error_response(401, "invalid_token")

    sid = auth.create_session(role)
    resp = _json_response({"authenticated": True, "role": role})
    auth.set_session_cookie(resp, sid, secure=(request.scheme == "https"))
    return resp


async def handle_auth_logout(request: web.Request) -> web.Response:
    is_bearer = request.headers.get("Authorization", "").startswith("Bearer ")
    _enforce_origin(request, require_origin=not is_bearer)
    auth = request.app[APP_AUTH]
    sid = request.cookies.get(SESSION_COOKIE_NAME)
    auth.revoke_session(sid)
    resp = _json_response({"authenticated": False})
    auth.clear_session_cookie(resp)
    return resp


def _safe_request_host(request: web.Request) -> str | None:
    cfg = request.app[APP_CONFIG]
    if not is_valid_host_header(
        request,
        loopback_only=_loopback_only_for(cfg),
        bound_port=request.app[APP_EFFECTIVE_PORT][0],
    ):
        return None
    return request.headers.get("Host")


def _enrich_repo_dict(request: web.Request, repo_dict: dict[str, Any]) -> dict[str, Any]:
    labs = request.app[APP_LABS]
    extra = labs.get_repo_lab_fields(
        repo_dict["id"],
        scheme=request.scheme,
        request_host=_safe_request_host(request),
    )
    return {**repo_dict, **extra}


async def handle_list_repos(request: web.Request) -> web.Response:
    request.app[APP_AUTH].require_auth(request)
    wt = request.app[APP_WORKTREES]
    repos = [_enrich_repo_dict(request, r) for r in wt.list_repos()]
    return _json_response({"repos": repos})


async def handle_get_repo(request: web.Request) -> web.Response:
    request.app[APP_AUTH].require_auth(request)
    repo_id = request.match_info["repo_id"]
    wt = request.app[APP_WORKTREES]
    try:
        return _json_response(_enrich_repo_dict(request, wt.get_repo(repo_id)))
    except HubOperationError as exc:
        return _error_response(exc.status, exc.reason, exc.detail)


async def handle_get_repo_lab(request: web.Request) -> web.Response:
    request.app[APP_AUTH].require_auth(request)
    repo_id = request.match_info["repo_id"]
    labs = request.app[APP_LABS]
    try:
        return _json_response(
            labs.get_lab_status(
                repo_id,
                scheme=request.scheme,
                request_host=request.headers.get("Host"),
            )
        )
    except HubOperationError as exc:
        return _error_response(exc.status, exc.reason, exc.detail)


async def handle_start_repo_lab(request: web.Request) -> web.Response:
    _require_auth_with_origin(request, owner_only=True)
    repo_id = request.match_info["repo_id"]
    labs = request.app[APP_LABS]
    try:
        status = await labs.start_lab(
            repo_id,
            scheme=request.scheme,
            request_host=request.headers.get("Host"),
        )
        return _json_response(status)
    except HubOperationError as exc:
        return _error_response(exc.status, exc.reason, exc.detail)


async def handle_stop_repo_lab(request: web.Request) -> web.Response:
    _require_auth_with_origin(request, owner_only=True)
    repo_id = request.match_info["repo_id"]
    labs = request.app[APP_LABS]
    try:
        status = await labs.stop_lab(
            repo_id,
            scheme=request.scheme,
            request_host=request.headers.get("Host"),
        )
        return _json_response(status)
    except HubOperationError as exc:
        return _error_response(exc.status, exc.reason, exc.detail)


async def handle_get_repo_feed(request: web.Request) -> web.Response:
    request.app[APP_AUTH].require_auth(request)
    repo_id = request.match_info["repo_id"]
    wt = request.app[APP_WORKTREES]
    try:
        return await _json_response_async(await wt.get_repo_feed_async(repo_id))
    except HubOperationError as exc:
        return _error_response(exc.status, exc.reason, exc.detail)


async def handle_get_all_feeds(request: web.Request) -> web.Response:
    request.app[APP_AUTH].require_auth(request)
    wt = request.app[APP_WORKTREES]
    return await _json_response_async(await wt.get_all_feeds_async())


async def handle_run_action(request: web.Request) -> web.Response:
    _require_auth_with_origin(request, owner_only=True)
    repo_id = request.match_info["repo_id"]
    action_id = request.match_info["action_id"]
    wt = request.app[APP_WORKTREES]

    try:
        raw = await _read_bounded_body(request, 65536)
    except PayloadTooLargeError as exc:
        return _error_response(413, "payload_too_large", str(exc))

    raw_params: Any = {}
    if raw.strip():
        parsed, err_resp = _parse_json_body(raw)
        if err_resp is not None:
            return err_resp
        if not isinstance(parsed, dict):
            return _error_response(400, "invalid_params", "action request body must be a JSON object")
        if set(parsed.keys()) == {"params"} and isinstance(parsed["params"], dict):
            raw_params = parsed["params"]
        elif "params" in parsed and len(parsed) == 1:
            raw_params = parsed["params"]
        else:
            raw_params = parsed

    try:
        result = await wt.run_action(repo_id, action_id, raw_params)
    except HubOperationError as exc:
        return _error_response(exc.status, exc.reason, exc.detail)
    return _json_response(result)


async def handle_commit_session(request: web.Request) -> web.Response:
    _require_auth_with_origin(request, owner_only=True)
    repo_id = request.match_info["repo_id"]
    wt = request.app[APP_WORKTREES]

    try:
        raw = await _read_bounded_body(request, MAX_SESSION_BODY_BYTES)
    except PayloadTooLargeError as exc:
        return _error_response(413, "payload_too_large", str(exc))

    try:
        result = await wt.commit_session(repo_id, raw)
    except HubOperationError as exc:
        return _error_response(exc.status, exc.reason, exc.detail)
    return _json_response(result, status=201)


async def handle_save_repo_artifact(request: web.Request) -> web.Response:
    _require_auth_with_origin(request, owner_only=True)
    repo_id = request.match_info["repo_id"]
    wt = request.app[APP_WORKTREES]

    try:
        raw = await _read_bounded_body(request, MAX_ARTIFACT_REQUEST_BYTES)
    except PayloadTooLargeError as exc:
        return _error_response(413, "payload_too_large", str(exc))

    try:
        result = await wt.save_artifact(repo_id, raw)
    except HubOperationError as exc:
        return _error_response(exc.status, exc.reason, exc.detail)
    return _json_response(result, status=200)


async def handle_promote_repo_contribution(request: web.Request) -> web.Response:
    _require_auth_with_origin(request, owner_only=True)
    repo_id = request.match_info["repo_id"]
    wt = request.app[APP_WORKTREES]

    raw_auto = request.query.get("auto_commit")
    if raw_auto is None:
        auto_commit = True
    else:
        low_auto = raw_auto.strip().lower()
        if low_auto in ("1", "true", "yes"):
            auto_commit = True
        elif low_auto in ("0", "false", "no"):
            auto_commit = False
        else:
            return _error_response(
                400,
                "invalid_auto_commit",
                "auto_commit query param must be a boolean (0/1/true/false)",
            )

    save_version: int | None = None
    raw_sv = request.query.get("save_version")
    if raw_sv is not None and raw_sv.strip():
        try:
            save_version = int(raw_sv.strip())
        except ValueError:
            return _error_response(400, "invalid_save_version", "save_version must be a positive integer")
        if not (1 <= save_version <= MAX_SQLITE_INT):
            return _error_response(400, "invalid_save_version", "save_version must be a positive integer")

    try:
        raw = await _read_bounded_body(request, MAX_PROMOTION_BYTES)
    except PayloadTooLargeError as exc:
        return _error_response(413, "payload_too_large", str(exc))

    try:
        result = await wt.promote_contribution(repo_id, raw, auto_commit=auto_commit, save_version=save_version)
    except HubOperationError as exc:
        return _error_response(exc.status, exc.reason, exc.detail)
    return _json_response(result, status=200)


async def handle_sync_status(request: web.Request) -> web.Response:
    request.app[APP_AUTH].require_auth(request)
    wt = request.app[APP_WORKTREES]
    status = await wt.get_sync_status()
    return _json_response(status)


async def handle_list_promotions(request: web.Request) -> web.Response:
    request.app[APP_AUTH].require_auth(request)
    storage = request.app[APP_STORAGE]
    registry = request.app[APP_REGISTRY]

    repo_id = request.query.get("repo_id")
    if repo_id is not None:
        repo_id = repo_id.strip() or None
        if repo_id is not None and registry.get(repo_id) is None:
            return _error_response(404, "unknown_repo", f"unknown repository {repo_id!r}")

    author_mode = request.query.get("author_mode")
    if author_mode is not None:
        author_mode = author_mode.strip() or None
        if author_mode is not None and author_mode not in ("single_user", "external_contributor"):
            return _error_response(
                400,
                "invalid_author_mode",
                "author_mode must be 'single_user' or 'external_contributor'",
            )

    limit = 50
    raw_lim = request.query.get("limit")
    if raw_lim is not None and raw_lim.strip():
        try:
            limit = int(raw_lim.strip())
        except ValueError:
            return _error_response(400, "invalid_limit", "limit must be an integer between 1 and 200")
        if limit < 1 or limit > 200:
            return _error_response(400, "invalid_limit", "limit must be an integer between 1 and 200")

    promotions = await asyncio.to_thread(
        storage.list_promotions,
        repo_id=repo_id,
        author_mode=author_mode,
        limit=limit,
    )
    return _json_response(
        {
            "ok": True,
            "generated_at": utc_now_iso(),
            "total": len(promotions),
            "promotions": promotions,
        }
    )


async def handle_list_saves(request: web.Request) -> web.Response:
    request.app[APP_AUTH].require_auth(request)
    storage = request.app[APP_STORAGE]
    slots = await asyncio.to_thread(storage.list_save_slots, limit=50)
    return _json_response({"ok": True, "slots": slots})


async def handle_list_anthro_policies(request: web.Request) -> web.Response:
    try:
        request.app[APP_AUTH].require_auth(request)
    except web.HTTPException as exc:
        exc.headers["Cross-Origin-Resource-Policy"] = "cross-origin"
        raise
    wt = request.app[APP_WORKTREES]
    policies = await asyncio.to_thread(wt.list_anthro_policies)
    return _json_response({"ok": True, "policies": policies}, headers=ANTHRO_POLICY_HEADERS)


async def handle_get_anthro_policy(request: web.Request) -> web.Response:
    try:
        request.app[APP_AUTH].require_auth(request)
    except web.HTTPException as exc:
        exc.headers["Cross-Origin-Resource-Policy"] = "cross-origin"
        raise

    raw_path_low = request.raw_path.split("?", 1)[0].lower()
    if any(tok in raw_path_low for tok in ("%2e%2e", "%2f", "%5c", "%00")):
        return _error_response(400, "invalid_policy_id", "forbidden encoded path segment", headers=ANTHRO_POLICY_HEADERS)

    policy_id = request.match_info["policy_id"]
    wt = request.app[APP_WORKTREES]
    try:
        raw_bytes = await asyncio.to_thread(wt.read_anthro_policy, policy_id)
    except HubOperationError as exc:
        return _error_response(exc.status, exc.reason, exc.detail, headers=ANTHRO_POLICY_HEADERS)

    return web.Response(
        status=200,
        body=raw_bytes,
        content_type="application/json",
        charset="utf-8",
        headers=ANTHRO_POLICY_HEADERS,
    )


async def handle_spectator_summary(request: web.Request) -> web.Response:
    cfg = request.app[APP_CONFIG]
    if not cfg.spectators:
        return _error_response(
            403,
            "spectators_disabled",
            "spectator gallery is disabled unless server starts with --spectators",
        )
    wt = request.app[APP_WORKTREES]
    storage = request.app[APP_STORAGE]
    sync_status, policies, latest_save_meta, raw_promotions = await asyncio.gather(
        wt.get_sync_status(),
        asyncio.to_thread(wt.list_anthro_policies),
        asyncio.to_thread(storage.get_latest_save_meta),
        asyncio.to_thread(storage.list_promotions, limit=20),
    )
    sync_by_id = {r["repo_id"]: r for r in sync_status.get("repos", []) if isinstance(r, dict) and r.get("repo_id")}
    repos = await asyncio.to_thread(wt.get_spectator_repo_summaries, sync_rows_by_id=sync_by_id)
    safe_promotions = [
        {
            "contribution_id": str(p.get("contribution_id") or ""),
            "repo_id": str(p.get("repo_id") or ""),
            "direction": str(p.get("direction") or ""),
            "author_mode": str(p.get("author_mode") or ""),
            "review_status": str(p.get("review_status") or ""),
            "created_at": str(p.get("created_at") or ""),
            "commit_sha": str(p.get("commit_sha") or "")[:12],
        }
        for p in raw_promotions
    ]
    return _json_response(
        {
            "ok": True,
            "mode": "spectator_read_only",
            "generated_at": utc_now_iso(),
            "hub_version": HUB_VERSION,
            "repos": repos,
            "sync_summary": sync_status.get("summary", {}),
            "recent_promotions": safe_promotions,
            "anthro_policies": policies,
            "latest_save_meta": latest_save_meta,
        }
    )


def _serve_spectator_static(request: web.Request, filename: str, content_type: str) -> web.Response:
    cfg = request.app[APP_CONFIG]
    require_valid_host(
        request,
        loopback_only=_loopback_only_for(cfg),
        bound_port=cfg.port,
    )
    if not cfg.spectators:
        return _error_response(
            403,
            "spectators_disabled",
            "spectator gallery is disabled unless server starts with --spectators",
        )
    target = (SPECTATOR_STATIC_DIR / filename).resolve()
    if not target.is_relative_to(SPECTATOR_STATIC_DIR) or not target.is_file():
        return _error_response(404, "not_found")
    try:
        text = target.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError):
        return _error_response(500, "spectator_asset_read_failed")
    return web.Response(
        status=200,
        text=text,
        content_type=content_type,
        charset="utf-8",
        headers=SPECTATOR_HEADERS,
    )


async def handle_spectator_page(request: web.Request) -> web.Response:
    return _serve_spectator_static(request, "spectator.html", "text/html")


async def handle_spectator_js(request: web.Request) -> web.Response:
    return _serve_spectator_static(request, "spectator.js", "text/javascript")


async def handle_merge_repo(request: web.Request) -> web.Response:
    _require_auth_with_origin(request, owner_only=True)
    repo_id = request.match_info["repo_id"]
    wt = request.app[APP_WORKTREES]

    push_flag = False
    try:
        raw = await _read_bounded_body(request, 8192)
    except PayloadTooLargeError as exc:
        return _error_response(413, "payload_too_large", str(exc))

    if raw.strip():
        parsed, err_resp = _parse_json_body(raw)
        if err_resp is not None:
            return err_resp
        if not isinstance(parsed, dict):
            return _error_response(400, "invalid_body", "merge body must be a JSON object")
        push_val = parsed.get("push", False)
        if not isinstance(push_val, bool):
            return _error_response(400, "invalid_push_flag", "'push' must be a boolean")
        push_flag = push_val

    try:
        result = await wt.merge_to_user(repo_id, push=push_flag)
    except HubOperationError as exc:
        return _error_response(exc.status, exc.reason, exc.detail)
    return _json_response(result)


async def handle_get_save(request: web.Request) -> web.Response:
    request.app[APP_AUTH].require_auth(request)
    storage = request.app[APP_STORAGE]
    slot = request.match_info["slot"]

    history_param = request.query.get("history", "").lower()
    version_param = request.query.get("version")

    try:
        if history_param in ("1", "true", "yes"):
            versions = await asyncio.to_thread(storage.get_save_history, slot)
            if not versions:
                return _error_response(404, "save_not_found")
            return _json_response({"slot": slot, "versions": versions})

        version: int | None = None
        if version_param is not None:
            try:
                version = int(version_param)
            except ValueError:
                return _error_response(400, "invalid_version", "version must be a positive integer")
            if not (1 <= version <= MAX_SQLITE_INT):
                return _error_response(
                    400,
                    "invalid_version",
                    f"version must be between 1 and {MAX_SQLITE_INT}",
                )

        record = await asyncio.to_thread(storage.get_save, slot, version=version)
    except StorageValidationError as exc:
        return _error_response(400, "invalid_slot", str(exc))

    if record is None:
        return _error_response(404, "save_not_found")
    return await _json_response_async(record)


async def handle_put_save(request: web.Request) -> web.Response:
    _require_auth_with_origin(request, owner_only=True)
    storage = request.app[APP_STORAGE]
    bus = request.app[APP_BUS]
    slot = request.match_info["slot"]
    note = request.query.get("note") or request.headers.get("X-Save-Note", "")

    try:
        raw = await _read_bounded_body(request, MAX_SAVE_BYTES)
        record = await asyncio.to_thread(storage.put_save, slot, raw, note=note)
    except PayloadTooLargeError as exc:
        return _error_response(413, "payload_too_large", str(exc))
    except StorageValidationError as exc:
        return _error_response(400, "invalid_save", str(exc))

    await bus.publish(
        "save.updated",
        {
            "slot": record["slot"],
            "version": record["version"],
            "sha256": record["sha256"],
            "size_bytes": record["size_bytes"],
            "created_at": record["created_at"],
        },
    )
    return await _json_response_async(record)


async def handle_events_ws(request: web.Request) -> web.WebSocketResponse:
    principal = _require_auth_with_origin(request, owner_only=False)
    bus = request.app[APP_BUS]
    wt = request.app[APP_WORKTREES]

    ws = web.WebSocketResponse(heartbeat=30.0, max_msg_size=MAX_EVENTS_WS_FRAME_BYTES)
    await ws.prepare(request)
    bus.register(ws)
    try:
        hello = json.dumps(
            {
                "type": "hub.hello",
                "ts": utc_now_iso(),
                "role": principal.role,
                "version": HUB_VERSION,
                "repos": [_enrich_repo_dict(request, r) for r in wt.list_repos()],
            },
            sort_keys=True,
            ensure_ascii=True,
            allow_nan=False,
        )
        await asyncio.wait_for(ws.send_str(hello), timeout=WS_SEND_TIMEOUT_SEC)
        async for msg in ws:
            if msg.type == WSMsgType.ERROR:
                ws_exc = ws.exception()
                LOGGER.warning(
                    "Events ws error for role=%s (close_code=%s, error=%s)",
                    principal.role,
                    ws.close_code,
                    type(ws_exc).__name__ if ws_exc is not None else "unknown",
                )
                break
    finally:
        bus.unregister(ws)
    return ws


async def handle_hub_js(request: web.Request) -> web.Response:
    cfg = request.app[APP_CONFIG]
    registry = request.app[APP_REGISTRY]
    labs = request.app[APP_LABS]
    wt = request.app[APP_WORKTREES]
    req_host = _safe_request_host(request)
    sim_sha = (await wt.resolve_sim_sha()) or ""
    descriptor = {
        "apiBase": "/api",
        "enabled": True,
        "pushEnabled": cfg.push,
        "simSha": sim_sha,
        "repos": [
            {
                "id": r.id,
                "title": r.title,
                "zone_id": r.zone_id,
                **labs.get_repo_lab_fields(r.id, scheme=request.scheme, request_host=req_host),
            }
            for r in registry.repos
        ],
        "spectatorsEnabled": cfg.spectators,
        "version": HUB_VERSION,
        "wsPath": "/api/events",
    }
    body = (
        "/* Living Settlement Hub runtime descriptor (zero tokens or host paths). */\n"
        "window.__SETTLEMENT_HUB__ = Object.freeze("
        + json.dumps(descriptor, indent=2, sort_keys=True, ensure_ascii=True, allow_nan=False)
        + ");\n"
    )
    headers = {
        **COI_HEADERS,
        "Cache-Control": "no-store",
    }
    return web.Response(
        status=200,
        text=body,
        content_type="text/javascript",
        charset="utf-8",
        headers=headers,
    )


HUB_SCRIPT_TAG = '<script src="/hub.js"></script>'
_HUB_SCRIPT_PRESENT_RE = re.compile(r'<script\b[^>]*\bsrc=["\']/hub\.js["\']', re.IGNORECASE)
_HEAD_CLOSE_RE = re.compile(r"</head\s*>", re.IGNORECASE)
_BODY_OPEN_RE = re.compile(r"<body\b", re.IGNORECASE)


def _inject_hub_script(html_text: str) -> str:
    """Inject <script src="/hub.js"></script> once into root index.html served by the hub."""
    if _HUB_SCRIPT_PRESENT_RE.search(html_text):
        return html_text
    head_match = _HEAD_CLOSE_RE.search(html_text)
    if head_match is not None:
        idx = head_match.start()
        return f"{html_text[:idx]}  {HUB_SCRIPT_TAG}\n{html_text[idx:]}"
    body_match = _BODY_OPEN_RE.search(html_text)
    if body_match is not None:
        idx = body_match.start()
        return f"{html_text[:idx]}{HUB_SCRIPT_TAG}\n{html_text[idx:]}"
    return f"{html_text}\n{HUB_SCRIPT_TAG}\n"


def _guess_content_type(path: Path) -> str:
    ext = path.suffix.lower()
    if ext in MIME_OVERRIDES:
        return MIME_OVERRIDES[ext]
    guessed, _ = mimetypes.guess_type(path.name)
    return guessed or "application/octet-stream"


async def handle_static(request: web.Request) -> web.StreamResponse:
    raw_tail = request.match_info.get("tail", "")
    if raw_tail in ("api", "term", "files", "spectator", "static") or raw_tail.startswith(
        ("api/", "term/", "files/", "spectator/", "static/")
    ):
        return _error_response(404, "not_found")

    cfg = request.app[APP_CONFIG]
    web_dir = cfg.web_dir
    data_dir_real = cfg.data_dir.resolve()
    if "\\" in raw_tail or "\x00" in raw_tail:
        return _error_response(404, "not_found")

    parts = [p for p in raw_tail.split("/") if p]
    if any(p in (".", "..") or p.startswith(".") for p in parts):
        return _error_response(404, "not_found")

    if not web_dir.is_dir():
        if not parts:
            return web.Response(
                status=200,
                text=FALLBACK_INDEX_HTML,
                content_type="text/html",
                charset="utf-8",
                headers=COI_HEADERS,
            )
        return _error_response(404, "not_found")

    try:
        web_root = web_dir.resolve()
        target = web_root.joinpath(*parts) if parts else (web_root / "index.html")
        resolved = target.resolve()
        if not resolved.is_relative_to(web_root) or resolved.is_relative_to(data_dir_real):
            return _error_response(404, "not_found")
        if resolved.is_dir():
            resolved = (resolved / "index.html").resolve()
            if not resolved.is_relative_to(web_root) or resolved.is_relative_to(data_dir_real):
                return _error_response(404, "not_found")
    except (RuntimeError, OSError):
        return _error_response(404, "not_found")

    if not resolved.is_file():
        if not parts:
            return web.Response(
                status=200,
                text=FALLBACK_INDEX_HTML,
                content_type="text/html",
                charset="utf-8",
                headers=COI_HEADERS,
            )
        return _error_response(404, "not_found")

    if resolved == (web_root / "index.html").resolve():
        try:
            raw_html = resolved.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            return _error_response(500, "index_read_failed")
        injected_html = _inject_hub_script(raw_html)
        return web.Response(
            status=200,
            text=injected_html,
            content_type="text/html",
            charset="utf-8",
            headers={**COI_HEADERS, "Cache-Control": "no-cache"},
        )

    resp = web.FileResponse(path=resolved)
    resp.headers["Content-Type"] = _guess_content_type(resolved)
    for k, v in COI_HEADERS.items():
        resp.headers[k] = v
    return resp


def create_app(config: HubConfig) -> web.Application:
    """Create and wire the aiohttp Settlement Hub application."""
    data_dir = config.data_dir.resolve()
    ensure_private_dir(data_dir)
    (data_dir / "logs").mkdir(parents=True, exist_ok=True)
    (data_dir / "worktrees").mkdir(parents=True, exist_ok=True)

    registry = load_registry(config.registry_path, workspace_dir=config.workspace_dir)
    auth = AuthManager(data_dir, spectators_enabled=config.spectators)
    storage = HubStorage(data_dir / "hub.db")
    bus = EventBus()
    worktrees = WorktreeManager(
        workspace_dir=config.workspace_dir,
        data_dir=data_dir,
        registry=registry,
        storage=storage,
        emit_event=bus.publish,
        push_enabled=config.push,
        watch_interval=config.watch_interval,
        sim_repo_dir=config.sim_repo_dir,
    )
    vendor_assets = load_vendor_xterm_assets()
    terminals = TerminalManager(posix_pty_enabled=config.posix_pty_enabled)
    effective_port_box = [config.port]

    def _effective_hub_port() -> int:
        return effective_port_box[0]

    labs = LabProcessManager(
        registry=registry,
        auth=auth,
        worktrees=worktrees,
        terminals=terminals,
        vendor_assets=vendor_assets,
        data_dir=data_dir,
        host=config.host,
        lan=config.lan,
        hub_port_getter=_effective_hub_port,
        idle_timeout_sec=config.lab_idle_timeout,
        startup_timeout_sec=config.lab_startup_timeout,
        bind_lab_ports=config.bind_lab_ports,
        ephemeral_lab_ports=config.ephemeral_lab_ports,
    )

    app = web.Application(
        middlewares=[_host_guard_middleware],
        client_max_size=MAX_SAVE_BYTES + 65536,
    )
    app[APP_CONFIG] = config
    app[APP_AUTH] = auth
    app[APP_STORAGE] = storage
    app[APP_REGISTRY] = registry
    app[APP_WORKTREES] = worktrees
    app[APP_BUS] = bus
    app[APP_VENDOR] = vendor_assets
    app[APP_TERMINALS] = terminals
    app[APP_LABS] = labs
    app[APP_EFFECTIVE_PORT] = effective_port_box

    loopback_only = _loopback_only_for(config)
    allow_non_loopback_ancestors = not loopback_only
    handle_vendor = make_vendor_xterm_handler(vendor_assets)
    handle_term_page, handle_term_ws = make_terminal_handlers(
        auth=auth,
        registry=registry,
        worktrees=worktrees,
        terminals=terminals,
        hub_port_getter=_effective_hub_port,
        lan=allow_non_loopback_ancestors,
        loopback_only=loopback_only,
        bound_port_getter=_effective_hub_port,
        on_activity=labs.mark_activity,
    )
    handle_files = make_file_viewer_handler(
        auth=auth,
        registry=registry,
        worktrees=worktrees,
        hub_port_getter=_effective_hub_port,
        lan=allow_non_loopback_ancestors,
        loopback_only=loopback_only,
        bound_port_getter=_effective_hub_port,
    )

    app.router.add_get("/api/health", handle_health)
    app.router.add_get("/api/auth/status", handle_auth_status)
    app.router.add_post("/api/auth/login", handle_auth_login)
    app.router.add_post("/api/auth/logout", handle_auth_logout)
    app.router.add_get("/api/repos", handle_list_repos)
    app.router.add_get("/api/repos/{repo_id}", handle_get_repo)
    app.router.add_get("/api/repos/{repo_id}/lab", handle_get_repo_lab)
    app.router.add_post("/api/repos/{repo_id}/lab/start", handle_start_repo_lab)
    app.router.add_post("/api/repos/{repo_id}/lab/stop", handle_stop_repo_lab)
    app.router.add_get("/api/repos/{repo_id}/feed", handle_get_repo_feed)
    app.router.add_get("/api/feeds", handle_get_all_feeds)
    app.router.add_post("/api/repos/{repo_id}/actions/{action_id}", handle_run_action)
    app.router.add_post("/api/repos/{repo_id}/commit-session", handle_commit_session)
    app.router.add_post("/api/repos/{repo_id}/artifacts", handle_save_repo_artifact)
    app.router.add_post("/api/repos/{repo_id}/promote", handle_promote_repo_contribution)
    app.router.add_post("/api/repos/{repo_id}/merge", handle_merge_repo)
    app.router.add_get("/api/sync-status", handle_sync_status)
    app.router.add_get("/api/promotions", handle_list_promotions)
    app.router.add_get("/api/anthro/policies", handle_list_anthro_policies)
    app.router.add_get("/api/anthro/policies/{policy_id:.+}", handle_get_anthro_policy)
    app.router.add_get("/api/spectator/summary", handle_spectator_summary)
    app.router.add_get("/api/saves", handle_list_saves)
    app.router.add_get("/api/saves/{slot}", handle_get_save)
    app.router.add_put("/api/saves/{slot}", handle_put_save)
    app.router.add_get("/api/events", handle_events_ws)
    app.router.add_get("/spectator", handle_spectator_page)
    app.router.add_get("/static/spectator.js", handle_spectator_js)
    app.router.add_get("/static/vendor/xterm/{filename:.*}", handle_vendor)
    app.router.add_get("/term/{repo_id}", handle_term_page)
    app.router.add_get("/term/{repo_id}/ws", handle_term_ws)
    app.router.add_get("/files/{repo_id}", handle_files)
    app.router.add_get("/files/{repo_id}/", handle_files)
    app.router.add_get("/files/{repo_id}/{rel_path:.*}", handle_files)
    app.router.add_get("/hub.js", handle_hub_js)
    app.router.add_get("/", handle_static)
    app.router.add_get("/{tail:.*}", handle_static)

    async def _on_startup(application: web.Application) -> None:
        wt_mgr = application[APP_WORKTREES]
        await wt_mgr.initialize()
        if application[APP_CONFIG].start_watcher:
            wt_mgr.start_watcher()
        await application[APP_LABS].start()

    async def _on_shutdown(application: web.Application) -> None:
        await application[APP_WORKTREES].stop_watcher()
        await application[APP_TERMINALS].close_all()
        await application[APP_LABS].stop_all()
        await application[APP_BUS].close_all()

    async def _on_cleanup(application: web.Application) -> None:
        await application[APP_WORKTREES].stop_watcher()
        await application[APP_TERMINALS].close_all()
        await application[APP_LABS].stop_all()
        application[APP_STORAGE].close()

    app.on_startup.append(_on_startup)
    app.on_shutdown.append(_on_shutdown)
    app.on_cleanup.append(_on_cleanup)
    return app


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="settlement_hub.py",
        description="Local Settlement Hub server with isolated git worktree repo sync and COOP/COEP web hosting.",
    )
    parser.add_argument(
        "--workspace",
        type=Path,
        default=None,
        help="Workspace directory containing sibling repositories (default: parent of repo root / '..').",
    )
    parser.add_argument(
        "--host",
        default=None,
        help="Bind host address (default: 127.0.0.1, or 0.0.0.0 when --lan is passed).",
    )
    parser.add_argument(
        "--port",
        type=int,
        default=8700,
        help="Bind TCP port (default: 8700).",
    )
    parser.add_argument(
        "--lan",
        action="store_true",
        help="Bind to 0.0.0.0 for LAN access (prints a security warning; off by default).",
    )
    parser.add_argument(
        "--spectators",
        action="store_true",
        help=(
            "Enable read-only spectator.token authentication AND unauthenticated read-only "
            "access to /spectator and /api/spectator/summary (off by default; exposes the "
            "read-only gallery on the LAN when combined with --lan)."
        ),
    )
    parser.add_argument(
        "--push",
        action="store_true",
        help="Allow guarded merge requests with {\"push\": true} to push to git remotes (off by default).",
    )
    parser.add_argument(
        "--open",
        dest="open_browser",
        action="store_true",
        help="Open the local hub URL in the default browser after startup.",
    )
    parser.add_argument(
        "--data-dir",
        type=Path,
        default=None,
        help="External hub data directory (overrides SETTLEMENT_HUB_DATA_DIR and XDG/APPDATA default).",
    )
    parser.add_argument(
        "--registry",
        type=Path,
        default=DEFAULT_REGISTRY_PATH,
        help="Path to repository registry JSON (default: hub/registry.default.json).",
    )
    parser.add_argument(
        "--web-dir",
        type=Path,
        default=_REPO_ROOT / "dist" / "web",
        help="Directory of exported Godot web assets to serve at '/' (default: <repo_root>/dist/web).",
    )
    parser.add_argument(
        "--watch-interval",
        type=float,
        default=5.0,
        help="Repository watcher poll interval in seconds (default: 5.0).",
    )
    parser.add_argument(
        "--lab-idle-timeout",
        type=float,
        default=DEFAULT_LAB_IDLE_TIMEOUT_SEC,
        help="Idle timeout in seconds before stopping on-demand lab UI processes (default: 900.0).",
    )
    return parser


def parse_config(argv: list[str] | None = None) -> HubConfig:
    parser = build_arg_parser()
    args = parser.parse_args(argv)
    if args.port < 1 or args.port > 65535:
        parser.error("--port must be between 1 and 65535")
    if not math.isfinite(args.watch_interval) or args.watch_interval <= 0:
        parser.error("--watch-interval must be a finite number > 0")
    if not math.isfinite(args.lab_idle_timeout) or args.lab_idle_timeout <= 0:
        parser.error("--lab-idle-timeout must be a finite number > 0")

    workspace_dir = args.workspace.expanduser().resolve() if args.workspace is not None else _REPO_ROOT.parent.resolve()
    data_dir = resolve_data_dir(args.data_dir)
    if args.host is not None:
        host = args.host
    elif args.lan:
        host = "0.0.0.0"
    else:
        host = "127.0.0.1"

    return HubConfig(
        workspace_dir=workspace_dir,
        data_dir=data_dir,
        registry_path=args.registry.expanduser().resolve(),
        web_dir=args.web_dir.expanduser().resolve(),
        host=host,
        port=args.port,
        lan=bool(args.lan),
        spectators=bool(args.spectators),
        push=bool(args.push),
        open_browser=bool(args.open_browser),
        watch_interval=float(args.watch_interval),
        start_watcher=True,
        lab_idle_timeout=float(args.lab_idle_timeout),
        bind_lab_ports=True,
        ephemeral_lab_ports=False,
    )


class _TokenRedactingFilter(logging.Filter):
    """Defense-in-depth filter ensuring raw auth tokens never appear in log records or tracebacks."""

    def __init__(self, auth: AuthManager) -> None:
        super().__init__()
        self._auth = auth

    def filter(self, record: logging.LogRecord) -> bool:
        msg = record.getMessage()
        redacted = self._auth.redact_text(msg)
        if redacted != msg:
            record.msg = redacted
            record.args = ()
        if record.exc_info and not record.exc_text:
            record.exc_text = logging.Formatter().formatException(record.exc_info)
        if record.exc_text:
            record.exc_text = self._auth.redact_text(record.exc_text)
        if isinstance(record.stack_info, str) and record.stack_info:
            record.stack_info = self._auth.redact_text(record.stack_info)
        return True


def configure_hub_logging(data_dir: Path, auth: AuthManager) -> tuple[logging.FileHandler, logging.Filter]:
    """Attach token-redacting filter across root/stderr/hub loggers and open <data_dir>/logs/hub.log."""
    ensure_private_dir(data_dir)
    logs_dir = data_dir / "logs"
    logs_dir.mkdir(parents=True, exist_ok=True)
    redact_filter = _TokenRedactingFilter(auth)

    root_logger = logging.getLogger()
    root_logger.addFilter(redact_filter)
    for handler in root_logger.handlers:
        handler.addFilter(redact_filter)

    hub_logger = logging.getLogger("settlement_hub")
    if hub_logger.level == logging.NOTSET:
        hub_logger.setLevel(logging.INFO)
    hub_logger.addFilter(redact_filter)

    file_handler = logging.FileHandler(logs_dir / "hub.log", encoding="utf-8")
    file_handler.setLevel(logging.INFO)
    file_handler.setFormatter(logging.Formatter("%(asctime)s %(levelname)s %(name)s: %(message)s"))
    file_handler.addFilter(redact_filter)
    hub_logger.addHandler(file_handler)
    return file_handler, redact_filter


def teardown_hub_logging(file_handler: logging.FileHandler, redact_filter: logging.Filter) -> None:
    """Cleanly remove hub file handler and redaction filters."""
    root_logger = logging.getLogger()
    root_logger.removeFilter(redact_filter)
    for handler in root_logger.handlers:
        handler.removeFilter(redact_filter)
    hub_logger = logging.getLogger("settlement_hub")
    hub_logger.removeFilter(redact_filter)
    hub_logger.removeHandler(file_handler)
    file_handler.close()


async def _serve(config: HubConfig) -> int:
    app = create_app(config)
    auth = app[APP_AUTH]
    file_handler, redact_filter = configure_hub_logging(config.data_dir, auth)

    # Never log raw token values; log only the file path and 0600 permissions.
    LOGGER.info("Owner token file: %s (mode 0600)", auth.owner_token_path)
    if auth.spectators_enabled:
        LOGGER.info("Spectator token file: %s (mode 0600)", auth.spectator_token_path)
        LOGGER.info(
            "Spectator mode enabled: unauthenticated read-only research gallery active at /spectator and /api/spectator/summary."
        )
    if config.lan or config.host == "0.0.0.0":
        LOGGER.warning(
            "LAN binding enabled on %s:%d; ensure firewall rules restrict access and protect owner.token.",
            config.host,
            config.port,
        )
        if auth.spectators_enabled:
            LOGGER.warning(
                "Both --lan and --spectators are enabled: /spectator and /api/spectator/summary are readable without a token from LAN peers."
            )

    runner = web.AppRunner(app, access_log=None)
    try:
        await runner.setup()
        site = web.TCPSite(runner, host=config.host, port=config.port)
        await site.start()

        browse_host = "127.0.0.1" if config.host in ("0.0.0.0", "::") else config.host
        url = f"http://{browse_host}:{config.port}/"
        LOGGER.info("Living Settlement Hub listening on %s", url)
        if config.open_browser:
            try:
                webbrowser.open(url)
            except Exception:
                LOGGER.warning("Could not launch web browser automatically for %s", url)

        stop_event = asyncio.Event()
        loop = asyncio.get_running_loop()
        for sig in (signal.SIGINT, signal.SIGTERM):
            try:
                loop.add_signal_handler(sig, stop_event.set)
            except NotImplementedError:
                pass

        await stop_event.wait()
    finally:
        await runner.cleanup()
        teardown_hub_logging(file_handler, redact_filter)
    return 0


def main(argv: list[str] | None = None) -> int:
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )
    config = parse_config(argv)
    try:
        return asyncio.run(_serve(config))
    except KeyboardInterrupt:
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
