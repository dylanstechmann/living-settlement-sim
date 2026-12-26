"""Tests for vendored SHA-256 xterm.js assets, POSIX PTY terminal, and confined read-only file viewer."""

from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import os
import re
import shutil
import time
from pathlib import Path
from typing import Any

import pytest
from aiohttp import WSMsgType
from yarl import URL

from hub.json_guard import MAX_HUB_JSON_DEPTH
from hub.settlement_hub import (
    APP_AUTH,
    APP_TERMINALS,
    APP_WORKTREES,
    HubConfig,
    create_app,
)
from hub.terminal import (
    HAS_POSIX_PTY,
    MAX_INPUT_FRAME_BYTES,
    MAX_WS_FRAME_BYTES,
    VENDOR_MANIFEST_NAME,
    VENDOR_XTERM_DIR,
    _render_terminal_html,
    load_vendor_xterm_assets,
)
from hub.tests.conftest import init_temp_repo, make_repo_spec, write_registry_file


def _build_hub(
    tmp_path: Path,
    files: dict[str, str] | None = None,
    *,
    spectators: bool = True,
    posix_pty_enabled: bool | None = None,
) -> tuple[Any, Path, Path]:
    ws = tmp_path / "ws"
    ws.mkdir(parents=True, exist_ok=True)
    user_repo = init_temp_repo(
        ws,
        "demo-repo",
        files if files is not None else {"README.md": "# Demo Repo\n"},
    )
    reg_path = write_registry_file(
        tmp_path / "registry.json",
        [make_repo_spec("demo-repo", hub_port=8701, ui={"kind": "cli", "hub_port": 8701})],
    )
    data_dir = tmp_path / "hub-data"
    cfg = HubConfig(
        workspace_dir=ws,
        data_dir=data_dir,
        registry_path=reg_path,
        web_dir=tmp_path / "dist-web",
        spectators=spectators,
        watch_interval=60.0,
        start_watcher=False,
        posix_pty_enabled=posix_pty_enabled,
    )
    return create_app(cfg), user_repo, data_dir


@pytest.mark.asyncio
async def test_vendored_xterm_manifest_sha256_and_static_serving(tmp_path: Path, aiohttp_client: Any) -> None:
    manifest_path = VENDOR_XTERM_DIR / VENDOR_MANIFEST_NAME
    license_path = VENDOR_XTERM_DIR / "LICENSE"
    assert manifest_path.is_file()
    assert license_path.is_file()

    manifest = json.loads(manifest_path.read_text(encoding="ascii"))
    assert manifest["license"] == "MIT"
    assert "@xterm/xterm" in manifest["packages"]
    assert "@xterm/addon-fit" in manifest["packages"]

    for fname, meta in manifest["files"].items():
        fpath = VENDOR_XTERM_DIR / fname
        assert fpath.is_file()
        actual_sha = hashlib.sha256(fpath.read_bytes()).hexdigest()
        assert actual_sha == meta["sha256"]

    # Tampering fails closed
    tampered_dir = tmp_path / "tampered-xterm"
    shutil.copytree(VENDOR_XTERM_DIR, tampered_dir)
    (tampered_dir / "addon-fit.js").write_bytes((tampered_dir / "addon-fit.js").read_bytes() + b"\n// tampered")
    with pytest.raises(RuntimeError, match="SHA-256 mismatch"):
        load_vendor_xterm_assets(tampered_dir)

    app, _repo, _dd = _build_hub(tmp_path)
    client = await aiohttp_client(app)

    for fname, expected_ctype_prefix in (
        ("xterm.js", "text/javascript"),
        ("xterm.css", "text/css"),
        ("addon-fit.js", "text/javascript"),
        ("LICENSE", "text/plain"),
    ):
        resp = await client.get(f"/static/vendor/xterm/{fname}")
        assert resp.status == 200
        assert resp.headers["Cross-Origin-Resource-Policy"] == "cross-origin"
        assert resp.headers["Cross-Origin-Embedder-Policy"] == "credentialless"
        assert resp.headers["Content-Type"].startswith(expected_ctype_prefix)
        body = await resp.read()
        assert hashlib.sha256(body).hexdigest() == manifest["files"][fname]["sha256"]

    # Traversal and non-allowlisted files blocked (send literal %2e%2e via encoded URL)
    for bad in (
        "/static/vendor/xterm/VENDOR_MANIFEST.json",
        "/static/vendor/xterm/%2e%2e/registry.py",
        "/static/vendor/xterm/nonexistent.js",
    ):
        resp = await client.get(URL(bad, encoded=True))
        assert resp.status == 404


