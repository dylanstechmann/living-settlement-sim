"""Milestone 4a tests: Save-aware promotion bundles, Layer (a)/(b)/(c) isolation, and POST /api/repos/{id}/promote."""

from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
from typing import Any

import pytest

from hub.settlement_hub import APP_AUTH, APP_STORAGE, APP_WORKTREES, HubConfig, create_app
from hub.tests.conftest import commit_file, git_run, init_temp_repo, make_repo_spec, write_registry_file
from hub.worktrees import (
    MAX_PROMOTION_BYTES,
    SIM_BRANCH,
    ZERO_GIT_SHA,
    HubOperationError,
    WorktreeManager,
    validate_promotion_bundle,
)

VALID_SIM_SHA = "1" * 40
VALID_REPO_SHA = "2" * 40


def _make_valid_bundle(**overrides: Any) -> dict[str, Any]:
    bundle: dict[str, Any] = {
        "schema": "settlement-sim/contribution/1",
        "contribution_id": "contrib-day003-runs002-abcd1234",
        "created_at": "2026-12-06T17:00:00Z",
        "save_id": "save7-day003-deadbeef",
        "sim_sha": VALID_SIM_SHA,
        "repo_sha": VALID_REPO_SHA,
        "author": {"handle": "local-owner", "mode": "single_user"},
        "direction": "benchmark_run",
        "metrics": {
            "run_count": 2,
            "mean_wear_pct": 1.25,
            "runs": [
                {
                    "run_id": "exp-0001",
                    "seq": 1,
                    "robot_id": "atlas-01",
                    "experiment_id": "locomotion_benchmark",
                    "biome_id": "earth_underground_fl",
                    "gravity_g": 1.0,
                    "covering": "printed_polymer",
                    "archetype": "standard_anthro",
                    "thermal_throttle": False,
                    "metrics": {"stride_mps": 1.42, "nan_free": True},
                }
            ],
        },
        "notes": "Simulated benchmark summary from workshop run.\nLine 2.",
        "simulation_only": True,
        "physical_operation_authorized": False,
        "manufacturing_release": False,
        "human_review_required": True,
    }
    bundle.update(overrides)
    return bundle


