#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = ["mujoco==4.1.0", "numpy>=1.26"]
# ///
"""Optional loopback-only HTTP JSON sidecar stepping real MuJoCo 4.1.0 benches.

Security:
  Refuses to bind any host outside {'127.0.0.1', 'localhost', '::1'}.

Endpoints:
  GET  /health
  POST /reset  {"bench_id": "..."}
  POST /step   {"bench_id": "...", "command_force_n": 10.0, "command_position_mm": 0.0, "substeps": 25}

Usage:
  uv run soft_contact/mujoco_sidecar.py --host 127.0.0.1 --port 8765
"""

from __future__ import annotations

import argparse
import json
import math
import socket
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

import mujoco
import numpy as np

REPO_ROOT = Path(__file__).resolve().parent.parent
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))
from soft_contact import verify_policies as vp  # noqa: E402

DEFAULT_BENCHES_JSON = REPO_ROOT / "project" / "data" / "soft-contact-benches.json"
DEFAULT_POLICIES_JSON = REPO_ROOT / "project" / "data" / "soft-contact-policies.json"
VALID_CONTROL_MODES = frozenset({"manual_baseline", "neural_policy"})

ALLOWED_LOOPBACK_HOSTS = frozenset({"127.0.0.1", "localhost", "::1"})
MAX_BODY_BYTES = 65536
MIN_SUBSTEPS = 1
MAX_SUBSTEPS = 2000
MAX_COMMAND_FORCE_N = 1000.0
MIN_COMMAND_POS_MM = -180.0
MAX_COMMAND_POS_MM = 180.0


def _safe_round(val: float, digits: int) -> float:
    f = float(val)
    return round(f, digits) if math.isfinite(f) else 0.0


def _parse_finite_float(payload: dict[str, Any], key: str, default: float) -> float:
    raw = payload.get(key, default)
    if isinstance(raw, bool) or not isinstance(raw, (int, float)):
        raise ValueError(f"Field {key!r} must be a finite number")
    val = float(raw)
    if not math.isfinite(val):
        raise ValueError(f"Field {key!r} must be finite")
    return val


def _parse_substeps(payload: dict[str, Any], key: str, default: int) -> int:
    raw = payload.get(key, default)
    if isinstance(raw, bool) or not isinstance(raw, int):
        raise ValueError(f"Field {key!r} must be an integer")
    return int(raw)


def validate_loopback_host(host: str) -> str:
    """Enforce strict loopback-only binding; reject 0.0.0.0, LAN, or external hosts."""
    normalized = host.strip().lower()
    if normalized.startswith("[") and normalized.endswith("]"):
        normalized = normalized[1:-1]
    if normalized not in ALLOWED_LOOPBACK_HOSTS:
        raise ValueError(
            f"Refusing non-loopback bind host {host!r}. "
            f"Allowed hosts: {sorted(ALLOWED_LOOPBACK_HOSTS)}"
        )
    return normalized


def is_loopback_origin(origin: str) -> bool:
    if not origin:
        return False
    try:
        parsed = urlparse(origin)
    except ValueError:
        return False
    if parsed.scheme not in ("http", "https"):
        return False
    hostname = (parsed.hostname or "").strip().lower()
    return hostname in ALLOWED_LOOPBACK_HOSTS


