"""Token persistence (0600), HttpOnly session cookies, Bearer auth, and Origin checks."""

from __future__ import annotations

import hmac
import os
import secrets
import stat
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Mapping
from urllib.parse import urlsplit

from aiohttp import web

SESSION_COOKIE_NAME = "settlement_hub_session"
SESSION_TTL_SECONDS = 7 * 24 * 3600
MAX_SESSIONS = 256


@dataclass(frozen=True)
class AuthPrincipal:
    role: str  # "owner" or "spectator"
    via: str   # "bearer" or "cookie"


@dataclass
class _SessionRecord:
    role: str
    created_at: float


def resolve_data_dir(cli_data_dir: Path | str | None = None, env: Mapping[str, str] | None = None) -> Path:
    """Resolve external hub data directory (never inside the git repo by default)."""
    env_map = os.environ if env is None else env
    if cli_data_dir is not None:
        return Path(cli_data_dir).expanduser().resolve()

    override = env_map.get("SETTLEMENT_HUB_DATA_DIR", "").strip()
    if override:
        return Path(override).expanduser().resolve()

    if os.name == "nt" or sys.platform == "win32":
        appdata = env_map.get("APPDATA", "").strip()
        if appdata:
            return (Path(appdata) / "living-settlement-hub").resolve()
        return (Path.home() / "AppData" / "Roaming" / "living-settlement-hub").resolve()

    xdg = env_map.get("XDG_DATA_HOME", "").strip()
    if xdg:
        return (Path(xdg) / "living-settlement-hub").resolve()
    return (Path.home() / ".local" / "share" / "living-settlement-hub").resolve()


def _ensure_private_dir(path: Path) -> None:
    path.mkdir(parents=True, exist_ok=True)
    if os.name != "nt":
        try:
            os.chmod(path, 0o700)
        except OSError:
            pass


