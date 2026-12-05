"""Tests for on-demand lab UI process manager, dedicated per-lab ports, HTTP/WS proxy, and idle reaper."""

from __future__ import annotations

import asyncio
import json
import os
import socket
import sys
import time
from pathlib import Path
from typing import Any

import aiohttp
import pytest
from yarl import URL

from hub.auth import SESSION_COOKIE_NAME
from hub.settlement_hub import (
    APP_AUTH,
    APP_LABS,
    APP_WORKTREES,
    HubConfig,
    create_app,
    parse_config,
)
from hub.tests.conftest import init_temp_repo, make_repo_spec, write_registry_file


def _pick_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return int(sock.getsockname()[1])


DUMMY_LAB_SERVER_PY = """\
import json
import os
import sys
from aiohttp import WSMsgType, web

port = int(sys.argv[1])


async def handle_health(_request: web.Request) -> web.Response:
    return web.json_response({"ok": True, "pid": os.getpid()})


async def handle_echo(request: web.Request) -> web.Response:
    payload = {
        "method": request.method,
        "path": request.path,
        "query": dict(request.query),
        "has_cookie": "Cookie" in request.headers,
        "has_authorization": "Authorization" in request.headers,
        "x_custom": request.headers.get("X-Custom", ""),
        "pid": os.getpid(),
    }
    resp = web.json_response(payload)
    resp.headers["X-Frame-Options"] = "DENY"
    resp.headers["Content-Security-Policy"] = "default-src 'self'; frame-ancestors 'none'"
    resp.headers.add("Set-Cookie", "settlement_hub_session=hijacked; Path=/")
    resp.headers.add("Set-Cookie", "lab_pref=1; Path=/")
    return resp


async def handle_submit(request: web.Request) -> web.Response:
    data = await request.json()
    return web.json_response(
        {
            "received": data,
            "has_cookie": "Cookie" in request.headers,
            "has_authorization": "Authorization" in request.headers,
            "pid": os.getpid(),
        }
    )


async def handle_ws(request: web.Request) -> web.WebSocketResponse:
    ws = web.WebSocketResponse()
    await ws.prepare(request)
    await ws.send_str(
        json.dumps(
            {
                "event": "ws_connected",
                "has_cookie": "Cookie" in request.headers,
                "has_authorization": "Authorization" in request.headers,
            }
        )
    )
    async for msg in ws:
        if msg.type == WSMsgType.TEXT:
            await ws.send_str("echo:" + msg.data)
        elif msg.type == WSMsgType.BINARY:
            await ws.send_bytes(b"bin:" + msg.data)
        elif msg.type == WSMsgType.ERROR:
            break
    return ws


app = web.Application()
app.router.add_get("/health", handle_health)
app.router.add_get("/echo", handle_echo)
app.router.add_post("/submit", handle_submit)
app.router.add_get("/ws", handle_ws)
web.run_app(app, host="127.0.0.1", port=port, access_log=None, print=lambda *_a, **_k: None)
"""


