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
import hashlib
import json
import math
import re
import stat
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
MAX_POLICY_JSON_DEPTH = 64
MAX_LAYERS = 16
MAX_LAYER_DIM = 256
PARITY_TOLERANCE = 1e-5
OBS_STD_FLOOR = 1e-6
MAX_POLICY_SCALAR_BOUND = 1e6
MAX_OBS_STAT_BOUND = 1e30

FORBIDDEN_KEYS = frozenset({"__proto__", "constructor", "prototype"})
SHA256_HEX_RE = re.compile(r"^[0-9a-f]{64}$")
POLICY_ID_RE = re.compile(r"^[A-Za-z0-9_.-]{1,64}$")
BASE64_STRICT_RE = re.compile(r"^[A-Za-z0-9+/]+={0,2}$")
_JSON_NON_STRUCT_RE = re.compile(
    r'"[^"\\]*+(?:\\.[^"\\]*+)*+(?:"|\\?$)|[^"\[\]{}]++',
    re.DOTALL,
)
SUPPORTED_ACTIVATIONS = frozenset({"tanh", "relu", "linear"})
REQUIRED_SAFETY_FLAGS: dict[str, bool] = {
    "simulation_only": True,
    "physical_operation_authorized": False,
    "clinical_or_pediatric_authorized": False,
    "manufacturing_release": False,
}


def _reject_non_finite_constant(token: str) -> Any:
    raise ValueError(f"Non-finite JSON constant not permitted: {token!r}")


def _parse_finite_json_float(token: str) -> float:
    val = float(token)
    if not math.isfinite(val):
        raise ValueError(f"Non-finite JSON float overflow not permitted: {token[:32]!r}")
    return val


def check_raw_json_nesting_depth(text: str, max_depth: int = MAX_POLICY_JSON_DEPTH) -> None:
    """Iteratively reject raw JSON text nested deeper than max_depth before json.loads()."""
    if max_depth < 0:
        raise ValueError("max_depth must be >= 0")
    brackets = _JSON_NON_STRUCT_RE.sub("", text)
    if len(brackets) <= max_depth:
        return
    depth = 0
    for ch in brackets:
        if ch == "[" or ch == "{":
            depth += 1
            if depth > max_depth:
                raise ValueError(f"JSON nesting depth exceeds maximum ({max_depth})")
        elif depth > 0:
            depth -= 1


def loads_bounded_json(text: str, *, max_depth: int = MAX_POLICY_JSON_DEPTH) -> Any:
    """Bounded JSON parser rejecting deep nesting, NaN/Infinity constants, and float64 overflow."""
    check_raw_json_nesting_depth(text, max_depth=max_depth)
    return json.loads(
        text,
        parse_constant=_reject_non_finite_constant,
        parse_float=_parse_finite_json_float,
    )


def read_policy_bytes_bounded(path: Path, max_bytes: int = MAX_POLICY_BUNDLE_BYTES) -> bytes:
    """Safely read a regular non-symlink policy file enforcing max_bytes before loading."""
    if path.is_symlink():
        raise ValueError(f"Refusing symlink policy file: {path.name}")
    try:
        st = path.lstat()
    except OSError as exc:
        raise ValueError(f"Unable to stat policy file {path.name}: {exc}") from exc
    if not stat.S_ISREG(st.st_mode):
        raise ValueError(f"Policy path is not a regular file: {path.name}")
    if st.st_size > max_bytes:
        raise ValueError(
            f"Policy bundle size {st.st_size} bytes exceeds <= {max_bytes} byte budget"
        )
    with path.open("rb") as fh:
        raw = fh.read(max_bytes + 1)
    if len(raw) > max_bytes:
        raise ValueError(
            f"Policy bundle size > {max_bytes} byte budget"
        )
    return raw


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


