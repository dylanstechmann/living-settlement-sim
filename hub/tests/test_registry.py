"""Tests for hub.registry validation, path traversal checks, and param binding."""

from __future__ import annotations

import os
from pathlib import Path

import pytest

from hub.auth import resolve_data_dir
from hub.registry import (
    DEFAULT_REGISTRY_PATH,
    KNOWN_ZONE_IDS,
    ActionParamError,
    RegistryError,
    bind_action_argv,
    load_registry,
    resolve_contained_path,
    validate_registry_data,
)
from hub.tests.conftest import make_repo_spec


def _base_registry(*repos: dict) -> dict:
    return {
        "schema": "living-settlement-hub/registry/1",
        "repos": list(repos),
    }


def test_default_registry_loads_all_17_repos_cleanly() -> None:
    raw = DEFAULT_REGISTRY_PATH.read_bytes()
    assert all(b < 128 for b in raw), "registry.default.json must be pure ASCII"
    reg = load_registry(DEFAULT_REGISTRY_PATH)
    assert len(reg.repos) == 17

    expected_ids = {
        "humanoid-robotics",
        "anagen",
        "bioprinting-workbench",
        "machine-cad-agent",
        "uniStemCourseSimulators",
        "geroscience-compound-atlas",
        "follow-me-drone-agent",
        "regen-workbench",
        "artificial-womb-models",
        "diaper-changing-machines",
        "rural-florida-agriculture",
        "habitat-resource-sandbox",
        "open-construction-equipment",
        "reversible-iris-color-change",
        "base-editing-hub",
        "dog-walk-potty-machines",
        "aerial-workload-study",
    }
    assert {r.id for r in reg.repos} == expected_ids

    ports = [r.ui.hub_port for r in reg.repos]
    assert len(set(ports)) == 17
    assert set(ports) == set(range(8701, 8718))
    dwpm = reg.by_id["dog-walk-potty-machines"]
    assert dwpm.zone_id == "animal_pen"
    assert dwpm.feed_adapter == "dog_walk_potty_machines"
    assert dwpm.ui.hub_port == 8716
    assert "run_tests" in dwpm.actions

    unistem = reg.by_id["uniStemCourseSimulators"]
    assert unistem.zone_id == "satellite_desk"
    assert unistem.feed_adapter == "unistem_course_simulators"
    assert unistem.ui.hub_port == 8705
    assert "self-study degree tracks" in unistem.description.lower()
    assert "non-credential" in unistem.description.lower()

    gca = reg.by_id["geroscience-compound-atlas"]
    assert gca.zone_id == "bio_wing"
    assert gca.feed_adapter == "geroscience_compound_atlas"
    assert gca.ui.hub_port == 8706
    assert "no human administration" in gca.description.lower()

    dcm = reg.by_id["diaper-changing-machines"]
    assert dcm.zone_id == "bio_wing"
    assert dcm.feed_adapter == "diaper_changing_machines"
    assert dcm.ui.hub_port == 8710
    assert "simulation only" in dcm.description.lower()
    assert "unmeasured" in dcm.description.lower()

    aws = reg.by_id["aerial-workload-study"]
    assert aws.zone_id == "drone_lab"
    assert aws.feed_adapter == "aerial_workload_study"
    assert aws.ui.hub_port == 8717
    assert "check_preflight" in aws.actions
    assert "run_tests" in aws.actions

    for repo in reg.repos:
        assert repo.zone_id in KNOWN_ZONE_IDS, f"unknown zone_id {repo.zone_id} on {repo.id}"
        if repo.ui.kind == "command":
            assert repo.ui.command is not None and len(repo.ui.command) > 0
            assert repo.ui.upstream_port is not None
            assert repo.ui.health_path and repo.ui.health_path.startswith("/")
        if repo.ui.kind == "static":
            assert repo.ui.static_dir is not None
            assert repo.ui.static_index.lower().endswith((".html", ".htm"))
        for act in repo.actions.values():
            if act.argv[0] == "python3":
                assert "-B" in act.argv, f"python3 action {repo.id}/{act.id} missing -B"
            if "pytest" in act.argv:
                assert "no:cacheprovider" in act.argv, f"pytest action {repo.id}/{act.id} missing no:cacheprovider"


