"""Tests for soft-contact MuJoCo 4.1.0 neural policy validation, parity, and Colab bundle."""

from __future__ import annotations

import base64
import copy
import json
import math
import struct
import sys
from pathlib import Path
from typing import Any

import pytest

REPO_ROOT = Path(__file__).resolve().parents[2]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from soft_contact import policy_runtime as pr  # noqa: E402
from soft_contact import verify_policies as vp  # noqa: E402


def _encode_f32_b64(values: list[float]) -> str:
    raw = struct.pack(f"<{len(values)}f", *[float(v) for v in values])
    return base64.b64encode(raw).decode("ascii")


def _load_benches() -> dict[str, dict[str, Any]]:
    benches_doc = json.loads(
        (REPO_ROOT / "project" / "data" / "soft-contact-benches.json").read_text(encoding="utf-8")
    )
    return {str(b["id"]): b for b in benches_doc["benches"]}


def _make_valid_policy_entry(bench_id: str, spec: dict[str, Any]) -> dict[str, Any]:
    nu = len(spec["actuator_names"])
    hidden = 8
    obs_dim = pr.SOFT_CONTACT_OBS_DIM
    w1 = [((i * 7 + j * 3) % 11 - 5) * 0.04 for i in range(hidden) for j in range(obs_dim)]
    b1 = [0.02 * (i - 3) for i in range(hidden)]
    w2 = [((i * 5 + j * 2) % 9 - 4) * 0.05 for i in range(nu) for j in range(hidden)]
    b2 = [0.01 * i for i in range(nu)]
    action_low = [0.0] * nu
    action_high = [120.0] * nu
    if bench_id == "diaper_soft_actuator_bench":
        action_low[0] = -0.18
        action_high[0] = 0.18

    entry: dict[str, Any] = {
        "bench_id": bench_id,
        "policy_id": f"{bench_id}_mlp_test",
        "xml_sha256": str(spec["xml_sha256"]),
        "obs_dim": obs_dim,
        "action_dim": nu,
        "policy_frame_skip": pr.DEFAULT_POLICY_FRAME_SKIP,
        "obs_clip": 10.0,
        "obs_mean": [0.0] * obs_dim,
        "obs_std": [1.0] * obs_dim,
        "action_low": action_low,
        "action_high": action_high,
        "layers": [
            {
                "name": "fc1",
                "in_dim": obs_dim,
                "out_dim": hidden,
                "activation": "tanh",
                "weight_f32_b64": _encode_f32_b64(w1),
                "bias_f32_b64": _encode_f32_b64(b1),
            },
            {
                "name": "out",
                "in_dim": hidden,
                "out_dim": nu,
                "activation": "linear",
                "weight_f32_b64": _encode_f32_b64(w2),
                "bias_f32_b64": _encode_f32_b64(b2),
            },
        ],
        "training_provenance": {
            "backend": "colab_mujoco_4.1.0",
            "algorithm": "separable_es_cem",
            "seed": 202601,
            "iterations": 40,
            "rollouts": 1600,
            "trained_at_utc": "2026-12-29T18:00:00Z",
        },
        "eval_metrics": {
            "baseline_nominal_peak_n": 14.0,
            "neural_nominal_peak_n": 9.8,
            "baseline_nominal_overshoot_pct": 40.0,
            "neural_nominal_overshoot_pct": 2.0,
            "baseline_stiff_peak_n": 18.5,
            "neural_stiff_peak_n": 10.2,
            "neural_steady_force_n": 9.9,
            "neural_rest_force_n": 0.0,
            "neural_hazards_nominal_suite": 0,
            "all_finite": True,
        },
        "parity_fixtures": [],
    }
    test_obs_list = [
        ("rest", [0.0] * obs_dim),
        ("nominal", [0.002, 0.002, 0.0, 0.0, 0.01, -0.01, 0.0, 0.0, 4.2, 1.1, 4.0, 0.0, 1.0, 0.5]),
        ("stiff_fast", [0.005, 0.004, -0.001, 0.0, 0.04, 0.03, 0.0, 0.0, 8.5, 1.8, 10.0, 45.0, 0.45, 2.0]),
    ]
    for label, obs in test_obs_list:
        expected = [round(float(v), 6) for v in pr.evaluate_mlp_f32(entry, obs)]
        entry["parity_fixtures"].append({"label": label, "obs": obs, "expected_action": expected})
    return entry


