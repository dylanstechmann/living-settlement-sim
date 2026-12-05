"""Token persistence (0600), HttpOnly session cookies, Bearer auth, and Origin/Host checks."""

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
MAX_SPECTATOR_SESSIONS = 128
LOOPBACK_HOSTS = frozenset({"127.0.0.1", "localhost", "::1"})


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


def ensure_private_dir(path: Path) -> None:
    """Create directory with 0700 permissions on POSIX."""
    path.mkdir(parents=True, exist_ok=True)
    if os.name != "nt":
        try:
            os.chmod(path, 0o700)
        except OSError:
            pass


def _load_or_create_token_file(path: Path) -> str:
    """Read or generate a high-entropy token file with strict 0600 permissions and O_NOFOLLOW."""
    ensure_private_dir(path.parent)
    if path.is_symlink():
        raise PermissionError(f"Refusing to read or write symlinked token file: {path.name}")

    nofollow = getattr(os, "O_NOFOLLOW", 0)
    if path.exists() and path.is_file():
        try:
            if os.name != "nt":
                fd_r = os.open(str(path), os.O_RDONLY | nofollow)
                try:
                    st = os.fstat(fd_r)
                    if not stat.S_ISREG(st.st_mode):
                        raise PermissionError(f"Token path is not a regular file: {path.name}")
                    if stat.S_IMODE(st.st_mode) != 0o600:
                        os.fchmod(fd_r, 0o600)
                    with os.fdopen(fd_r, "rb") as fh:
                        fd_r = -1
                        raw = fh.read(4096)
                finally:
                    if fd_r >= 0:
                        os.close(fd_r)
            else:
                raw = path.read_bytes()[:4096]
            token = raw.decode("ascii").strip()
            if len(token) >= 24 and all(33 <= ord(ch) <= 126 for ch in token):
                return token
        except (UnicodeDecodeError, OSError):
            # Corrupt or unreadable token file; regenerate cleanly below.
            pass

    token = secrets.token_urlsafe(32)
    payload = (token + "\n").encode("ascii")
    if os.name != "nt":
        flags = os.O_WRONLY | os.O_CREAT | os.O_TRUNC | nofollow
        fd = os.open(str(path), flags, 0o600)
        try:
            os.fchmod(fd, 0o600)
            with os.fdopen(fd, "wb") as fh:
                fd = -1
                fh.write(payload)
        finally:
            if fd >= 0:
                os.close(fd)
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
    if not parsed.hostname or parsed.username is not None or parsed.password is not None:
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


def _parse_host_header(raw_host: str, scheme: str) -> tuple[str, int] | None:
    """Parse a Host header strictly, returning (lowercase_hostname, port) or None."""
    if not raw_host or any(ch.isspace() for ch in raw_host) or "/" in raw_host or "@" in raw_host:
        return None
    try:
        parsed = urlsplit(f"{scheme}://{raw_host}")
    except ValueError:
        return None
    if not parsed.hostname or parsed.path or parsed.query or parsed.fragment:
        return None
    if parsed.username is not None or parsed.password is not None:
        return None
    try:
        port = parsed.port
    except ValueError:
        return None
    if port is None:
        port = 443 if scheme == "https" else 80
    return parsed.hostname.lower(), port


def _get_effective_bound_port(request: web.BaseRequest, fallback_port: int | None) -> int | None:
    transport = getattr(request, "transport", None)
    if transport is not None:
        try:
            sockname = transport.get_extra_info("sockname")
        except Exception:
            sockname = None
        if isinstance(sockname, (tuple, list)) and len(sockname) >= 2:
            if isinstance(sockname[1], int) and not isinstance(sockname[1], bool) and sockname[1] > 0:
                return sockname[1]
    if fallback_port is not None and fallback_port > 0:
        return fallback_port
    return None


def _expected_request_origin(request: web.BaseRequest) -> str | None:
    scheme = request.scheme.lower()
    if scheme not in ("http", "https"):
        scheme = "http"
    host_headers = request.headers.getall("Host", [])
    if len(host_headers) != 1:
        return None
    parsed = _parse_host_header(host_headers[0].strip(), scheme)
    if parsed is None:
        return None
    hostname, port = parsed
    host_fmt = f"[{hostname}]" if ":" in hostname else hostname
    return f"{scheme}://{host_fmt}:{port}"


def is_valid_host_header(
    request: web.BaseRequest,
    *,
    loopback_only: bool = False,
    bound_port: int | None = None,
) -> bool:
    """Validate Host header (enforcing loopback hostname and actual bound port when --lan is off)."""
    scheme = request.scheme.lower()
    if scheme not in ("http", "https"):
        scheme = "http"
    host_headers = request.headers.getall("Host", [])
    if len(host_headers) != 1:
        return False
    parsed = _parse_host_header(host_headers[0].strip(), scheme)
    if parsed is None:
        return False
    if loopback_only:
        hostname, port = parsed
        if hostname not in LOOPBACK_HOSTS:
            return False
        effective_port = _get_effective_bound_port(request, bound_port)
        if effective_port is not None and port != effective_port:
            return False
    return True


def require_valid_host(
    request: web.BaseRequest,
    *,
    loopback_only: bool = False,
    bound_port: int | None = None,
) -> None:
    """Raise HTTP 403 if Host header fails validation (mitigates DNS rebinding)."""
    if not is_valid_host_header(request, loopback_only=loopback_only, bound_port=bound_port):
        raise web.HTTPForbidden(
            text='{"error": "invalid_host_header"}',
            content_type="application/json",
        )