class BenchRuntime:
    """Stateful real MuJoCo 4.1.0 runtime for one soft-contact bench."""

    def __init__(self, spec: dict[str, Any], policy: dict[str, Any] | None = None) -> None:
        self.spec = spec
        self.bench_id: str = str(spec["id"])
        self.control_mode: str = "manual_baseline"
        self.step_count: int = 0
        self.model = mujoco.MjModel.from_xml_string(str(spec["mjcf_xml"]))
        self.data = mujoco.MjData(self.model)
        self.policy: dict[str, Any] | None = None
        self._compiled_policy: dict[str, Any] | None = None
        self._neural_ctrl_held: bool = False
        if policy is not None:
            try:
                compiled = vp.compile_policy(policy)
                if int(compiled["action_dim"]) == int(self.model.nu):
                    self.policy = policy
                    self._compiled_policy = compiled
            except Exception as exc:
                print(
                    f"WARNING: bench {self.bench_id!r} policy failed compile/nu check ({exc}); disabled",
                    file=sys.stderr,
                )
        self.base_solref = self.model.geom_solref.copy()
        self.base_damping = self.model.dof_damping.copy()
        self.workpiece_body_id = int(
            mujoco.mj_name2id(
                self.model, mujoco.mjtObj.mjOBJ_BODY, str(spec["workpiece_body_name"])
            )
        )
        self.workpiece_dofs = {
            d for d in range(int(self.model.nv)) if int(self.model.dof_bodyid[d]) == self.workpiece_body_id
        }
        self.timestep_s = float(spec.get("timestep_s", 0.002))
        primary_body = spec.get("primary_contact_body")
        self.primary_contact_body_id = (
            int(mujoco.mj_name2id(self.model, mujoco.mjtObj.mjOBJ_BODY, str(primary_body)))
            if primary_body
            else -1
        )
        comp_joint = spec.get("compliance_joint_name")
        if comp_joint:
            j_id = int(
                mujoco.mj_name2id(self.model, mujoco.mjtObj.mjOBJ_JOINT, str(comp_joint))
            )
            self.compliance_qpos_adr = int(self.model.jnt_qposadr[j_id])
        else:
            self.compliance_qpos_adr = -1

        self.force_mode = str(spec.get("force_aggregation_mode", "total_workpiece_normal"))
        self.control_map: list[dict[str, Any]] = list(spec.get("actuator_control_map", []))
        self.contact_area_m2 = max(1e-8, float(spec.get("contact_area_m2", 0.001)))
        self.hazard_threshold_n = float(spec.get("hazard_threshold_n", 12.0))
        self.hazard_id = str(spec.get("hazard_id", ""))
        self.hazard_label = str(spec.get("hazard_label", "Overload Hazard"))
        self.peak_force_n = 0.0
        self.last_contact_force_n = 0.0
        self.last_compression_mm = 0.0
        self.last_active_contacts = 0
        self.all_finite = True
        self._c_vec = np.zeros(6, dtype=np.float64)
        self.reset()

    def reset(self, control_mode: str | None = None) -> dict[str, Any]:
        if control_mode is not None:
            if control_mode not in VALID_CONTROL_MODES:
                raise ValueError(f"Unsupported control_mode: {control_mode!r}")
            self.control_mode = (
                "neural_policy"
                if (control_mode == "neural_policy" and self._compiled_policy is not None)
                else "manual_baseline"
            )
        elif self._compiled_policy is None:
            self.control_mode = "manual_baseline"
        mujoco.mj_resetData(self.model, self.data)
        vp.apply_material_and_damping_tuning(
            self.model, self.base_solref, self.base_damping, self.workpiece_dofs, self.timestep_s, 1.0, 0.5
        )
        mujoco.mj_forward(self.model, self.data)
        self.peak_force_n = 0.0
        self.last_contact_force_n = 0.0
        self.last_compression_mm = 0.0
        self.last_active_contacts = 0
        self.step_count = 0
        self._neural_ctrl_held = False
        self.all_finite = True
        return self.snapshot()

    def _apply_controls(self, command_force_n: float, command_position_mm: float) -> None:
        # Zero artificial safety lockouts: excessive operator forces pass straight to MuJoCo.
        force_val = max(0.0, float(command_force_n))
        pos_val = float(command_position_mm)
        for idx, mapping in enumerate(self.control_map):
            src = mapping["input"]
            scale = float(mapping.get("scale", 1.0))
            offset = float(mapping.get("offset", 0.0))
            raw = (force_val if src == "command_force_n" else pos_val) * scale + offset
            if "clamp_min" in mapping:
                raw = max(float(mapping["clamp_min"]), raw)
            if "clamp_max" in mapping:
                raw = min(float(mapping["clamp_max"]), raw)
            self.data.ctrl[idx] = raw

    def _measure_contact(self) -> tuple[float, float, int]:
        return vp.measure_workpiece_contact(
            mujoco,
            self.model,
            self.data,
            self.workpiece_body_id,
            self.primary_contact_body_id,
            self.compliance_qpos_adr,
            self.force_mode,
            self._c_vec,
        )

    def step(
        self,
        command_force_n: float,
        command_position_mm: float = 0.0,
        substeps: int = 25,
        control_mode: str = "manual_baseline",
        pad_compliance: float = 1.0,
        actuator_speed: float = 0.5,
    ) -> dict[str, Any]:
        if control_mode not in VALID_CONTROL_MODES:
            raise ValueError(f"Unsupported control_mode: {control_mode!r}")
        steps = max(MIN_SUBSTEPS, min(MAX_SUBSTEPS, int(substeps)))
        safe_force = max(0.0, min(MAX_COMMAND_FORCE_N, float(command_force_n)))
        safe_pos = max(MIN_COMMAND_POS_MM, min(MAX_COMMAND_POS_MM, float(command_position_mm)))
        safe_comp = max(0.2, min(2.5, float(pad_compliance)))
        safe_speed = max(0.1, min(3.0, float(actuator_speed)))

        vp.apply_material_and_damping_tuning(
            self.model,
            self.base_solref,
            self.base_damping,
            self.workpiece_dofs,
            self.timestep_s,
            safe_comp,
            safe_speed,
        )
        use_neural = control_mode == "neural_policy" and self._compiled_policy is not None
        self.control_mode = "neural_policy" if use_neural else "manual_baseline"
        if not use_neural:
            self._neural_ctrl_held = False
            self._apply_controls(safe_force, safe_pos)
        frame_skip = int(self._compiled_policy["policy_frame_skip"]) if use_neural and self._compiled_policy else 1
        for _ in range(steps):
            if use_neural and self._compiled_policy is not None and (not self._neural_ctrl_held or self.step_count % frame_skip == 0):
                obs = vp.build_bench_obs(
                    self.data.qpos,
                    self.data.qvel,
                    self.last_contact_force_n,
                    self.last_compression_mm,
                    safe_force,
                    safe_pos,
                    safe_comp,
                    safe_speed,
                )
                act = vp.evaluate_compiled_mlp_f32(self._compiled_policy, obs)
                for idx, val in enumerate(act):
                    self.data.ctrl[idx] = val
                self._neural_ctrl_held = True
            mujoco.mj_step(self.model, self.data)
            if not (
                np.all(np.isfinite(self.data.qpos))
                and np.all(np.isfinite(self.data.qvel))
                and np.all(np.isfinite(self.data.sensordata))
            ):
                self.all_finite = False
                break
            cur_f, cur_comp_mm, cur_ncon = self._measure_contact()
            self.last_contact_force_n = cur_f
            self.last_compression_mm = cur_comp_mm
            self.last_active_contacts = cur_ncon
            if cur_f > self.peak_force_n:
                self.peak_force_n = cur_f
            self.step_count += 1
        return self.snapshot()

    def snapshot(self) -> dict[str, Any]:
        pressure_kpa = (self.last_contact_force_n / self.contact_area_m2) / 1000.0
        hazard_triggered = self.peak_force_n > self.hazard_threshold_n
        qpos_list = [_safe_round(v, 6) for v in self.data.qpos]
        sensor_list = [_safe_round(v, 6) for v in self.data.sensordata]
        comp_mm = _safe_round(self.last_compression_mm, 4)
        return {
            "backend": "mujoco_python_sidecar",
            "mujoco_version": str(mujoco.__version__),
            "bench_id": self.bench_id,
            "sim_time_s": _safe_round(self.data.time, 6),
            "step_count": int(self.step_count),
            "contact_force_n": _safe_round(self.last_contact_force_n, 4),
            "peak_force_n": _safe_round(self.peak_force_n, 4),
            "compression_mm": comp_mm,
            "indentation_mm": comp_mm,
            "contact_pressure_kpa": _safe_round(pressure_kpa, 4),
            "active_contacts": int(self.last_active_contacts),
            "ncon": int(self.last_active_contacts),
            "hazard_triggered": bool(hazard_triggered),
            "hazard_id": self.hazard_id,
            "hazard_label": self.hazard_label,
            "hazard_threshold_n": _safe_round(self.hazard_threshold_n, 4),
            "joint_positions": qpos_list,
            "qpos": qpos_list,
            "sensor_values": sensor_list,
            "all_finite": bool(self.all_finite),
            "control_mode": self.control_mode if self._compiled_policy is not None else "manual_baseline",
            "policy_loaded": bool(self._compiled_policy is not None),
            "policy_id": str(self._compiled_policy["policy_id"]) if self._compiled_policy is not None else "",
        }


