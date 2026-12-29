#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = ["mujoco==4.1.0", "numpy>=1.26"]
# ///
"""Fail-closed verifier and Float32 MLP inference helpers for soft-contact bench policies.

Validates `project/data/soft-contact-policies.json` (`living-settlement-sim/soft-contact-policy/1`)
against `project/data/soft-contact-benches.json`:
  - pure-ASCII, <= 131,072 B (128 KiB) bundle budget, zero forbidden prototype keys
  - strict safety boundaries (`simulation_only: true`, `physical_operation_authorized: false`,
    `clinical_or_pediatric_authorized: false`, `manufacturing_release: false`)
  - exact per-bench `xml_sha256` match against `soft-contact-benches.json`
  - strict Float32 base64 layer shapes and finiteness (`14`-dim obs -> `nu` actuators)
  - deterministic `parity_fixtures` matching `evaluate_mlp_f32()` within `< 1e-5`
  - real `MuJoCo 4.1.0` closed-loop evaluation rollouts (`--check` CLI) verifying
    all-finite trajectories, zero hazards across nominal & perturbed compliance/speed
    sweeps, rest release, and strictly lower peak overshoot than open-loop baseline.

Core schema/parity helpers are pure Python stdlib so `hub/tests` can import and test
fail-closed invariants without requiring `mujoco` or `numpy`.

Usage:
  uv run soft_contact/verify_policies.py --check
  python3 -B soft_contact/verify_policies.py --check --no-physics
"""

from __future__ import annotations

import argparse
import base64
import json
import math
import re
import struct
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_BENCHES_JSON = REPO_ROOT / "project" / "data" / "soft-contact-benches.json"
DEFAULT_POLICIES_JSON = REPO_ROOT / "project" / "data" / "soft-contact-policies.json"

SOFT_CONTACT_POLICY_SCHEMA = "living-settlement-sim/soft-contact-policy/1"
SOFT_CONTACT_OBS_DIM = 14
DEFAULT_POLICY_FRAME_SKIP = 5
MAX_POLICY_BUNDLE_BYTES = 131_072
MAX_LAYERS = 16
MAX_LAYER_DIM = 256
PARITY_TOLERANCE = 1e-5
OBS_STD_FLOOR = 1e-6

FORBIDDEN_KEYS = frozenset({"__proto__", "constructor", "prototype"})
SHA256_HEX_RE = re.compile(r"^[0-9a-f]{64}$")
POLICY_ID_RE = re.compile(r"^[A-Za-z0-9_.-]{1,64}$")
BASE64_STRICT_RE = re.compile(r"^[A-Za-z0-9+/]+={0,2}$")
SUPPORTED_ACTIVATIONS = frozenset({"tanh", "relu", "linear"})
REQUIRED_SAFETY_FLAGS: dict[str, bool] = {
    "simulation_only": True,
    "physical_operation_authorized": False,
    "clinical_or_pediatric_authorized": False,
    "manufacturing_release": False,
}


def _reject_non_finite_constant(token: str) -> Any:
    raise ValueError(f"Non-finite JSON constant not permitted: {token!r}")


def _is_printable_ascii(text: str) -> bool:
    return all(32 <= ord(ch) <= 126 for ch in text)


def _check_no_forbidden_keys_recursive(obj: Any, path: str = "root", depth: int = 0) -> None:
    if depth > 64:
        raise ValueError(f"{path}: JSON nesting depth exceeds 64")
    if isinstance(obj, dict):
        for k, v in obj.items():
            if not isinstance(k, str):
                raise ValueError(f"{path}: object key must be string")
            if k in FORBIDDEN_KEYS:
                raise ValueError(f"{path}: forbidden key {k!r}")
            if not _is_printable_ascii(k):
                raise ValueError(f"{path}: non-ASCII key {k!r}")
            _check_no_forbidden_keys_recursive(v, f"{path}.{k}", depth + 1)
    elif isinstance(obj, list):
        for idx, item in enumerate(obj):
            _check_no_forbidden_keys_recursive(item, f"{path}[{idx}]", depth + 1)
    elif isinstance(obj, str):
        if not _is_printable_ascii(obj):
            raise ValueError(f"{path}: string contains non-printable-ASCII characters")


