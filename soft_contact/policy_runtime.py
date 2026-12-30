"""Pure-stdlib runtime for soft-contact MuJoCo 4.1.0 neural policy validation, Float32 MLP
inference, and shared MuJoCo contact/actuation helpers.

Imported downward by `mujoco_sidecar.py`, `verify_policies.py`, `train_soft_contact_policies.py`,
`test_sidecar.py`, and `hub/tests/test_soft_contact_policies.py` so production code never
depends on verification or test modules.
"""

from __future__ import annotations

import base64
import hashlib
import json
import math
import os
import re
import stat
import struct
import sys
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parent.parent
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

DEFAULT_BENCHES_JSON = REPO_ROOT / "project" / "data" / "soft-contact-benches.json"
DEFAULT_POLICIES_JSON = REPO_ROOT / "project" / "data" / "soft-contact-policies.json"

SOFT_CONTACT_POLICY_SCHEMA = "living-settlement-sim/soft-contact-policy/1"
SOFT_CONTACT_OBS_DIM = 14
DEFAULT_POLICY_FRAME_SKIP = 5
MAX_POLICY_BUNDLE_BYTES = 131_072
MAX_BENCHES_BUNDLE_BYTES = 524_288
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
SUPPORTED_ACTIVATIONS = frozenset({"tanh", "relu", "linear"})
REQUIRED_SAFETY_FLAGS: dict[str, bool] = {
    "simulation_only": True,
    "physical_operation_authorized": False,
    "clinical_or_pediatric_authorized": False,
    "manufacturing_release": False,
}

# Reuse shared hub.json_guard when available; fall back to inline stdlib for standalone Colab.
try:
    from hub.json_guard import (
        check_raw_json_nesting_depth as _hub_check_depth,
        loads_bounded as _hub_loads_bounded,
    )
except ImportError:
    _hub_check_depth = None  # type: ignore[assignment]
    _hub_loads_bounded = None  # type: ignore[assignment]

_JSON_NON_STRUCT_RE = re.compile(
    r'"[^"\\]*+(?:\\.[^"\\]*+)*+(?:"|\\?$)|[^"\[\]{}]++',
    re.DOTALL,
)


def _reject_non_finite_constant(token: str) -> Any:
    raise ValueError(f"Non-finite JSON constant not permitted: {token!r}")


def _parse_finite_json_float(token: str) -> float:
    val = float(token)
    if not math.isfinite(val):
        raise ValueError(f"Non-finite JSON float overflow not permitted: {token[:32]!r}")
    return val