def _load_or_create_token_file(path: Path) -> str:
    """Read or generate a high-entropy token file with strict 0600 permissions."""
    _ensure_private_dir(path.parent)
    if path.is_file():
        if os.name != "nt":
            mode = stat.S_IMODE(path.stat().st_mode)
            if mode != 0o600:
                os.chmod(path, 0o600)
        token = path.read_text(encoding="ascii").strip()
        if len(token) >= 24:
            return token

    token = secrets.token_urlsafe(32)
    payload = (token + "\n").encode("ascii")
    if os.name != "nt":
        fd = os.open(str(path), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        try:
            os.write(fd, payload)
        finally:
            os.close(fd)
        os.chmod(path, 0o600)
    else:
        path.write_bytes(payload)
    return token


def _normalize_origin(raw_url: str) -> str | None:
    """Return canonical '<scheme>://<host>:<port>' for http/https URLs, else None."""
    if not raw_url or raw_url.strip().lower() == "null":
        return None
    try:
        parsed = urlsplit(raw_url.strip())
    except ValueError:
        return None
    scheme = parsed.scheme.lower()
    if scheme not in ("http", "https"):
        return None
    if not parsed.hostname:
        return None
    try:
        port = parsed.port
    except ValueError:
        return None
    if port is None:
        port = 443 if scheme == "https" else 80
    host = parsed.hostname.lower()
    if ":" in host:
        host = f"[{host}]"
    return f"{scheme}://{host}:{port}"


def _expected_request_origin(request: web.BaseRequest) -> str | None:
    scheme = request.scheme.lower()
    if scheme not in ("http", "https"):
        scheme = "http"
    host = request.host.strip()
    if not host:
        return None
    return _normalize_origin(f"{scheme}://{host}")


def is_same_origin_request(request: web.BaseRequest) -> bool:
    """Enforce strict same-origin check when Origin, Referer, or Sec-Fetch-Site headers are present."""
    expected = _expected_request_origin(request)
    if expected is None:
        return False

    fetch_site = request.headers.get("Sec-Fetch-Site")
    if fetch_site is not None and fetch_site.strip().lower() not in ("same-origin", "none"):
        return False

    origin_hdr = request.headers.get("Origin")
    if origin_hdr is not None:
        actual = _normalize_origin(origin_hdr)
        return actual is not None and hmac.compare_digest(actual, expected)

    referer_hdr = request.headers.get("Referer")
    if referer_hdr is not None:
        actual = _normalize_origin(referer_hdr)
        return actual is not None and hmac.compare_digest(actual, expected)

    return True


def require_same_origin(request: web.BaseRequest) -> None:
    """Raise HTTP 403 if a request fails strict Origin/Referer validation."""
    if not is_same_origin_request(request):
        raise web.HTTPForbidden(
            text='{"error": "cross_origin_forbidden"}',
            content_type="application/json",
        )


class AuthManager:
    """Manages owner/spectator tokens and HttpOnly session cookies without leaking secrets."""

    def __init__(self, data_dir: Path, *, spectators_enabled: bool = False) -> None:
        self.data_dir = data_dir.resolve()
        self.spectators_enabled = bool(spectators_enabled)
        self.owner_token_path = self.data_dir / "owner.token"
        self.spectator_token_path = self.data_dir / "spectator.token"
        self.secrets_path = self.data_dir / "secrets.json"

        _ensure_private_dir(self.data_dir)
        self._owner_token = _load_or_create_token_file(self.owner_token_path)
        self._spectator_token: str | None = (
            _load_or_create_token_file(self.spectator_token_path) if self.spectators_enabled else None
        )
        self._sessions: dict[str, _SessionRecord] = {}

    def __repr__(self) -> str:
        return (
            f"AuthManager(spectators_enabled={self.spectators_enabled}, "
            f"active_sessions={len(self._sessions)})"
        )

    def verify_raw_token(self, candidate: str) -> str | None:
        """Constant-time token verification returning 'owner', 'spectator', or None."""
        if not isinstance(candidate, str) or not candidate:
            return None
        if hmac.compare_digest(candidate, self._owner_token):
            return "owner"
        if self.spectators_enabled and self._spectator_token is not None:
            if hmac.compare_digest(candidate, self._spectator_token):
                return "spectator"
        return None

    def create_session(self, role: str) -> str:
        now = time.monotonic()
        self._prune_sessions(now)
        sid = secrets.token_urlsafe(32)
        self._sessions[sid] = _SessionRecord(role=role, created_at=now)
        return sid

    def revoke_session(self, sid: str | None) -> None:
        if sid:
            self._sessions.pop(sid, None)

    def _prune_sessions(self, now: float) -> None:
        expired = [k for k, rec in self._sessions.items() if now - rec.created_at > SESSION_TTL_SECONDS]
        for k in expired:
            self._sessions.pop(k, None)
        while len(self._sessions) >= MAX_SESSIONS:
            oldest = next(iter(self._sessions))
            self._sessions.pop(oldest, None)

    def lookup_session(self, sid: str | None) -> str | None:
        if not sid:
            return None
        rec = self._sessions.get(sid)
        if rec is None:
            return None
        if time.monotonic() - rec.created_at > SESSION_TTL_SECONDS:
            self._sessions.pop(sid, None)
            return None
        if rec.role == "spectator" and not self.spectators_enabled:
            self._sessions.pop(sid, None)
            return None
        return rec.role

    def authenticate_request(self, request: web.BaseRequest) -> AuthPrincipal | None:
        """Authenticate via Authorization: Bearer or HttpOnly session cookie."""
        auth_hdr = request.headers.get("Authorization", "")
        if auth_hdr.startswith("Bearer "):
            token = auth_hdr[7:].strip()
            role = self.verify_raw_token(token)
            if role is not None:
                return AuthPrincipal(role=role, via="bearer")
            return None

        sid = request.cookies.get(SESSION_COOKIE_NAME)
        role = self.lookup_session(sid)
        if role is not None:
            return AuthPrincipal(role=role, via="cookie")
        return None

    def require_auth(self, request: web.BaseRequest, *, owner_only: bool = False) -> AuthPrincipal:
        principal = self.authenticate_request(request)
        if principal is None:
            raise web.HTTPUnauthorized(
                text='{"error": "authentication_required"}',
                content_type="application/json",
            )
        if owner_only and principal.role != "owner":
            raise web.HTTPForbidden(
                text='{"error": "owner_role_required"}',
                content_type="application/json",
            )
        return principal

    def set_session_cookie(self, response: web.StreamResponse, sid: str, *, secure: bool = False) -> None:
        response.set_cookie(
            SESSION_COOKIE_NAME,
            sid,
            httponly=True,
            samesite="Strict",
            path="/",
            secure=secure,
            max_age=SESSION_TTL_SECONDS,
        )

    def clear_session_cookie(self, response: web.StreamResponse) -> None:
        response.del_cookie(SESSION_COOKIE_NAME, path="/")

    def redact_text(self, text: str) -> str:
        """Replace any raw token occurrences in log text with [REDACTED]."""
        out = text
        if self._owner_token and self._owner_token in out:
            out = out.replace(self._owner_token, "[REDACTED]")
        if self._spectator_token and self._spectator_token in out:
            out = out.replace(self._spectator_token, "[REDACTED]")
        return out