def _require_strict_int(val: Any, label: str, min_val: int | None = None, max_val: int | None = None) -> int:
    if isinstance(val, bool) or not isinstance(val, int):
        raise ValueError(f"{label}: expected int, got {type(val).__name__}")
    if min_val is not None and val < min_val:
        raise ValueError(f"{label}: {val} < {min_val}")
    if max_val is not None and val > max_val:
        raise ValueError(f"{label}: {val} > {max_val}")
    return val


def _require_finite_f32(val: Any, label: str) -> float:
    if isinstance(val, bool) or not isinstance(val, (int, float)):
        raise ValueError(f"{label}: expected finite float, got {type(val).__name__}")
    f = float(val)
    if not math.isfinite(f):
        raise ValueError(f"{label}: non-finite value {f!r}")
    try:
        packed = struct.pack("<f", f)
        unpacked = struct.unpack("<f", packed)[0]
    except OverflowError as exc:
        raise ValueError(f"{label}: float32 overflow {f!r}") from exc
    if not math.isfinite(unpacked):
        raise ValueError(f"{label}: non-finite float32 {f!r}")
    return float(unpacked)


def decode_f32_b64(b64_text: Any, expected_count: int, label: str) -> list[float]:
    if not isinstance(b64_text, str) or not b64_text:
        raise ValueError(f"{label}: missing base64 float32 string")
    clean = b64_text.strip()
    if len(clean) == 0 or len(clean) % 4 != 0 or not BASE64_STRICT_RE.match(clean):
        raise ValueError(f"{label}: invalid base64 format")
    try:
        raw = base64.b64decode(clean.encode("ascii"), validate=True)
    except Exception as exc:
        raise ValueError(f"{label}: base64 decode error: {exc}") from exc
    expected_bytes = expected_count * 4
    if len(raw) != expected_bytes:
        raise ValueError(f"{label}: byte length {len(raw)} != expected {expected_bytes}")
    vals = list(struct.unpack(f"<{expected_count}f", raw))
    for i, v in enumerate(vals):
        if not math.isfinite(v):
            raise ValueError(f"{label}[{i}]: non-finite float32 weight/bias")
    return vals


def encode_f32_b64(values: list[float] | Any) -> str:
    floats = [float(v) for v in values]
    for i, v in enumerate(floats):
        if not math.isfinite(v):
            raise ValueError(f"encode_f32_b64[{i}]: non-finite value")
    raw = struct.pack(f"<{len(floats)}f", *floats)
    return base64.b64encode(raw).decode("ascii")


def build_bench_obs(
    qpos: Any,
    qvel: Any,
    contact_force_n: float,
    compression_mm: float,
    target_force_n: float,
    command_position_mm: float,
    pad_compliance: float,
    actuator_speed: float,
) -> list[float]:
    """Pack fixed 14-element soft-contact observation vector identically across runtimes."""
    out = [0.0] * SOFT_CONTACT_OBS_DIM
    if qpos is not None:
        for i in range(min(4, len(qpos))):
            v = float(qpos[i])
            out[i] = v if math.isfinite(v) else 0.0
    if qvel is not None:
        for i in range(min(4, len(qvel))):
            v = float(qvel[i])
            out[4 + i] = v if math.isfinite(v) else 0.0

    scalars = (
        contact_force_n,
        compression_mm,
        target_force_n,
        command_position_mm,
        pad_compliance,
        actuator_speed,
    )
    for idx, raw_s in enumerate(scalars):
        sv = float(raw_s)
        out[8 + idx] = sv if math.isfinite(sv) else 0.0
    return out


