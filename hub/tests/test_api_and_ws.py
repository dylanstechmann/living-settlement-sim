"""End-to-end HTTP, auth, Origin, static COOP/COEP, /hub.js, and WebSocket /api/events tests."""

from __future__ import annotations

import asyncio
import json
import logging
import os
import stat
import sys
from pathlib import Path
from typing import Any

import pytest

from hub.auth import SESSION_COOKIE_NAME
from hub.settlement_hub import APP_AUTH, APP_WORKTREES, HubConfig, configure_hub_logging, create_app
from hub.tests.conftest import commit_file, init_temp_repo, make_repo_spec, write_registry_file


def _setup_hub_config(
    tmp_path: Path,
    *,
    spectators: bool = False,
    push: bool = False,
    with_web_files: bool = True,
) -> tuple[HubConfig, Path, Path]:
    ws = tmp_path / "ws"
    ws.mkdir(parents=True, exist_ok=True)
    data_dir = tmp_path / "hub-data"
    web_dir = tmp_path / "dist-web"

    if with_web_files:
        web_dir.mkdir(parents=True, exist_ok=True)
        (web_dir / "index.html").write_text("<!doctype html><html><body>OK</body></html>\n", encoding="utf-8")
        (web_dir / "app.wasm").write_bytes(b"\x00asm\x01\x00\x00\x00")
        (web_dir / ".env").write_text("SHOULD_NOT_SERVE=1\n", encoding="utf-8")

    humanoid_repo = init_temp_repo(
        ws,
        "humanoid-robotics",
        {
            "robots/anthro-01/profile.json": json.dumps({"id": "anthro-01", "name": "Anthro-01"}),
            "robots/anthro-01/model/build-manifest.json": json.dumps({"total_bytes": 42, "files": {}}),
            "robots/anthro-01/policies/smoke_untrained.json": json.dumps({"task": "stand", "quality": "smoke"}),
            "shared.txt": "base\n",
        },
    )
    reg_path = write_registry_file(
        tmp_path / "registry.json",
        [
            make_repo_spec(
                "humanoid-robotics",
                hub_port=8701,
                zone_id="robot_workshop",
                feed_adapter="humanoid_robotics",
                actions=[
                    {
                        "id": "echo_msg",
                        "argv": [sys.executable, "-c", "import sys; print(sys.argv[1])", "{msg}"],
                        "params": {
                            "msg": {"type": "string", "required": False, "default": "hello", "pattern": "^[a-z0-9_-]{1,32}$"}
                        },
                        "timeout_sec": 30,
                    }
                ],
            )
        ],
    )
    cfg = HubConfig(
        workspace_dir=ws,
        data_dir=data_dir,
        registry_path=reg_path,
        web_dir=web_dir,
        spectators=spectators,
        push=push,
        watch_interval=60.0,
        start_watcher=False,
    )
    return cfg, humanoid_repo, data_dir


def _same_origin_for(client: Any) -> str:
    return f"http://{client.host}:{client.port}"