def compile_policy(policy: dict[str, Any]) -> dict[str, Any]:
    """Validate and decode a policy entry into pre-compiled Float32 layer arrays."""
    obs_dim = _require_strict_int(policy.get("obs_dim"), "obs_dim", SOFT_CONTACT_OBS_DIM, SOFT_CONTACT_OBS_DIM)
    action_dim = _require_strict_int(policy.get("action_dim"), "action_dim", 1, 16)
    frame_skip = _require_strict_int(
        policy.get("policy_frame_skip", DEFAULT_POLICY_FRAME_SKIP),
        "policy_frame_skip",
        1,
        50,
    )
    obs_clip = _require_finite_f32(policy.get("obs_clip", 10.0), "obs_clip")
    if obs_clip <= 0.0 or obs_clip > MAX_POLICY_SCALAR_BOUND:
        raise ValueError(f"obs_clip must be in (0, {MAX_POLICY_SCALAR_BOUND}], got {obs_clip}")

    raw_mean = policy.get("obs_mean")
    raw_std = policy.get("obs_std")
    if not isinstance(raw_mean, list) or len(raw_mean) != obs_dim:
        raise ValueError(f"obs_mean must have length {obs_dim}")
    if not isinstance(raw_std, list) or len(raw_std) != obs_dim:
        raise ValueError(f"obs_std must have length {obs_dim}")
    obs_mean = []
    for i, v in enumerate(raw_mean):
        mv = _require_finite_f32(v, f"obs_mean[{i}]")
        if abs(mv) > MAX_OBS_STAT_BOUND:
            raise ValueError(f"obs_mean[{i}] magnitude exceeds {MAX_OBS_STAT_BOUND}")
        obs_mean.append(mv)
    obs_std = []
    for i, v in enumerate(raw_std):
        sv = _require_finite_f32(v, f"obs_std[{i}]")
        if sv <= 0.0 or sv > MAX_OBS_STAT_BOUND:
            raise ValueError(f"obs_std[{i}] must be in (0, {MAX_OBS_STAT_BOUND}], got {sv}")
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
        if abs(action_low[i]) > MAX_POLICY_SCALAR_BOUND or abs(action_high[i]) > MAX_POLICY_SCALAR_BOUND:
            raise ValueError(
                f"action bounds [{action_low[i]}, {action_high[i]}] exceed +/-{MAX_POLICY_SCALAR_BOUND}"
            )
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

    return {
        "bench_id": str(policy.get("bench_id", "")),
        "policy_id": str(policy.get("policy_id", "")),
        "obs_dim": obs_dim,
        "action_dim": action_dim,
        "policy_frame_skip": frame_skip,
        "obs_mean": obs_mean,
        "obs_std": obs_std,
        "obs_clip": obs_clip,
        "action_low": action_low,
        "action_high": action_high,
        "layers": layers,
    }


def evaluate_compiled_mlp_f32(compiled: dict[str, Any], obs_in: list[float] | Any) -> list[float]:
    """Evaluate a pre-compiled Float32 MLP policy with exact cross-runtime math."""
    obs_mean: list[float] = compiled["obs_mean"]
    obs_std: list[float] = compiled["obs_std"]
    obs_clip: float = compiled["obs_clip"]
    action_low: list[float] = compiled["action_low"]
    action_high: list[float] = compiled["action_high"]
    layers: list[tuple[int, int, str, list[float], list[float]]] = compiled["layers"]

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


def evaluate_mlp_f32(policy: dict[str, Any], obs_in: list[float] | Any) -> list[float]:
    """Convenience wrapper compiling and evaluating a raw soft-contact Float32 MLP dict."""
    return evaluate_compiled_mlp_f32(compile_policy(policy), obs_in)