def _compile_policy_layers(policy: dict[str, Any]) -> tuple[list[float], list[float], float, list[float], list[float], list[tuple[int, int, str, list[float], list[float]]]]:
    obs_dim = _require_strict_int(policy.get("obs_dim"), "obs_dim", SOFT_CONTACT_OBS_DIM, SOFT_CONTACT_OBS_DIM)
    action_dim = _require_strict_int(policy.get("action_dim"), "action_dim", 1, 16)
    obs_clip = _require_finite_f32(policy.get("obs_clip", 10.0), "obs_clip")
    if obs_clip <= 0.0:
        raise ValueError(f"obs_clip must be > 0, got {obs_clip}")

    raw_mean = policy.get("obs_mean")
    raw_std = policy.get("obs_std")
    if not isinstance(raw_mean, list) or len(raw_mean) != obs_dim:
        raise ValueError(f"obs_mean must have length {obs_dim}")
    if not isinstance(raw_std, list) or len(raw_std) != obs_dim:
        raise ValueError(f"obs_std must have length {obs_dim}")
    obs_mean = [_require_finite_f32(v, f"obs_mean[{i}]") for i, v in enumerate(raw_mean)]
    obs_std = []
    for i, v in enumerate(raw_std):
        sv = _require_finite_f32(v, f"obs_std[{i}]")
        if sv <= 0.0:
            raise ValueError(f"obs_std[{i}] must be > 0, got {sv}")
        obs_std.append(max(sv, OBS_STD_FLOOR))

    raw_low = policy.get("action_low")
    raw_high = policy.get("action_high")
    if not isinstance(raw_low, list) or len(raw_low) != action_dim:
        raise ValueError(f"action_low must have length {action_dim}")
    if not isinstance(raw_high, list) or len(raw_high) != action_dim:
        raise ValueError(f"action_high must have length {action_dim}")
    action_low = [_require_finite_f32(v, f"action_low[{i}]") for i, v in enumerate(raw_low)]
    action_high = [_require_finite_f32(v, f"action_high[{i}]") for i, v in enumerate(raw_high)]
    for i in range(action_dim):
        if action_low[i] >= action_high[i]:
            raise ValueError(f"action_low[{i}]={action_low[i]} >= action_high[{i}]={action_high[i]}")

    raw_layers = policy.get("layers")
    if not isinstance(raw_layers, list) or not (1 <= len(raw_layers) <= MAX_LAYERS):
        raise ValueError(f"layers must contain 1..{MAX_LAYERS} entries")

    layers: list[tuple[int, int, str, list[float], list[float]]] = []
    expected_in = obs_dim
    for li, layer in enumerate(raw_layers):
        if not isinstance(layer, dict):
            raise ValueError(f"layers[{li}] must be an object")
        in_dim = _require_strict_int(layer.get("in_dim"), f"layers[{li}].in_dim", 1, MAX_LAYER_DIM)
        out_dim = _require_strict_int(layer.get("out_dim"), f"layers[{li}].out_dim", 1, MAX_LAYER_DIM)
        if in_dim != expected_in:
            raise ValueError(f"layers[{li}].in_dim={in_dim} != expected {expected_in}")
        act_raw = layer.get("activation")
        if not isinstance(act_raw, str) or act_raw.strip().lower() not in SUPPORTED_ACTIVATIONS:
            raise ValueError(f"layers[{li}].activation invalid: {act_raw!r}")
        act = act_raw.strip().lower()
        weights = decode_f32_b64(layer.get("weight_f32_b64"), out_dim * in_dim, f"layers[{li}].weight_f32_b64")
        biases = decode_f32_b64(layer.get("bias_f32_b64"), out_dim, f"layers[{li}].bias_f32_b64")
        layers.append((in_dim, out_dim, act, weights, biases))
        expected_in = out_dim

    if expected_in != action_dim:
        raise ValueError(f"final layer out_dim={expected_in} != action_dim={action_dim}")

    return obs_mean, obs_std, obs_clip, action_low, action_high, layers


