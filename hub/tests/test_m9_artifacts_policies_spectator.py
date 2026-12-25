"""Milestone 9 Task 3 tests: Game-to-Repo artifacts, Anthro RL policy discovery, and opt-in /spectator gallery."""

from __future__ import annotations

import base64
import hashlib
import json
import os
import struct
import sys
from pathlib import Path
from typing import Any

import pytest

from hub.json_guard import MAX_HUB_JSON_DEPTH
from hub.settlement_hub import APP_AUTH, APP_STORAGE, APP_WORKTREES, HubConfig, create_app
from hub.tests.conftest import git_run, init_temp_repo, make_repo_spec, write_registry_file


def _make_valid_anthro_policy_json(
    *,
    quality: str = "rtx3080_trained",
    training_steps: int = 250000,
    task: str = "stand_balance",
    obs_dim: int = 1515,
    action_dim: int = 416,
    physics_xml_sha256: str = "",
) -> str:
    """Build a minimal valid humanoid-robotics/anthro-policy/1 JSON (2-layer 1515 -> 4 -> 416)."""
    hidden = 4
    w1 = base64.b64encode(struct.pack("<%df" % (hidden * obs_dim), *([0.0] * (hidden * obs_dim)))).decode("ascii")
    b1 = base64.b64encode(struct.pack("<%df" % hidden, *([0.0] * hidden))).decode("ascii")
    w2 = base64.b64encode(struct.pack("<%df" % (action_dim * hidden), *([0.0] * (action_dim * hidden)))).decode("ascii")
    b2 = base64.b64encode(struct.pack("<%df" % action_dim, *([0.0] * action_dim))).decode("ascii")
    doc: dict[str, Any] = {
        "schema": "humanoid-robotics/anthro-policy/1",
        "robot_id": "anthro-01",
        "task": task,
        "quality": quality,
        "training_steps": training_steps,
        "obs_dim": obs_dim,
        "action_dim": action_dim,
        "obs_mean": [0.0] * obs_dim,
        "obs_std": [1.0] * obs_dim,
        "action_squash": "clip_0_1",
        "layers": [
            {"in_dim": obs_dim, "out_dim": hidden, "activation": "tanh", "weight_f32_b64": w1, "bias_f32_b64": b1},
            {"in_dim": hidden, "out_dim": action_dim, "activation": "linear", "weight_f32_b64": w2, "bias_f32_b64": b2},
        ],
        "simulation_only": True,
    }
    if physics_xml_sha256:
        doc["physics_xml_sha256"] = physics_xml_sha256
    return json.dumps(doc, sort_keys=True, ensure_ascii=True)


def _setup_m9_hub(
    tmp_path: Path,
    *,
    spectators: bool = False,
    extra_humanoid_files: dict[str, str] | None = None,
) -> tuple[HubConfig, Path, Path, Path]:
    ws = tmp_path / "ws"
    ws.mkdir(parents=True, exist_ok=True)
    data_dir = tmp_path / "hub-data"
    web_dir = tmp_path / "dist-web"
    web_dir.mkdir(parents=True, exist_ok=True)
    (web_dir / "index.html").write_text("<!doctype html><html><body>OK</body></html>\n", encoding="utf-8")

    hr_files: dict[str, str] = {
        "robots/anthro-01/profile.json": json.dumps({"id": "anthro-01", "name": "Anthro-01"}),
        "robots/anthro-01/model/build-manifest.json": json.dumps({"total_bytes": 42, "files": {}}),
        "robots/anthro-01/policies/smoke_untrained.json": _make_valid_anthro_policy_json(
            quality="smoke_untrained", training_steps=2000, task="stand_balance"
        ),
        "README.md": "# humanoid-robotics\n",
    }
    if extra_humanoid_files:
        hr_files.update(extra_humanoid_files)

    humanoid_repo = init_temp_repo(ws, "humanoid-robotics", hr_files)
    bioprint_repo = init_temp_repo(ws, "bioprinting-workbench", {"README.md": "# bioprinting\n"})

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
                        "id": "echo_ok",
                        "argv": [sys.executable, "-c", "print('ok')"],
                        "params": {},
                        "timeout_sec": 20,
                    }
                ],
            ),
            make_repo_spec(
                "bioprinting-workbench",
                hub_port=8703,
                zone_id="bioprinting_lab",
                feed_adapter="generic",
            ),
        ],
    )
    cfg = HubConfig(
        workspace_dir=ws,
        data_dir=data_dir,
        registry_path=reg_path,
        web_dir=web_dir,
        spectators=spectators,
        push=False,
        watch_interval=60.0,
        start_watcher=False,
    )
    return cfg, humanoid_repo, bioprint_repo, data_dir


def _same_origin_for(client: Any) -> str:
    return f"http://{client.host}:{client.port}"