@pytest.mark.asyncio
async def test_auth_cookie_spectator_origin_and_token_secrecy(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, _repo, data_dir = _setup_hub_config(tmp_path, spectators=True)
    # Create an unserved secrets.json in data_dir to verify it is never served or exposed.
    data_dir.mkdir(parents=True, exist_ok=True)
    (data_dir / "secrets.json").write_text(json.dumps({"api_key": "top-secret-key-value"}), encoding="utf-8")

    app = create_app(cfg)
    auth = app[APP_AUTH]

    # Token files have strict 0600 permissions
    if os.name != "nt":
        assert stat.S_IMODE(auth.owner_token_path.stat().st_mode) == 0o600
        assert stat.S_IMODE(auth.spectator_token_path.stat().st_mode) == 0o600

    owner_token = auth.owner_token_path.read_text(encoding="ascii").strip()
    spectator_token = auth.spectator_token_path.read_text(encoding="ascii").strip()
    assert len(owner_token) >= 32
    assert len(spectator_token) >= 32
    assert owner_token != spectator_token

    # Verify logging redaction filter & hub.log never leak raw tokens
    fh = configure_hub_logging(data_dir, auth)
    try:
        logger = logging.getLogger("settlement_hub.test")
        logger.info("Owner token file: %s (mode 0600)", auth.owner_token_path)
        logger.info("Accidental echo test: %s %s", owner_token, spectator_token)
        fh.flush()
        log_text = (data_dir / "logs" / "hub.log").read_text(encoding="utf-8")
        assert owner_token not in log_text
        assert spectator_token not in log_text
        assert "[REDACTED]" in log_text
    finally:
        logging.getLogger("settlement_hub").removeHandler(fh)
        fh.close()

    client = await aiohttp_client(app)
    origin = _same_origin_for(client)

    # Public health & auth status
    r_health = await client.get("/api/health")
    assert r_health.status == 200
    assert (await r_health.json())["ok"] is True

    r_status = await client.get("/api/auth/status")
    assert r_status.status == 200
    st_json = await r_status.json()
    assert st_json["authenticated"] is False
    assert st_json["spectators_enabled"] is True

    # secrets.json never served via HTTP
    assert (await client.get("/secrets.json")).status == 404

    # Unauthenticated API & WS calls -> 401
    assert (await client.get("/api/repos")).status == 401
    assert (await client.get("/api/feeds")).status == 401
    assert (await client.get("/api/saves/slot1")).status == 401
    assert (await client.get("/api/events")).status == 401

    # Cross-origin login rejected with 403
    r_bad_origin_login = await client.post(
        "/api/auth/login",
        json={"token": owner_token},
        headers={"Origin": "https://evil.example"},
    )
    assert r_bad_origin_login.status == 403

    # Invalid token login -> 401
    r_bad_tok = await client.post(
        "/api/auth/login",
        json={"token": "not-a-valid-token"},
        headers={"Origin": origin},
    )
    assert r_bad_tok.status == 401

    # Valid owner login sets HttpOnly, SameSite=Strict, Path=/ cookie
    r_login = await client.post(
        "/api/auth/login",
        json={"token": owner_token},
        headers={"Origin": origin},
    )
    assert r_login.status == 200
    assert (await r_login.json()) == {"authenticated": True, "role": "owner"}
    set_cookie = r_login.headers.get("Set-Cookie", "")
    assert f"{SESSION_COOKIE_NAME}=" in set_cookie
    assert "HttpOnly" in set_cookie
    assert "SameSite=Strict" in set_cookie
    assert "Path=/" in set_cookie
    assert owner_token not in set_cookie

    # Cookie authenticates GET & PUT
    r_repos = await client.get("/api/repos")
    assert r_repos.status == 200
    assert len((await r_repos.json())["repos"]) == 1

    # Cross-origin mutation rejected with 403 even with valid session cookie or Bearer token
    for bad_origin in ("https://evil.example", "null", f"http://{client.host}:8701"):
        r_csrf = await client.put(
            "/api/saves/slot1",
            data=b'{"day":1}',
            headers={"Origin": bad_origin, "Authorization": f"Bearer {owner_token}"},
        )
        assert r_csrf.status == 403

    r_fetch_site = await client.put(
        "/api/saves/slot1",
        data=b'{"day":1}',
        headers={"Sec-Fetch-Site": "cross-site", "Authorization": f"Bearer {owner_token}"},
    )
    assert r_fetch_site.status == 403

    # Cross-origin WS upgrade rejected with 403
    r_ws_bad = await client.get(
        "/api/events",
        headers={"Origin": "https://evil.example", "Authorization": f"Bearer {owner_token}"},
    )
    assert r_ws_bad.status == 403

    # Logout invalidates cookie session
    r_logout = await client.post("/api/auth/logout", headers={"Origin": origin})
    assert r_logout.status == 200
    assert (await client.get("/api/repos")).status == 401

    # Spectator Bearer token: read-only allowed, ALL mutations return 403
    spec_hdr = {"Authorization": f"Bearer {spectator_token}", "Origin": origin}
    assert (await client.get("/api/repos", headers=spec_hdr)).status == 200
    assert (await client.get("/api/feeds", headers=spec_hdr)).status == 200
    assert (await client.put("/api/saves/slot1", data=b'{"day":1}', headers=spec_hdr)).status == 403
    assert (
        await client.post("/api/repos/humanoid-robotics/actions/echo_msg", json={"params": {}}, headers=spec_hdr)
    ).status == 403
    assert (
        await client.post("/api/repos/humanoid-robotics/commit-session", json={"summary": "nope"}, headers=spec_hdr)
    ).status == 403
    assert (await client.post("/api/repos/humanoid-robotics/merge", json={}, headers=spec_hdr)).status == 403


@pytest.mark.asyncio
async def test_spectator_token_rejected_when_spectators_disabled(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, _repo, data_dir = _setup_hub_config(tmp_path, spectators=False)
    data_dir.mkdir(parents=True, exist_ok=True)
    # Pre-seed a stale spectator.token file on disk; must NOT be accepted when --spectators is off.
    stale_spec = "stale_spectator_token_value_1234567890"
    (data_dir / "spectator.token").write_text(stale_spec + "\n", encoding="ascii")

    app = create_app(cfg)
    client = await aiohttp_client(app)
    r = await client.get("/api/repos", headers={"Authorization": f"Bearer {stale_spec}"})
    assert r.status == 401


@pytest.mark.asyncio
async def test_static_coop_coep_headers_fallback_and_hub_js(tmp_path: Path, aiohttp_client: Any) -> None:
    # 1) With exported web files
    cfg, _repo, _dd = _setup_hub_config(tmp_path / "with_web", with_web_files=True)
    app = create_app(cfg)
    owner_token = app[APP_AUTH].owner_token_path.read_text(encoding="ascii").strip()
    client = await aiohttp_client(app)

    r_idx = await client.get("/")
    assert r_idx.status == 200
    assert r_idx.headers["Cross-Origin-Opener-Policy"] == "same-origin"
    assert r_idx.headers["Cross-Origin-Embedder-Policy"] == "credentialless"
    assert r_idx.headers["Cross-Origin-Resource-Policy"] == "same-origin"

    r_wasm = await client.get("/app.wasm")
    assert r_wasm.status == 200
    assert r_wasm.headers["Content-Type"].startswith("application/wasm")
    assert r_wasm.headers["Cross-Origin-Embedder-Policy"] == "credentialless"

    # Dotfiles and path traversal blocked
    assert (await client.get("/.env")).status == 404
    assert (await client.get("/%2e%2e/hub-data/owner.token")).status == 404

    # /hub.js sets window.__SETTLEMENT_HUB__ with zero tokens and zero host paths
    r_js = await client.get("/hub.js")
    assert r_js.status == 200
    assert r_js.headers["Cross-Origin-Opener-Policy"] == "same-origin"
    assert r_js.headers["Cross-Origin-Embedder-Policy"] == "credentialless"
    assert r_js.headers["Cross-Origin-Resource-Policy"] == "same-origin"
    js_text = await r_js.text()
    assert "window.__SETTLEMENT_HUB__" in js_text
    assert '"apiBase": "/api"' in js_text
    assert '"wsPath": "/api/events"' in js_text
    assert "humanoid-robotics" in js_text
    assert owner_token not in js_text
    assert str(tmp_path) not in js_text

    # 2) Clean fallback HTML when dist/web does not exist yet
    cfg_missing, _repo2, _dd2 = _setup_hub_config(tmp_path / "no_web", with_web_files=False)
    app2 = create_app(cfg_missing)
    client2 = await aiohttp_client(app2)
    r_fb = await client2.get("/")
    assert r_fb.status == 200
    assert r_fb.headers["Cross-Origin-Opener-Policy"] == "same-origin"
    assert r_fb.headers["Cross-Origin-Embedder-Policy"] == "credentialless"
    assert r_fb.headers["Cross-Origin-Resource-Policy"] == "same-origin"
    assert "Living Settlement Hub" in (await r_fb.text())


@pytest.mark.asyncio
async def test_saves_actions_merge_and_websocket_events_end_to_end(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, humanoid_repo, _dd = _setup_hub_config(tmp_path, spectators=False, push=False)
    app = create_app(cfg)
    owner_token = app[APP_AUTH].owner_token_path.read_text(encoding="ascii").strip()
    client = await aiohttp_client(app)
    origin = _same_origin_for(client)
    hdrs = {"Authorization": f"Bearer {owner_token}", "Origin": origin}

    received: list[dict[str, Any]] = []

    async def _recv_until(target_type: str, ws: Any) -> dict[str, Any]:
        for existing in received:
            if existing["type"] == target_type:
                return existing
        for _ in range(15):
            msg = await asyncio.wait_for(ws.receive_json(), timeout=5.0)
            received.append(msg)
            if msg["type"] == target_type:
                return msg
        raise AssertionError(f"did not receive event {target_type!r}; got {[m['type'] for m in received]}")

    async with client.ws_connect("/api/events", headers=hdrs) as ws:
        hello = await asyncio.wait_for(ws.receive_json(), timeout=5.0)
        assert hello["type"] == "hub.hello"
        assert hello["role"] == "owner"
        assert len(hello["repos"]) == 1

        # 1) PUT /api/saves/<slot> -> save.updated WS event + versioned GET
        r_save1 = await client.put("/api/saves/colony_main", data=b'{"day":1,"power":99}', headers=hdrs)
        assert r_save1.status == 200
        s1 = await r_save1.json()
        assert s1["version"] == 1

        ev_save = await _recv_until("save.updated", ws)
        assert ev_save["slot"] == "colony_main" and ev_save["version"] == 1

        r_save2 = await client.put("/api/saves/colony_main", data=b'{"day":2,"power":95}', headers=hdrs)
        assert r_save2.status == 200
        assert (await r_save2.json())["version"] == 2
        assert (await (await client.get("/api/saves/colony_main?version=1", headers=hdrs)).json())["data"]["day"] == 1
        hist = await (await client.get("/api/saves/colony_main?history=1", headers=hdrs)).json()
        assert [v["version"] for v in hist["versions"]] == [2, 1]
        assert (await client.get("/api/saves/unknown_slot", headers=hdrs)).status == 404

        # 2) POST /api/repos/<id>/actions/<action_id> -> repo.action_completed + repo.updated
        received.clear()
        r_act = await client.post(
            "/api/repos/humanoid-robotics/actions/echo_msg",
            json={"params": {"msg": "ok_42"}},
            headers=hdrs,
        )
        assert r_act.status == 200
        act_body = await r_act.json()
        assert act_body["run"]["status"] == "succeeded"
        assert "ok_42" in act_body["stdout"]
        ev_act = await _recv_until("repo.action_completed", ws)
        assert ev_act["action_id"] == "echo_msg"
        await _recv_until("repo.updated", ws)

        # 3) POST /api/repos/<id>/merge -> repo.merged + repo.updated
        received.clear()
        r_merge = await client.post("/api/repos/humanoid-robotics/merge", json={"push": False}, headers=hdrs)
        assert r_merge.status == 200
        m_body = await r_merge.json()
        assert m_body["merged"] is True
        ev_merge = await _recv_until("repo.merged", ws)
        assert ev_merge["repo_id"] == "humanoid-robotics"

        # 4) User updates Anthro policy -> watcher sync -> anthro.model_updated over WS
        received.clear()
        commit_file(
            humanoid_repo,
            "robots/anthro-01/policies/walk_v1.json",
            json.dumps({"task": "walk", "quality": "demo"}),
            "add walk policy",
        )
        await app[APP_WORKTREES].poll_once(emit_events=True)
        ev_anthro = await _recv_until("anthro.model_updated", ws)
        assert ev_anthro["repo_id"] == "humanoid-robotics"
        assert len(ev_anthro["policies"]) == 2

        # 5) Rebase conflict -> repo.needs_attention over WS
        received.clear()
        wt = app[APP_WORKTREES].get_worktree_path("humanoid-robotics")
        commit_file(wt, "shared.txt", "sim conflict line\n", "sim edit")
        commit_file(humanoid_repo, "shared.txt", "user conflict line\n", "user edit")
        await app[APP_WORKTREES].poll_once(emit_events=True)
        ev_attn = await _recv_until("repo.needs_attention", ws)
        assert ev_attn["repo_id"] == "humanoid-robotics"
        assert ev_attn["reason"] == "rebase_conflict"


@pytest.mark.asyncio
async def test_http_endpoints_validation_commit_session_and_live_watcher(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    from hub.settlement_hub import parse_config
    from hub.storage import MAX_SAVE_BYTES

    # Verify CLI flag parsing defaults and --lan behavior
    cfg_default = parse_config(["--workspace", str(tmp_path), "--data-dir", str(tmp_path / "d")])
    assert cfg_default.host == "127.0.0.1"
    assert cfg_default.port == 8700
    assert cfg_default.spectators is False
    assert cfg_default.push is False
    assert cfg_default.watch_interval == 5.0

    cfg_lan = parse_config(["--workspace", str(tmp_path), "--data-dir", str(tmp_path / "d"), "--lan", "--spectators", "--push", "--watch-interval", "2.5"])
    assert cfg_lan.host == "0.0.0.0"
    assert cfg_lan.lan is True
    assert cfg_lan.spectators is True
    assert cfg_lan.push is True
    assert cfg_lan.watch_interval == 2.5

    cfg, humanoid_repo, _dd = _setup_hub_config(tmp_path / "live", spectators=False, push=False)
    live_cfg = HubConfig(
        workspace_dir=cfg.workspace_dir,
        data_dir=cfg.data_dir,
        registry_path=cfg.registry_path,
        web_dir=cfg.web_dir,
        watch_interval=0.05,
        start_watcher=True,
    )
    app = create_app(live_cfg)
    owner_token = app[APP_AUTH].owner_token_path.read_text(encoding="ascii").strip()
    client = await aiohttp_client(app)
    hdrs = {"Authorization": f"Bearer {owner_token}", "Origin": _same_origin_for(client)}

    # Repo & feed GET endpoints (200 and 404)
    assert (await client.get("/api/repos/humanoid-robotics", headers=hdrs)).status == 200
    assert (await client.get("/api/repos/humanoid-robotics/feed", headers=hdrs)).status == 200
    assert (await client.get("/api/repos/missing-id", headers=hdrs)).status == 404
    assert (await client.get("/api/repos/missing-id/feed", headers=hdrs)).status == 404

    # Save HTTP validation edge cases (400 invalid slot/json/version, 413 > 2 MiB)
    assert (await client.put("/api/saves/bad.slot", data=b"{}", headers=hdrs)).status == 400
    assert (await client.put("/api/saves/good_slot", data=b"{not-json", headers=hdrs)).status == 400
    assert (await client.put("/api/saves/good_slot", data=b"x" * (MAX_SAVE_BYTES + 10), headers=hdrs)).status == 413
    assert (await client.get("/api/saves/good_slot?version=abc", headers=hdrs)).status == 400
    assert (await client.get("/api/saves/good_slot?history=1", headers=hdrs)).status == 404

    # Commit-session HTTP endpoint (201 valid, 400 bad body, 404 unknown repo)
    assert (await client.post("/api/repos/humanoid-robotics/commit-session", json={"summary": ""}, headers=hdrs)).status == 400
    assert (await client.post("/api/repos/missing-id/commit-session", json={"summary": "ok"}, headers=hdrs)).status == 404
    r_sess = await client.post(
        "/api/repos/humanoid-robotics/commit-session",
        json={"summary": "Anthro twitch test", "notes": "Passed", "metrics": {"fps": 60}},
        headers=hdrs,
    )
    assert r_sess.status == 201
    sess_body = await r_sess.json()
    assert sess_body["session"]["summary"] == "Anthro twitch test"
    assert sess_body["repo"]["ahead"] == 1

    # Merge bad push flag -> 400
    assert (await client.post("/api/repos/humanoid-robotics/merge", json={"push": "yes"}, headers=hdrs)).status == 400

    # Background watcher loop automatically detects new user commit and broadcasts repo.updated over WS
    async with client.ws_connect("/api/events", headers=hdrs) as ws:
        hello = await asyncio.wait_for(ws.receive_json(), timeout=5.0)
        assert hello["type"] == "hub.hello"
        commit_file(humanoid_repo, "README_LIVE.md", "live update\n", "user live commit")
        got_update = False
        for _ in range(10):
            ev = await asyncio.wait_for(ws.receive_json(), timeout=5.0)
            if ev["type"] == "repo.updated" and ev["repo"]["ahead"] == 1 and ev["repo"]["behind"] == 0:
                got_update = True
                break
        assert got_update is True