def evaluate_mlp_f32(policy: dict[str, Any], obs_in: list[float] | Any) -> list[float]:
    """Evaluate a validated soft-contact Float32 MLP policy with exact cross-runtime math."""
    obs_mean, obs_std, obs_clip, action_low, action_high, layers = _compile_policy_layers(policy)
    obs_dim = len(obs_mean)
    x = [0.0] * obs_dim
    for i in range(obs_dim):
        raw = float(obs_in[i]) if i < len(obs_in) else 0.0
        if not math.isfinite(raw):
            norm = 0.0
        else:
            norm = (raw - obs_mean[i]) / obs_std[i]
            if not math.isfinite(norm):
                norm = 0.0
            elif norm > obs_clip:
                norm = obs_clip
            elif norm < -obs_clip:
                norm = -obs_clip
        x[i] = norm

    for in_dim, out_dim, act, weights, biases in layers:
        y = [0.0] * out_dim
        for o in range(out_dim):
            acc = biases[o]
            row_off = o * in_dim
            for i in range(in_dim):
                acc += weights[row_off + i] * x[i]
            if act == "tanh":
                acc = math.tanh(acc)
            elif act == "relu":
                acc = acc if acc > 0.0 else 0.0
            y[o] = acc
        x = y

    out = [0.0] * len(action_low)
    for o in range(len(action_low)):
        lo = action_low[o]
        hi = action_high[o]
        center = 0.5 * (lo + hi)
        half_span = 0.5 * (hi - lo)
        val = center + half_span * math.tanh(x[o]) if math.isfinite(x[o]) else center
        if val < lo:
            val = lo
        elif val > hi:
            val = hi
        out[o] = float(val)
    return out