def _owner_token(auth: Any) -> str:
    return auth.owner_token_path.read_text(encoding="utf-8").strip()


def _spectator_token(auth: Any) -> str:
    assert auth.spectator_token_path is not None
    return auth.spectator_token_path.read_text(encoding="utf-8").strip()


@pytest.mark.asyncio
async def test_artifact_owner_write_and_auto_commit_on_live_branch(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, _hr_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    wt_mgr = app[APP_WORKTREES]
    client = await aiohttp_client(app)

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    payload_text = json.dumps({"run_id": "exp-0001", "score": 94.2}, sort_keys=True)
    resp = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers=headers,
        json={
            "filename": "exp-0001_atlas.json",
            "content": payload_text,
            "auto_commit": True,
            "commit_message": "settlement-sim: record exp-0001_atlas",
        },
    )
    assert resp.status == 200
    body = await resp.json()
    assert body["ok"] is True
    assert body["repo_id"] == "humanoid-robotics"
    assert body["relpath"] == "experiments/settlement_artifacts/exp-0001_atlas.json"
    assert body["sha256"] == hashlib.sha256(payload_text.encode("utf-8")).hexdigest()
    assert body["bytes"] == len(payload_text.encode("utf-8"))
    assert body["committed"] is True
    assert isinstance(body["commit_sha"], str) and len(body["commit_sha"]) == 40

    wt_path = wt_mgr.get_worktree_path("humanoid-robotics")
    saved_file = wt_path / "experiments" / "settlement_artifacts" / "exp-0001_atlas.json"
    assert saved_file.is_file()
    assert saved_file.read_text(encoding="utf-8") == payload_text
    assert git_run(wt_path, "rev-parse", "--abbrev-ref", "HEAD").stdout.strip() == "settlement-sim/live"
    committed_files = git_run(wt_path, "diff-tree", "--no-commit-id", "--name-only", "-r", "HEAD").stdout.splitlines()
    assert committed_files == ["experiments/settlement_artifacts/exp-0001_atlas.json"]


@pytest.mark.asyncio
async def test_artifact_leaves_user_checkout_untouched(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, humanoid_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    user_head_before = git_run(humanoid_repo, "rev-parse", "HEAD").stdout.strip()
    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    resp = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers=headers,
        json={"filename": "exp-0002_isolation.json", "content": '{"isolated": true}', "auto_commit": True},
    )
    assert resp.status == 200
    assert git_run(humanoid_repo, "rev-parse", "HEAD").stdout.strip() == user_head_before
    assert git_run(humanoid_repo, "status", "--porcelain").stdout.strip() == ""
    assert not (humanoid_repo / "experiments").exists()


@pytest.mark.asyncio
async def test_artifact_broadcasts_ws_event(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, _hr_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    ws = await client.ws_connect("/api/events", headers=headers)
    hello = await ws.receive_json(timeout=5.0)
    assert hello["type"] == "hub.hello"

    resp = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers=headers,
        json={"filename": "ws_check.json", "content": '{"event": "ok"}', "auto_commit": True},
    )
    assert resp.status == 200

    seen_ev = None
    for _ in range(5):
        ev = await ws.receive_json(timeout=5.0)
        if ev.get("type") == "repo.artifact_saved":
            seen_ev = ev
            break
    assert seen_ev is not None
    assert seen_ev["repo_id"] == "humanoid-robotics"
    assert seen_ev["relpath"] == "experiments/settlement_artifacts/ws_check.json"
    assert seen_ev["committed"] is True
    await ws.close()


@pytest.mark.asyncio
async def test_artifact_recommit_identical_bytes_is_noop(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, _hr_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    payload = '{"stable": 1}'
    r1 = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers=headers,
        json={"filename": "same.json", "content": payload, "auto_commit": True},
    )
    assert r1.status == 200
    b1 = await r1.json()
    assert b1["committed"] is True

    r2 = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers=headers,
        json={"filename": "same.json", "content": payload, "auto_commit": True},
    )
    assert r2.status == 200
    b2 = await r2.json()
    assert b2["ok"] is True
    assert b2["committed"] is False
    assert b2["commit_sha"] == b1["commit_sha"]


@pytest.mark.asyncio
async def test_artifact_markdown_without_auto_commit(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, _hr_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    wt_mgr = app[APP_WORKTREES]
    client = await aiohttp_client(app)

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    resp = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers=headers,
        json={"filename": "notes_day01.md", "content": "# Notes\nPlain markdown.\n", "auto_commit": False},
    )
    assert resp.status == 200
    body = await resp.json()
    assert body["ok"] is True
    assert body["committed"] is False
    assert body["commit_sha"] is None
    wt_path = wt_mgr.get_worktree_path("humanoid-robotics")
    assert (wt_path / "experiments" / "settlement_artifacts" / "notes_day01.md").is_file()