def _make_valid_bundle() -> dict[str, Any]:
    benches = _load_benches()
    return {
        "schema": pr.SOFT_CONTACT_POLICY_SCHEMA,
        "mujoco_version": "4.1.0",
        "obs_dim": pr.SOFT_CONTACT_OBS_DIM,
        "policy_frame_skip": pr.DEFAULT_POLICY_FRAME_SKIP,
        "simulation_only": True,
        "physical_operation_authorized": False,
        "clinical_or_pediatric_authorized": False,
        "manufacturing_release": False,
        "disclaimer": (
            "Personal hobby AI-assisted simulation-only soft-contact neural policies "
            "trained in MuJoCo 4.1.0. No clinical, pediatric, medical, flight, or "
            "physical hardware authorization."
        ),
        "policies": {
            bid: _make_valid_policy_entry(bid, spec) for bid, spec in sorted(benches.items())
        },
    }


def test_build_bench_obs_packs_and_sanitizes_inputs() -> None:
    obs3 = pr.build_bench_obs(
        [0.01, -0.02, 0.003],
        [0.1, -0.2, 0.05],
        contact_force_n=4.5,
        compression_mm=1.25,
        target_force_n=4.0,
        command_position_mm=30.0,
        pad_compliance=0.8,
        actuator_speed=1.2,
    )
    assert len(obs3) == pr.SOFT_CONTACT_OBS_DIM == 14
    assert math.isclose(obs3[0], 0.01, rel_tol=1e-6)
    assert math.isclose(obs3[3], 0.0, abs_tol=1e-7)
    assert math.isclose(obs3[7], 0.0, abs_tol=1e-7)
    assert math.isclose(obs3[8], 4.5, rel_tol=1e-6)
    assert math.isclose(obs3[13], 1.2, rel_tol=1e-6)

    obs_nan = pr.build_bench_obs(
        [float("nan"), float("inf"), float("-inf"), 0.004],
        [0.0, 0.0, 0.0, 0.0],
        contact_force_n=float("nan"),
        compression_mm=float("inf"),
        target_force_n=10.0,
        command_position_mm=0.0,
        pad_compliance=1.0,
        actuator_speed=0.5,
    )
    assert all(math.isfinite(x) for x in obs_nan)
    assert obs_nan[0] == 0.0
    assert math.isclose(obs_nan[3], 0.004, rel_tol=1e-6)


def test_validate_policy_bundle_accepts_valid_synthetic_bundle() -> None:
    benches = _load_benches()
    bundle = _make_valid_bundle()
    raw = json.dumps(bundle, sort_keys=True).encode("ascii")
    parsed = vp.validate_policy_bundle_bytes(raw, benches)
    assert set(parsed["policies"].keys()) == set(benches.keys())


@pytest.mark.parametrize(
    "mutator",
    [
        lambda d: d.__setitem__("schema", "wrong/schema/1"),
        lambda d: d.__setitem__("simulation_only", False),
        lambda d: d.__setitem__("physical_operation_authorized", True),
        lambda d: d.__setitem__("clinical_or_pediatric_authorized", True),
        lambda d: d.__setitem__("manufacturing_release", True),
        lambda d: d.__setitem__("obs_dim", 12),
        lambda d: d["policies"].pop("drone_fixture_assembly_bench"),
        lambda d: d["policies"]["bioprint_gripper_bench"].__setitem__("xml_sha256", "0" * 64),
        lambda d: d["policies"]["bioprint_gripper_bench"].__setitem__("action_dim", 3),
        lambda d: d["policies"]["bioprint_gripper_bench"].__setitem__("obs_std", [0.0] * 14),
        lambda d: d["policies"]["bioprint_gripper_bench"].__setitem__("action_low", [10.0, 10.0])
        or d["policies"]["bioprint_gripper_bench"].__setitem__("action_high", [10.0, 120.0]),
        lambda d: d["policies"]["bioprint_gripper_bench"].__setitem__("action_high", [1e38, 1e38]),
        lambda d: d["policies"]["bioprint_gripper_bench"].__setitem__("obs_clip", 1e38),
        lambda d: d["policies"]["bioprint_gripper_bench"].__setitem__("physical_operation_authorized", True),
        lambda d: d["policies"]["bioprint_gripper_bench"]["layers"][0].__setitem__(
            "bias_f32_b64", _encode_f32_b64([float("nan")] * 8)
        ),
        lambda d: d["policies"]["bioprint_gripper_bench"]["layers"][0].__setitem__(
            "weight_f32_b64", "not-valid-base64!!!"
        ),
        lambda d: d["policies"]["bioprint_gripper_bench"]["parity_fixtures"][0]["expected_action"].__setitem__(
            0, 999.0
        ),
        lambda d: d.__setitem__("__proto__", {"polluted": True}),
    ],
)
def test_validate_policy_bundle_fails_closed_on_mutations(mutator: Any) -> None:
    benches = _load_benches()
    bundle = copy.deepcopy(_make_valid_bundle())
    mutator(bundle)
    raw = json.dumps(bundle, sort_keys=True, allow_nan=True).encode("ascii")
    with pytest.raises(ValueError):
        pr.validate_policy_bundle_bytes(raw, benches)