@pytest.mark.asyncio
async def test_static_lab_ui_port_headers_auth_and_confinement(tmp_path: Path, aiohttp_client: Any) -> None:
    ws = tmp_path / "ws"
    ws.mkdir()
    user_repo = init_temp_repo(
        ws,
        "static-lab",
        {
            "README.md": "# Static Lab\n",
            "docs/index.html": "<!doctype html><html><body>STATIC_INDEX_OK</body></html>\n",
            "docs/app.js": "console.log('static-js');\n",
            "docs/sub/index.html": "<!doctype html><html><body>SUB_INDEX_OK</body></html>\n",
        },
    )
    init_temp_repo(ws, "other-lab", {"README.md": "# Other\n"})

    reg_path = write_registry_file(
        tmp_path / "registry.json",
        [
            make_repo_spec(
                "static-lab",
                hub_port=8702,
                ui={"kind": "static", "hub_port": 8702, "static_dir": "docs"},
            ),
            make_repo_spec(
                "other-lab",
                hub_port=8703,
                ui={"kind": "cli", "hub_port": 8703},
            ),
        ],
    )
    data_dir = tmp_path / "hub-data"
    cfg = HubConfig(
        workspace_dir=ws,
        data_dir=data_dir,
        registry_path=reg_path,
        web_dir=tmp_path / "dist-web",
        spectators=True,
        watch_interval=60.0,
        start_watcher=False,
        bind_lab_ports=True,
        ephemeral_lab_ports=True,
    )
    app = create_app(cfg)
    auth = app[APP_AUTH]
    owner_token = auth.owner_token_path.read_text(encoding="ascii").strip()
    spectator_token = auth.spectator_token_path.read_text(encoding="ascii").strip()

    client = await aiohttp_client(app)
    hub_origin = f"http://{client.host}:{client.port}"
    owner_hdrs = {"Authorization": f"Bearer {owner_token}", "Origin": hub_origin}
    spec_hdrs = {"Authorization": f"Bearer {spectator_token}", "Origin": hub_origin}

    # Verify /api/repos, /api/repos/<id>, /api/repos/<id>/lab, and /hub.js include lab metadata
    r_repos = await client.get("/api/repos", headers=owner_hdrs)
    assert r_repos.status == 200
    repos_by_id = {r["id"]: r for r in (await r_repos.json())["repos"]}
    lab_port = repos_by_id["static-lab"]["lab_port"]
    assert isinstance(lab_port, int) and lab_port > 0
    assert repos_by_id["static-lab"]["ui_kind"] == "static"
    assert repos_by_id["static-lab"]["effective_ui_kind"] == "static"
    assert repos_by_id["static-lab"]["lab_url"] == f"http://127.0.0.1:{lab_port}/"
    assert repos_by_id["static-lab"]["terminal_url"] == "/term/static-lab"
    assert repos_by_id["static-lab"]["files_url"] == "/files/static-lab"

    r_lab_status = await client.get("/api/repos/static-lab/lab", headers=owner_hdrs)
    assert r_lab_status.status == 200
    lab_json = await r_lab_status.json()
    assert lab_json["configured_ui_kind"] == "static"
    assert lab_json["effective_ui_kind"] == "static"
    assert lab_json["hub_port"] == lab_port

    r_hub_js = await client.get("/hub.js")
    assert r_hub_js.status == 200
    js_text = await r_hub_js.text()
    assert f'"lab_port": {lab_port}' in js_text
    assert '"terminal_url": "/term/static-lab"' in js_text
    assert '"files_url": "/files/static-lab"' in js_text
    assert owner_token not in js_text
    assert str(tmp_path) not in js_text

    # Plant escaping symlinks inside worktree docs/
    wt = app[APP_WORKTREES].get_worktree_path("static-lab")
    (wt / "docs" / "escape_token.txt").symlink_to(auth.owner_token_path)
    (wt / "docs" / "escape_user.txt").symlink_to(user_repo / "README.md")
    (wt / "docs" / "escape_git.txt").symlink_to(wt / ".git")

    # Obtain an owner session cookie via /api/auth/login
    r_login = await client.post("/api/auth/login", json={"token": owner_token}, headers={"Origin": hub_origin})
    assert r_login.status == 200
    session_cookie_val = r_login.cookies[SESSION_COOKIE_NAME].value

    lab_base = f"http://127.0.0.1:{lab_port}"
    async with aiohttp.ClientSession(cookie_jar=aiohttp.DummyCookieJar()) as raw_http:
        # Unauthenticated -> 401 with mandatory CORP/COEP headers
        async with raw_http.get(f"{lab_base}/") as resp:
            assert resp.status == 401
            assert resp.headers["Cross-Origin-Resource-Policy"] == "cross-origin"
            assert resp.headers["Cross-Origin-Embedder-Policy"] == "credentialless"

        # DNS-rebinding Host validation on lab port -> 403
        async with raw_http.get(
            f"{lab_base}/",
            headers={"Host": f"evil.example:{lab_port}", "Authorization": f"Bearer {owner_token}"},
        ) as resp:
            assert resp.status == 403

        # Authenticated via cookie serves docs/index.html with CORP, COEP, and frame-ancestors
        async with raw_http.get(
            f"{lab_base}/",
            headers={"Cookie": f"{SESSION_COOKIE_NAME}={session_cookie_val}"},
        ) as resp:
            assert resp.status == 200
            assert "STATIC_INDEX_OK" in await resp.text()
            assert resp.headers["Cross-Origin-Resource-Policy"] == "cross-origin"
            assert resp.headers["Cross-Origin-Embedder-Policy"] == "credentialless"
            assert "X-Frame-Options" not in resp.headers
            csp = resp.headers["Content-Security-Policy"]
            assert "frame-ancestors 'self'" in csp
            assert f"http://127.0.0.1:{client.port}" in csp

        # Subdirectory index.html served cleanly
        async with raw_http.get(
            f"{lab_base}/sub/",
            headers={"Authorization": f"Bearer {owner_token}"},
        ) as resp:
            assert resp.status == 200
            assert "SUB_INDEX_OK" in await resp.text()

        # Spectator read allowed; spectator mutation blocked with 403
        async with raw_http.get(
            f"{lab_base}/app.js",
            headers={"Authorization": f"Bearer {spectator_token}"},
        ) as resp:
            assert resp.status == 200
            assert "static-js" in await resp.text()
        async with raw_http.post(
            f"{lab_base}/",
            headers={"Authorization": f"Bearer {spectator_token}", "Origin": lab_base},
        ) as resp:
            assert resp.status == 403

        # Traversal, .git, and symlink escapes blocked with 403
        for bad_path in (
            "/.git/HEAD",
            "/.git/config",
            "/%2e%2e/README.md",
            "/escape_token.txt",
            "/escape_user.txt",
            "/escape_git.txt",
        ):
            async with raw_http.get(
                URL(f"{lab_base}{bad_path}", encoded=True),
                headers={"Authorization": f"Bearer {owner_token}"},
            ) as resp:
                assert resp.status == 403, f"expected 403 for {bad_path}, got {resp.status}"
                body = await resp.text()
                assert owner_token not in body

        # Per-lab isolation: cannot read other-lab's files or terminal from static-lab's port
        async with raw_http.get(
            f"{lab_base}/files/other-lab",
            headers={"Authorization": f"Bearer {owner_token}"},
        ) as resp:
            assert resp.status == 404
        async with raw_http.get(
            f"{lab_base}/term/other-lab",
            headers={"Authorization": f"Bearer {owner_token}"},
        ) as resp:
            assert resp.status == 404

        # Same-repo /files/<id>, /term/<id>, and vendored xterm work on lab port
        async with raw_http.get(
            f"{lab_base}/files/static-lab",
            headers={"Authorization": f"Bearer {owner_token}"},
        ) as resp:
            assert resp.status == 200
        async with raw_http.get(
            f"{lab_base}/static/vendor/xterm/xterm.js",
            headers={"Authorization": f"Bearer {owner_token}"},
        ) as resp:
            assert resp.status == 200
            assert resp.headers["Cross-Origin-Resource-Policy"] == "cross-origin"


