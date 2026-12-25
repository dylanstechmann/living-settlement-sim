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
from aiohttp import WSMsgType

from hub.auth import MAX_SPECTATOR_SESSIONS, SESSION_COOKIE_NAME
from hub.json_guard import MAX_HUB_JSON_DEPTH
from hub.settlement_hub import (
    APP_AUTH,
    APP_WORKTREES,
    MAX_EVENTS_WS_FRAME_BYTES,
    EventBus,
    HubConfig,
    configure_hub_logging,
    create_app,
    teardown_hub_logging,
)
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
        (web_dir / "index.html").write_text(
            "<!doctype html><html><head><title>Sim</title></head><body>OK</body></html>\n",
            encoding="utf-8",
        )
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

    # Verify logging redaction filter & hub.log never leak raw tokens (including exc_text!)
    fh, flt = configure_hub_logging(data_dir, auth)
    try:
        logger = logging.getLogger("settlement_hub.test")
        logger.info("Owner token file: %s (mode 0600)", auth.owner_token_path)
        logger.info("Accidental echo test: %s %s", owner_token, spectator_token)
        try:
            raise RuntimeError(f"boom with {owner_token}")
        except RuntimeError:
            logger.exception("Caught error")
        fh.flush()
        log_text = (data_dir / "logs" / "hub.log").read_text(encoding="utf-8")
        assert owner_token not in log_text
        assert spectator_token not in log_text
        assert "[REDACTED]" in log_text
    finally:
        teardown_hub_logging(fh, flt)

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

    # Cookie authenticates GET
    r_repos = await client.get("/api/repos")
    assert r_repos.status == 200
    assert len((await r_repos.json())["repos"]) == 1

    # Cookie-authenticated mutations & WS MUST require Origin header (mitigates cross-port cookie sharing)
    assert (await client.put("/api/saves/cookie_no_origin", data=b'{"day":1}')).status == 403
    assert (await client.post("/api/auth/logout")).status == 403
    assert (await client.get("/api/events")).status == 403

    # Cookie-authenticated mutation & WS WITH exact same-origin Origin succeed
    assert (
        await client.put("/api/saves/cookie_with_origin", data=b'{"day":1}', headers={"Origin": origin})
    ).status == 200
    async with client.ws_connect("/api/events", headers={"Origin": origin}) as ws_cookie:
        hello_cookie = await asyncio.wait_for(ws_cookie.receive_json(), timeout=5.0)
        assert hello_cookie["type"] == "hub.hello"
        assert hello_cookie["role"] == "owner"

    # Bearer CLI mutation WITHOUT Origin succeeds
    assert (
        await client.put(
            "/api/saves/bearer_cli",
            data=b'{"day":1}',
            headers={"Authorization": f"Bearer {owner_token}"},
        )
    ).status == 200

    # Cross-origin mutation rejected with 403 even with valid session cookie or Bearer token
    for bad_origin in ("https://evil.example", "null", f"http://{client.host}:8701"):
        r_csrf = await client.put(
            "/api/saves/slot1",
            data=b'{"day":1}',
            headers={"Origin": bad_origin, "Authorization": f"Bearer {owner_token}"},
        )
        assert r_csrf.status == 403

    # Sec-Fetch-Site: cross-site AND Sec-Fetch-Site: none rejected on mutations & WS
    for bad_site in ("cross-site", "none", "same-site"):
        r_fs = await client.put(
            "/api/saves/slot1",
            data=b'{"day":1}',
            headers={"Sec-Fetch-Site": bad_site, "Origin": origin, "Authorization": f"Bearer {owner_token}"},
        )
        assert r_fs.status == 403
        r_fs_ws = await client.get(
            "/api/events",
            headers={"Sec-Fetch-Site": bad_site, "Origin": origin, "Authorization": f"Bearer {owner_token}"},
        )
        assert r_fs_ws.status == 403

    # Duplicate Origin headers rejected on mutations & WS
    dup_origin_hdrs = [("Origin", origin), ("Origin", origin), ("Authorization", f"Bearer {owner_token}")]
    assert (await client.put("/api/saves/slot1", data=b'{"day":1}', headers=dup_origin_hdrs)).status == 403
    assert (await client.get("/api/events", headers=dup_origin_hdrs)).status == 403

    # DNS-rebinding Host header validation when --lan is off (non-loopback host or wrong port -> 403)
    assert (
        await client.get("/api/health", headers={"Host": f"evil.example:{client.port}"})
    ).status == 403
    assert (
        await client.get("/api/health", headers={"Host": "127.0.0.1:8701"})
    ).status == 403

    # Cross-origin WS upgrade rejected with 403
    r_ws_bad = await client.get(
        "/api/events",
        headers={"Origin": "https://evil.example", "Authorization": f"Bearer {owner_token}"},
    )
    assert r_ws_bad.status == 403

    # Spectator session flood MUST NEVER evict an active owner session
    owner_sid = auth.create_session("owner")
    for _ in range(MAX_SPECTATOR_SESSIONS + 25):
        auth.create_session("spectator")
    assert auth.lookup_session(owner_sid) == "owner"

    # Logout with valid Origin invalidates cookie session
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
    idx_text = await r_idx.text()
    assert idx_text.count('<script src="/hub.js"></script>') == 1
    assert idx_text.index('<script src="/hub.js"></script>') < idx_text.index("</head>")

    # Serving /index.html explicitly also injects once without mutating file on disk
    r_idx2 = await client.get("/index.html")
    assert r_idx2.status == 200
    assert r_idx2.headers["Cross-Origin-Opener-Policy"] == "same-origin"
    assert r_idx2.headers["Cross-Origin-Embedder-Policy"] == "credentialless"
    assert (await r_idx2.text()).count('<script src="/hub.js"></script>') == 1
    assert "/hub.js" not in (cfg.web_dir / "index.html").read_text(encoding="utf-8")

    # Subdirectory HTML (e.g. st/index.html) is NOT injected with /hub.js
    (cfg.web_dir / "st").mkdir(parents=True, exist_ok=True)
    (cfg.web_dir / "st" / "index.html").write_text(
        "<!doctype html><html><head></head><body>ST</body></html>\n",
        encoding="utf-8",
    )
    r_sub = await client.get("/st/index.html")
    assert r_sub.status == 200
    assert "/hub.js" not in (await r_sub.text())

    # If root index.html already contains /hub.js, do not inject a duplicate tag
    (cfg.web_dir / "index.html").write_text(
        '<!doctype html><html><head><script src="/hub.js"></script></head><body>OK</body></html>\n',
        encoding="utf-8",
    )
    r_dup = await client.get("/")
    assert r_dup.status == 200
    assert (await r_dup.text()).count('<script src="/hub.js"></script>') == 1

    r_wasm = await client.get("/app.wasm")
    assert r_wasm.status == 200
    assert r_wasm.headers["Content-Type"].startswith("application/wasm")
    assert r_wasm.headers["Cross-Origin-Embedder-Policy"] == "credentialless"

    # Dotfiles, path traversal, and symlinks inside web_dir pointing into data_dir blocked (404)
    assert (await client.get("/.env")).status == 404
    assert (await client.get("/%2e%2e/hub-data/owner.token")).status == 404
    (cfg.data_dir / "secrets.json").write_text('{"secret":"nope"}\n', encoding="utf-8")
    (cfg.web_dir / "leak-token.txt").symlink_to(cfg.data_dir / "owner.token")
    (cfg.web_dir / "leak-secrets.json").symlink_to(cfg.data_dir / "secrets.json")
    assert (await client.get("/leak-token.txt")).status == 404
    assert (await client.get("/leak-secrets.json")).status == 404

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

    # Non-finite --watch-interval rejected
    for bad_wi in ("nan", "inf", "-1"):
        with pytest.raises(SystemExit):
            parse_config(["--watch-interval", bad_wi])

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

    # Save HTTP validation edge cases (400 invalid slot/json/NaN/overflow version, 413 > 2 MiB)
    assert (await client.put("/api/saves/bad.slot", data=b"{}", headers=hdrs)).status == 400
    assert (await client.put("/api/saves/good_slot", data=b"{not-json", headers=hdrs)).status == 400
    assert (await client.put("/api/saves/good_slot", data=b'{"x": NaN}', headers=hdrs)).status == 400
    assert (await client.put("/api/saves/good_slot", data=b'{"x": Infinity}', headers=hdrs)).status == 400
    assert (await client.put("/api/saves/good_slot", data=b"x" * (MAX_SAVE_BYTES + 10), headers=hdrs)).status == 413
    assert (await client.get("/api/saves/good_slot?version=abc", headers=hdrs)).status == 400
    assert (await client.get("/api/saves/good_slot?version=999999999999999999999999999999", headers=hdrs)).status == 400
    assert (await client.get("/api/saves/good_slot?history=1", headers=hdrs)).status == 404

    # Concurrent PUT /api/saves/<slot> yields strictly monotonic versions 1..N with zero errors
    n_conc = 10
    conc_resps = await asyncio.gather(
        *[
            client.put("/api/saves/conc_slot", data=json.dumps({"i": idx}).encode("utf-8"), headers=hdrs)
            for idx in range(n_conc)
        ]
    )
    assert all(r.status == 200 for r in conc_resps)
    conc_versions = sorted([(await r.json())["version"] for r in conc_resps])
    assert conc_versions == list(range(1, n_conc + 1))

    # Commit-session HTTP endpoint (201 valid, 400 bad body or NaN, 404 unknown repo)
    assert (await client.post("/api/repos/humanoid-robotics/commit-session", json={"summary": ""}, headers=hdrs)).status == 400
    assert (
        await client.post(
            "/api/repos/humanoid-robotics/commit-session",
            data=b'{"summary": "ok", "metrics": {"v": NaN}}',
            headers={**hdrs, "Content-Type": "application/json"},
        )
    ).status == 400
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