@pytest.mark.parametrize(
    "bad_rel",
    [
        "",
        "..",
        "../outside",
        "a/../../outside",
        "/abs/path",
        "~/home-path",
        "C:repo",
        "D:/repo",
        "sub\\repo",
        ".",
        "a//b",
        "repo\x00evil",
    ],
)
def test_registry_rejects_path_traversal_rel_path(bad_rel: str) -> None:
    data = _base_registry(make_repo_spec("demo", rel_path=bad_rel))
    with pytest.raises(RegistryError):
        validate_registry_data(data)


def test_registry_rejects_symlink_escaping_workspace(tmp_path: Path) -> None:
    ws = tmp_path / "ws"
    outside = tmp_path / "outside"
    ws.mkdir()
    outside.mkdir()
    link = ws / "escape-repo"
    os.symlink(outside, link)

    data = _base_registry(make_repo_spec("escape-repo", rel_path="escape-repo"))
    with pytest.raises(RegistryError, match="escapes root"):
        validate_registry_data(data, workspace_dir=ws)

    with pytest.raises(RegistryError, match="escapes root"):
        resolve_contained_path(ws, "escape-repo")


def test_registry_rejects_nested_symlink_escaping_workspace(tmp_path: Path) -> None:
    ws = tmp_path / "ws"
    outside = tmp_path / "outside"
    ws.mkdir()
    outside.mkdir()
    os.symlink(outside, ws / "linkdir")

    with pytest.raises(RegistryError, match="escapes root"):
        resolve_contained_path(ws, "linkdir/subrepo")


def test_registry_rejects_shell_string_and_empty_argv() -> None:
    bad_shell = make_repo_spec(
        "demo",
        actions=[{"id": "run_it", "argv": "echo hi && rm -rf /"}],
    )
    with pytest.raises(RegistryError):
        validate_registry_data(_base_registry(bad_shell))

    empty_argv = make_repo_spec(
        "demo",
        actions=[{"id": "run_it", "argv": []}],
    )
    with pytest.raises(RegistryError):
        validate_registry_data(_base_registry(empty_argv))

    bad_ui_cmd = make_repo_spec(
        "demo",
        ui={"kind": "command", "hub_port": 8701, "command": "python3 app.py", "upstream_port": 18701},
    )
    with pytest.raises(RegistryError):
        validate_registry_data(_base_registry(bad_ui_cmd))


def test_registry_rejects_duplicates_and_invalid_ids_and_ui_kinds() -> None:
    # Duplicate repo IDs
    with pytest.raises(RegistryError, match="duplicate repo id"):
        validate_registry_data(
            _base_registry(
                make_repo_spec("dup", hub_port=8701),
                make_repo_spec("dup", hub_port=8702),
            )
        )

    # Duplicate hub ports
    with pytest.raises(RegistryError, match="duplicate ui.hub_port"):
        validate_registry_data(
            _base_registry(
                make_repo_spec("repo-a", hub_port=8701),
                make_repo_spec("repo-b", hub_port=8701),
            )
        )

    # Invalid ui.kind
    with pytest.raises(RegistryError, match="invalid kind"):
        validate_registry_data(
            _base_registry(make_repo_spec("repo-a", ui={"kind": "docker", "hub_port": 8701}))
        )

    # Invalid static_dir traversal
    with pytest.raises(RegistryError):
        validate_registry_data(
            _base_registry(
                make_repo_spec("repo-a", ui={"kind": "static", "hub_port": 8701, "static_dir": "../etc"})
            )
        )

    # Valid custom static_index vs invalid traversal / non-html
    reg_custom = validate_registry_data(
        _base_registry(
            make_repo_spec(
                "repo-a",
                ui={
                    "kind": "static",
                    "hub_port": 8701,
                    "static_dir": "docs",
                    "static_index": "iris-research-explorer.html",
                },
            )
        )
    )
    assert reg_custom.by_id["repo-a"].ui.static_index == "iris-research-explorer.html"
    assert reg_custom.by_id["repo-a"].ui.to_public_dict()["static_index"] == "iris-research-explorer.html"

    for bad_idx in ("../escape.html", "/etc/passwd.html", ".", "script.py", "data.json", ""):
        with pytest.raises(RegistryError):
            validate_registry_data(
                _base_registry(
                    make_repo_spec(
                        "repo-a",
                        ui={"kind": "static", "hub_port": 8701, "static_dir": "docs", "static_index": bad_idx},
                    )
                )
            )

    # Invalid action IDs
    for bad_aid in ["UpperCase", "bad space", "bad/slash", "bad.dot", "", "a" * 65]:
        with pytest.raises(RegistryError, match="invalid action id"):
            validate_registry_data(
                _base_registry(
                    make_repo_spec("repo-a", actions=[{"id": bad_aid, "argv": ["python3", "--version"]}])
                )
            )