def is_same_origin_request(
    request: web.BaseRequest,
    *,
    require_origin: bool = False,
    loopback_only: bool = False,
    bound_port: int | None = None,
) -> bool:
    """Enforce strict Host, Sec-Fetch-Site, duplicate-Origin, and Origin/Referer checks."""
    if not is_valid_host_header(request, loopback_only=loopback_only, bound_port=bound_port):
        return False

    expected = _expected_request_origin(request)
    if expected is None:
        return False

    fetch_sites = request.headers.getall("Sec-Fetch-Site", [])
    if len(fetch_sites) > 1:
        return False
    if len(fetch_sites) == 1 and fetch_sites[0].strip().lower() != "same-origin":
        return False

    origins = request.headers.getall("Origin", [])
    if len(origins) > 1:
        return False
    if len(origins) == 1:
        actual = _normalize_origin(origins[0])
        return actual is not None and hmac.compare_digest(actual, expected)

    if require_origin:
        return False

    referers = request.headers.getall("Referer", [])
    if len(referers) > 1:
        return False
    if len(referers) == 1:
        actual = _normalize_origin(referers[0])
        return actual is not None and hmac.compare_digest(actual, expected)

    return True


def require_same_origin(
    request: web.BaseRequest,
    *,
    require_origin: bool = False,
    loopback_only: bool = False,
    bound_port: int | None = None,
) -> None:
    """Raise HTTP 403 if a request fails strict Host, Sec-Fetch-Site, or Origin validation."""
    if not is_same_origin_request(
        request,
        require_origin=require_origin,
        loopback_only=loopback_only,
        bound_port=bound_port,
    ):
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

        ensure_private_dir(self.data_dir)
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
        self._prune_sessions(now, incoming_role=role)
        sid = secrets.token_urlsafe(32)
        self._sessions[sid] = _SessionRecord(role=role, created_at=now)
        return sid

    def revoke_session(self, sid: str | None) -> None:
        if sid:
            self._sessions.pop(sid, None)

    def _evict_oldest_by_role(self, role: str) -> bool:
        for sid, rec in self._sessions.items():
            if rec.role == role:
                self._sessions.pop(sid, None)
                return True
        return False

    def _prune_sessions(self, now: float, *, incoming_role: str = "owner") -> None:
        expired = [k for k, rec in self._sessions.items() if now - rec.created_at > SESSION_TTL_SECONDS]
        for k in expired:
            self._sessions.pop(k, None)

        if incoming_role == "spectator":
            spec_count = sum(1 for rec in self._sessions.values() if rec.role == "spectator")
            while spec_count >= MAX_SPECTATOR_SESSIONS:
                if not self._evict_oldest_by_role("spectator"):
                    break
                spec_count -= 1
            while len(self._sessions) >= MAX_SESSIONS:
                # Spectators must NEVER evict owner sessions.
                if not self._evict_oldest_by_role("spectator"):
                    raise web.HTTPTooManyRequests(
                        text='{"error": "session_limit_reached"}',
                        content_type="application/json",
                    )
            return

        # Incoming owner session: evict spectator sessions first before any owner session.
        while len(self._sessions) >= MAX_SESSIONS:
            if not self._evict_oldest_by_role("spectator"):
                if not self._evict_oldest_by_role("owner"):
                    break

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


def build_frame_ancestors_sources(
    hub_port: int,
    *,
    lan: bool = False,
    request_host: str | None = None,
) -> str:
    """Build CSP3-valid frame-ancestors sources allowing the main hub origin to embed lab frames.

    W3C CSP3 host-source grammar does not permit bracketed IPv6 literals (e.g. [::1]);
    Chromium logs a console error if one appears in frame-ancestors.
    """
    sources: list[str] = [
        "'self'",
        f"http://127.0.0.1:{hub_port}",
        f"http://localhost:{hub_port}",
    ]
    if lan and request_host:
        parsed = _parse_host_header(request_host.strip(), "http")
        if parsed is not None:
            hostname, _ = parsed
            if hostname not in LOOPBACK_HOSTS and ":" not in hostname and all(ch.isalnum() or ch in ".-" for ch in hostname):
                for scheme in ("http", "https"):
                    src = f"{scheme}://{hostname}:{hub_port}"
                    if src not in sources:
                        sources.append(src)
    return " ".join(sources)


def rewrite_csp_frame_ancestors(
    existing_csp: str | None,
    *,
    hub_port: int,
    lan: bool = False,
    request_host: str | None = None,
) -> str:
    """Strip any existing frame-ancestors CSP directive(s) across policies and set hub-allowing frame-ancestors."""
    fa = f"frame-ancestors {build_frame_ancestors_sources(hub_port, lan=lan, request_host=request_host)}"
    if not existing_csp or not existing_csp.strip():
        return fa
    rewritten_policies: list[str] = []
    for policy in existing_csp.split(","):
        kept: list[str] = []
        for part in policy.split(";"):
            stripped = part.strip()
            if not stripped:
                continue
            directive_name = stripped.split(None, 1)[0].lower()
            if directive_name == "frame-ancestors":
                continue
            kept.append(stripped)
        kept.append(fa)
        rewritten_policies.append("; ".join(kept))
    return ", ".join(rewritten_policies) if rewritten_policies else fa