@pytest.mark.asyncio
async def test_terminal_auth_origin_and_posix_pty_isolation_and_cleanup(
    tmp_path: Path, aiohttp_client: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    sentinel_val = "SENTINEL_HOST_SECRET_987654"
    monkeypatch.setenv("HUB_TEST_SENTINEL_SECRET", sentinel_val)

    app, user_repo, _dd = _build_hub(tmp_path, spectators=True)
    auth = app[APP_AUTH]
    owner_token = auth.owner_token_path.read_text(encoding="ascii").strip()
    spectator_token = auth.spectator_token_path.read_text(encoding="ascii").strip()

    client = await aiohttp_client(app)
    origin = f"http://{client.host}:{client.port}"
    owner_hdrs = {"Authorization": f"Bearer {owner_token}", "Origin": origin}
    spec_hdrs = {"Authorization": f"Bearer {spectator_token}", "Origin": origin}

    # Auth and role checks on /term/<id>
    r_unauth = await client.get("/term/demo-repo")
    assert r_unauth.status == 401
    assert r_unauth.headers["Cross-Origin-Resource-Policy"] == "cross-origin"
    assert r_unauth.headers["Cross-Origin-Embedder-Policy"] == "credentialless"

    assert (await client.get("/term/demo-repo", headers=spec_hdrs)).status == 403
    assert (await client.get("/term/unknown-repo", headers=owner_hdrs)).status == 404

    r_page = await client.get("/term/demo-repo", headers=owner_hdrs)
    assert r_page.status == 200
    assert r_page.headers["Cross-Origin-Resource-Policy"] == "cross-origin"
    assert r_page.headers["Cross-Origin-Embedder-Policy"] == "credentialless"
    page_html = await r_page.text()
    assert "/static/vendor/xterm/xterm.css" in page_html
    assert "/static/vendor/xterm/xterm.js" in page_html
    assert "/static/vendor/xterm/addon-fit.js" in page_html
    assert "http://" not in page_html and "https://" not in page_html  # zero external CDN URLs

    # Auth and CSWSH checks on /term/<id>/ws
    assert (await client.get("/term/demo-repo/ws")).status == 401
    assert (await client.get("/term/demo-repo/ws", headers=spec_hdrs)).status == 403
    assert (
        await client.get(
            "/term/demo-repo/ws",
            headers={"Authorization": f"Bearer {owner_token}", "Origin": "https://evil.example"},
        )
    ).status == 403

    # Cookie WS without Origin rejected with 403
    r_login = await client.post("/api/auth/login", json={"token": owner_token}, headers={"Origin": origin})
    assert r_login.status == 200
    assert (await client.get("/term/demo-repo/ws")).status == 403

    if not HAS_POSIX_PTY:
        pytest.skip("POSIX PTY not available on this OS")

    wt_path = app[APP_WORKTREES].get_worktree_path("demo-repo")
    collected = ""
    async with client.ws_connect("/term/demo-repo/ws", headers={"Origin": origin}) as ws:
        await ws.send_str(json.dumps({"type": "resize", "cols": 100, "rows": 30}))
        await ws.send_str(
            json.dumps(
                {
                    "type": "input",
                    "data": 'echo HUB_PTY_""ECHO_42 && echo PTY_PID=$$ && pwd && env && echo PTY_DONE_""MARKER\n',
                }
            )
        )
        deadline = time.monotonic() + 8.0
        while time.monotonic() < deadline:
            remaining = max(0.1, deadline - time.monotonic())
            msg = await asyncio.wait_for(ws.receive(), timeout=remaining)
            if msg.type == WSMsgType.TEXT:
                collected += msg.data
                if "PTY_DONE_MARKER" in collected:
                    break
            elif msg.type in (WSMsgType.CLOSE, WSMsgType.CLOSING, WSMsgType.CLOSED, WSMsgType.ERROR):
                break

    assert "HUB_PTY_ECHO_42" in collected
    assert str(wt_path) in collected
    assert str(user_repo) not in collected
    assert owner_token not in collected
    assert sentinel_val not in collected
    assert "HUB_TEST_SENTINEL_SECRET" not in collected

    # Extract actual child shell PID (ignoring echoed command line `PTY_PID=$$`)
    pid_matches = re.findall(r"PTY_PID=(\d+)", collected)
    assert pid_matches, f"could not extract PTY PID from output: {collected!r}"
    child_pid = int(pid_matches[-1])

    # Confirm child shell terminates and is reaped cleanly after WS close
    deadline = time.monotonic() + 3.0
    reaped = False
    while time.monotonic() < deadline:
        try:
            os.kill(child_pid, 0)
        except ProcessLookupError:
            reaped = True
            break
        await asyncio.sleep(0.05)
    assert reaped is True
    assert app[APP_TERMINALS].active_count == 0


@pytest.mark.asyncio
async def test_terminal_non_posix_fallback(tmp_path: Path, aiohttp_client: Any) -> None:
    app, _repo, _dd = _build_hub(tmp_path, spectators=False, posix_pty_enabled=False)
    owner_token = app[APP_AUTH].owner_token_path.read_text(encoding="ascii").strip()
    client = await aiohttp_client(app)
    origin = f"http://{client.host}:{client.port}"
    owner_hdrs = {"Authorization": f"Bearer {owner_token}", "Origin": origin}

    r_page = await client.get("/term/demo-repo", headers=owner_hdrs)
    assert r_page.status == 200
    body = await r_page.text()
    assert "Linux, macOS, WSL2, or the dev container" in body
    assert "/files/demo-repo" in body

    r_http_ws = await client.get("/term/demo-repo/ws", headers=owner_hdrs)
    assert r_http_ws.status == 501
    err_json = await r_http_ws.json()
    assert err_json["error"] == "posix_pty_unavailable"
    assert err_json["files_url"] == "/files/demo-repo"

    async with client.ws_connect("/term/demo-repo/ws", headers=owner_hdrs) as ws:
        notice = await asyncio.wait_for(ws.receive_str(), timeout=5.0)
        assert "Linux, macOS, WSL2, or the dev container" in notice
        assert "/files/demo-repo" in notice
        close_msg = await asyncio.wait_for(ws.receive(), timeout=5.0)
        assert ws.close_code == 4000 or close_msg.data == 4000


@pytest.mark.asyncio
async def test_file_viewer_listing_preview_raw_xss_and_confinement(tmp_path: Path, aiohttp_client: Any) -> None:
    app, user_repo, data_dir = _build_hub(
        tmp_path,
        files={
            "README.md": "# Hello Worktree\nline 2\n",
            "xss.html": "<script>alert(1)</script><img src=x onerror=alert(2)>\n",
            "sub/nested.txt": "nested content\n",
        },
        spectators=True,
    )
    auth = app[APP_AUTH]
    owner_token = auth.owner_token_path.read_text(encoding="ascii").strip()
    spectator_token = auth.spectator_token_path.read_text(encoding="ascii").strip()

    client = await aiohttp_client(app)
    origin = f"http://{client.host}:{client.port}"
    owner_hdrs = {"Authorization": f"Bearer {owner_token}", "Origin": origin}
    spec_hdrs = {"Authorization": f"Bearer {spectator_token}", "Origin": origin}

    # Add binary, large preview (> 1 MiB), oversized raw (> 2 MiB), and escaping symlinks in worktree
    wt = app[APP_WORKTREES].get_worktree_path("demo-repo")
    (wt / "binary.bin").write_bytes(b"\x00\x01\x02\xff\xfeBIN")
    (wt / "big_preview.txt").write_bytes(b"A" * (1200 * 1024))
    (wt / "too_big_raw.bin").write_bytes(b"B" * (2200 * 1024))
    (wt / "link_owner_token").symlink_to(auth.owner_token_path)
    (wt / "link_user_checkout").symlink_to(user_repo / "README.md")
    (wt / "link_git").symlink_to(wt / ".git")
    (wt / "link_dir_escape").symlink_to(data_dir)

    # Unauthenticated -> 401 with mandatory CORP/COEP headers
    r_unauth = await client.get("/files/demo-repo")
    assert r_unauth.status == 401
    assert r_unauth.headers["Cross-Origin-Resource-Policy"] == "cross-origin"
    assert r_unauth.headers["Cross-Origin-Embedder-Policy"] == "credentialless"

    # Read-only HTTP methods enforced (POST -> 405)
    assert (await client.post("/files/demo-repo/README.md", headers=owner_hdrs)).status == 405

    # Spectator read-only directory listing works and hides .git & escaping symlinks
    r_dir_html = await client.get("/files/demo-repo", headers=spec_hdrs)
    assert r_dir_html.status == 200
    assert r_dir_html.headers["Cross-Origin-Resource-Policy"] == "cross-origin"
    assert r_dir_html.headers["Cross-Origin-Embedder-Policy"] == "credentialless"
    assert "frame-ancestors 'self'" in r_dir_html.headers["Content-Security-Policy"]
    dir_html = await r_dir_html.text()
    assert "README.md" in dir_html
    assert "sub/" in dir_html
    assert ".git" not in dir_html
    assert "link_owner_token" not in dir_html
    assert "link_user_checkout" not in dir_html
    assert "link_dir_escape" not in dir_html

    # JSON directory listing also excludes .git and escaping symlinks
    r_dir_json = await client.get("/files/demo-repo?format=json", headers=owner_hdrs)
    assert r_dir_json.status == 200
    names = [e["name"] for e in (await r_dir_json.json())["entries"]]
    assert "README.md" in names
    assert "sub" in names
    assert ".git" not in names
    assert "link_owner_token" not in names
    assert "link_user_checkout" not in names

    # HTML file preview escapes XSS payloads strictly
    r_xss = await client.get("/files/demo-repo/xss.html", headers=owner_hdrs)
    assert r_xss.status == 200
    assert "default-src 'none'" in r_xss.headers["Content-Security-Policy"]
    xss_html = await r_xss.text()
    assert "&lt;script&gt;alert(1)&lt;/script&gt;" in xss_html
    assert "<script>alert(1)</script>" not in xss_html

    # ?raw=1 sets text/plain, nosniff, sandbox CSP, CORP, COEP
    r_raw = await client.get("/files/demo-repo/xss.html?raw=1", headers=owner_hdrs)
    assert r_raw.status == 200
    assert r_raw.headers["Content-Type"].startswith("text/plain")
    assert r_raw.headers["X-Content-Type-Options"] == "nosniff"
    assert r_raw.headers["Content-Security-Policy"] == "default-src 'none'; sandbox"
    assert r_raw.headers["Cross-Origin-Resource-Policy"] == "cross-origin"
    assert r_raw.headers["Cross-Origin-Embedder-Policy"] == "credentialless"
    assert "<script>alert(1)</script>" in await r_raw.text()

    # Binary file HTML metadata summary + raw application/octet-stream
    r_bin_html = await client.get("/files/demo-repo/binary.bin", headers=owner_hdrs)
    assert r_bin_html.status == 200
    assert "Binary or non-UTF-8 file" in await r_bin_html.text()
    r_bin_raw = await client.get("/files/demo-repo/binary.bin?raw=1", headers=owner_hdrs)
    assert r_bin_raw.status == 200
    assert r_bin_raw.headers["Content-Type"] == "application/octet-stream"
    assert r_bin_raw.headers["X-Content-Type-Options"] == "nosniff"
    assert r_bin_raw.headers["Content-Security-Policy"] == "default-src 'none'; sandbox"

    # Large text (> 1 MiB) renders metadata summary in HTML, succeeds in ?raw=1; > 2 MiB raw -> 413
    r_big_html = await client.get("/files/demo-repo/big_preview.txt", headers=owner_hdrs)
    assert r_big_html.status == 200
    assert "inline preview limit" in await r_big_html.text()
    assert (await client.get("/files/demo-repo/big_preview.txt?raw=1", headers=owner_hdrs)).status == 200
    assert (await client.get("/files/demo-repo/too_big_raw.bin?raw=1", headers=owner_hdrs)).status == 413

    # Traversal, .git, backslash, and symlink escapes ALL blocked
    blocked_paths = (
        "/files/demo-repo/../owner.token",
        "/files/demo-repo/%2e%2e/owner.token",
        "/files/demo-repo/sub/%2e%2e/%2e%2e/owner.token",
        "/files/demo-repo/.git",
        "/files/demo-repo/.git/HEAD",
        "/files/demo-repo/.git/config",
        "/files/demo-repo/link_owner_token",
        "/files/demo-repo/link_owner_token?raw=1",
        "/files/demo-repo/link_user_checkout",
        "/files/demo-repo/link_git",
        "/files/demo-repo/link_dir_escape/owner.token",
        "/files/demo-repo/sub%5cnested.txt",
    )
    for path in blocked_paths:
        resp = await client.get(URL(path, encoded=True), headers=owner_hdrs)
        assert resp.status in (403, 404), f"expected 403/404 for {path}, got {resp.status}"
        text = await resp.text()
        assert owner_token not in text


@pytest.mark.asyncio
async def test_terminal_plain_text_session_limit_missing_repo_and_lab_port_ws(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    import aiohttp

    from hub.auth import SESSION_COOKIE_NAME
    from hub.settlement_hub import APP_LABS

    ws_dir = tmp_path / "ws"
    ws_dir.mkdir()
    init_temp_repo(ws_dir, "demo-repo", {"README.md": "# Demo\n"})
    # missing-repo is registered in registry.json but intentionally NOT present on disk
    reg_path = write_registry_file(
        tmp_path / "registry.json",
        [
            make_repo_spec("demo-repo", hub_port=8701, ui={"kind": "cli", "hub_port": 8701}),
            make_repo_spec("missing-repo", hub_port=8702, ui={"kind": "cli", "hub_port": 8702}),
        ],
    )
    cfg = HubConfig(
        workspace_dir=ws_dir,
        data_dir=tmp_path / "hub-data",
        registry_path=reg_path,
        web_dir=tmp_path / "dist-web",
        watch_interval=60.0,
        start_watcher=False,
        bind_lab_ports=True,
        ephemeral_lab_ports=True,
    )
    app = create_app(cfg)
    app[APP_TERMINALS].max_sessions = 1
    owner_token = app[APP_AUTH].owner_token_path.read_text(encoding="ascii").strip()

    client = await aiohttp_client(app)
    hub_origin = f"http://{client.host}:{client.port}"
    owner_hdrs = {"Authorization": f"Bearer {owner_token}", "Origin": hub_origin}

    # Missing repo returns clean 404 for files and 409 for terminal WS
    assert (await client.get("/files/missing-repo", headers=owner_hdrs)).status == 404
    assert (await client.get("/term/missing-repo/ws", headers=owner_hdrs)).status == 409

    if not HAS_POSIX_PTY:
        pytest.skip("POSIX PTY not available on this OS")

    r_login = await client.post("/api/auth/login", json={"token": owner_token}, headers={"Origin": hub_origin})
    assert r_login.status == 200
    cookie_val = r_login.cookies[SESSION_COOKIE_NAME].value

    lab_port = app[APP_LABS].get_bound_port("demo-repo")
    lab_origin = f"http://127.0.0.1:{lab_port}"

    async with aiohttp.ClientSession(cookie_jar=aiohttp.DummyCookieJar()) as raw_http:
        # Cross-origin WS (using hub_origin against lab_port) rejected with 403
        async with raw_http.get(
            f"{lab_origin}/term/demo-repo/ws",
            headers={
                "Upgrade": "websocket",
                "Connection": "Upgrade",
                "Cookie": f"{SESSION_COOKIE_NAME}={cookie_val}",
                "Origin": hub_origin,
            },
        ) as resp:
            assert resp.status == 403

        # Same-origin WS on dedicated lab port succeeds, handles plain-text frames, and enforces max_sessions=1
        async with raw_http.ws_connect(
            f"ws://127.0.0.1:{lab_port}/term/demo-repo/ws",
            headers={
                "Cookie": f"{SESSION_COOKIE_NAME}={cookie_val}",
                "Origin": lab_origin,
            },
        ) as ws_conn:
            # Second concurrent session hits max_sessions=1 -> 429
            async with raw_http.get(
                f"{lab_origin}/term/demo-repo/ws",
                headers={
                    "Cookie": f"{SESSION_COOKIE_NAME}={cookie_val}",
                    "Origin": lab_origin,
                },
            ) as resp_limit:
                assert resp_limit.status == 429

            # Send plain-text input frame (not JSON envelope)
            await ws_conn.send_str('echo PLAIN_""FRAME_OK\n')
            buf = ""
            deadline = time.monotonic() + 5.0
            while time.monotonic() < deadline:
                msg = await asyncio.wait_for(ws_conn.receive(), timeout=max(0.1, deadline - time.monotonic()))
                if msg.type == WSMsgType.TEXT:
                    buf += msg.data
                    if "PLAIN_FRAME_OK" in buf:
                        break
                elif msg.type in (WSMsgType.CLOSE, WSMsgType.CLOSING, WSMsgType.CLOSED, WSMsgType.ERROR):
                    break
            assert "PLAIN_FRAME_OK" in buf


@pytest.mark.asyncio
async def test_terminal_ws_drops_deeply_nested_json_without_crashing_pty(
    tmp_path: Path, aiohttp_client: Any, caplog: pytest.LogCaptureFixture
) -> None:
    if not HAS_POSIX_PTY:
        pytest.skip("POSIX PTY not available on this OS")

    app, _repo, _dd = _build_hub(tmp_path, spectators=False)
    owner_token = app[APP_AUTH].owner_token_path.read_text(encoding="ascii").strip()
    client = await aiohttp_client(app)
    origin = f"http://{client.host}:{client.port}"
    owner_hdrs = {"Authorization": f"Bearer {owner_token}", "Origin": origin}

    deep_65_dict = ('{"a":' * (MAX_HUB_JSON_DEPTH + 1)) + "1" + ("}" * (MAX_HUB_JSON_DEPTH + 1))
    deep_80 = '{"a":' + ("[" * 80) + ("]" * 80) + "}"
    deep_25000 = '{"a":' + ("[" * 25000) + ("]" * 25000) + "}"
    unclosed_25000 = '{"a":' + ("[" * 25000)
    deep_input_ctrl = (
        '{"type":"input","data":'
        + json.dumps('echo DEEP_CTRL_""LEAKED\n')
        + ',"nested":'
        + ("[" * MAX_HUB_JSON_DEPTH)
        + ("]" * MAX_HUB_JSON_DEPTH)
        + "}"
    )
    # Exact boundary depth == 64 (outer dict = 1 + 63 nested arrays = 64) succeeds as valid control input
    ok_depth_64_ctrl = (
        '{"type":"input","data":'
        + json.dumps('echo DEPTH64_""OK\n')
        + ',"nested":'
        + ("[" * (MAX_HUB_JSON_DEPTH - 1))
        + ("]" * (MAX_HUB_JSON_DEPTH - 1))
        + "}"
    )

    with caplog.at_level(logging.WARNING, logger="settlement_hub.terminal"):
        async with client.ws_connect("/term/demo-repo/ws", headers=owner_hdrs) as ws:
            # All depth > 64 frames (dicts, arrays, closed/unclosed, and {"type":"input"} envelopes)
            # must be dropped cleanly without terminating the PTY or flooding shell stdin.
            for bad_frame in (
                deep_65_dict,
                deep_80,
                deep_25000,
                unclosed_25000,
                deep_input_ctrl,
                deep_65_dict,
            ):
                await ws.send_str(bad_frame)

            await ws.send_str(ok_depth_64_ctrl)
            # Shallow non-JSON '{'-prefixed shell command MUST pass through to PTY stdin
            await ws.send_str('{ echo BRACE_""SHELL_OK; }\n')
            await ws.send_str(json.dumps({"type": "input", "data": 'echo WS_DEPTH_""SURVIVED\n'}))

            buf = ""
            deadline = time.monotonic() + 5.0
            while time.monotonic() < deadline:
                msg = await asyncio.wait_for(ws.receive(), timeout=max(0.1, deadline - time.monotonic()))
                if msg.type == WSMsgType.TEXT:
                    buf += msg.data
                    if "WS_DEPTH_SURVIVED" in buf and "DEPTH64_OK" in buf and "BRACE_SHELL_OK" in buf:
                        break
                elif msg.type in (WSMsgType.CLOSE, WSMsgType.CLOSING, WSMsgType.CLOSED, WSMsgType.ERROR):
                    break
            assert "DEPTH64_OK" in buf
            assert "BRACE_SHELL_OK" in buf
            assert "WS_DEPTH_SURVIVED" in buf
            assert "DEEP_CTRL_LEAKED" not in buf
            assert ("[" * 40) not in buf
            assert not ws.closed

    # Bounded, payload-free warning logs: 6 dropped frames produce exactly 3 warning lines and leak zero payload
    depth_warnings = [rec.getMessage() for rec in caplog.records if "Dropped deeply nested JSON frame" in rec.getMessage()]
    assert len(depth_warnings) == 3
    for wmsg in depth_warnings:
        assert "DEEP_CTRL" not in wmsg
        assert "[[[[" not in wmsg
        assert "demo-repo" in wmsg

    # Client-side terminal HTML chunks term.onData payloads so large pastes never exceed MAX_WS_FRAME_BYTES
    term_html = _render_terminal_html("demo-repo", "Demo Repo", posix_pty_enabled=True)
    assert "MAX_INPUT_CHUNK_CHARS" in term_html
    assert MAX_WS_FRAME_BYTES >= MAX_INPUT_FRAME_BYTES * 6 + 1024

    # Escape-heavy 64 KiB JSON control input (~192 KiB on wire) AND lone-surrogate JSON escape
    # both succeed cleanly inside MAX_WS_FRAME_BYTES without crashing handle_ws_loop() or the PTY.
    async with client.ws_connect("/term/demo-repo/ws", headers=owner_hdrs) as ws_esc:
        # 30,000 control characters expand to 180,000+ JSON bytes (well past 128 KiB, inside 385 KiB)
        esc_frame = json.dumps({"type": "input", "data": ("\x00" * 30000)})
        assert len(esc_frame.encode("utf-8")) > 180000
        await ws_esc.send_str(esc_frame)
        # Unpaired UTF-16 surrogate JSON escape must NOT raise UnicodeEncodeError or kill the PTY
        await ws_esc.send_str('{"type": "input", "data": "\\ud800\\n"}')
        await ws_esc.send_str(json.dumps({"type": "input", "data": 'echo ESC_FRAME_""OK\n'}))
        esc_buf = ""
        deadline = time.monotonic() + 5.0
        while time.monotonic() < deadline:
            msg = await asyncio.wait_for(ws_esc.receive(), timeout=max(0.1, deadline - time.monotonic()))
            if msg.type == WSMsgType.TEXT:
                esc_buf += msg.data
                if "ESC_FRAME_OK" in esc_buf:
                    break
            elif msg.type in (WSMsgType.CLOSE, WSMsgType.CLOSING, WSMsgType.CLOSED, WSMsgType.ERROR):
                break
        assert "ESC_FRAME_OK" in esc_buf
        assert not ws_esc.closed

    # Oversized frame exceeding MAX_WS_FRAME_BYTES is rejected by aiohttp's max_msg_size (1009 MESSAGE_TOO_BIG)
    # and logs a payload-free warning via handle_ws_loop's WSMsgType.ERROR branch.
    caplog.clear()
    with caplog.at_level(logging.WARNING, logger="settlement_hub.terminal"):
        async with client.ws_connect("/term/demo-repo/ws", headers=owner_hdrs) as ws_big:
            await ws_big.send_str("x" * (MAX_WS_FRAME_BYTES + 1024))
            close_code = None
            deadline = time.monotonic() + 5.0
            while time.monotonic() < deadline:
                msg = await asyncio.wait_for(ws_big.receive(), timeout=max(0.1, deadline - time.monotonic()))
                if msg.type == WSMsgType.CLOSE:
                    close_code = msg.data
                    break
                if msg.type in (WSMsgType.CLOSED, WSMsgType.ERROR):
                    close_code = ws_big.close_code
                    break
            assert close_code == 1009
        await asyncio.sleep(0.05)
    ws_err_logs = [rec.getMessage() for rec in caplog.records if "Terminal ws error for demo-repo" in rec.getMessage()]
    assert len(ws_err_logs) >= 1
    assert "xxxx" not in ws_err_logs[0]


def test_load_vendor_xterm_assets_enforces_loads_bounded(tmp_path: Path) -> None:
    from hub.terminal import VENDOR_MANIFEST_NAME

    deep_val = ('{"a":' * (MAX_HUB_JSON_DEPTH + 1)) + "1" + ("}" * (MAX_HUB_JSON_DEPTH + 1))
    bad_manifests = [
        ("depth", f'{{"schema":"living-settlement-hub/vendor-manifest/1","license":"MIT","files":{{}},"_x":{deep_val}}}'),
        ("nan", '{"schema":"living-settlement-hub/vendor-manifest/1","license":"MIT","files":{},"_x":NaN}'),
        ("inf", '{"schema":"living-settlement-hub/vendor-manifest/1","license":"MIT","files":{},"_x":Infinity}'),
        ("overflow", '{"schema":"living-settlement-hub/vendor-manifest/1","license":"MIT","files":{},"_x":1e309}'),
    ]
    for label, raw in bad_manifests:
        vdir = tmp_path / f"vendor-{label}"
        vdir.mkdir()
        (vdir / VENDOR_MANIFEST_NAME).write_text(raw, encoding="ascii")
        with pytest.raises(RuntimeError, match="Invalid vendored xterm manifest"):
            load_vendor_xterm_assets(vdir)