def test_validate_policy_bundle_rejects_non_ascii_and_oversized_payload() -> None:
    benches = _load_benches()
    bundle = _make_valid_bundle()
    bundle["disclaimer"] = "Non-ASCII em-dash \u2014 rejected"
    with pytest.raises(ValueError):
        pr.validate_policy_bundle_bytes(json.dumps(bundle, ensure_ascii=False).encode("utf-8"), benches)

    big_bundle = _make_valid_bundle()
    big_bundle["disclaimer"] = "x" * (pr.MAX_POLICY_BUNDLE_BYTES + 128)
    with pytest.raises(ValueError):
        pr.validate_policy_bundle_bytes(json.dumps(big_bundle).encode("ascii"), benches)


def test_validate_policy_bundle_rejects_tampered_xml_and_empty_spec() -> None:
    benches = _load_benches()
    raw = json.dumps(_make_valid_bundle(), sort_keys=True).encode("ascii")

    tampered = copy.deepcopy(benches)
    tampered["bioprint_gripper_bench"]["mjcf_xml"] += "\n<!-- tampered -->"
    with pytest.raises(ValueError, match="mjcf_xml|xml_sha256"):
        pr.validate_policy_bundle_bytes(raw, tampered)

    no_sha = copy.deepcopy(benches)
    no_sha["bioprint_gripper_bench"]["xml_sha256"] = ""
    with pytest.raises(ValueError):
        pr.validate_policy_bundle_bytes(raw, no_sha)

    no_act = copy.deepcopy(benches)
    no_act["bioprint_gripper_bench"]["actuator_names"] = []
    with pytest.raises(ValueError):
        pr.validate_policy_bundle_bytes(raw, no_act)


def test_validate_policy_bundle_rejects_deep_json_overflow_and_duplicate_keys() -> None:
    benches = _load_benches()
    bundle = _make_valid_bundle()
    raw = json.dumps(bundle, sort_keys=True).encode("ascii")

    # Deep nesting fails with ValueError (never RecursionError)
    deep_raw = (b"[" * 1000) + b"0" + (b"]" * 1000)
    with pytest.raises(ValueError):
        pr.validate_policy_bundle_bytes(deep_raw, benches)

    # Float64 overflow literal rejected
    overflow_raw = raw[:-1] + b', "extra_overflow": 1e309}'
    with pytest.raises(ValueError):
        pr.validate_policy_bundle_bytes(overflow_raw, benches)

    # 400-digit integer converted to float32 raises ValueError (never uncaught OverflowError)
    huge_int_bundle = copy.deepcopy(bundle)
    huge_int_bundle["policies"]["bioprint_gripper_bench"]["obs_clip"] = int("9" * 400)
    with pytest.raises(ValueError):
        pr.validate_policy_bundle_bytes(json.dumps(huge_int_bundle).encode("ascii"), benches)

    # Duplicate-key JSON smuggling rejected
    smuggled_raw = b'{"simulation_only": false, ' + raw[1:]
    with pytest.raises(ValueError, match="Duplicate"):
        pr.validate_policy_bundle_bytes(smuggled_raw, benches)