def validate_single_policy_entry(
    bench_id: str,
    entry: Any,
    bench_spec: dict[str, Any],
) -> dict[str, Any]:
    if not isinstance(entry, dict):
        raise ValueError(f"policies[{bench_id!r}] must be an object")
    if entry.get("bench_id") != bench_id:
        raise ValueError(f"policies[{bench_id!r}].bench_id={entry.get('bench_id')!r} mismatch")

    for flag, expected_val in REQUIRED_SAFETY_FLAGS.items():
        if flag in entry and entry[flag] is not expected_val:
            raise ValueError(
                f"policies[{bench_id!r}].{flag} contradicts safety boundary (expected {expected_val!r})"
            )

    policy_id = entry.get("policy_id")
    if not isinstance(policy_id, str) or not POLICY_ID_RE.match(policy_id):
        raise ValueError(f"policies[{bench_id!r}].policy_id invalid: {policy_id!r}")

    raw_xml = bench_spec.get("mjcf_xml")
    if not isinstance(raw_xml, str) or not raw_xml.strip():
        raise ValueError(f"bench_spec[{bench_id!r}].mjcf_xml missing or empty; refusing fail-open binding")
    computed_xml_sha = hashlib.sha256(raw_xml.encode("utf-8")).hexdigest()

    expected_sha_raw = bench_spec.get("xml_sha256")
    if not isinstance(expected_sha_raw, str):
        raise ValueError(f"bench_spec[{bench_id!r}].xml_sha256 missing; refusing fail-open binding")
    expected_sha = expected_sha_raw.strip().lower()
    if not SHA256_HEX_RE.match(expected_sha):
        raise ValueError(f"bench_spec[{bench_id!r}].xml_sha256 invalid hex")
    if expected_sha != computed_xml_sha:
        raise ValueError(
            f"bench_spec[{bench_id!r}].xml_sha256 ({expected_sha[:12]}) != computed mjcf_xml sha256 ({computed_xml_sha[:12]})"
        )

    got_sha = entry.get("xml_sha256")
    if not isinstance(got_sha, str) or not SHA256_HEX_RE.match(got_sha.strip().lower()):
        raise ValueError(f"policies[{bench_id!r}].xml_sha256 invalid")
    if got_sha.strip().lower() != computed_xml_sha:
        raise ValueError(
            f"policies[{bench_id!r}].xml_sha256 ({got_sha[:12]}) != mjcf_xml sha256 ({computed_xml_sha[:12]})"
        )

    act_names = bench_spec.get("actuator_names")
    if not isinstance(act_names, list) or len(act_names) == 0:
        raise ValueError(f"bench_spec[{bench_id!r}].actuator_names missing or empty; refusing fail-open binding")
    expected_nu = len(act_names)
    action_dim = _require_strict_int(entry.get("action_dim"), f"{bench_id}.action_dim", 1, 16)
    if action_dim != expected_nu:
        raise ValueError(f"policies[{bench_id!r}].action_dim={action_dim} != expected nu={expected_nu}")

    _require_strict_int(entry.get("policy_frame_skip"), f"{bench_id}.policy_frame_skip", 1, 50)
    compiled = compile_policy(entry)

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

    # Verify deterministic parity fixtures to < 1e-5 using compiled MLP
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
        got_vals = evaluate_compiled_mlp_f32(compiled, obs_vals)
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

    doc = loads_bounded_json(text, max_depth=MAX_POLICY_JSON_DEPTH)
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
    doc = loads_bounded_json(benches_path.read_text(encoding="utf-8"))
    return {str(b["id"]): b for b in doc["benches"]}