@pytest.mark.asyncio
async def test_event_bus_drops_stalled_ws_client_and_corrupt_token_regenerates(tmp_path: Path) -> None:
    from hub.auth import AuthManager

    class _FakeSlowWS:
        closed = False

        async def send_str(self, _msg: str) -> None:
            await asyncio.sleep(10)

        async def close(self, **_kwargs: Any) -> None:
            self.closed = True

    class _FakeGoodWS:
        closed = False

        def __init__(self) -> None:
            self.messages: list[str] = []

        async def send_str(self, msg: str) -> None:
            self.messages.append(msg)

    bus = EventBus(send_timeout=0.05)
    slow = _FakeSlowWS()
    good = _FakeGoodWS()
    bus.register(slow)  # type: ignore[arg-type]
    bus.register(good)  # type: ignore[arg-type]

    await bus.publish("repo.updated", {"repo_id": "demo"})
    assert slow.closed is True
    assert bus.client_count == 1
    assert len(good.messages) == 1

    # Corrupt non-ASCII token file regenerates cleanly without crashing
    dd = tmp_path / "corrupt-data"
    dd.mkdir()
    (dd / "owner.token").write_bytes(b"\xff\xfe\x00bad-token")
    mgr = AuthManager(dd)
    tok = mgr.owner_token_path.read_text(encoding="ascii").strip()
    assert len(tok) >= 32
    assert mgr.verify_raw_token(tok) == "owner"