def _reject_duplicate_json_keys(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for k, v in pairs:
        if k in out:
            raise ValueError(f"Duplicate JSON object key not permitted: {k!r}")
        out[k] = v
    return out


def check_raw_json_nesting_depth(text: str, max_depth: int = MAX_POLICY_JSON_DEPTH) -> None:
    """Iteratively reject raw JSON text nested deeper than max_depth before json.loads()."""
    if _hub_check_depth is not None:
        _hub_check_depth(text, max_depth=max_depth)
        return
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


def loads_bounded_json(
    text: str,
    *,
    max_depth: int = MAX_POLICY_JSON_DEPTH,
    reject_duplicate_keys: bool = True,
) -> Any:
    """Bounded JSON parser rejecting deep nesting, NaN/Inf, float64 overflow, and duplicate keys."""
    pairs_hook = _reject_duplicate_json_keys if reject_duplicate_keys else None
    if _hub_loads_bounded is not None:
        return _hub_loads_bounded(text, max_depth=max_depth, object_pairs_hook=pairs_hook)
    check_raw_json_nesting_depth(text, max_depth=max_depth)
    return json.loads(
        text,
        parse_constant=_reject_non_finite_constant,
        parse_float=_parse_finite_json_float,
        object_pairs_hook=pairs_hook,
    )


def read_regular_file_bytes_bounded(
    path: Path,
    max_bytes: int,
    label: str = "File",
) -> bytes:
    """Safely read a regular non-symlink file via O_NOFOLLOW + fstat enforcing max_bytes without leaking host paths."""
    if path.is_symlink():
        raise ValueError(f"Refusing symlink {label.lower()} file: {path.name}")
    if os.name != "nt" and hasattr(os, "O_NOFOLLOW"):
        flags = os.O_RDONLY | os.O_NOFOLLOW | getattr(os, "O_NONBLOCK", 0)
        try:
            fd = os.open(str(path), flags)
        except OSError as exc:
            err_msg = exc.strerror or type(exc).__name__
            raise ValueError(f"Unable to open {label.lower()} file {path.name}: {err_msg}") from exc
        try:
            st = os.fstat(fd)
            if not stat.S_ISREG(st.st_mode):
                raise ValueError(f"{label} path is not a regular file: {path.name}")
            if st.st_size > max_bytes:
                raise ValueError(
                    f"{label} bundle size {st.st_size} bytes exceeds <= {max_bytes} byte budget"
                )
            with os.fdopen(fd, "rb") as fh:
                fd = -1
                raw = fh.read(max_bytes + 1)
        finally:
            if fd >= 0:
                os.close(fd)
    else:
        try:
            st = path.lstat()
        except OSError as exc:
            err_msg = exc.strerror or type(exc).__name__
            raise ValueError(f"Unable to stat {label.lower()} file {path.name}: {err_msg}") from exc
        if not stat.S_ISREG(st.st_mode):
            raise ValueError(f"{label} path is not a regular file: {path.name}")
        if st.st_size > max_bytes:
            raise ValueError(
                f"{label} bundle size {st.st_size} bytes exceeds <= {max_bytes} byte budget"
            )
        with path.open("rb") as fh:
            raw = fh.read(max_bytes + 1)

    if len(raw) > max_bytes:
        raise ValueError(f"{label} bundle size > {max_bytes} byte budget")
    return raw


def read_policy_bytes_bounded(path: Path, max_bytes: int = MAX_POLICY_BUNDLE_BYTES) -> bytes:
    """Safely read a regular non-symlink policy file via O_NOFOLLOW + fstat enforcing max_bytes."""
    return read_regular_file_bytes_bounded(path, max_bytes=max_bytes, label="Policy")


def _is_printable_ascii(text: str) -> bool:
    return all(32 <= ord(ch) <= 126 for ch in text)


def _check_no_forbidden_keys_recursive(obj: Any, path: str = "root", depth: int = 0) -> None:
    if depth > MAX_POLICY_JSON_DEPTH:
        raise ValueError(f"{path}: JSON nesting depth exceeds {MAX_POLICY_JSON_DEPTH}")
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


def _require_strict_int(
    val: Any, label: str, min_val: int | None = None, max_val: int | None = None
) -> int:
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
    try:
        f = float(val)
    except (OverflowError, ValueError) as exc:
        raise ValueError(f"{label}: float conversion overflow") from exc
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
    obs_dim = _require_strict_int(
        policy.get("obs_dim"), "obs_dim", SOFT_CONTACT_OBS_DIM, SOFT_CONTACT_OBS_DIM
    )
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
    _require_strict_int(
        em.get("neural_hazards_nominal_suite"), f"{bench_id}.eval_metrics.neural_hazards_nominal_suite", 0
    )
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

    doc = loads_bounded_json(text, max_depth=MAX_POLICY_JSON_DEPTH, reject_duplicate_keys=True)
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
    raw = read_regular_file_bytes_bounded(
        benches_path, max_bytes=MAX_BENCHES_BUNDLE_BYTES, label="Benches"
    )
    doc = loads_bounded_json(raw.decode("utf-8"))
    return {str(b["id"]): b for b in doc["benches"]}


def load_and_validate_policy_bundle(
    policies_path: Path = DEFAULT_POLICIES_JSON,
    benches_path: Path = DEFAULT_BENCHES_JSON,
) -> dict[str, Any]:
    benches = load_benches_by_id(benches_path)
    return validate_policy_bundle_bytes(read_policy_bytes_bounded(policies_path), benches)


def apply_actuator_controls(
    data: Any,
    control_map: list[dict[str, Any]],
    command_force_n: float,
    command_position_mm: float = 0.0,
) -> None:
    """Apply unclamped manual-baseline bench commands uniformly across Python MuJoCo callers."""
    force_val = max(0.0, float(command_force_n))
    pos_val = float(command_position_mm)
    for idx, entry in enumerate(control_map):
        src = force_val if entry["input"] == "command_force_n" else pos_val
        raw = src * float(entry.get("scale", 1.0)) + float(entry.get("offset", 0.0))
        if entry.get("clamp_min") is not None:
            raw = max(float(entry["clamp_min"]), raw)
        if entry.get("clamp_max") is not None:
            raw = min(float(entry["clamp_max"]), raw)
        data.ctrl[idx] = raw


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