def validate_single_policy_entry(
    bench_id: str,
    entry: Any,
    bench_spec: dict[str, Any],
) -> dict[str, Any]:
    if not isinstance(entry, dict):
        raise ValueError(f"policies[{bench_id!r}] must be an object")
    if entry.get("bench_id") != bench_id:
        raise ValueError(f"policies[{bench_id!r}].bench_id={entry.get('bench_id')!r} mismatch")

    policy_id = entry.get("policy_id")
    if not isinstance(policy_id, str) or not POLICY_ID_RE.match(policy_id):
        raise ValueError(f"policies[{bench_id!r}].policy_id invalid: {policy_id!r}")

    expected_sha = str(bench_spec.get("xml_sha256", "")).strip().lower()
    got_sha = entry.get("xml_sha256")
    if not isinstance(got_sha, str) or not SHA256_HEX_RE.match(got_sha.strip().lower()):
        raise ValueError(f"policies[{bench_id!r}].xml_sha256 invalid")
    if expected_sha and got_sha.strip().lower() != expected_sha:
        raise ValueError(
            f"policies[{bench_id!r}].xml_sha256 ({got_sha[:12]}) != bench xml_sha256 ({expected_sha[:12]})"
        )

    expected_nu = len(bench_spec.get("actuator_names", []))
    action_dim = _require_strict_int(entry.get("action_dim"), f"{bench_id}.action_dim", 1, 16)
    if expected_nu > 0 and action_dim != expected_nu:
        raise ValueError(f"policies[{bench_id!r}].action_dim={action_dim} != expected nu={expected_nu}")

    _require_strict_int(entry.get("policy_frame_skip"), f"{bench_id}.policy_frame_skip", 1, 50)
    _compile_policy_layers(entry)

    # Validate provenance & eval metrics objects
    prov = entry.get("training_provenance")
    if not isinstance(prov, dict):
        raise ValueError(f"policies[{bench_id!r}].training_provenance must be an object")
    for req_str in ("backend", "algorithm", "trained_at_utc"):
        if not isinstance(prov.get(req_str), str) or not prov[req_str].strip():
            raise ValueError(f"policies[{bench_id!r}].training_provenance.{req_str} missing")
    _require_strict_int(prov.get("seed"), f"{bench_id}.training_provenance.seed", 0)
    _require_strict_int(prov.get("iterations"), f"{bench_id}.training_provenance.iterations", 1)
    _require_strict_int(prov.get("rollouts"), f"{bench_id}.training_provenance.rollouts", 1)

    em = entry.get("eval_metrics")
    if not isinstance(em, dict):
        raise ValueError(f"policies[{bench_id!r}].eval_metrics must be an object")
    if em.get("all_finite") is not True:
        raise ValueError(f"policies[{bench_id!r}].eval_metrics.all_finite must be True")
    _require_strict_int(em.get("neural_hazards_nominal_suite"), f"{bench_id}.eval_metrics.neural_hazards_nominal_suite", 0)
    for num_k in (
        "baseline_nominal_peak_n",
        "neural_nominal_peak_n",
        "baseline_nominal_overshoot_pct",
        "neural_nominal_overshoot_pct",
        "baseline_stiff_peak_n",
        "neural_stiff_peak_n",
        "neural_steady_force_n",
        "neural_rest_force_n",
    ):
        _require_finite_f32(em.get(num_k), f"{bench_id}.eval_metrics.{num_k}")

    # Verify deterministic parity fixtures to < 1e-5
    fixtures = entry.get("parity_fixtures")
    if not isinstance(fixtures, list) or len(fixtures) < 3:
        raise ValueError(f"policies[{bench_id!r}].parity_fixtures must contain >= 3 fixtures")
    for fi, fx in enumerate(fixtures):
        if not isinstance(fx, dict):
            raise ValueError(f"policies[{bench_id!r}].parity_fixtures[{fi}] must be an object")
        obs = fx.get("obs")
        exp = fx.get("expected_action")
        if not isinstance(obs, list) or len(obs) != SOFT_CONTACT_OBS_DIM:
            raise ValueError(f"policies[{bench_id!r}].parity_fixtures[{fi}].obs length != {SOFT_CONTACT_OBS_DIM}")
        if not isinstance(exp, list) or len(exp) != action_dim:
            raise ValueError(f"policies[{bench_id!r}].parity_fixtures[{fi}].expected_action length != {action_dim}")
        obs_vals = [_require_finite_f32(v, f"{bench_id}.parity[{fi}].obs[{j}]") for j, v in enumerate(obs)]
        exp_vals = [_require_finite_f32(v, f"{bench_id}.parity[{fi}].exp[{j}]") for j, v in enumerate(exp)]
        got_vals = evaluate_mlp_f32(entry, obs_vals)
        max_diff = max(abs(a - b) for a, b in zip(got_vals, exp_vals, strict=True))
        if max_diff > PARITY_TOLERANCE:
            raise ValueError(
                f"policies[{bench_id!r}].parity_fixtures[{fi}] max_abs_diff={max_diff:.3e} > {PARITY_TOLERANCE}"
            )
    return entry