def test_compile_policy_matches_evaluate_mlp_f32_and_exports_physics_helpers() -> None:
    bundle = _make_valid_bundle()
    entry = bundle["policies"]["bioprint_gripper_bench"]
    compiled = pr.compile_policy(entry)
    obs = entry["parity_fixtures"][1]["obs"]
    assert pr.evaluate_compiled_mlp_f32(compiled, obs) == pr.evaluate_mlp_f32(entry, obs)
    assert callable(pr.apply_actuator_controls)
    assert callable(pr.apply_material_and_damping_tuning)
    assert callable(pr.measure_workpiece_contact)
    # Backward-compatible re-exports on verify_policies
    assert vp.compile_policy is pr.compile_policy
    assert vp.evaluate_compiled_mlp_f32 is pr.evaluate_compiled_mlp_f32


def test_read_policy_bytes_bounded_rejects_oversized_and_symlink(tmp_path: Path) -> None:
    big_file = tmp_path / "big.json"
    big_file.write_bytes(b" " * (pr.MAX_POLICY_BUNDLE_BYTES + 16))
    with pytest.raises(ValueError):
        pr.read_policy_bytes_bounded(big_file)

    real_ok = tmp_path / "ok.json"
    real_ok.write_bytes(b"{}")
    sym = tmp_path / "link.json"
    sym.symlink_to(real_ok)
    with pytest.raises(ValueError):
        pr.read_policy_bytes_bounded(sym)

    # Missing file error must NOT leak parent host directory path
    missing = tmp_path / "secret_dir_name" / "nope.json"
    with pytest.raises(ValueError) as exc_info:
        pr.read_policy_bytes_bounded(missing)
    assert "nope.json" in str(exc_info.value)
    assert "secret_dir_name" not in str(exc_info.value)


def test_policy_runtime_standalone_json_fallback_and_obs_stat_bounds(monkeypatch: pytest.MonkeyPatch) -> None:
    """Exercise standalone Colab JSON depth/overflow/duplicate-key fallback and obs_mean/obs_std bounds."""
    monkeypatch.setattr(pr, "_hub_loads_bounded", None)
    monkeypatch.setattr(pr, "_hub_check_depth", None)
    assert pr.loads_bounded_json('{"ok": 1.5}') == {"ok": 1.5}
    with pytest.raises(ValueError):
        pr.loads_bounded_json("[" * 100 + "0" + "]" * 100)
    with pytest.raises(ValueError):
        pr.loads_bounded_json('{"x": 1e309}')
    with pytest.raises(ValueError):
        pr.loads_bounded_json('{"x": NaN}')
    with pytest.raises(ValueError):
        pr.loads_bounded_json('{"a": 1, "a": 2}')

    benches = _load_benches()
    for field in ("obs_mean", "obs_std"):
        mut = copy.deepcopy(_make_valid_bundle())
        mut["policies"]["bioprint_gripper_bench"][field] = [1e35] * 14
        with pytest.raises(ValueError):
            pr.validate_policy_bundle_bytes(json.dumps(mut).encode("ascii"), benches)


def test_checked_in_soft_contact_policies_bundle_and_parity() -> None:
    """Verify real Colab-trained project/data/soft-contact-policies.json offline."""
    policy_path = REPO_ROOT / "project" / "data" / "soft-contact-policies.json"
    assert policy_path.is_file(), "project/data/soft-contact-policies.json must exist"
    raw = pr.read_policy_bytes_bounded(policy_path)
    assert len(raw) <= pr.MAX_POLICY_BUNDLE_BYTES
    benches = _load_benches()
    bundle = pr.validate_policy_bundle_bytes(raw, benches)
    for bid, pol in bundle["policies"].items():
        em = pol["eval_metrics"]
        assert em["all_finite"] is True
        assert em["neural_hazards_nominal_suite"] == 0
        assert em["neural_nominal_peak_n"] < em["baseline_nominal_peak_n"], (
            f"{bid}: expected neural peak {em['neural_nominal_peak_n']} < baseline {em['baseline_nominal_peak_n']}"
        )
        assert len(pol["parity_fixtures"]) >= 3