def _setup_promotion_hub(
    tmp_path: Path,
    *,
    create_sim_git: bool = True,
    spectators: bool = False,
) -> tuple[HubConfig, Path, Path, Path]:
    ws = tmp_path / "ws"
    ws.mkdir(parents=True, exist_ok=True)
    data_dir = tmp_path / "hub-data"
    web_dir = tmp_path / "dist-web"
    web_dir.mkdir(parents=True, exist_ok=True)
    (web_dir / "index.html").write_text("<!doctype html><html><body>OK</body></html>\n", encoding="utf-8")

    hr_repo = init_temp_repo(
        ws,
        "humanoid-robotics",
        {
            "robots/anthro-01/profile.json": json.dumps({"id": "anthro-01", "name": "Anthro-01"}),
            "robots/anthro-01/model/build-manifest.json": json.dumps({"total_bytes": 42, "files": {}}),
            "README.md": "# humanoid-robotics\n",
        },
    )

    if create_sim_git:
        sim_repo = init_temp_repo(tmp_path, "sim-checkout", {"README.md": "# living-settlement-sim\n"})
    else:
        sim_repo = tmp_path / "no-git-sim"
        sim_repo.mkdir(parents=True, exist_ok=True)
        (sim_repo / "README.md").write_text("not a git repo\n", encoding="utf-8")

    reg_path = write_registry_file(
        tmp_path / "registry.json",
        [
            make_repo_spec(
                "humanoid-robotics",
                hub_port=8701,
                zone_id="robot_workshop",
                feed_adapter="humanoid_robotics",
            )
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
        sim_repo_dir=sim_repo,
    )
    return cfg, hr_repo, sim_repo, data_dir


def _same_origin_for(client: Any) -> str:
    return f"http://{client.host}:{client.port}"


def _owner_token(auth: Any) -> str:
    return auth.owner_token_path.read_text(encoding="ascii").strip()


def _spectator_token(auth: Any) -> str:
    assert auth.spectator_token_path is not None
    return auth.spectator_token_path.read_text(encoding="ascii").strip()


def test_default_sim_repo_dir_points_to_repo_root(tmp_path: Path) -> None:
    ws = tmp_path / "ws"
    ws.mkdir()
    reg_path = write_registry_file(tmp_path / "reg.json", [make_repo_spec("demo")])
    from hub.registry import load_registry
    from hub.storage import HubStorage

    reg = load_registry(reg_path, workspace_dir=ws)
    storage = HubStorage(tmp_path / "hub.db")
    try:
        async def _noop(_ev: str, _p: dict[str, Any]) -> None:
            return None

        mgr = WorktreeManager(
            workspace_dir=ws,
            data_dir=tmp_path / "data",
            registry=reg,
            storage=storage,
            emit_event=_noop,
        )
        expected_root = Path(__file__).resolve().parents[2]
        assert mgr.sim_repo_dir == expected_root
    finally:
        storage.close()


def test_validate_promotion_bundle_accepts_valid_and_rejects_unsafe() -> None:
    valid = _make_valid_bundle()
    assert validate_promotion_bundle(valid) is valid

    # External contributor + object direction also allowed
    ext = _make_valid_bundle(
        author={"handle": "contrib-alice", "mode": "external_contributor"},
        direction={"kind": "covering_trade", "target": "bioprinted_skin"},
    )
    assert validate_promotion_bundle(ext) is ext

    bad_cases: list[dict[str, Any]] = [
        _make_valid_bundle(schema="other/1"),
        _make_valid_bundle(schema="living-settlement-sim/save/7"),
        _make_valid_bundle(contribution_id="ab"),
        _make_valid_bundle(contribution_id="a" * 97),
        _make_valid_bundle(contribution_id="../escape"),
        _make_valid_bundle(contribution_id="bad..id"),
        _make_valid_bundle(contribution_id="CON"),
        _make_valid_bundle(contribution_id="__proto__"),
        _make_valid_bundle(created_at="2026-12-06 17:00:00"),
        _make_valid_bundle(created_at="2026-12-06T17:00:00.123Z"),
        _make_valid_bundle(created_at="2026-12-06T17:00:00+00:00"),
        _make_valid_bundle(created_at="2026-99-99T00:00:00Z"),
        _make_valid_bundle(save_id=""),
        _make_valid_bundle(save_id="   "),
        _make_valid_bundle(save_id="s" * 129),
        _make_valid_bundle(save_id="save\u00e9"),
        _make_valid_bundle(sim_sha=ZERO_GIT_SHA),
        _make_valid_bundle(sim_sha="auto"),
        _make_valid_bundle(sim_sha="unknown-offline"),
        _make_valid_bundle(sim_sha=""),
        _make_valid_bundle(sim_sha="A" * 40),
        _make_valid_bundle(repo_sha=ZERO_GIT_SHA),
        _make_valid_bundle(repo_sha="auto"),
        _make_valid_bundle(repo_sha=""),
        _make_valid_bundle(author={"handle": "", "mode": "single_user"}),
        _make_valid_bundle(author={"handle": "ok", "mode": "anonymous"}),
        _make_valid_bundle(author={"handle": "ok", "mode": "single_user", "extra": "x"}),
        _make_valid_bundle(direction=""),
        _make_valid_bundle(direction="arbitrary_unlisted_direction"),
        _make_valid_bundle(direction={}),
        _make_valid_bundle(metrics={}),
        _make_valid_bundle(metrics={"runs": [{"experiment_id": "invalid_exp"}]}),
        _make_valid_bundle(metrics={"runs": [{"covering": "titanium_magic"}]}),
        _make_valid_bundle(metrics={"runs": [{"archetype": "titan_mech"}]}),
        _make_valid_bundle(notes="x" * 4097),
        _make_valid_bundle(notes="bad\x07bell"),
        _make_valid_bundle(notes="hello\u0085world"),
        _make_valid_bundle(notes="hello\u200bworld"),
        _make_valid_bundle(simulation_only=False),
        _make_valid_bundle(simulation_only=1),
        _make_valid_bundle(physical_operation_authorized=True),
        _make_valid_bundle(manufacturing_release=True),
        _make_valid_bundle(human_review_required=False),
        _make_valid_bundle(notes="leak /workspace/humanoid-robotics"),
        _make_valid_bundle(notes="leak /home/vscode/secret"),
        _make_valid_bundle(notes="leak /Users/alice/dev"),
        _make_valid_bundle(notes=r"leak C:\Users\alice\dev"),
        _make_valid_bundle(metrics={"/workspace/secret": 1, "stride_mps": 1.0}),
        _make_valid_bundle(metrics={"nested": {"robotActuationAuthorized": True}}),
        _make_valid_bundle(metrics={"nested": {"clinicalOrSurgicalRelease": True}}),
        _make_valid_bundle(metrics={"nested": {"biologicalMaterialPresent": True}}),
        _make_valid_bundle(metrics={"nested": {"resolves_human_gate": True}}),
        _make_valid_bundle(metrics={"nested": {"physical_operation_allowed": True}}),
        _make_valid_bundle(metrics={"nested": {"biological_claim_allowed": True}}),
        _make_valid_bundle(metrics={"nested": {"guide_design_provided": True}}),
        _make_valid_bundle(metrics={"nested": {"personal_genome_accepted": True}}),
        _make_valid_bundle(metrics={"nested": {"__proto__": {"polluted": True}}}),
        _make_valid_bundle(metrics={"nested": {"__PROTO__": {"polluted": True}}}),
        _make_valid_bundle(metrics={"nested": {"constructor": {}}}),
        _make_valid_bundle(metrics={"nested": {"prototype": {}}}),
        _make_valid_bundle(metrics={"nested": {"schema": "living-settlement-sim/save/7"}}),
        _make_valid_bundle(metrics={"nested": {"world_state": {"day": 7}}}),
        _make_valid_bundle(metrics={"nested": {"buildings": []}}),
        _make_valid_bundle(metrics={"nested": {"save_slots": {}}}),
        _make_valid_bundle(metrics={"nested": {"fleet": {}}}),
        _make_valid_bundle(metrics={"nested": {"colonists": []}}),
        _make_valid_bundle(metrics={"x": float("nan")}),
        _make_valid_bundle(metrics={"x": float("inf")}),
        {**_make_valid_bundle(), "unexpected_key": 123},
        {**_make_valid_bundle(), "world_state": {"day": 7}},
        {**_make_valid_bundle(), "economy": {"cash_usd": 100}},
    ]
    for bad in bad_cases:
        with pytest.raises(HubOperationError) as exc_info:
            validate_promotion_bundle(bad)
        assert exc_info.value.status == 400


@pytest.mark.asyncio
async def test_promote_layer_separation_auto_shas_and_ws_events(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, hr_repo, sim_repo, _dd = _setup_promotion_hub(tmp_path, create_sim_git=True)
    # Create dirty uncommitted file in sim_repo to verify HEAD resolution ignores dirty working tree
    (sim_repo / "dirty_untracked.txt").write_text("dirty\n", encoding="utf-8")
    (sim_repo / "README.md").write_text("# modified dirty\n", encoding="utf-8")

    expected_sim_sha = git_run(sim_repo, "rev-parse", "--verify", "HEAD^{commit}").stdout.strip()
    expected_repo_sha = git_run(hr_repo, "rev-parse", "--verify", "HEAD^{commit}").stdout.strip()

    app = create_app(cfg)
    auth = app[APP_AUTH]
    wt_mgr = app[APP_WORKTREES]
    storage = app[APP_STORAGE]
    client = await aiohttp_client(app)

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}

    # Layer (a): Save player/session state to SQLite — never touches git repos
    save_raw = json.dumps(
        {
            "schema": "living-settlement-sim/save/7",
            "day": 3,
            "economy": {"cash_usd": 5000.0},
            "robots": {"robots": {"atlas-01": {}}},
        }
    ).encode("utf-8")
    r_save = await client.put("/api/saves/slot7", data=save_raw, headers=headers)
    assert r_save.status == 200
    assert git_run(hr_repo, "status", "--porcelain").stdout.strip() == ""
    assert not (hr_repo / "experiments").exists()

    # Hub endpoints expose simSha / sim_sha
    r_auth_status = await client.get("/api/auth/status")
    assert r_auth_status.status == 200
    assert (await r_auth_status.json())["sim_sha"] == expected_sim_sha

    r_hub_js = await client.get("/hub.js")
    assert r_hub_js.status == 200
    hub_js_text = await r_hub_js.text()
    assert f'"simSha": "{expected_sim_sha}"' in hub_js_text
    assert str(tmp_path) not in hub_js_text

    # Unrelated staged & unstaged files in worktree must NOT be included in the promotion commit
    wt_path = wt_mgr.get_worktree_path("humanoid-robotics")
    (wt_path / "staged_other.txt").write_text("staged\n", encoding="utf-8")
    git_run(wt_path, "add", "staged_other.txt")
    (wt_path / "dirty_other.txt").write_text("dirty\n", encoding="utf-8")

    async with client.ws_connect("/api/events", headers=headers) as ws:
        hello = await ws.receive_json(timeout=5.0)
        assert hello["type"] == "hub.hello"

        bundle = _make_valid_bundle(sim_sha="auto", repo_sha="auto")
        r_promo = await client.post(
            "/api/repos/humanoid-robotics/promote",
            headers=headers,
            json=bundle,
        )
        assert r_promo.status == 200
        body = await r_promo.json()
        assert body["ok"] is True
        assert body["contribution_id"] == bundle["contribution_id"]
        assert body["relpath"] == f"experiments/settlement_runs/{bundle['contribution_id']}.json"
        assert body["branch"] == SIM_BRANCH
        assert body["committed"] is True
        assert body["sim_sha"] == expected_sim_sha
        assert body["repo_sha"] == expected_repo_sha
        assert isinstance(body["commit_sha"], str) and len(body["commit_sha"]) == 40

        promoted_file = wt_path / body["relpath"]
        assert promoted_file.is_file()
        disk_bytes = promoted_file.read_bytes()
        assert body["bytes"] == len(disk_bytes)
        assert body["sha256"] == hashlib.sha256(disk_bytes).hexdigest()
        written_doc = json.loads(disk_bytes.decode("utf-8"))
        assert written_doc["sim_sha"] == expected_sim_sha
        assert written_doc["repo_sha"] == expected_repo_sha
        assert written_doc["simulation_only"] is True
        assert "economy" not in written_doc

        # Commit touched ONLY the promoted file on settlement-sim/live; main untouched
        assert git_run(wt_path, "rev-parse", "--abbrev-ref", "HEAD").stdout.strip() == SIM_BRANCH
        committed_files = git_run(wt_path, "diff-tree", "--no-commit-id", "--name-only", "-r", "HEAD").stdout.splitlines()
        assert committed_files == [body["relpath"]]
        st_lines = git_run(wt_path, "status", "--porcelain").stdout.splitlines()
        assert any(ln == "A  staged_other.txt" for ln in st_lines)
        assert any(ln == "?? dirty_other.txt" for ln in st_lines)

        assert git_run(hr_repo, "rev-parse", "HEAD").stdout.strip() == expected_repo_sha
        assert git_run(hr_repo, "status", "--porcelain").stdout.strip() == ""
        assert not (hr_repo / "experiments").exists()

        # Verify WS events
        seen_types: dict[str, dict[str, Any]] = {}
        for _ in range(6):
            ev = await ws.receive_json(timeout=5.0)
            seen_types[ev["type"]] = ev
            if "repo.contribution_promoted" in seen_types and "repo.updated" in seen_types:
                break
        assert "repo.contribution_promoted" in seen_types
        assert "repo.updated" in seen_types
        ev_p = seen_types["repo.contribution_promoted"]
        assert ev_p["repo_id"] == "humanoid-robotics"
        assert ev_p["contribution_id"] == bundle["contribution_id"]
        assert ev_p["branch"] == SIM_BRANCH
        assert ev_p["committed"] is True

        # Idempotent re-promotion with identical resolved SHAs commits nothing new
        r_promo2 = await client.post(
            "/api/repos/humanoid-robotics/promote",
            headers=headers,
            json=_make_valid_bundle(sim_sha=expected_sim_sha, repo_sha=body["repo_sha"]),
        )
        assert r_promo2.status == 200
        body2 = await r_promo2.json()
        assert body2["committed"] is False
        assert body2["commit_sha"] == body["commit_sha"]

        # Layer (a) save in SQLite remains independent
        saved_back = storage.get_save("slot7")
        assert saved_back is not None and saved_back["data"]["schema"] == "living-settlement-sim/save/7"


@pytest.mark.asyncio
async def test_promote_empty_shas_resolve_and_missing_sim_repo_returns_409(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    cfg, _hr, _sim, _dd = _setup_promotion_hub(tmp_path, create_sim_git=False)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    r_auth_status = await client.get("/api/auth/status")
    assert r_auth_status.status == 200
    assert (await r_auth_status.json())["sim_sha"] == ""

    r_hub_js = await client.get("/hub.js")
    assert r_hub_js.status == 200
    assert '"simSha": ""' in (await r_hub_js.text())

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    for auto_val in ("auto", ""):
        r_409 = await client.post(
            "/api/repos/humanoid-robotics/promote",
            headers=headers,
            json=_make_valid_bundle(sim_sha=auto_val, repo_sha="auto"),
        )
        assert r_409.status == 409
        body = await r_409.json()
        assert body["error"] == "sim_repo_unavailable"
        assert str(tmp_path) not in json.dumps(body)

    # Explicit valid SHAs still succeed even when sim_repo_dir lacks git
    r_ok = await client.post(
        "/api/repos/humanoid-robotics/promote",
        headers=headers,
        json=_make_valid_bundle(sim_sha=VALID_SIM_SHA, repo_sha=""),
    )
    assert r_ok.status == 200
    assert (await r_ok.json())["sim_sha"] == VALID_SIM_SHA


@pytest.mark.asyncio
async def test_promote_rejects_zero_sha_raw_saves_oversize_dup_keys_nan_and_symlinks(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    cfg, _hr, _sim, _dd = _setup_promotion_hub(tmp_path, create_sim_git=True, spectators=True)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    wt_mgr = app[APP_WORKTREES]
    client = await aiohttp_client(app)

    origin = _same_origin_for(client)
    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": origin}

    # Auth & Origin & Repo 404 guards
    assert (await client.post("/api/repos/humanoid-robotics/promote", headers={"Origin": origin}, json=_make_valid_bundle())).status == 401
    assert (
        await client.post(
            "/api/repos/humanoid-robotics/promote",
            headers={"Authorization": f"Bearer {_spectator_token(auth)}", "Origin": origin},
            json=_make_valid_bundle(),
        )
    ).status == 403
    assert (
        await client.post(
            "/api/repos/humanoid-robotics/promote",
            headers={"Authorization": f"Bearer {_owner_token(auth)}", "Origin": "https://evil.example"},
            json=_make_valid_bundle(),
        )
    ).status == 403
    assert (await client.post("/api/repos/no-such-repo/promote", headers=headers, json=_make_valid_bundle())).status == 404

    # All-zero SHA NEVER overwritten, always 400
    r_zero_sim = await client.post(
        "/api/repos/humanoid-robotics/promote",
        headers=headers,
        json=_make_valid_bundle(sim_sha=ZERO_GIT_SHA),
    )
    assert r_zero_sim.status == 400
    assert (await r_zero_sim.json())["error"] == "invalid_sim_sha"

    r_zero_repo = await client.post(
        "/api/repos/humanoid-robotics/promote",
        headers=headers,
        json=_make_valid_bundle(repo_sha=ZERO_GIT_SHA),
    )
    assert r_zero_repo.status == 400
    assert (await r_zero_repo.json())["error"] == "invalid_repo_sha"

    # Raw save payload rejected on BOTH /promote AND /artifacts
    raw_save = {"schema": "living-settlement-sim/save/7", "day": 1, "economy": {"cash_usd": 999}}
    r_save_promote = await client.post("/api/repos/humanoid-robotics/promote", headers=headers, json=raw_save)
    assert r_save_promote.status == 400
    assert (await r_save_promote.json())["error"] == "raw_save_rejected"

    r_save_artifact = await client.post(
        "/api/repos/humanoid-robotics/artifacts",
        headers=headers,
        json={"filename": "raw_dump.json", "content": json.dumps(raw_save)},
    )
    assert r_save_artifact.status == 400
    assert (await r_save_artifact.json())["error"] == "raw_save_rejected"

    # Duplicate keys, NaN, Infinity rejected
    dup_raw = (json.dumps(_make_valid_bundle())[:-1] + ', "notes": "duplicate"}').encode("utf-8")
    r_dup = await client.post(
        "/api/repos/humanoid-robotics/promote",
        headers={**headers, "Content-Type": "application/json"},
        data=dup_raw,
    )
    assert r_dup.status == 400

    nan_raw = json.dumps(_make_valid_bundle()).replace("1.25", "NaN").encode("utf-8")
    assert (
        await client.post(
            "/api/repos/humanoid-robotics/promote",
            headers={**headers, "Content-Type": "application/json"},
            data=nan_raw,
        )
    ).status == 400

    inf_raw = json.dumps(_make_valid_bundle()).replace("1.25", "Infinity").encode("utf-8")
    assert (
        await client.post(
            "/api/repos/humanoid-robotics/promote",
            headers={**headers, "Content-Type": "application/json"},
            data=inf_raw,
        )
    ).status == 400

    # > 1 MiB payload rejected with 413
    oversize_payload = b"{" + b'"x":"' + (b"a" * (MAX_PROMOTION_BYTES + 10)) + b'"}'
    r_413 = await client.post(
        "/api/repos/humanoid-robotics/promote",
        headers={**headers, "Content-Type": "application/json"},
        data=oversize_payload,
    )
    assert r_413.status == 413

    # Symlink escape rejected with 400
    if os.name != "nt":
        wt_path = wt_mgr.get_worktree_path("humanoid-robotics")
        runs_dir = wt_path / "experiments" / "settlement_runs"
        runs_dir.mkdir(parents=True, exist_ok=True)
        outside = tmp_path / "outside.json"
        outside.write_text('{"safe": true}\n', encoding="utf-8")
        (runs_dir / "contrib-symlink-escape.json").symlink_to(outside)
        r_sym = await client.post(
            "/api/repos/humanoid-robotics/promote",
            headers=headers,
            json=_make_valid_bundle(contribution_id="contrib-symlink-escape"),
        )
        assert r_sym.status == 400
        assert (await r_sym.json())["error"] == "symlink_rejected"
        assert outside.read_text(encoding="utf-8") == '{"safe": true}\n'


@pytest.mark.asyncio
async def test_promote_resolves_latest_sim_head_after_new_commit(tmp_path: Path, aiohttp_client: Any) -> None:
    cfg, _hr, sim_repo, _dd = _setup_promotion_hub(tmp_path, create_sim_git=True)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    client = await aiohttp_client(app)

    sha1 = (await (await client.get("/api/auth/status")).json())["sim_sha"]
    sha2 = commit_file(sim_repo, "CHANGELOG.md", "new release\n", "advance sim head")
    assert sha2 != sha1

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    r_promo = await client.post(
        "/api/repos/humanoid-robotics/promote",
        headers=headers,
        json=_make_valid_bundle(sim_sha="auto", repo_sha="auto"),
    )
    assert r_promo.status == 200
    assert (await r_promo.json())["sim_sha"] == sha2


@pytest.mark.asyncio
async def test_promote_auto_commit_false_writes_without_committing_and_rejects_bad_flag(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    cfg, hr_repo, _sim_repo, _dd = _setup_promotion_hub(tmp_path, create_sim_git=True)
    app = create_app(cfg)
    auth = app[APP_AUTH]
    wt_mgr = app[APP_WORKTREES]
    client = await aiohttp_client(app)

    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}
    wt_path = wt_mgr.get_worktree_path("humanoid-robotics")
    wt_head_before = git_run(wt_path, "rev-parse", "HEAD").stdout.strip()
    hr_head_before = git_run(hr_repo, "rev-parse", "HEAD").stdout.strip()

    # Invalid auto_commit query param -> 400
    r_bad = await client.post(
        "/api/repos/humanoid-robotics/promote?auto_commit=maybe",
        headers=headers,
        json=_make_valid_bundle(contribution_id="contrib-bad-autocommit"),
    )
    assert r_bad.status == 400
    assert (await r_bad.json())["error"] == "invalid_auto_commit"

    # auto_commit=0 -> writes file on settlement-sim/live worktree without creating a git commit
    bundle = _make_valid_bundle(
        contribution_id="contrib-no-autocommit",
        sim_sha="auto",
        repo_sha="auto",
    )
    r_nocommit = await client.post(
        "/api/repos/humanoid-robotics/promote?auto_commit=0",
        headers=headers,
        json=bundle,
    )
    assert r_nocommit.status == 200
    body = await r_nocommit.json()
    assert body["ok"] is True
    assert body["committed"] is False
    assert body["commit_sha"] == ""
    assert body["branch"] == SIM_BRANCH
    assert body["relpath"] == "experiments/settlement_runs/contrib-no-autocommit.json"
    assert (wt_path / body["relpath"]).is_file()
    assert git_run(wt_path, "rev-parse", "HEAD").stdout.strip() == wt_head_before
    assert git_run(hr_repo, "rev-parse", "HEAD").stdout.strip() == hr_head_before
    assert not (hr_repo / "experiments").exists()