def apply_material_and_damping_tuning(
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


def measure_workpiece_contact(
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
    tail_forces: list[float] = []

    if compiled is None:
        for idx, entry in enumerate(control_map):
            src = safe_force if entry["input"] == "command_force_n" else safe_pos
            raw = src * float(entry.get("scale", 1.0)) + float(entry.get("offset", 0.0))
            if entry.get("clamp_min") is not None:
                raw = max(float(entry["clamp_min"]), raw)
            if entry.get("clamp_max") is not None:
                raw = min(float(entry["clamp_max"]), raw)
            data.ctrl[idx] = raw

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
        "peak_force_n": round(peak_force_n, 4),
        "steady_force_n": round(steady_force_n, 4),
        "last_force_n": round(last_force_n, 4),
        "compression_mm": round(last_comp_mm, 4),
        "active_contacts": int(last_ncon),
        "hazard_triggered": bool(peak_force_n > threshold_n),
        "end_qpos": [round(float(v), 6) for v in data.qpos],
    }


def verify_physics_rollouts(bundle: dict[str, Any], benches: dict[str, dict[str, Any]]) -> None:
    """Verify every bundled policy in real MuJoCo 4.1.0 against baseline, corners, and JSON metrics."""
    import mujoco

    if str(mujoco.__version__) != "4.1.0":
        raise RuntimeError(f"Expected mujoco==4.1.0, got {mujoco.__version__}")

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
        if neur_stiff["peak_force_n"] >= base_stiff["peak_force_n"]:
            raise ValueError(
                f"{bid}: neural stiff peak {neur_stiff['peak_force_n']} N did not beat baseline {base_stiff['peak_force_n']} N"
            )
        if neur_rest["steady_force_n"] > 0.5:
            raise ValueError(f"{bid}: neural rest force {neur_rest['steady_force_n']} N > 0.5 N")

        # Cross-check committed eval_metrics against live MuJoCo 4.1.0 physics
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

        # Extreme operator corner sweeps stay finite (zero artificial lockouts, zero NaN blowups)
        for c_force, c_pos, c_comp, c_spd in (
            (200.0, 180.0, 0.2, 3.0),
            (200.0, -180.0, 2.5, 0.1),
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
                    f"{bid}: extreme corner ({c_force}N, {c_pos}mm, comp={c_comp}, spd={c_spd}) non-finite"
                )


def verify_sidecar_runtime_and_http(benches_path: Path, policies_path: Path) -> None:
    """Verify live SidecarEngine + SidecarHTTPServer under real MuJoCo 4.1.0."""
    import sys as _sys
    import threading
    import urllib.error
    import urllib.request

    if str(REPO_ROOT) not in _sys.path:
        _sys.path.insert(0, str(REPO_ROOT))
    from soft_contact import mujoco_sidecar as sidecar

    # Verify --policies-json CLI option
    parsed_args = sidecar.parse_args(
        ["--benches-json", str(benches_path), "--policies-json", str(policies_path)]
    )
    if parsed_args.policies_json != policies_path:
        raise ValueError("mujoco_sidecar.parse_args failed to parse --policies-json")

    engine = sidecar.SidecarEngine(benches_path, policies_path)
    # Chunk-size invariance on diaper_soft_actuator_bench (500x1 vs 3-step chunks)
    engine.reset("diaper_soft_actuator_bench", control_mode="neural_policy")
    snap_one = engine.step(
        "diaper_soft_actuator_bench",
        12.0,
        command_position_mm=90.0,
        substeps=500,
        control_mode="neural_policy",
        pad_compliance=1.0,
        actuator_speed=0.8,
    )
    engine.reset("diaper_soft_actuator_bench", control_mode="neural_policy")
    rem = 500
    snap_chunked: dict[str, Any] = {}
    while rem > 0:
        chunk = min(3, rem)
        snap_chunked = engine.step(
            "diaper_soft_actuator_bench",
            12.0,
            command_position_mm=90.0,
            substeps=chunk,
            control_mode="neural_policy",
            pad_compliance=1.0,
            actuator_speed=0.8,
        )
        rem -= chunk
    if abs(float(snap_one["peak_force_n"]) - float(snap_chunked["peak_force_n"])) > 1e-4:
        raise ValueError(
            f"sidecar chunk invariance broken: 500-step={snap_one['peak_force_n']} vs 3-step={snap_chunked['peak_force_n']}"
        )

    # Start ephemeral loopback HTTP server to exercise endpoints & security guards
    server = sidecar.SidecarHTTPServer("127.0.0.1", 0, engine)
    port = int(server.server_address[1])
    t = threading.Thread(target=server.serve_forever, daemon=True)
    t.start()
    base = f"http://127.0.0.1:{port}"
    try:
        with urllib.request.urlopen(f"{base}/health", timeout=5) as resp:
            health = json.loads(resp.read().decode("utf-8"))
        if len(health.get("policies_loaded", [])) != 3:
            raise ValueError(f"sidecar /health expected 3 policies_loaded, got {health}")

        def _post(
            endpoint: str,
            raw_body: bytes,
            *,
            content_type: str = "application/json",
            origin: str | None = None,
        ) -> tuple[int, dict[str, Any]]:
            headers = {"Content-Type": content_type}
            if origin is not None:
                headers["Origin"] = origin
            req = urllib.request.Request(f"{base}{endpoint}", data=raw_body, headers=headers, method="POST")
            try:
                with urllib.request.urlopen(req, timeout=5) as r:
                    return r.status, json.loads(r.read().decode("utf-8"))
            except urllib.error.HTTPError as err:
                return err.code, json.loads(err.read().decode("utf-8"))

        # /reset accepts optional control_mode and preserves when omitted
        st, r1 = _post("/reset", json.dumps({"bench_id": "bioprint_gripper_bench", "control_mode": "neural_policy"}).encode())
        if st != 200 or r1.get("control_mode") != "neural_policy":
            raise ValueError(f"sidecar /reset control_mode failed: {st} {r1}")
        st, r2 = _post("/reset", json.dumps({"bench_id": "bioprint_gripper_bench"}).encode())
        if st != 200 or r2.get("control_mode") != "neural_policy":
            raise ValueError(f"sidecar /reset failed to preserve control_mode when omitted: {st} {r2}")

        # /step neural_policy matches MuJoCo 4.1.0 low-overshoot performance
        st, s_neur = _post(
            "/step",
            json.dumps({
                "bench_id": "bioprint_gripper_bench",
                "command_force_n": 4.0,
                "command_position_mm": 0.0,
                "substeps": 500,
                "control_mode": "neural_policy",
                "pad_compliance": 1.0,
                "actuator_speed": 0.5,
            }).encode(),
        )
        if st != 200 or s_neur.get("control_mode") != "neural_policy" or float(s_neur["peak_force_n"]) >= 5.0:
            raise ValueError(f"sidecar /step neural_policy failed: {st} {s_neur}")

        # Security: non-loopback Origin rejected (403) & text/plain rejected (415)
        st_ori, _ = _post(
            "/reset",
            json.dumps({"bench_id": "bioprint_gripper_bench"}).encode(),
            origin="https://evil.example",
        )
        if st_ori != 403:
            raise ValueError(f"sidecar expected 403 on non-loopback Origin, got {st_ori}")
        st_ct, _ = _post(
            "/reset",
            json.dumps({"bench_id": "bioprint_gripper_bench"}).encode(),
            content_type="text/plain",
        )
        if st_ct != 415:
            raise ValueError(f"sidecar expected 415 on text/plain Content-Type, got {st_ct}")

        # Security: deep JSON nesting returns HTTP 400 cleanly (never crashes thread)
        deep_body = (b"{" + b'"a":[' * 1000 + b"0" + b"]" * 1000 + b"}")
        st_deep, _ = _post("/reset", deep_body)
        if st_deep != 400:
            raise ValueError(f"sidecar expected 400 on deep JSON nesting, got {st_deep}")

        # Security: extreme finite force 1e308 bounded & does not poison subsequent /step
        st_ext, s_ext = _post(
            "/step",
            json.dumps({
                "bench_id": "bioprint_gripper_bench",
                "command_force_n": 1e308,
                "substeps": 5,
                "control_mode": "manual_baseline",
            }).encode(),
        )
        if st_ext != 200 or not s_ext.get("all_finite"):
            raise ValueError(f"sidecar extreme force should clamp safely without poisoning: {st_ext} {s_ext}")
    finally:
        server.shutdown()
        server.server_close()


def verify_policies_main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Verify soft-contact MuJoCo 4.1.0 neural policy bundle.")
    parser.add_argument("--check", action="store_true", help="Validate committed policy bundle.")
    parser.add_argument("--no-physics", action="store_true", help="Skip MuJoCo 4.1.0 rollout verification.")
    parser.add_argument("--policies", type=Path, default=DEFAULT_POLICIES_JSON)
    parser.add_argument("--benches", type=Path, default=DEFAULT_BENCHES_JSON)
    args = parser.parse_args(argv)

    benches = load_benches_by_id(args.benches)
    raw = read_policy_bytes_bounded(args.policies)
    bundle = validate_policy_bundle_bytes(raw, benches)
    if not args.no_physics:
        verify_physics_rollouts(bundle, benches)
        verify_sidecar_runtime_and_http(args.benches, args.policies)

    mode = "schema+parity" if args.no_physics else "schema+parity+mujoco-4.1.0+sidecar"
    print(
        f"OK ({mode}): verified {len(bundle['policies'])} soft-contact policies "
        f"({len(raw)} bytes <= {MAX_POLICY_BUNDLE_BYTES} B) in {args.policies.name}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(verify_policies_main())