@pytest.mark.asyncio
async def test_command_lab_http_ws_proxy_header_stripping_and_idle_reaper(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    ws = tmp_path / "ws"
    ws.mkdir()
    upstream_port = _pick_free_port()
    init_temp_repo(
        ws,
        "cmd-lab",
        {
            "dummy_lab.py": DUMMY_LAB_SERVER_PY,
        },
    )
    reg_path = write_registry_file(
        tmp_path / "registry.json",
        [
            make_repo_spec(
                "cmd-lab",
                hub_port=8708,
                ui={
                    "kind": "command",
                    "hub_port": 8708,
                    "command": [sys.executable, "-B", "dummy_lab.py", str(upstream_port)],
                    "upstream_port": upstream_port,
                    "health_path": "/health",
                },
            )
        ],
    )
    data_dir = tmp_path / "hub-data"
    cfg = HubConfig(
        workspace_dir=ws,
        data_dir=data_dir,
        registry_path=reg_path,
        web_dir=tmp_path / "dist-web",
        spectators=True,
        watch_interval=60.0,
        start_watcher=False,
        lab_idle_timeout=0.5,
        lab_startup_timeout=10.0,
        bind_lab_ports=True,
        ephemeral_lab_ports=True,
    )
    app = create_app(cfg)
    auth = app[APP_AUTH]
    owner_token = auth.owner_token_path.read_text(encoding="ascii").strip()
    spectator_token = auth.spectator_token_path.read_text(encoding="ascii").strip()

    client = await aiohttp_client(app)
    hub_origin = f"http://{client.host}:{client.port}"
    owner_hdrs = {"Authorization": f"Bearer {owner_token}", "Origin": hub_origin}
    spec_hdrs = {"Authorization": f"Bearer {spectator_token}", "Origin": hub_origin}

    # Before first request: lazy process is not running yet
    st0 = await (await client.get("/api/repos/cmd-lab/lab", headers=owner_hdrs)).json()
    assert st0["configured_ui_kind"] == "command"
    assert st0["effective_ui_kind"] == "command"
    assert st0["running"] is False
    lab_port = st0["hub_port"]
    lab_base = f"http://127.0.0.1:{lab_port}"

    # Spectator cannot call /lab/start or /lab/stop
    assert (await client.post("/api/repos/cmd-lab/lab/start", headers=spec_hdrs)).status == 403
    assert (await client.post("/api/repos/cmd-lab/lab/stop", headers=spec_hdrs)).status == 403

    r_login = await client.post("/api/auth/login", json={"token": owner_token}, headers={"Origin": hub_origin})
    assert r_login.status == 200
    session_cookie_val = r_login.cookies[SESSION_COOKIE_NAME].value

    async with aiohttp.ClientSession(cookie_jar=aiohttp.DummyCookieJar()) as raw_http:
        # First GET lazily starts dummy_lab.py, health-checks it, and proxies response
        async with raw_http.get(
            f"{lab_base}/echo?k=1",
            headers={
                "Cookie": f"{SESSION_COOKIE_NAME}={session_cookie_val}",
                "Authorization": f"Bearer {owner_token}",
                "X-Custom": "hub-proxy-test",
            },
        ) as resp:
            assert resp.status == 200
            assert resp.headers["Cross-Origin-Resource-Policy"] == "cross-origin"
            assert resp.headers["Cross-Origin-Embedder-Policy"] == "credentialless"
            assert "X-Frame-Options" not in resp.headers
            csp = resp.headers["Content-Security-Policy"]
            assert "default-src 'self'" in csp
            assert "frame-ancestors 'none'" not in csp
            assert "frame-ancestors 'self'" in csp
            set_cookies = resp.headers.getall("Set-Cookie", [])
            assert all(SESSION_COOKIE_NAME not in sc for sc in set_cookies)
            assert any("lab_pref=1" in sc for sc in set_cookies)
            data = await resp.json()
            assert data["query"] == {"k": "1"}
            assert data["x_custom"] == "hub-proxy-test"
            # Neither session cookie nor Bearer token leaked to upstream!
            assert data["has_cookie"] is False
            assert data["has_authorization"] is False
            spawned_pid = int(data["pid"])

        # Lab log file was created under data_dir/logs/
        assert (data_dir / "logs" / "lab-cmd-lab.log").is_file()

        # Spectator mutation blocked (403)
        async with raw_http.post(
            f"{lab_base}/submit",
            json={"x": 1},
            headers={"Authorization": f"Bearer {spectator_token}", "Origin": lab_base},
        ) as resp:
            assert resp.status == 403

        # Cookie mutation without Origin or with wrong Origin blocked (403)
        async with raw_http.post(
            f"{lab_base}/submit",
            json={"x": 1},
            headers={"Cookie": f"{SESSION_COOKIE_NAME}={session_cookie_val}"},
        ) as resp:
            assert resp.status == 403
        async with raw_http.post(
            f"{lab_base}/submit",
            json={"x": 1},
            headers={
                "Cookie": f"{SESSION_COOKIE_NAME}={session_cookie_val}",
                "Origin": hub_origin,  # different port -> cross-origin!
            },
        ) as resp:
            assert resp.status == 403

        # Cookie mutation with exact same-origin lab Origin succeeds and strips credentials
        async with raw_http.post(
            f"{lab_base}/submit",
            json={"step": 42},
            headers={
                "Cookie": f"{SESSION_COOKIE_NAME}={session_cookie_val}",
                "Origin": lab_base,
            },
        ) as resp:
            assert resp.status == 200
            assert resp.headers["Cross-Origin-Resource-Policy"] == "cross-origin"
            assert resp.headers["Cross-Origin-Embedder-Policy"] == "credentialless"
            sub = await resp.json()
            assert sub["received"] == {"step": 42}
            assert sub["has_cookie"] is False
            assert sub["has_authorization"] is False

        # Cross-origin WS rejected with 403; cookie WS without Origin rejected with 403
        async with raw_http.get(
            f"{lab_base}/ws",
            headers={
                "Upgrade": "websocket",
                "Connection": "Upgrade",
                "Cookie": f"{SESSION_COOKIE_NAME}={session_cookie_val}",
                "Origin": "https://evil.example",
            },
        ) as resp:
            assert resp.status == 403
        async with raw_http.get(
            f"{lab_base}/ws",
            headers={
                "Upgrade": "websocket",
                "Connection": "Upgrade",
                "Cookie": f"{SESSION_COOKIE_NAME}={session_cookie_val}",
            },
        ) as resp:
            assert resp.status == 403

        # Same-origin WebSocket passthrough relays TEXT and BINARY cleanly without leaking credentials
        async with raw_http.ws_connect(
            f"ws://127.0.0.1:{lab_port}/ws",
            headers={
                "Cookie": f"{SESSION_COOKIE_NAME}={session_cookie_val}",
                "Origin": lab_base,
            },
        ) as ws_conn:
            hello = await asyncio.wait_for(ws_conn.receive_json(), timeout=5.0)
            assert hello["event"] == "ws_connected"
            assert hello["has_cookie"] is False
            assert hello["has_authorization"] is False

            await ws_conn.send_str("hello-ws-proxy")
            assert await asyncio.wait_for(ws_conn.receive_str(), timeout=5.0) == "echo:hello-ws-proxy"

            await ws_conn.send_bytes(b"\x01\x02\x03")
            assert await asyncio.wait_for(ws_conn.receive_bytes(), timeout=5.0) == b"bin:\x01\x02\x03"

    # Wait for idle reaper (idle_timeout=0.5s) to stop spawned process cleanly
    deadline = time.monotonic() + 5.0
    stopped = False
    while time.monotonic() < deadline:
        st_now = await (await client.get("/api/repos/cmd-lab/lab", headers=owner_hdrs)).json()
        if st_now["running"] is False:
            stopped = True
            break
        await asyncio.sleep(0.1)
    assert stopped is True
    assert st_now["effective_ui_kind"] == "command"
    assert st_now["fallback_reason"] is None

    # Confirm the OS process actually terminated (no zombie / orphan)
    with pytest.raises(ProcessLookupError):
        os.kill(spawned_pid, 0)

    # Explicit owner start and stop API endpoints work cleanly
    r_start = await client.post("/api/repos/cmd-lab/lab/start", headers=owner_hdrs)
    assert r_start.status == 200
    assert (await r_start.json())["running"] is True

    r_stop = await client.post("/api/repos/cmd-lab/lab/stop", headers=owner_hdrs)
    assert r_stop.status == 200
    assert (await r_stop.json())["running"] is False

    # Start again and verify hub shutdown (on_cleanup) terminates and reaps the running lab process cleanly
    r_start2 = await client.post("/api/repos/cmd-lab/lab/start", headers=owner_hdrs)
    assert r_start2.status == 200
    assert (await r_start2.json())["running"] is True
    async with aiohttp.ClientSession(cookie_jar=aiohttp.DummyCookieJar()) as raw_http:
        async with raw_http.get(
            f"{lab_base}/echo",
            headers={"Authorization": f"Bearer {owner_token}"},
        ) as resp:
            assert resp.status == 200
            cleanup_pid = int((await resp.json())["pid"])

    await client.close()
    with pytest.raises(ProcessLookupError):
        os.kill(cleanup_pid, 0)


@pytest.mark.asyncio
async def test_failing_command_lab_falls_back_to_cli_and_cli_flags(tmp_path: Path, aiohttp_client: Any) -> None:
    # Verify --lab-idle-timeout CLI parsing and validation
    cfg_default = parse_config(["--workspace", str(tmp_path), "--data-dir", str(tmp_path / "d")])
    assert cfg_default.lab_idle_timeout == 900.0
    assert cfg_default.bind_lab_ports is True
    cfg_custom = parse_config(
        ["--workspace", str(tmp_path), "--data-dir", str(tmp_path / "d"), "--lab-idle-timeout", "45.5"]
    )
    assert cfg_custom.lab_idle_timeout == 45.5
    for bad_val in ("0", "-5", "nan", "inf"):
        with pytest.raises(SystemExit):
            parse_config(["--lab-idle-timeout", bad_val])

    ws = tmp_path / "ws"
    ws.mkdir()
    init_temp_repo(ws, "broken-cmd", {"README.md": "# Broken Command Lab\n"})
    init_temp_repo(ws, "cli-only", {"README.md": "# CLI Only Lab\n"})
    unused_port = _pick_free_port()

    reg_path = write_registry_file(
        tmp_path / "registry.json",
        [
            make_repo_spec(
                "broken-cmd",
                hub_port=8708,
                ui={
                    "kind": "command",
                    "hub_port": 8708,
                    "command": [sys.executable, "-c", "import sys; sys.exit(2)"],
                    "upstream_port": unused_port,
                    "health_path": "/health",
                },
            ),
            make_repo_spec(
                "cli-only",
                hub_port=8709,
                ui={"kind": "cli", "hub_port": 8709},
            ),
        ],
    )
    cfg = HubConfig(
        workspace_dir=ws,
        data_dir=tmp_path / "hub-data",
        registry_path=reg_path,
        web_dir=tmp_path / "dist-web",
        spectators=True,
        watch_interval=60.0,
        start_watcher=False,
        lab_startup_timeout=2.0,
        bind_lab_ports=True,
        ephemeral_lab_ports=True,
    )
    app = create_app(cfg)
    auth = app[APP_AUTH]
    owner_token = auth.owner_token_path.read_text(encoding="ascii").strip()
    spectator_token = auth.spectator_token_path.read_text(encoding="ascii").strip()

    client = await aiohttp_client(app)
    owner_hdrs = {"Authorization": f"Bearer {owner_token}", "Origin": f"http://{client.host}:{client.port}"}

    broken_port = app[APP_LABS].get_bound_port("broken-cmd")
    cli_port = app[APP_LABS].get_bound_port("cli-only")

    async with aiohttp.ClientSession(cookie_jar=aiohttp.DummyCookieJar()) as raw_http:
        # Failing command falls back cleanly to CLI Workbench without hanging or 500
        async with raw_http.get(
            f"http://127.0.0.1:{broken_port}/",
            headers={"Authorization": f"Bearer {owner_token}"},
        ) as resp:
            assert resp.status == 200
            assert resp.headers["Cross-Origin-Resource-Policy"] == "cross-origin"
            assert resp.headers["Cross-Origin-Embedder-Policy"] == "credentialless"
            html_body = await resp.text()
            assert "CLI Workbench" in html_body
            assert "/term/broken-cmd" in html_body
            assert "/files/broken-cmd" in html_body

        # Native CLI repo serves owner terminal+files workbench, and spectator read-only workbench
        async with raw_http.get(
            f"http://127.0.0.1:{cli_port}/",
            headers={"Authorization": f"Bearer {owner_token}"},
        ) as resp:
            assert resp.status == 200
            body = await resp.text()
            assert "/term/cli-only" in body
            assert "/files/cli-only" in body

        async with raw_http.get(
            f"http://127.0.0.1:{cli_port}/",
            headers={"Authorization": f"Bearer {spectator_token}"},
        ) as resp:
            assert resp.status == 200
            body = await resp.text()
            assert "Owner Only" in body
            assert "/files/cli-only" in body

    st_broken = await (await client.get("/api/repos/broken-cmd/lab", headers=owner_hdrs)).json()
    assert st_broken["configured_ui_kind"] == "command"
    assert st_broken["effective_ui_kind"] == "cli"
    assert st_broken["running"] is False
    assert st_broken["fallback_reason"]