def test_registry_typed_action_param_binding_and_injection_rejection() -> None:
    data = _base_registry(
        make_repo_spec(
            "demo",
            actions=[
                {
                    "id": "sim_run",
                    "argv": ["python3", "run.py", "--tag", "{tag}", "--steps", "{steps}", "--dt", "{dt}", "--mode", "{mode}"],
                    "params": {
                        "tag": {"type": "string", "required": True, "pattern": "^[a-z0-9_-]{1,16}$", "max_length": 16},
                        "steps": {"type": "int", "required": False, "default": 10, "min": 1, "max": 100},
                        "dt": {"type": "float", "required": False, "default": 0.5, "min": 0.01, "max": 10.0},
                        "mode": {"type": "enum", "required": False, "default": "fast", "values": ["fast", "full"]},
                    },
                    "timeout_sec": 30,
                }
            ],
        )
    )
    reg = validate_registry_data(data)
    action = reg.get("demo").actions["sim_run"]

    argv, bound = bind_action_argv(action, {"tag": "exp_01", "steps": 25, "dt": 0.25, "mode": "full"})
    assert argv == ["python3", "run.py", "--tag", "exp_01", "--steps", "25", "--dt", "0.25", "--mode", "full"]
    assert bound == {"tag": "exp_01", "steps": 25, "dt": 0.25, "mode": "full"}

    # Defaults work
    argv_def, _ = bind_action_argv(action, {"tag": "run1"})
    assert argv_def == ["python3", "run.py", "--tag", "run1", "--steps", "10", "--dt", "0.5", "--mode", "fast"]

    # Shell injection / regex mismatch rejected
    with pytest.raises(ActionParamError):
        bind_action_argv(action, {"tag": "x;rm -rf /"})
    # Unknown param rejected
    with pytest.raises(ActionParamError):
        bind_action_argv(action, {"tag": "ok", "extra": "nope"})
    # Missing required param rejected
    with pytest.raises(ActionParamError):
        bind_action_argv(action, {})
    # Bool rejected for int/float
    with pytest.raises(ActionParamError):
        bind_action_argv(action, {"tag": "ok", "steps": True})
    # Out-of-bounds int/float rejected
    with pytest.raises(ActionParamError):
        bind_action_argv(action, {"tag": "ok", "steps": 500})
    with pytest.raises(ActionParamError):
        bind_action_argv(action, {"tag": "ok", "dt": float("nan")})
    # Invalid enum rejected
    with pytest.raises(ActionParamError):
        bind_action_argv(action, {"tag": "ok", "mode": "turbo"})

    # Malformed format-string placeholder rejected at registry load time
    bad_fmt = _base_registry(
        make_repo_spec(
            "demo",
            actions=[
                {
                    "id": "bad_fmt",
                    "argv": ["python3", "{tag.__class__}"],
                    "params": {"tag": {"type": "string", "pattern": "^[a-z]+$"}},
                }
            ],
        )
    )
    with pytest.raises(RegistryError):
        validate_registry_data(bad_fmt)

    # Placeholder in argv[0] rejected
    bad_exe = _base_registry(
        make_repo_spec(
            "demo",
            actions=[
                {
                    "id": "bad_exe",
                    "argv": ["{tool}", "--version"],
                    "params": {"tool": {"type": "string", "pattern": "^[a-z]+$"}},
                }
            ],
        )
    )
    with pytest.raises(RegistryError, match="argv\\[0\\]"):
        validate_registry_data(bad_exe)

    # Control characters in enum values rejected
    bad_enum = _base_registry(
        make_repo_spec(
            "demo",
            actions=[
                {
                    "id": "bad_enum",
                    "argv": ["python3", "-B", "run.py", "{mode}"],
                    "params": {"mode": {"type": "enum", "values": ["ok", "bad\nline"]}},
                }
            ],
        )
    )
    with pytest.raises(RegistryError, match="control characters"):
        validate_registry_data(bad_enum)

    # upstream_port colliding with another repo's hub_port rejected
    port_collision = _base_registry(
        make_repo_spec("repo-a", hub_port=8701),
        make_repo_spec(
            "repo-b",
            ui={
                "kind": "command",
                "hub_port": 8702,
                "command": ["python3", "-B", "app.py"],
                "upstream_port": 8701,
                "health_path": "/",
            },
        ),
    )
    with pytest.raises(RegistryError, match="collides"):
        validate_registry_data(port_collision)