@pytest.mark.asyncio
async def test_all_hub_json_endpoints_reject_deeply_nested_json_400(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    cfg, _hr, _dd = _setup_hub_config(tmp_path / "depth", spectators=False, push=False)
    app = create_app(cfg)
    owner_token = app[APP_AUTH].owner_token_path.read_text(encoding="ascii").strip()
    client = await aiohttp_client(app)
    hdrs = {
        "Authorization": f"Bearer {owner_token}",
        "Origin": _same_origin_for(client),
        "Content-Type": "application/json",
    }

    expected_detail = f"JSON nesting depth exceeds maximum ({MAX_HUB_JSON_DEPTH})"
    depth_64_dict_str = ('{"a":' * MAX_HUB_JSON_DEPTH) + "1" + ("}" * MAX_HUB_JSON_DEPTH)
    depth_65_arr_str = ("[" * (MAX_HUB_JSON_DEPTH + 1)) + ("]" * (MAX_HUB_JSON_DEPTH + 1))
    depth_65_dict_str = ('{"a":' * (MAX_HUB_JSON_DEPTH + 1)) + "1" + ("}" * (MAX_HUB_JSON_DEPTH + 1))
    depth_80_str = ("[" * 80) + ("]" * 80)
    depth_65_arr = depth_65_arr_str.encode("ascii")
    depth_65_dict = depth_65_dict_str.encode("ascii")
    depth_80 = depth_80_str.encode("ascii")
    depth_3500 = (("[" * 3500) + ("]" * 3500)).encode("ascii")
    depth_25000 = (("[" * 25000) + ("]" * 25000)).encode("ascii")
    unclosed_3500 = (b'{"a":' + (b"[" * 3500))
    unclosed_25000 = (b'{"a":' + (b"[" * 25000))

    async def _assert_depth_400(resp: Any, expected_error: str) -> None:
        assert resp.status == 400
        body = await resp.json()
        assert body["error"] == expected_error
        assert body.get("detail") == expected_detail

    # 1. POST /api/auth/login (8 KiB cap) -- arrays, dicts, unclosed, and object-wrapped valid token
    for payload in (
        depth_65_arr,
        depth_65_dict,
        depth_80,
        depth_3500,
        unclosed_3500,
        ('{"token":"' + owner_token + '","x":' + depth_64_dict_str + "}").encode("ascii"),
    ):
        r = await client.post("/api/auth/login", data=payload, headers={"Content-Type": "application/json"})
        await _assert_depth_400(r, "invalid_json")

    # 2. POST /api/repos/<id>/actions/<action_id> (64 KiB cap)
    # Asserting error == "invalid_json" ensures depth rejection triggers BEFORE downstream "invalid_params".
    for payload in (
        depth_65_arr,
        depth_65_dict,
        depth_80,
        depth_3500,
        unclosed_3500,
        ('{"params":{"msg":"ok"},"x":' + depth_64_dict_str + "}").encode("ascii"),
    ):
        r = await client.post("/api/repos/humanoid-robotics/actions/echo_msg", data=payload, headers=hdrs)
        await _assert_depth_400(r, "invalid_json")

    # 3. POST /api/repos/<id>/commit-session (256 KiB cap)
    for payload in (
        depth_65_arr,
        depth_65_dict,
        depth_80,
        depth_25000,
        unclosed_25000,
        ('{"summary":"ok","data":' + depth_64_dict_str + "}").encode("ascii"),
    ):
        r = await client.post("/api/repos/humanoid-robotics/commit-session", data=payload, headers=hdrs)
        await _assert_depth_400(r, "invalid_json")

    # 4. POST /api/repos/<id>/merge (8 KiB cap)
    for payload in (
        depth_65_arr,
        depth_65_dict,
        depth_80,
        depth_3500,
        unclosed_3500,
        ('{"push":false,"x":' + depth_64_dict_str + "}").encode("ascii"),
    ):
        r = await client.post("/api/repos/humanoid-robotics/merge", data=payload, headers=hdrs)
        await _assert_depth_400(r, "invalid_json")

    # 5. PUT /api/saves/<slot> & GET /api/saves/<slot> (2 MiB cap, async to_thread offload)
    # Exact boundary depth == 64 succeeds with 200; depth >= 65 fails with deterministic 400.
    r_ok64 = await client.put("/api/saves/slot_depth64", data=depth_64_dict_str.encode("ascii"), headers=hdrs)
    assert r_ok64.status == 200
    r_get64 = await client.get("/api/saves/slot_depth64", headers=hdrs)
    assert r_get64.status == 200
    assert (await r_get64.json())["version"] == 1
    r_hist64 = await client.get("/api/saves/slot_depth64?history=1", headers=hdrs)
    assert r_hist64.status == 200
    assert len((await r_hist64.json())["versions"]) == 1
    for payload in (
        depth_65_arr,
        depth_65_dict,
        depth_80,
        depth_25000,
        unclosed_25000,
        ('{"schema":"living-settlement-sim/save/7","x":' + depth_64_dict_str + "}").encode("ascii"),
    ):
        r = await client.put("/api/saves/slot_depth", data=payload, headers=hdrs)
        await _assert_depth_400(r, "invalid_save")

    # 6. GET /api/events WebSocket caps client frames at MAX_EVENTS_WS_FRAME_BYTES (1009 MESSAGE_TOO_BIG)
    #    and logs a payload-free warning on WSMsgType.ERROR.
    async with client.ws_connect("/api/events", headers=hdrs) as ws_ev:
        hello_msg = await asyncio.wait_for(ws_ev.receive(), timeout=5.0)
        assert hello_msg.type == WSMsgType.TEXT
        assert json.loads(hello_msg.data)["type"] == "hub.hello"
        await ws_ev.send_str("x" * (MAX_EVENTS_WS_FRAME_BYTES + 1024))
        close_code = None
        for _ in range(5):
            msg = await asyncio.wait_for(ws_ev.receive(), timeout=5.0)
            if msg.type == WSMsgType.CLOSE:
                close_code = msg.data
                break
            if msg.type in (WSMsgType.CLOSED, WSMsgType.ERROR):
                close_code = ws_ev.close_code
                break
        assert close_code == 1009


@pytest.mark.asyncio
async def test_rest_rejects_float_overflow_and_commit_session_enforces_serialized_cap(
    tmp_path: Path, aiohttp_client: Any, caplog: pytest.LogCaptureFixture
) -> None:
    cfg, _repo, _dd = _setup_hub_config(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    wt = app[APP_WORKTREES]
    client = await aiohttp_client(app)
    owner_token = auth.owner_token_path.read_text(encoding="ascii").strip()
    hdrs = {"Authorization": f"Bearer {owner_token}", "Content-Type": "application/json"}

    # 1. Float64 overflow literals (1e309 / -1e309) return 400 (never 500) across REST endpoints
    for raw_overflow in (b'{"token":"x","n":1e309}', b'{"token":"x","n":-1e309}'):
        r_login = await client.post("/api/auth/login", data=raw_overflow, headers={"Content-Type": "application/json"})
        assert r_login.status == 400
        assert (await r_login.json())["error"] == "invalid_json"

        r_save = await client.put("/api/saves/slot_inf", data=raw_overflow, headers=hdrs)
        assert r_save.status == 400
        assert (await r_save.json())["error"] == "invalid_save"

        r_sess = await client.post(
            "/api/repos/humanoid-robotics/commit-session",
            data=b'{"summary":"ok","metrics":{"x":1e309}}',
            headers=hdrs,
        )
        assert r_sess.status == 400
        assert (await r_sess.json())["error"] == "invalid_json"

    # 2. Compact <256 KiB session JSON whose pretty-printed ASCII expansion exceeds MAX_FEED_META_BYTES (512 KiB)
    #    must fail closed with 413 payload_too_large and leave zero uncommitted session files.
    compact_expand = json.dumps(
        {"summary": "expanding session", "data": {"arr": [1] * 80000}},
        separators=(",", ":"),
    ).encode("ascii")
    assert len(compact_expand) < 256 * 1024
    r_expand = await client.post(
        "/api/repos/humanoid-robotics/commit-session",
        data=compact_expand,
        headers=hdrs,
    )
    assert r_expand.status == 413
    assert (await r_expand.json())["error"] == "payload_too_large"
    wt_path = wt.get_worktree_path("humanoid-robotics")
    sessions_dir = wt_path / "settlement-sim" / "sessions"
    assert not sessions_dir.exists() or list(sessions_dir.glob("*.json")) == []

    # 3. Valid session within 512 KiB serialized cap returns 201 AND appears in live feed recent_sessions
    r_ok = await client.post(
        "/api/repos/humanoid-robotics/commit-session",
        json={"summary": "bounded session ok", "data": {"items": [1, 2, 3]}},
        headers={"Authorization": f"Bearer {owner_token}"},
    )
    assert r_ok.status == 201
    created_sid = (await r_ok.json())["session"]["session_id"]
    r_feed = await client.get("/api/repos/humanoid-robotics/feed", headers={"Authorization": f"Bearer {owner_token}"})
    assert r_feed.status == 200
    feed_body = await r_feed.json()
    assert any(s["session_id"] == created_sid for s in feed_body["recent_sessions"])

    # 4. Oversized /api/events frame logs a payload-free WSMsgType.ERROR warning
    caplog.clear()
    with caplog.at_level(logging.WARNING, logger="settlement_hub"):
        async with client.ws_connect("/api/events", headers={"Authorization": f"Bearer {owner_token}"}) as ws_ev:
            _ = await asyncio.wait_for(ws_ev.receive(), timeout=5.0)
            await ws_ev.send_str("z" * (MAX_EVENTS_WS_FRAME_BYTES + 1024))
            for _ in range(5):
                msg = await asyncio.wait_for(ws_ev.receive(), timeout=5.0)
                if msg.type in (WSMsgType.CLOSE, WSMsgType.CLOSED, WSMsgType.ERROR):
                    break
        await asyncio.sleep(0.05)
    ev_err_logs = [rec.getMessage() for rec in caplog.records if "Events ws error for role=owner" in rec.getMessage()]
    assert len(ev_err_logs) >= 1
    assert "zzzz" not in ev_err_logs[0]