def validate_policy_bundle_bytes(
    raw: bytes,
    benches_by_id: dict[str, dict[str, Any]],
) -> dict[str, Any]:
    if not raw:
        raise ValueError("Empty soft-contact policy bundle")
    if len(raw) > MAX_POLICY_BUNDLE_BYTES:
        raise ValueError(
            f"Policy bundle size {len(raw)} bytes exceeds <= {MAX_POLICY_BUNDLE_BYTES} byte budget"
        )
    try:
        text = raw.decode("ascii")
    except UnicodeDecodeError as exc:
        raise ValueError(f"Policy bundle must be pure ASCII: {exc}") from exc

    doc = json.loads(text, parse_constant=_reject_non_finite_constant)
    if not isinstance(doc, dict):
        raise ValueError("Policy bundle root must be a JSON object")
    _check_no_forbidden_keys_recursive(doc)

    if doc.get("schema") != SOFT_CONTACT_POLICY_SCHEMA:
        raise ValueError(f"Unsupported schema: {doc.get('schema')!r}")
    if doc.get("mujoco_version") != "4.1.0":
        raise ValueError(f"Expected mujoco_version='4.1.0', got {doc.get('mujoco_version')!r}")
    _require_strict_int(doc.get("obs_dim"), "obs_dim", SOFT_CONTACT_OBS_DIM, SOFT_CONTACT_OBS_DIM)
    _require_strict_int(doc.get("policy_frame_skip"), "policy_frame_skip", 1, 50)

    for flag, expected_val in REQUIRED_SAFETY_FLAGS.items():
        if doc.get(flag) is not expected_val:
            raise ValueError(f"Safety boundary {flag} must be {expected_val!r}, got {doc.get(flag)!r}")

    disc = doc.get("disclaimer")
    if not isinstance(disc, str) or len(disc.strip()) < 20:
        raise ValueError("Policy bundle disclaimer must be a non-empty ASCII string")

    policies = doc.get("policies")
    if not isinstance(policies, dict):
        raise ValueError("Policy bundle missing 'policies' object")

    expected_ids = set(benches_by_id.keys())
    got_ids = set(policies.keys())
    if got_ids != expected_ids:
        raise ValueError(f"Policy bench keys {sorted(got_ids)} != expected {sorted(expected_ids)}")

    for bid in sorted(expected_ids):
        validate_single_policy_entry(bid, policies[bid], benches_by_id[bid])

    return doc


def load_benches_by_id(benches_path: Path = DEFAULT_BENCHES_JSON) -> dict[str, dict[str, Any]]:
    doc = json.loads(benches_path.read_text(encoding="utf-8"), parse_constant=_reject_non_finite_constant)
    return {str(b["id"]): b for b in doc["benches"]}


def load_and_validate_policy_bundle(
    policies_path: Path = DEFAULT_POLICIES_JSON,
    benches_path: Path = DEFAULT_BENCHES_JSON,
) -> dict[str, Any]:
    benches = load_benches_by_id(benches_path)
    return validate_policy_bundle_bytes(policies_path.read_bytes(), benches)


def _apply_material_and_damping_tuning(
    model: Any,
    base_solref: Any,
    base_damping: Any,
    workpiece_dofs: set[int],
    timestep_s: float,
    compliance: float,
    speed: float,
) -> None:
    safe_comp = max(0.2, min(2.5, float(compliance)))
    safe_speed = max(0.1, min(3.0, float(speed)))
    min_tc = 2.0 * timestep_s
    comp_scale = 1.0 if abs(safe_comp - 1.0) < 1e-6 else math.sqrt(safe_comp)
    for g in range(int(model.ngeom)):
        if int(model.geom_group[g]) == 3 and comp_scale != 1.0:
            model.geom_solref[g, 0] = max(min_tc, float(base_solref[g, 0]) * comp_scale)
        else:
            model.geom_solref[g, 0] = float(base_solref[g, 0])
        model.geom_solref[g, 1] = float(base_solref[g, 1])

    damp_scale = 1.0 if abs(safe_speed - 0.5) < 1e-6 else max(0.35, min(2.0, 0.5 / safe_speed))
    for d in range(len(base_damping)):
        if damp_scale != 1.0 and d not in workpiece_dofs:
            model.dof_damping[d] = float(base_damping[d]) * damp_scale
        else:
            model.dof_damping[d] = float(base_damping[d])