class SidecarEngine:
    """Thread-safe manager holding MuJoCo 4.1.0 bench runtimes."""

    def __init__(
        self,
        benches_json: Path = DEFAULT_BENCHES_JSON,
        policies_json: Path = DEFAULT_POLICIES_JSON,
    ) -> None:
        raw = vp.loads_bounded_json(benches_json.read_text(encoding="utf-8"))
        benches_by_id = {str(s["id"]): s for s in raw.get("benches", [])}
        policies_by_id: dict[str, dict[str, Any]] = {}
        if policies_json.exists() or policies_json.is_symlink():
            try:
                pol_bytes = vp.read_policy_bytes_bounded(policies_json)
                bundle = vp.validate_policy_bundle_bytes(pol_bytes, benches_by_id)
                policies_by_id = dict(bundle.get("policies", {}))
            except Exception as exc:
                print(
                    f"WARNING: soft-contact policies failed fail-closed validation ({exc}); using manual_baseline only",
                    file=sys.stderr,
                )
                policies_by_id = {}
        self._lock = threading.Lock()
        self._benches: dict[str, BenchRuntime] = {}
        for spec in raw.get("benches", []):
            bid = str(spec["id"])
            runtime = BenchRuntime(spec, policy=policies_by_id.get(bid))
            self._benches[runtime.bench_id] = runtime

    def bench_ids(self) -> list[str]:
        return list(self._benches.keys())

    def health(self) -> dict[str, Any]:
        return {
            "ok": True,
            "backend": "mujoco_python_sidecar",
            "mujoco_version": str(mujoco.__version__),
            "benches": self.bench_ids(),
            "policies_loaded": [bid for bid, rt in self._benches.items() if rt._compiled_policy is not None],
        }

    def reset(self, bench_id: str, control_mode: str | None = None) -> dict[str, Any]:
        with self._lock:
            runtime = self._benches.get(bench_id)
            if runtime is None:
                raise KeyError(f"Unknown bench_id: {bench_id!r}")
            return runtime.reset(control_mode=control_mode)

    def step(
        self,
        bench_id: str,
        command_force_n: float,
        command_position_mm: float = 0.0,
        substeps: int = 25,
        control_mode: str = "manual_baseline",
        pad_compliance: float = 1.0,
        actuator_speed: float = 0.5,
    ) -> dict[str, Any]:
        with self._lock:
            runtime = self._benches.get(bench_id)
            if runtime is None:
                raise KeyError(f"Unknown bench_id: {bench_id!r}")
            return runtime.step(
                command_force_n,
                command_position_mm,
                substeps,
                control_mode=control_mode,
                pad_compliance=pad_compliance,
                actuator_speed=actuator_speed,
            )