def test_resolve_data_dir_priority_and_external_default(tmp_path: Path) -> None:
    cli_dir = tmp_path / "cli-data"
    env_dir = tmp_path / "env-data"
    xdg_dir = tmp_path / "xdg-data"

    assert resolve_data_dir(cli_dir, {"SETTLEMENT_HUB_DATA_DIR": str(env_dir)}) == cli_dir.resolve()
    assert resolve_data_dir(None, {"SETTLEMENT_HUB_DATA_DIR": str(env_dir)}) == env_dir.resolve()
    assert (
        resolve_data_dir(None, {"XDG_DATA_HOME": str(xdg_dir)})
        == (xdg_dir / "living-settlement-hub").resolve()
    )
    default_dir = resolve_data_dir(None, {})
    repo_root = Path(__file__).resolve().parents[2]
    assert not default_dir.is_relative_to(repo_root)


def test_load_registry_uses_loads_bounded_rejecting_depth_nan_and_overflow(tmp_path: Path) -> None:
    import json

    from hub.json_guard import MAX_HUB_JSON_DEPTH
    from hub.registry import MAX_REGISTRY_BYTES

    valid_base = json.dumps(_base_registry(make_repo_spec("humanoid-robotics", hub_port=8701)))
    assert valid_base.endswith("}")
    valid_prefix = valid_base[:-1]

    deep_val = ('{"a":' * (MAX_HUB_JSON_DEPTH + 1)) + "1" + ("}" * (MAX_HUB_JSON_DEPTH + 1))
    bad_payloads = [
        ("depth", f'{valid_prefix},"_extra":{deep_val}}}', r"nesting depth"),
        ("nan", f'{valid_prefix},"_extra":NaN}}', r"non-standard JSON constant"),
        ("inf", f'{valid_prefix},"_extra":Infinity}}', r"non-standard JSON constant"),
        ("overflow", f'{valid_prefix},"_extra":1e309}}', r"non-finite JSON float"),
    ]
    for label, raw, pattern in bad_payloads:
        p = tmp_path / f"bad_{label}.json"
        p.write_text(raw, encoding="utf-8")
        with pytest.raises(RegistryError, match=pattern):
            load_registry(p)

    # Invalid UTF-8 and oversized valid JSON registry files must raise RegistryError cleanly
    bad_utf8 = tmp_path / "bad_utf8.json"
    bad_utf8.write_bytes(b"\xff\xfe{}")
    with pytest.raises(RegistryError, match=r"unable to read registry file"):
        load_registry(bad_utf8)

    oversized = tmp_path / "oversized.json"
    pad_len = MAX_REGISTRY_BYTES - len(valid_base) + 64
    oversized.write_bytes((valid_prefix + (" " * pad_len) + "}").encode("ascii"))
    with pytest.raises(RegistryError, match=r"exceeds"):
        load_registry(oversized)

    # Non-regular paths (directory and POSIX FIFO) must be rejected without blocking
    dir_target = tmp_path / "reg_dir"
    dir_target.mkdir()
    with pytest.raises(RegistryError, match=r"not a regular file"):
        load_registry(dir_target)

    if hasattr(os, "mkfifo"):
        fifo_target = tmp_path / "reg_fifo.json"
        os.mkfifo(fifo_target)
        with pytest.raises(RegistryError, match=r"not a regular file"):
            load_registry(fifo_target)