def _measure_workpiece_contact_py(
    mujoco_mod: Any,
    model: Any,
    data: Any,
    workpiece_body_id: int,
    primary_contact_body_id: int,
    compliance_qpos_adr: int,
    force_mode: str,
    c_vec: Any,
) -> tuple[float, float, int]:
    total_fn = 0.0
    primary_fn = 0.0
    max_pen_m = 0.0
    active_contacts = 0
    for i in range(int(data.ncon)):
        c = data.contact[i]
        b1 = int(model.geom_bodyid[c.geom1])
        b2 = int(model.geom_bodyid[c.geom2])
        if b1 != workpiece_body_id and b2 != workpiece_body_id:
            continue
        other_body = b2 if b1 == workpiece_body_id else b1
        mujoco_mod.mj_contactForce(model, data, i, c_vec)
        fn = abs(float(c_vec[0]))
        total_fn += fn
        if other_body == primary_contact_body_id:
            primary_fn += fn
        pen = max(0.0, -float(c.dist))
        if pen > max_pen_m:
            max_pen_m = pen
        active_contacts += 1

    if force_mode == "bilateral_average":
        contact_force_n = 0.5 * total_fn
    elif force_mode == "primary_body_normal":
        contact_force_n = primary_fn
    else:
        contact_force_n = total_fn

    comp_m = max(0.0, float(data.qpos[compliance_qpos_adr])) if compliance_qpos_adr >= 0 else 0.0
    return contact_force_n, (max_pen_m + comp_m) * 1000.0, active_contacts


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
    frame_skip = int(policy.get("policy_frame_skip", DEFAULT_POLICY_FRAME_SKIP)) if policy else 1

    mujoco.mj_resetData(model, data)
    _apply_material_and_damping_tuning(
        model, base_solref, base_damping, wp_dofs, timestep_s, pad_compliance, actuator_speed
    )
    mujoco.mj_forward(model, data)

    c_vec = np.zeros(6, dtype=np.float64)
    peak_force_n = 0.0
    last_force_n = 0.0
    last_comp_mm = 0.0
    last_ncon = 0
    all_finite = True
    tail_forces: list[float] = []

    if policy is None:
        force_val = max(0.0, float(target_force_n))
        pos_val = float(command_position_mm)
        for idx, entry in enumerate(control_map):
            src = force_val if entry["input"] == "command_force_n" else pos_val
            raw = src * float(entry.get("scale", 1.0)) + float(entry.get("offset", 0.0))
            if entry.get("clamp_min") is not None:
                raw = max(float(entry["clamp_min"]), raw)
            if entry.get("clamp_max") is not None:
                raw = min(float(entry["clamp_max"]), raw)
            data.ctrl[idx] = raw

    for s in range(steps):
        if policy is not None and (s % frame_skip == 0):
            obs = build_bench_obs(
                data.qpos,
                data.qvel,
                last_force_n,
                last_comp_mm,
                target_force_n,
                command_position_mm,
                pad_compliance,
                actuator_speed,
            )
            ctrl = evaluate_mlp_f32(policy, obs)
            for idx, val in enumerate(ctrl):
                data.ctrl[idx] = val

        mujoco.mj_step(model, data)
        if not (
            np.all(np.isfinite(data.qpos))
            and np.all(np.isfinite(data.qvel))
            and np.all(np.isfinite(data.sensordata))
        ):
            all_finite = False
            break
        last_force_n, last_comp_mm, last_ncon = _measure_workpiece_contact_py(
            mujoco, model, data, wp_id, prim_id, comp_adr, force_mode, c_vec
        )
        if last_force_n > peak_force_n:
            peak_force_n = last_force_n
        if s >= steps - 100:
            tail_forces.append(last_force_n)

    steady_force_n = sum(tail_forces) / len(tail_forces) if tail_forces else last_force_n
    return {
        "all_finite": all_finite,
        "peak_force_n": round(peak_force_n, 4),
        "steady_force_n": round(steady_force_n, 4),
        "last_force_n": round(last_force_n, 4),
        "compression_mm": round(last_comp_mm, 4),
        "active_contacts": int(last_ncon),
        "hazard_triggered": bool(peak_force_n > threshold_n),
        "end_qpos": [round(float(v), 6) for v in data.qpos],
    }