@pytest.mark.asyncio
async def test_artifact_rejects_unauthenticated_401(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, _hr_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    client = await aiohttp_client(app)

    resp = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers={"Origin": _same_origin_for(client)},
        json={"filename": "ok.json", "content": "{}"},
    )
    assert resp.status == 401


@pytest.mark.asyncio
async def test_artifact_rejects_spectator_403(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, _hr_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path, spectators=True)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    resp = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers={"Authorization": f"Bearer {_spectator_token(auth)}", "Origin": _same_origin_for(client)},
        json={"filename": "ok.json", "content": "{}"},
    )
    assert resp.status == 403


@pytest.mark.asyncio
async def test_artifact_rejects_bad_origin_403(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, _hr_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    resp = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers={"Authorization": f"Bearer {_owner_token(auth)}", "Origin": "https://evil.example"},
        json={"filename": "ok.json", "content": "{}"},
    )
    assert resp.status == 403


@pytest.mark.asyncio
async def test_artifact_rejects_unknown_repo_404(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, _hr_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    resp = await client.post(
        "/api/repos/does-not-exist/artifacts",
        headers={"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)},
        json={"filename": "ok.json", "content": "{}"},
    )
    assert resp.status == 404


@pytest.mark.asyncio
async def test_artifact_rejects_traversal_and_invalid_filenames_400(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, _hr_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    bad_names = [
        "../x.json",
        "a/b.json",
        "a\\b.json",
        ".hidden.json",
        "bad.py",
        "exp..1.json",
        "-leading.json",
        "",
        "a" * 97 + ".json",
        "space name.json",
    ]
    for bad in bad_names:
        resp = await client.post(
            "/api/repos/humanoid-robotics/artifacts",
            headers=headers,
            json={"filename": bad, "content": "{}"},
        )
        assert resp.status == 400, f"expected 400 for {bad!r}, got {resp.status}"


@pytest.mark.asyncio
async def test_artifact_rejects_invalid_json_and_nan_400(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, _hr_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    r_broken = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers=headers,
        json={"filename": "broken.json", "content": "{not valid json"},
    )
    assert r_broken.status == 400

    r_nan = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers=headers,
        json={"filename": "nan_bad.json", "content": '{"x": NaN}'},
    )
    assert r_nan.status == 400


@pytest.mark.asyncio
async def test_artifact_rejects_oversize_over_1mib_413(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, _hr_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    oversize_md = "x" * (1048576 + 1)
    resp = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers=headers,
        json={"filename": "huge.md", "content": oversize_md},
    )
    assert resp.status == 413


@pytest.mark.asyncio
async def test_artifact_rejects_symlink_escape_400(tmp_path: Path, aiohttp_client: Any) -> None:
    if os.name == "nt":
        pytest.skip("POSIX symlink test")
    cfg, _hr_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    wt_mgr = app[APP_WORKTREES]
    client = await aiohttp_client(app)

    wt_path = wt_mgr.get_worktree_path("humanoid-robotics")
    runs_dir = wt_path / "experiments" / "settlement_artifacts"
    runs_dir.mkdir(parents=True, exist_ok=True)
    outside_file = tmp_path / "outside_target.json"
    outside_file.write_text('{"safe": true}\n', encoding="utf-8")
    (runs_dir / "sym_escape.json").symlink_to(outside_file)

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    resp = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers=headers,
        json={"filename": "sym_escape.json", "content": '{"hacked": true}'},
    )
    assert resp.status == 400
    assert outside_file.read_text(encoding="utf-8") == '{"safe": true}\n'


@pytest.mark.asyncio
async def test_artifact_respects_git_256_stale_worktree_guard_409(tmp_path: Path, aiohttp_client: Any) -> None:
    ws = tmp_path / "ws"
    ws.mkdir(parents=True, exist_ok=True)
    repo = init_temp_repo(ws, "bioprinting-workbench", {"README.md": "# bp\n"})

    foreign_admin = repo / ".git" / "worktrees" / "win-checklist-wt"
    foreign_admin.mkdir(parents=True, exist_ok=True)
    head_sha = git_run(repo, "rev-parse", "HEAD").stdout.strip()
    (foreign_admin / "gitdir").write_text("C:/Users/example/worktrees/win-checklist/.git\n", encoding="utf-8")
    (foreign_admin / "HEAD").write_text(f"{head_sha}\n", encoding="utf-8")
    (foreign_admin / "commondir").write_text("../..\n", encoding="utf-8")

    reg_path = write_registry_file(
        tmp_path / "registry.json",
        [make_repo_spec("bioprinting-workbench", hub_port=8703, zone_id="bioprinting_lab")],
    )
    cfg = HubConfig(
        workspace_dir=ws,
        data_dir=tmp_path / "hub-data",
        registry_path=reg_path,
        web_dir=tmp_path / "dist-web",
        spectators=False,
        start_watcher=False,
    )
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    resp = await client.post(
        "/api/repos/bioprinting-workbench/artifacts",
        headers=headers,
        json={"filename": "bioprint_01.json", "content": '{"ok": true}', "auto_commit": True},
    )
    assert resp.status == 409
    assert (await resp.json())["error"] == "repo_unavailable"
    assert (foreign_admin / "gitdir").is_file()


@pytest.mark.asyncio
async def test_anthro_policies_discovers_policies_and_rl_runs_up_to_depth_3(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    sha_hex = "a" * 64
    rtx_policy = _make_valid_anthro_policy_json(
        quality="rtx3080_ppo_v2",
        training_steps=500000,
        task="stand_and_step",
        physics_xml_sha256=sha_hex,
    )
    nested_policy = _make_valid_anthro_policy_json(
        quality="rtx3080_run_export",
        training_steps=150000,
        task="stand_balance",
    )
    cfg, hr_repo, _bp, _dd = _setup_m9_hub(
        tmp_path,
        spectators=True,
        extra_humanoid_files={
            "robots/anthro-01/policies/rtx3080_v2.json": rtx_policy,
            "rl/runs/run_042/exports/policy.json": nested_policy,
        },
    )
    untracked_dir = hr_repo / "rl" / "runs" / "live_gpu_run"
    untracked_dir.mkdir(parents=True, exist_ok=True)
    (untracked_dir / "gpu_walk.json").write_text(
        _make_valid_anthro_policy_json(quality="live_rtx3080", training_steps=400000),
        encoding="utf-8",
    )

    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    r_list = await client.get("/api/anthro/policies", headers={"Authorization": f"Bearer {_spectator_token(auth)}"})
    assert r_list.status == 200
    assert r_list.headers.get("Cross-Origin-Resource-Policy") == "cross-origin"
    data = await r_list.json()
    assert data["ok"] is True

    by_id = {p["policy_id"]: p for p in data["policies"]}
    assert "smoke_untrained" in by_id and by_id["smoke_untrained"]["is_untrained"] is True
    assert "rtx3080_v2" in by_id
    assert by_id["rtx3080_v2"]["quality"] == "rtx3080_ppo_v2"
    assert by_id["rtx3080_v2"]["training_steps"] == 500000
    assert by_id["rtx3080_v2"]["is_untrained"] is False
    assert by_id["rtx3080_v2"]["physics_xml_sha256"] == sha_hex
    assert "run_042_exports_policy" in by_id
    assert "live_gpu_run_gpu_walk" in by_id


@pytest.mark.asyncio
async def test_anthro_policies_skips_invalid_wrong_dims_deep_and_escaping_symlinks(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    wrong_dim_policy = _make_valid_anthro_policy_json(
        quality="bad_dims", training_steps=200000, obs_dim=10, action_dim=4
    )
    cfg, hr_repo, _bp, _dd = _setup_m9_hub(
        tmp_path,
        extra_humanoid_files={
            "robots/anthro-01/policies/not_a_policy.json": json.dumps({"schema": "other/1", "hello": "world"}),
            "rl/runs/run_01/metrics.json": json.dumps({"reward": 12.5}),
            "rl/runs/run_01/bad_dims.json": wrong_dim_policy,
            "rl/runs/d1/d2/d3/too_deep/deep_policy.json": _make_valid_anthro_policy_json(
                quality="too_deep", training_steps=300000
            ),
        },
    )
    if os.name != "nt":
        outside_pol = tmp_path / "escape_policy.json"
        outside_pol.write_text(
            _make_valid_anthro_policy_json(quality="escaped_symlink", training_steps=999999),
            encoding="utf-8",
        )
        (hr_repo / "robots" / "anthro-01" / "policies" / "escape_sym.json").symlink_to(outside_pol)

    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    r_list = await client.get("/api/anthro/policies", headers={"Authorization": f"Bearer {_owner_token(auth)}"})
    assert r_list.status == 200
    ids = {p["policy_id"] for p in (await r_list.json())["policies"]}
    assert "smoke_untrained" in ids
    assert "not_a_policy" not in ids
    assert "metrics" not in ids
    assert "bad_dims" not in ids
    assert "deep_policy" not in ids
    assert "escape_sym" not in ids


@pytest.mark.asyncio
async def test_anthro_policies_get_raw_json_and_corp_headers(tmp_path: Path, aiohttp_client: Any) -> None:
    rtx_policy = _make_valid_anthro_policy_json(quality="rtx3080_v3", training_steps=320000)
    cfg, _hr, _bp, _dd = _setup_m9_hub(
        tmp_path,
        extra_humanoid_files={"robots/anthro-01/policies/rtx3080_v3.json": rtx_policy},
    )
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    r_get = await client.get(
        "/api/anthro/policies/rtx3080_v3",
        headers={"Authorization": f"Bearer {_owner_token(auth)}"},
    )
    assert r_get.status == 200
    assert r_get.headers.get("Cross-Origin-Resource-Policy") == "cross-origin"
    assert r_get.content_type == "application/json"
    assert (await r_get.text()) == rtx_policy


@pytest.mark.asyncio
async def test_anthro_policies_rejects_unauth_prototype_keys_and_traversal(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    cfg, _hr, _bp, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    r_unauth = await client.get("/api/anthro/policies")
    assert r_unauth.status == 401
    assert r_unauth.headers.get("Cross-Origin-Resource-Policy") == "cross-origin"

    headers = {"Authorization": f"Bearer {_owner_token(auth)}"}
    for bad_id in ("__proto__", "constructor", "prototype", "..%2Fsecret", "sub/path", ".hidden"):
        r_bad = await client.get(f"/api/anthro/policies/{bad_id}", headers=headers)
        assert r_bad.status in (400, 404), f"expected 400/404 for {bad_id}, got {r_bad.status}"
        assert r_bad.headers.get("Cross-Origin-Resource-Policy") == "cross-origin"

    r_missing = await client.get("/api/anthro/policies/nonexistent_policy_99", headers=headers)
    assert r_missing.status == 404
    assert r_missing.headers.get("Cross-Origin-Resource-Policy") == "cross-origin"


@pytest.mark.asyncio
async def test_spectator_disabled_by_default_returns_403(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg_off, _hr, _bp, _dd = _setup_m9_hub(tmp_path, spectators=False)
    app_off = create_app(cfg_off)
    client_off = await aiohttp_client(app_off)

    r_page = await client_off.get("/spectator")
    assert r_page.status == 403
    assert (await r_page.json())["error"] == "spectators_disabled"

    r_js = await client_off.get("/static/spectator.js")
    assert r_js.status == 403

    r_sum = await client_off.get("/api/spectator/summary")
    assert r_sum.status == 403
    assert (await r_sum.json())["error"] == "spectators_disabled"


@pytest.mark.asyncio
async def test_spectator_enabled_serves_strict_csp_html_and_safe_js(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    cfg_on, _hr, _bp, _dd = _setup_m9_hub(tmp_path, spectators=True)
    app_on = create_app(cfg_on)
    client_on = await aiohttp_client(app_on)

    r_page = await client_on.get("/spectator")
    assert r_page.status == 200
    csp = r_page.headers.get("Content-Security-Policy", "")
    assert "default-src 'self'" in csp
    assert "script-src 'self'" in csp
    assert "object-src 'none'" in csp
    assert "frame-ancestors 'none'" in csp
    assert "base-uri 'self'" in csp
    assert r_page.headers.get("X-Content-Type-Options") == "nosniff"
    assert r_page.headers.get("X-Frame-Options") == "DENY"

    html_text = await r_page.text()
    assert "Read-Only Spectator View -- Hosted locally by settlement owner" in html_text
    assert '<script src="/static/spectator.js" defer></script>' in html_text
    assert "<script>" not in html_text
    assert "/term/" not in html_text
    assert all(ord(ch) < 128 for ch in html_text)

    r_js = await client_on.get("/static/spectator.js")
    assert r_js.status == 200
    js_text = await r_js.text()
    assert "innerHTML" not in js_text
    assert "/api/spectator/summary" in js_text
    assert all(ord(ch) < 128 for ch in js_text)


@pytest.mark.asyncio
async def test_spectator_summary_exposes_read_only_data_with_zero_leaks(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    cfg_on, _hr, _bp, data_dir_on = _setup_m9_hub(tmp_path, spectators=True)
    app_on = create_app(cfg_on)
    auth_on = app_on[APP_AUTH]
    storage_on = app_on[APP_STORAGE]
    client_on = await aiohttp_client(app_on)

    save_payload = json.dumps(
        {
            "schema": "living-settlement-sim/save/7",
            "clock": {"sim_hours": 72.5},
            "biome_id": "lunar_lava_tube",
            "economy": {"cash_usd": 14200.0},
            "robots": {
                "robots": {"atlas-01": {}, "nova-02": {}, "orion-03": {}},
                "experiment_runs": [{"run_id": "exp-1"}, {"run_id": "exp-2"}],
            },
        }
    ).encode("utf-8")
    storage_on.put_save("main", save_payload)

    r_art = await client_on.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers={"Authorization": f"Bearer {_owner_token(auth_on)}", "Origin": _same_origin_for(client_on)},
        json={"filename": "gallery_check.json", "content": '{"ok": true}', "auto_commit": True},
    )
    assert r_art.status == 200

    r_sum = await client_on.get("/api/spectator/summary")
    assert r_sum.status == 200
    sum_text = await r_sum.text()
    summary = json.loads(sum_text)
    assert summary["ok"] is True
    assert summary["mode"] == "spectator_read_only"

    repos_by_id = {r["id"]: r for r in summary["repos"]}
    assert repos_by_id["humanoid-robotics"]["artifact_count"] == 1
    assert len(summary["anthro_policies"]) >= 1

    save_meta = summary["latest_save_meta"]
    assert save_meta is not None
    assert save_meta["day"] == 4
    assert save_meta["biome_id"] == "lunar_lava_tube"
    assert save_meta["fleet_count"] == 3
    assert save_meta["experiment_count"] == 2

    for leak in (str(tmp_path), str(data_dir_on), _owner_token(auth_on), _spectator_token(auth_on)):
        if leak:
            assert leak not in sum_text


@pytest.mark.asyncio
async def test_artifact_rejects_parent_dir_symlinks_400(tmp_path: Path, aiohttp_client: Any) -> None:
    if os.name == "nt":
        pytest.skip("POSIX symlink test")
    cfg, _hr_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    wt_mgr = app[APP_WORKTREES]
    client = await aiohttp_client(app)

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    outside_dir = tmp_path / "outside_exp_dir"
    outside_dir.mkdir(parents=True, exist_ok=True)

    # 1. Symlink at experiments/
    wt_hr = wt_mgr.get_worktree_path("humanoid-robotics")
    (wt_hr / "experiments").symlink_to(outside_dir)
    r_exp = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers=headers,
        json={"filename": "escape1.json", "content": '{"ok": true}'},
    )
    assert r_exp.status == 400
    body_exp = await r_exp.json()
    assert body_exp["error"] == "symlink_rejected"
    assert str(tmp_path) not in json.dumps(body_exp)

    # 2. Symlink at experiments/settlement_artifacts/
    wt_bp = wt_mgr.get_worktree_path("bioprinting-workbench")
    (wt_bp / "experiments").mkdir(parents=True, exist_ok=True)
    (wt_bp / "experiments" / "settlement_artifacts").symlink_to(outside_dir)
    r_runs = await client.post(
        "/api/repos/bioprinting-workbench/artifacts",
        headers=headers,
        json={"filename": "escape2.json", "content": '{"ok": true}'},
    )
    assert r_runs.status == 400
    body_runs = await r_runs.json()
    assert body_runs["error"] == "symlink_rejected"
    assert str(tmp_path) not in json.dumps(body_runs)
    assert list(outside_dir.iterdir()) == []


@pytest.mark.asyncio
async def test_artifact_single_file_commit_leaves_dirty_staged_and_unstaged_files_untouched(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    cfg, _hr_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    wt_mgr = app[APP_WORKTREES]
    client = await aiohttp_client(app)

    wt_path = wt_mgr.get_worktree_path("humanoid-robotics")
    (wt_path / "staged_other.txt").write_text("staged-only\n", encoding="utf-8")
    git_run(wt_path, "add", "staged_other.txt")
    (wt_path / "dirty_other.txt").write_text("unstaged-only\n", encoding="utf-8")

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    resp = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers=headers,
        json={"filename": "only_this.json", "content": '{"isolated": 1}', "auto_commit": True},
    )
    assert resp.status == 200
    body = await resp.json()
    assert body["committed"] is True

    committed_files = git_run(wt_path, "diff-tree", "--no-commit-id", "--name-only", "-r", "HEAD").stdout.splitlines()
    assert committed_files == ["experiments/settlement_artifacts/only_this.json"]

    # Unrelated staged & unstaged files MUST remain untouched in index & working tree!
    st_lines = git_run(wt_path, "status", "--porcelain").stdout.splitlines()
    assert any(ln == "A  staged_other.txt" for ln in st_lines), f"expected staged_other.txt staged, got {st_lines}"
    assert any(ln == "?? dirty_other.txt" for ln in st_lines), f"expected dirty_other.txt untracked, got {st_lines}"


@pytest.mark.asyncio
async def test_artifact_rejects_windows_reserved_device_names_400(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, _hr_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    for bad in ("CON.json", "NUL.md", "aux.json", "prn.md", "COM1.json", "lpt9.md"):
        resp = await client.post(
            "/api/repos/humanoid-robotics/artifacts",
            headers=headers,
            json={"filename": bad, "content": "{}"},
        )
        assert resp.status == 400, f"expected 400 for reserved name {bad!r}, got {resp.status}"


@pytest.mark.asyncio
async def test_artifact_rejects_deeply_nested_json_recursion_error_400(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, _hr_repo, _bp_repo, _dd = _setup_m9_hub(tmp_path)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    expected_detail = f"JSON nesting depth exceeds maximum ({MAX_HUB_JSON_DEPTH})"
    deep_json = ("[" * 25000) + ("]" * 25000)
    depth_65_dict = ('{"a":' * (MAX_HUB_JSON_DEPTH + 1)) + "1" + ("}" * (MAX_HUB_JSON_DEPTH + 1))
    depth_80 = ("[" * 80) + ("]" * 80)
    unclosed_deep = '{"a":' + ("[" * 25000)

    async def _assert_depth_400(resp: Any, expected_error: str) -> None:
        assert resp.status == 400
        body = await resp.json()
        assert body["error"] == expected_error
        assert body.get("detail") == expected_detail

    # 1. Deeply nested inner .json content -> 400 invalid_artifact_json (never 500!)
    for payload_str in (deep_json, depth_80, depth_65_dict, unclosed_deep):
        r_inner = await client.post(
            "/api/repos/humanoid-robotics/artifacts",
            headers=headers,
            json={"filename": "deep.json", "content": payload_str},
        )
        await _assert_depth_400(r_inner, "invalid_artifact_json")

    # 2. Deeply nested outer request JSON body -> 400 invalid_json (never 500!)
    for payload_str in (deep_json, depth_65_dict, unclosed_deep):
        r_outer = await client.post(
            "/api/repos/humanoid-robotics/artifacts",
            headers={**headers, "Content-Type": "application/json"},
            data=payload_str.encode("utf-8"),
        )
        await _assert_depth_400(r_outer, "invalid_json")

    # 3. Promotion endpoint rejects arrays, dicts, and unclosed deep JSON deterministically
    for payload_str in ('{"nested":' + depth_80 + "}", depth_65_dict, unclosed_deep):
        r_promo = await client.post(
            "/api/repos/humanoid-robotics/promote",
            headers={**headers, "Content-Type": "application/json"},
            data=payload_str.encode("utf-8"),
        )
        await _assert_depth_400(r_promo, "invalid_json")


@pytest.mark.asyncio
async def test_anthro_policies_skips_oversized_over_16mib_and_nested_forbidden_keys(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    nested_proto_dict = json.loads(_make_valid_anthro_policy_json(quality="proto_bad", training_steps=300000))
    nested_proto_dict["obs_rms"] = {"__proto__": {"polluted": True}}

    cfg, hr_repo, _bp, _dd = _setup_m9_hub(
        tmp_path,
        extra_humanoid_files={
            "robots/anthro-01/policies/nested_proto.json": json.dumps(nested_proto_dict),
        },
    )
    # Write a > 16 MiB file inside robots/anthro-01/policies/ directly
    big_path = hr_repo / "robots" / "anthro-01" / "policies" / "oversize_17mb.json"
    with big_path.open("wb") as fh:
        fh.write(b" " * (16 * 1024 * 1024 + 1024))

    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    r_list = await client.get("/api/anthro/policies", headers={"Authorization": f"Bearer {_owner_token(auth)}"})
    assert r_list.status == 200
    ids = {p["policy_id"] for p in (await r_list.json())["policies"]}
    assert "smoke_untrained" in ids
    assert "nested_proto" not in ids
    assert "oversize_17mb" not in ids


@pytest.mark.asyncio
async def test_anthro_policies_disambiguates_colliding_stems_without_dropping(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    p_a = _make_valid_anthro_policy_json(quality="pol_root_walk", training_steps=200000)
    p_b = _make_valid_anthro_policy_json(quality="run_root_walk", training_steps=210000)
    p_c = _make_valid_anthro_policy_json(quality="run_a_policy", training_steps=220000)
    p_d = _make_valid_anthro_policy_json(quality="run_b_policy", training_steps=230000)

    cfg, _hr, _bp, _dd = _setup_m9_hub(
        tmp_path,
        extra_humanoid_files={
            "robots/anthro-01/policies/walk.json": p_a,
            "rl/runs/walk.json": p_b,
            "rl/runs/run_a/exports/policy.json": p_c,
            "rl/runs/run_b/exports/policy.json": p_d,
        },
    )
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)
    headers = {"Authorization": f"Bearer {_owner_token(auth)}"}

    r_list = await client.get("/api/anthro/policies", headers=headers)
    assert r_list.status == 200
    policies = (await r_list.json())["policies"]
    qualities = {p["quality"] for p in policies}
    # ALL 4 colliding policies MUST be discovered (zero silent drops!)
    assert {"pol_root_walk", "run_root_walk", "run_a_policy", "run_b_policy"}.issubset(qualities)

    # Every discovered policy_id must be unique and fetchable via GET /api/anthro/policies/<id>
    ids = [p["policy_id"] for p in policies]
    assert len(ids) == len(set(ids))
    by_quality = {p["quality"]: p["policy_id"] for p in policies}
    assert by_quality["run_a_policy"] == "run_a_exports_policy"
    assert by_quality["run_b_policy"] == "run_b_exports_policy"
    assert by_quality["pol_root_walk"] == "walk"
    assert by_quality["run_root_walk"].startswith("walk_")

    r_fetch_b = await client.get(f"/api/anthro/policies/{by_quality['run_root_walk']}", headers=headers)
    assert r_fetch_b.status == 200
    assert (await r_fetch_b.text()) == p_b


@pytest.mark.asyncio
async def test_anthro_policies_blocks_in_repo_rl_runs_symlink_escape(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    if os.name == "nt":
        pytest.skip("POSIX symlink test")
    hidden_pol = _make_valid_anthro_policy_json(quality="secret_outside_rl_runs", training_steps=500000)
    cfg, hr_repo, _bp, _dd = _setup_m9_hub(
        tmp_path,
        extra_humanoid_files={"other_dir/hidden_policy.json": hidden_pol},
    )
    runs_dir = hr_repo / "rl" / "runs"
    runs_dir.mkdir(parents=True, exist_ok=True)
    # Plant BOTH an in-repo directory symlink (rl/runs/loop -> ../..) and file symlink to other_dir
    (runs_dir / "loop").symlink_to(hr_repo)
    (runs_dir / "linked_hidden.json").symlink_to(hr_repo / "other_dir" / "hidden_policy.json")

    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    r_list = await client.get("/api/anthro/policies", headers={"Authorization": f"Bearer {_owner_token(auth)}"})
    assert r_list.status == 200
    qualities = {p["quality"] for p in (await r_list.json())["policies"]}
    assert "secret_outside_rl_runs" not in qualities


@pytest.mark.asyncio
async def test_spectator_rejects_bad_host_header_403(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg_on, _hr, _bp, _dd = _setup_m9_hub(tmp_path, spectators=True)
    app_on = create_app(cfg_on)
    client_on = await aiohttp_client(app_on)

    r_page = await client_on.get("/spectator", headers={"Host": "evil.example:8700"})
    assert r_page.status == 403

    r_js = await client_on.get("/static/spectator.js", headers={"Host": "evil.example:8700"})
    assert r_js.status == 403

    r_sum = await client_on.get("/api/spectator/summary", headers={"Host": "evil.example:8700"})
    assert r_sum.status == 403


@pytest.mark.asyncio
async def test_anthro_policy_validator_and_discovery_reject_deep_unclosed_and_overflow_json(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    from hub.feeds import validate_anthro_policy_bytes
    from hub.json_guard import MAX_HUB_JSON_DEPTH

    depth_65_dict = (('{"a":' * (MAX_HUB_JSON_DEPTH + 1)) + "1" + ("}" * (MAX_HUB_JSON_DEPTH + 1))).encode("ascii")
    unclosed_deep = (b'{"a":' + (b"[" * 25000))
    overflow_json = b'{"schema":"humanoid-robotics/anthro-policy/1","extra":1e309}'
    nan_json = b'{"schema":"humanoid-robotics/anthro-policy/1","extra":NaN}'

    for bad_raw in (depth_65_dict, unclosed_deep, overflow_json, nan_json):
        assert validate_anthro_policy_bytes(bad_raw) is None

    cfg, hr_repo, _bp, _dd = _setup_m9_hub(tmp_path)
    pdir = hr_repo / "robots" / "anthro-01" / "policies"
    (pdir / "depth65_bad.json").write_bytes(depth_65_dict)
    (pdir / "unclosed_bad.json").write_bytes(unclosed_deep)
    (pdir / "overflow_bad.json").write_bytes(overflow_json)

    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    r_list = await client.get("/api/anthro/policies", headers={"Authorization": f"Bearer {_owner_token(auth)}"})
    assert r_list.status == 200
    ids = {p["policy_id"] for p in (await r_list.json())["policies"]}
    assert "smoke_untrained" in ids
    assert "depth65_bad" not in ids
    assert "unclosed_bad" not in ids
    assert "overflow_bad" not in ids

    # Lone UTF-16 surrogate in artifact content must return 400 invalid_content (never 500 UnicodeEncodeError)
    r_surr = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        data=b'{"filename":"surrogate_bad.md","content":"hello \\ud800 world"}',
        headers={"Authorization": f"Bearer {_owner_token(auth)}", "Content-Type": "application/json"},
    )
    assert r_surr.status == 400
    assert (await r_surr.json())["error"] == "invalid_content"