class SidecarHTTPServer(ThreadingHTTPServer):
    allow_reuse_address = True

    def __init__(
        self,
        host: str,
        port: int,
        engine: SidecarEngine,
    ) -> None:
        safe_host = validate_loopback_host(host)
        self.address_family = socket.AF_INET6 if safe_host == "::1" else socket.AF_INET
        self.engine = engine
        super().__init__((safe_host, int(port)), SidecarRequestHandler)


class SidecarRequestHandler(BaseHTTPRequestHandler):
    server: SidecarHTTPServer

    def log_message(self, format: str, *args: Any) -> None:
        # Keep stdout clean; errors go to stderr via explicit handlers.
        return

    def _write_json(self, status: int, payload: dict[str, Any]) -> None:
        body = (json.dumps(payload, ensure_ascii=True, allow_nan=False) + "\n").encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        origin = self.headers.get("Origin", "")
        if is_loopback_origin(origin):
            self.send_header("Access-Control-Allow-Origin", origin)
            self.send_header("Vary", "Origin")
        self.end_headers()
        self.wfile.write(body)

    def _read_json_body(self) -> dict[str, Any]:
        length_str = self.headers.get("Content-Length", "0")
        try:
            length = int(length_str)
        except ValueError as exc:
            raise ValueError("Invalid Content-Length header") from exc
        if length < 0 or length > MAX_BODY_BYTES:
            raise ValueError(f"Request body exceeds limit ({MAX_BODY_BYTES} bytes)")
        raw = self.rfile.read(length) if length > 0 else b"{}"
        parsed = vp.loads_bounded_json(raw.decode("utf-8"))
        if not isinstance(parsed, dict):
            raise ValueError("JSON body must be an object")
        return parsed

    def do_OPTIONS(self) -> None:
        origin = self.headers.get("Origin", "")
        self.send_response(204)
        if is_loopback_origin(origin):
            self.send_header("Access-Control-Allow-Origin", origin)
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Content-Type")
            self.send_header("Vary", "Origin")
        self.end_headers()

    def do_GET(self) -> None:
        path = urlparse(self.path).path
        if path == "/health":
            self._write_json(200, self.server.engine.health())
            return
        self._write_json(404, {"ok": False, "error": f"Unknown endpoint: {path}"})

    def do_POST(self) -> None:
        path = urlparse(self.path).path
        if path not in ("/reset", "/step"):
            self._write_json(404, {"ok": False, "error": f"Unknown endpoint: {path}"})
            return

        origin = self.headers.get("Origin", "").strip()
        if origin and not is_loopback_origin(origin):
            self._write_json(403, {"ok": False, "error": "Forbidden non-loopback Origin"})
            return

        content_type = self.headers.get("Content-Type", "").split(";", 1)[0].strip().lower()
        if content_type != "application/json":
            self._write_json(415, {"ok": False, "error": "Content-Type must be application/json"})
            return

        try:
            payload = self._read_json_body()
        except (ValueError, json.JSONDecodeError, RecursionError) as exc:
            self._write_json(400, {"ok": False, "error": str(exc)})
            return

        bench_id_raw = payload.get("bench_id", "")
        if not isinstance(bench_id_raw, str) or not bench_id_raw.strip():
            self._write_json(400, {"ok": False, "error": "Missing required string field 'bench_id'"})
            return
        bench_id = bench_id_raw.strip()

        try:
            if path == "/reset":
                reset_mode: str | None = None
                if "control_mode" in payload and payload["control_mode"] is not None:
                    raw_rm = payload["control_mode"]
                    if not isinstance(raw_rm, str) or raw_rm.strip() not in VALID_CONTROL_MODES:
                        raise ValueError(f"Invalid control_mode: {raw_rm!r}")
                    reset_mode = raw_rm.strip()
                snap = self.server.engine.reset(bench_id, control_mode=reset_mode)
                self._write_json(200, snap)
                return
            cmd_force = _parse_finite_float(payload, "command_force_n", 0.0)
            cmd_pos = _parse_finite_float(payload, "command_position_mm", 0.0)
            substeps = _parse_substeps(payload, "substeps", 25)
            raw_mode = payload.get("control_mode", "manual_baseline")
            if not isinstance(raw_mode, str) or raw_mode.strip() not in VALID_CONTROL_MODES:
                raise ValueError(f"Invalid control_mode: {raw_mode!r}")
            pad_comp = _parse_finite_float(payload, "pad_compliance", 1.0)
            act_spd = _parse_finite_float(payload, "actuator_speed", 0.5)
            snap = self.server.engine.step(
                bench_id,
                cmd_force,
                cmd_pos,
                substeps,
                control_mode=raw_mode.strip(),
                pad_compliance=pad_comp,
                actuator_speed=act_spd,
            )
            self._write_json(200, snap)
            return
        except KeyError as exc:
            self._write_json(404, {"ok": False, "error": str(exc)})
            return
        except (TypeError, ValueError) as exc:
            self._write_json(400, {"ok": False, "error": str(exc)})
            return


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Loopback-only HTTP JSON sidecar stepping real MuJoCo 4.1.0 soft-contact benches."
    )
    parser.add_argument(
        "--host",
        default="127.0.0.1",
        help="Bind host (strictly loopback-only: 127.0.0.1, localhost, or ::1).",
    )
    parser.add_argument(
        "--port",
        type=int,
        default=8765,
        help="TCP port to listen on (default: 8765).",
    )
    parser.add_argument(
        "--benches-json",
        type=Path,
        default=DEFAULT_BENCHES_JSON,
        help="Path to soft-contact-benches.json.",
    )
    parser.add_argument(
        "--policies-json",
        type=Path,
        default=DEFAULT_POLICIES_JSON,
        help="Path to soft-contact-policies.json.",
    )
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    try:
        safe_host = validate_loopback_host(args.host)
    except ValueError as exc:
        print(f"SECURITY ERROR: {exc}", file=sys.stderr)
        return 2

    engine = SidecarEngine(args.benches_json, args.policies_json)
    server = SidecarHTTPServer(safe_host, args.port, engine)
    bound_host, bound_port = server.server_address[:2]
    display_host = f"[{bound_host}]" if ":" in str(bound_host) else str(bound_host)
    print(
        f"MuJoCo {mujoco.__version__} loopback sidecar listening on "
        f"http://{display_host}:{bound_port} ({len(engine.bench_ids())} benches)",
        flush=True,
    )
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