def verify_physics_rollouts(bundle: dict[str, Any], benches: dict[str, dict[str, Any]]) -> None:
    """Verify every bundled policy in real MuJoCo 4.1.0 against baseline and safety thresholds."""
    import mujoco

    if str(mujoco.__version__) != "4.1.0":
        raise RuntimeError(f"Expected mujoco==4.1.0, got {mujoco.__version__}")

    for bid in sorted(benches.keys()):
        spec = benches[bid]
        pol = bundle["policies"][bid]
        nom_f = float(spec["nominal_command_n"])
        thresh_n = float(spec["hazard_threshold_n"])

        base_nom = rollout_bench_mujoco(spec, None, target_force_n=nom_f, pad_compliance=1.0, actuator_speed=0.5)
        neur_nom = rollout_bench_mujoco(spec, pol, target_force_n=nom_f, pad_compliance=1.0, actuator_speed=0.5)
        neur_stiff = rollout_bench_mujoco(spec, pol, target_force_n=nom_f, pad_compliance=0.45, actuator_speed=1.5)
        neur_soft = rollout_bench_mujoco(spec, pol, target_force_n=nom_f, pad_compliance=1.8, actuator_speed=0.5)
        neur_rest = rollout_bench_mujoco(spec, pol, target_force_n=0.0, pad_compliance=1.0, actuator_speed=0.5)

        suite = [neur_nom, neur_stiff, neur_soft, neur_rest]
        if bid == "diaper_soft_actuator_bench":
            neur_x = rollout_bench_mujoco(
                spec, pol, target_force_n=nom_f, command_position_mm=90.0, pad_compliance=1.0, actuator_speed=0.8
            )
            suite.append(neur_x)
            if abs(neur_x["end_qpos"][0] - 0.090) > 0.025:
                raise ValueError(
                    f"{bid}: neural gantry_x tracking error too high: end_qpos[0]={neur_x['end_qpos'][0]} vs 0.090 m"
                )

        for res in suite:
            if not res["all_finite"]:
                raise ValueError(f"{bid}: non-finite MuJoCo state in neural rollout")
            if res["hazard_triggered"]:
                raise ValueError(
                    f"{bid}: neural rollout triggered hazard peak={res['peak_force_n']} > {thresh_n}"
                )

        if neur_nom["active_contacts"] < 1:
            raise ValueError(f"{bid}: neural nominal rollout failed to establish contact")
        if abs(neur_nom["steady_force_n"] - nom_f) > max(1.0, 0.20 * nom_f):
            raise ValueError(
                f"{bid}: neural steady force {neur_nom['steady_force_n']} N deviates too far from nominal {nom_f} N"
            )
        if neur_nom["peak_force_n"] >= base_nom["peak_force_n"]:
            raise ValueError(
                f"{bid}: neural nominal peak {neur_nom['peak_force_n']} N did not beat baseline {base_nom['peak_force_n']} N"
            )
        if neur_rest["steady_force_n"] > 0.5:
            raise ValueError(f"{bid}: neural rest force {neur_rest['steady_force_n']} N > 0.5 N")


def verify_policies_main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Verify soft-contact MuJoCo 4.1.0 neural policy bundle.")
    parser.add_argument("--check", action="store_true", help="Validate committed policy bundle.")
    parser.add_argument("--no-physics", action="store_true", help="Skip MuJoCo 4.1.0 rollout verification.")
    parser.add_argument("--policies", type=Path, default=DEFAULT_POLICIES_JSON)
    parser.add_argument("--benches", type=Path, default=DEFAULT_BENCHES_JSON)
    args = parser.parse_args(argv)

    benches = load_benches_by_id(args.benches)
    raw = args.policies.read_bytes()
    bundle = validate_policy_bundle_bytes(raw, benches)
    if not args.no_physics:
        verify_physics_rollouts(bundle, benches)

    mode = "schema+parity" if args.no_physics else "schema+parity+mujoco-4.1.0"
    print(
        f"OK ({mode}): verified {len(bundle['policies'])} soft-contact policies "
        f"({len(raw)} bytes <= {MAX_POLICY_BUNDLE_BYTES} B) in {args.policies.name}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(verify_policies_main())
