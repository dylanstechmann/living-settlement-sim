#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = ["mujoco==4.1.0", "numpy>=1.26"]
# ///
"""Fail-closed verifier for soft-contact MuJoCo 4.1.0 neural policy bundles.

Validates `project/data/soft-contact-policies.json` (`living-settlement-sim/soft-contact-policy/1`)
against `project/data/soft-contact-benches.json`:
  - pure-ASCII, <= 131,072 B (128 KiB), bounded JSON depth (64), zero duplicate/prototype keys
  - strict safety boundaries (`simulation_only: true`, `physical_operation_authorized: false`,
    `clinical_or_pediatric_authorized: false`, `manufacturing_release: false`)
  - exact per-bench `mjcf_xml` SHA-256 digest binding and `action_dim == nu`
  - strict Float32 base64 layer shapes and finiteness (`14`-dim obs -> `nu` actuators)
  - deterministic `parity_fixtures` matching `evaluate_compiled_mlp_f32()` within `< 1e-5`
  - real `MuJoCo 4.1.0` closed-loop evaluation rollouts (nominal, stiff, soft, rest, M01 gantry,
    extreme operator corners, and live-vs-JSON `eval_metrics` cross-check; skipped by `--no-physics`).

Core pure-stdlib policy validation and inference live in `soft_contact/policy_runtime.py`
and are re-exported here for backward compatibility.

Usage:
  uv run soft_contact/verify_policies.py --check
  python3 -B soft_contact/verify_policies.py --check --no-physics
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path
from typing import Any

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent
for p in (str(REPO_ROOT), str(SCRIPT_DIR)):
    if p not in sys.path:
        sys.path.insert(0, p)

try:
    from soft_contact import policy_runtime as pr
except ImportError:
    import policy_runtime as pr  # type: ignore[no-redef]

# Re-export pure-stdlib runtime symbols for backward compatibility with existing callers/tests.
DEFAULT_BENCHES_JSON = pr.DEFAULT_BENCHES_JSON
DEFAULT_POLICIES_JSON = pr.DEFAULT_POLICIES_JSON
SOFT_CONTACT_POLICY_SCHEMA = pr.SOFT_CONTACT_POLICY_SCHEMA
SOFT_CONTACT_OBS_DIM = pr.SOFT_CONTACT_OBS_DIM
DEFAULT_POLICY_FRAME_SKIP = pr.DEFAULT_POLICY_FRAME_SKIP
MAX_POLICY_BUNDLE_BYTES = pr.MAX_POLICY_BUNDLE_BYTES
MAX_POLICY_JSON_DEPTH = pr.MAX_POLICY_JSON_DEPTH
MAX_LAYERS = pr.MAX_LAYERS
MAX_LAYER_DIM = pr.MAX_LAYER_DIM
PARITY_TOLERANCE = pr.PARITY_TOLERANCE
OBS_STD_FLOOR = pr.OBS_STD_FLOOR
MAX_POLICY_SCALAR_BOUND = pr.MAX_POLICY_SCALAR_BOUND
MAX_OBS_STAT_BOUND = pr.MAX_OBS_STAT_BOUND
FORBIDDEN_KEYS = pr.FORBIDDEN_KEYS
SHA256_HEX_RE = pr.SHA256_HEX_RE
POLICY_ID_RE = pr.POLICY_ID_RE
BASE64_STRICT_RE = pr.BASE64_STRICT_RE
SUPPORTED_ACTIVATIONS = pr.SUPPORTED_ACTIVATIONS
REQUIRED_SAFETY_FLAGS = pr.REQUIRED_SAFETY_FLAGS

check_raw_json_nesting_depth = pr.check_raw_json_nesting_depth
loads_bounded_json = pr.loads_bounded_json
read_policy_bytes_bounded = pr.read_policy_bytes_bounded
decode_f32_b64 = pr.decode_f32_b64
encode_f32_b64 = pr.encode_f32_b64
build_bench_obs = pr.build_bench_obs
compile_policy = pr.compile_policy
evaluate_compiled_mlp_f32 = pr.evaluate_compiled_mlp_f32
evaluate_mlp_f32 = pr.evaluate_mlp_f32
validate_single_policy_entry = pr.validate_single_policy_entry
validate_policy_bundle_bytes = pr.validate_policy_bundle_bytes
load_benches_by_id = pr.load_benches_by_id
load_and_validate_policy_bundle = pr.load_and_validate_policy_bundle
apply_actuator_controls = pr.apply_actuator_controls
apply_material_and_damping_tuning = pr.apply_material_and_damping_tuning
measure_workpiece_contact = pr.measure_workpiece_contact


def rollout_bench_mujoco(
    bench_spec: dict[str, Any],
    policy: dict[str, Any] | None,
    *,
    target_force_n: float,
    command_position_mm: float = 0.0,
    pad_compliance: float = 1.0,
    actuator_speed: float = 0.5,
    steps: int = 500,
) -> dict[str, Any]:
    """Run one deterministic MuJoCo 4.1.0 rollout (baseline when policy is None, else neural MLP)."""
    import mujoco
    import numpy as np

    safe_force = max(0.0, float(target_force_n))
    safe_pos = max(-180.0, min(180.0, float(command_position_mm)))
    safe_comp = max(0.2, min(2.5, float(pad_compliance)))
    safe_speed = max(0.1, min(3.0, float(actuator_speed)))

    model = mujoco.MjModel.from_xml_string(str(bench_spec["mjcf_xml"]))
    data = mujoco.MjData(model)
    base_solref = model.geom_solref.copy()
    base_damping = model.dof_damping.copy()

    wp_id = int(mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_BODY, str(bench_spec["workpiece_body_name"])))
    prim_name = bench_spec.get("primary_contact_body")
    prim_id = int(mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_BODY, str(prim_name))) if prim_name else -1
    comp_name = bench_spec.get("compliance_joint_name")
    comp_adr = -1
    if comp_name:
        jid = int(mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_JOINT, str(comp_name)))
        if jid >= 0:
            comp_adr = int(model.jnt_qposadr[jid])
    wp_dofs = {d for d in range(int(model.nv)) if int(model.dof_bodyid[d]) == wp_id}

    force_mode = str(bench_spec.get("force_aggregation_mode", "total_workpiece_normal"))
    control_map = list(bench_spec.get("actuator_control_map", []))
    threshold_n = float(bench_spec.get("hazard_threshold_n", 12.0))
    timestep_s = float(bench_spec.get("timestep_s", 0.002))
    compiled = compile_policy(policy) if policy is not None else None
    frame_skip = int(compiled["policy_frame_skip"]) if compiled is not None else 1

    mujoco.mj_resetData(model, data)
    apply_material_and_damping_tuning(
        model, base_solref, base_damping, wp_dofs, timestep_s, safe_comp, safe_speed
    )
    mujoco.mj_forward(model, data)

    c_vec = np.zeros(6, dtype=np.float64)
    peak_force_n = 0.0
    last_force_n = 0.0
    last_comp_mm = 0.0
    last_ncon = 0
    all_finite = True
    non_finite_step = -1
    tail_forces: list[float] = []

    if compiled is None:
        apply_actuator_controls(data, control_map, safe_force, safe_pos)

    for s in range(steps):
        if compiled is not None and (s % frame_skip == 0):
            obs = build_bench_obs(
                data.qpos,
                data.qvel,
                last_force_n,
                last_comp_mm,
                safe_force,
                safe_pos,
                safe_comp,
                safe_speed,
            )
            ctrl = evaluate_compiled_mlp_f32(compiled, obs)
            for idx, val in enumerate(ctrl):
                data.ctrl[idx] = val

        mujoco.mj_step(model, data)
        if not (
            np.all(np.isfinite(data.qpos))
            and np.all(np.isfinite(data.qvel))
            and np.all(np.isfinite(data.sensordata))
        ):
            all_finite = False
            non_finite_step = s
            break
        last_force_n, last_comp_mm, last_ncon = measure_workpiece_contact(
            mujoco, model, data, wp_id, prim_id, comp_adr, force_mode, c_vec
        )
        if last_force_n > peak_force_n:
            peak_force_n = last_force_n
        if s >= steps - 100:
            tail_forces.append(last_force_n)

    steady_force_n = sum(tail_forces) / len(tail_forces) if tail_forces else last_force_n
    return {
        "all_finite": all_finite,
        "non_finite_step": non_finite_step,
        "peak_force_n": round(peak_force_n, 4),
        "steady_force_n": round(steady_force_n, 4),
        "last_force_n": round(last_force_n, 4),
        "compression_mm": round(last_comp_mm, 4),
        "active_contacts": int(last_ncon),
        "hazard_triggered": bool(peak_force_n > threshold_n),
        "end_qpos": [round(float(v), 6) for v in data.qpos],
    }


def verify_physics_rollouts(
    bundle: dict[str, Any], benches: dict[str, dict[str, Any]]
) -> list[str]:
    """Verify every bundled policy in real MuJoCo 4.1.0 against baseline, corners, and JSON metrics."""
    import mujoco

    if str(mujoco.__version__) != "4.1.0":
        raise RuntimeError(f"Expected mujoco==4.1.0, got {mujoco.__version__}")

    summary_lines: list[str] = []
    for bid in sorted(benches.keys()):
        spec = benches[bid]
        pol = bundle["policies"][bid]
        em = pol["eval_metrics"]
        nom_f = float(spec["nominal_command_n"])
        thresh_n = float(spec["hazard_threshold_n"])

        base_nom = rollout_bench_mujoco(spec, None, target_force_n=nom_f, pad_compliance=1.0, actuator_speed=0.5)
        neur_nom = rollout_bench_mujoco(spec, pol, target_force_n=nom_f, pad_compliance=1.0, actuator_speed=0.5)
        base_stiff = rollout_bench_mujoco(spec, None, target_force_n=nom_f, pad_compliance=0.45, actuator_speed=1.5)
        neur_stiff = rollout_bench_mujoco(spec, pol, target_force_n=nom_f, pad_compliance=0.45, actuator_speed=1.5)
        neur_soft = rollout_bench_mujoco(spec, pol, target_force_n=nom_f, pad_compliance=1.8, actuator_speed=0.5)
        neur_rest = rollout_bench_mujoco(spec, pol, target_force_n=0.0, pad_compliance=1.0, actuator_speed=0.5)

        suite: list[tuple[str, dict[str, Any]]] = [
            ("nominal", neur_nom),
            ("stiff_0.45x", neur_stiff),
            ("soft_1.8x", neur_soft),
            ("rest_0N", neur_rest),
        ]
        if bid == "diaper_soft_actuator_bench":
            neur_x = rollout_bench_mujoco(
                spec, pol, target_force_n=nom_f, command_position_mm=90.0, pad_compliance=1.0, actuator_speed=0.8
            )
            suite.append(("gantry_x_90mm", neur_x))
            if abs(neur_x["end_qpos"][0] - 0.090) > 0.025:
                raise ValueError(
                    f"{bid} [gantry_x_90mm]: tracking error too high: end_qpos[0]={neur_x['end_qpos'][0]} vs 0.090 m"
                )

        for scen_name, res in suite:
            if not res["all_finite"]:
                raise ValueError(
                    f"{bid} [{scen_name}]: non-finite MuJoCo state at step {res['non_finite_step']}"
                )
            if res["hazard_triggered"]:
                raise ValueError(
                    f"{bid} [{scen_name}]: neural rollout triggered hazard peak={res['peak_force_n']} > {thresh_n}"
                )

        if neur_nom["active_contacts"] < 1:
            raise ValueError(f"{bid} [nominal]: neural rollout failed to establish contact")
        if abs(neur_nom["steady_force_n"] - nom_f) > max(1.0, 0.20 * nom_f):
            raise ValueError(
                f"{bid} [nominal]: neural steady force {neur_nom['steady_force_n']} N deviates too far from nominal {nom_f} N"
            )
        if neur_nom["peak_force_n"] >= base_nom["peak_force_n"]:
            raise ValueError(
                f"{bid} [nominal]: neural peak {neur_nom['peak_force_n']} N did not beat baseline {base_nom['peak_force_n']} N"
            )
        if neur_stiff["peak_force_n"] >= base_stiff["peak_force_n"]:
            raise ValueError(
                f"{bid} [stiff_0.45x]: neural peak {neur_stiff['peak_force_n']} N did not beat baseline {base_stiff['peak_force_n']} N"
            )
        if neur_rest["steady_force_n"] > 0.5:
            raise ValueError(f"{bid} [rest_0N]: neural rest force {neur_rest['steady_force_n']} N > 0.5 N")

        metric_checks = (
            ("baseline_nominal_peak_n", base_nom["peak_force_n"]),
            ("neural_nominal_peak_n", neur_nom["peak_force_n"]),
            ("baseline_stiff_peak_n", base_stiff["peak_force_n"]),
            ("neural_stiff_peak_n", neur_stiff["peak_force_n"]),
            ("neural_steady_force_n", neur_nom["steady_force_n"]),
            ("neural_rest_force_n", neur_rest["steady_force_n"]),
        )
        for mkey, live_val in metric_checks:
            if abs(float(em[mkey]) - float(live_val)) > 0.05:
                raise ValueError(
                    f"{bid}: committed eval_metrics.{mkey}={em[mkey]} != live MuJoCo 4.1.0 {live_val}"
                )

        for corner_label, c_force, c_pos, c_comp, c_spd in (
            ("extreme_stiff_fast_200N", 200.0, 180.0, 0.2, 3.0),
            ("extreme_soft_slow_200N", 200.0, -180.0, 2.5, 0.1),
        ):
            ext = rollout_bench_mujoco(
                spec,
                pol,
                target_force_n=c_force,
                command_position_mm=c_pos,
                pad_compliance=c_comp,
                actuator_speed=c_spd,
                steps=100,
            )
            if not ext["all_finite"]:
                raise ValueError(
                    f"{bid} [{corner_label}]: non-finite state at step {ext['non_finite_step']}"
                )

        summary_lines.append(
            f"  [PASS] {bid} ({pol['policy_id']}): "
            f"nom {base_nom['peak_force_n']:.2f}->{neur_nom['peak_force_n']:.2f} N | "
            f"stiff {base_stiff['peak_force_n']:.2f}->{neur_stiff['peak_force_n']:.2f} N | "
            f"steady={neur_nom['steady_force_n']:.2f} N | rest={neur_rest['steady_force_n']:.3f} N"
        )
    return summary_lines


def verify_policies_main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Verify soft-contact MuJoCo 4.1.0 neural policy bundle.",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Optional CLI compatibility flag (validation always runs).",
    )
    parser.add_argument(
        "--no-physics",
        action="store_true",
        help="Skip MuJoCo 4.1.0 closed-loop physics rollouts (stdlib schema + parity only).",
    )
    parser.add_argument(
        "--policies",
        type=Path,
        default=DEFAULT_POLICIES_JSON,
        help="Path to soft-contact-policies.json bundle.",
    )
    parser.add_argument(
        "--benches",
        type=Path,
        default=DEFAULT_BENCHES_JSON,
        help="Path to soft-contact-benches.json definitions.",
    )
    args = parser.parse_args(argv)

    try:
        benches = load_benches_by_id(args.benches)
        raw = read_policy_bytes_bounded(args.policies)
        bundle = validate_policy_bundle_bytes(raw, benches)
        summary_lines: list[str] = []
        if not args.no_physics:
            summary_lines = verify_physics_rollouts(bundle, benches)
    except (ValueError, RuntimeError, OSError) as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1

    for line in summary_lines:
        print(line)
    mode = "schema+parity" if args.no_physics else "schema+parity+mujoco-4.1.0"
    print(
        f"OK ({mode}): verified {len(bundle['policies'])} soft-contact policies "
        f"({len(raw)} bytes <= {MAX_POLICY_BUNDLE_BYTES} B) in {args.policies.name}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(verify_policies_main())
