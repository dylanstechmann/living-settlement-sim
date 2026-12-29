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
    obs_dim = vp.SOFT_CONTACT_OBS_DIM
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
        "policy_frame_skip": vp.DEFAULT_POLICY_FRAME_SKIP,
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
        expected = [round(float(v), 6) for v in vp.evaluate_mlp_f32(entry, obs)]
        entry["parity_fixtures"].append(
            {"label": label, "obs": obs, "expected_action": expected}
        )
    return entry


def _make_valid_bundle() -> dict[str, Any]:
    benches = _load_benches()
    return {
        "schema": vp.SOFT_CONTACT_POLICY_SCHEMA,
        "mujoco_version": "4.1.0",
        "obs_dim": vp.SOFT_CONTACT_OBS_DIM,
        "policy_frame_skip": vp.DEFAULT_POLICY_FRAME_SKIP,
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
    obs3 = vp.build_bench_obs(
        [0.01, -0.02, 0.003],
        [0.1, -0.2, 0.05],
        contact_force_n=4.5,
        compression_mm=1.25,
        target_force_n=4.0,
        command_position_mm=30.0,
        pad_compliance=0.8,
        actuator_speed=1.2,
    )
    assert len(obs3) == vp.SOFT_CONTACT_OBS_DIM == 14
    assert math.isclose(obs3[0], 0.01, rel_tol=1e-6)
    assert math.isclose(obs3[3], 0.0, abs_tol=1e-7)
    assert math.isclose(obs3[7], 0.0, abs_tol=1e-7)
    assert math.isclose(obs3[8], 4.5, rel_tol=1e-6)
    assert math.isclose(obs3[13], 1.2, rel_tol=1e-6)

    obs_nan = vp.build_bench_obs(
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
        vp.validate_policy_bundle_bytes(raw, benches)


def test_validate_policy_bundle_rejects_non_ascii_and_oversized_payload() -> None:
    benches = _load_benches()
    bundle = _make_valid_bundle()
    bundle["disclaimer"] = "Non-ASCII em-dash \u2014 rejected"
    with pytest.raises(ValueError):
        vp.validate_policy_bundle_bytes(json.dumps(bundle, ensure_ascii=False).encode("utf-8"), benches)

    big_bundle = _make_valid_bundle()
    big_bundle["disclaimer"] = "x" * (vp.MAX_POLICY_BUNDLE_BYTES + 128)
    with pytest.raises(ValueError):
        vp.validate_policy_bundle_bytes(json.dumps(big_bundle).encode("ascii"), benches)


def test_checked_in_soft_contact_policies_bundle_and_parity() -> None:
    """Verify real Colab-trained project/data/soft-contact-policies.json offline."""
    policy_path = REPO_ROOT / "project" / "data" / "soft-contact-policies.json"
    assert policy_path.is_file(), "project/data/soft-contact-policies.json must exist"
    raw = policy_path.read_bytes()
    assert len(raw) <= vp.MAX_POLICY_BUNDLE_BYTES
    benches = _load_benches()
    bundle = vp.validate_policy_bundle_bytes(raw, benches)
    for bid, pol in bundle["policies"].items():
        em = pol["eval_metrics"]
        assert em["all_finite"] is True
        assert em["neural_hazards_nominal_suite"] == 0
        assert em["neural_nominal_peak_n"] < em["baseline_nominal_peak_n"], (
            f"{bid}: expected neural peak {em['neural_nominal_peak_n']} < baseline {em['baseline_nominal_peak_n']}"
        )
        assert len(pol["parity_fixtures"]) >= 3


def test_review_hardening_fail_closed_xml_hash_bounds_depth_and_compiled_mlp(tmp_path: Path) -> None:
    """RED->GREEN hardening tests from /review-team audit (Security, Correctness, API, Architecture)."""
    benches = _load_benches()
    bundle = _make_valid_bundle()
    raw = json.dumps(bundle, sort_keys=True).encode("ascii")

    # 1. Tampered mjcf_xml with stale bench xml_sha256 MUST fail closed
    tampered_benches = copy.deepcopy(benches)
    tampered_benches["bioprint_gripper_bench"]["mjcf_xml"] += "\n<!-- tampered -->"
    with pytest.raises(ValueError, match="mjcf_xml|xml_sha256"):
        vp.validate_policy_bundle_bytes(raw, tampered_benches)

    # 2. Missing/empty expected xml_sha256 or actuator_names MUST fail closed (never fail open)
    no_sha_benches = copy.deepcopy(benches)
    no_sha_benches["bioprint_gripper_bench"]["xml_sha256"] = ""
    with pytest.raises(ValueError):
        vp.validate_policy_bundle_bytes(raw, no_sha_benches)

    no_act_benches = copy.deepcopy(benches)
    no_act_benches["bioprint_gripper_bench"]["actuator_names"] = []
    with pytest.raises(ValueError):
        vp.validate_policy_bundle_bytes(raw, no_act_benches)

    # 3. Conflicting safety flag inside per-bench policy entry MUST fail closed
    bad_entry_flag = copy.deepcopy(bundle)
    bad_entry_flag["policies"]["bioprint_gripper_bench"]["physical_operation_authorized"] = True
    with pytest.raises(ValueError):
        vp.validate_policy_bundle_bytes(json.dumps(bad_entry_flag).encode("ascii"), benches)

    # 4. Extreme action_high or obs_clip (> 1e6) MUST fail closed
    bad_bounds = copy.deepcopy(bundle)
    bad_bounds["policies"]["bioprint_gripper_bench"]["action_high"] = [1e38, 1e38]
    with pytest.raises(ValueError):
        vp.validate_policy_bundle_bytes(json.dumps(bad_bounds).encode("ascii"), benches)

    bad_clip = copy.deepcopy(bundle)
    bad_clip["policies"]["bioprint_gripper_bench"]["obs_clip"] = 1e38
    with pytest.raises(ValueError):
        vp.validate_policy_bundle_bytes(json.dumps(bad_clip).encode("ascii"), benches)

    # 5. Deeply nested JSON (> 64 levels) raises ValueError cleanly (never RecursionError)
    deep_raw = (b"[" * 1000) + b"0" + (b"]" * 1000)
    with pytest.raises(ValueError):
        vp.validate_policy_bundle_bytes(deep_raw, benches)

    # 6. Float64 overflow literal (1e309 -> inf) in extra field raises ValueError cleanly
    overflow_raw = raw[:-1] + b', "extra_overflow": 1e309}'
    with pytest.raises(ValueError):
        vp.validate_policy_bundle_bytes(overflow_raw, benches)

    # 7. Public compile_policy + evaluate_compiled_mlp_f32 + public tuning/contact helpers
    assert hasattr(vp, "compile_policy")
    assert hasattr(vp, "evaluate_compiled_mlp_f32")
    assert hasattr(vp, "apply_material_and_damping_tuning")
    assert hasattr(vp, "measure_workpiece_contact")
    entry = bundle["policies"]["bioprint_gripper_bench"]
    compiled = vp.compile_policy(entry)
    obs = entry["parity_fixtures"][1]["obs"]
    assert vp.evaluate_compiled_mlp_f32(compiled, obs) == vp.evaluate_mlp_f32(entry, obs)

    # 8. Bounded file reader rejects oversized files and symlinks
    big_file = tmp_path / "big.json"
    big_file.write_bytes(b" " * (vp.MAX_POLICY_BUNDLE_BYTES + 16))
    with pytest.raises(ValueError):
        vp.read_policy_bytes_bounded(big_file)

    real_ok = tmp_path / "ok.json"
    real_ok.write_bytes(raw)
    sym = tmp_path / "link.json"
    sym.symlink_to(real_ok)
    with pytest.raises(ValueError):
        vp.read_policy_bytes_bounded(sym)

    # 9. mujoco_sidecar.py CLI exposes --policies-json and uses public verify_policies helpers
    sidecar_src = (REPO_ROOT / "soft_contact" / "mujoco_sidecar.py").read_text(encoding="ascii")
    assert "--policies-json" in sidecar_src
    assert "vp.compile_policy(" in sidecar_src
    assert "vp.evaluate_compiled_mlp_f32(" in sidecar_src
    assert "vp._apply_material_and_damping_tuning" not in sidecar_src
    assert "403" in sidecar_src and "415" in sidecar_src
