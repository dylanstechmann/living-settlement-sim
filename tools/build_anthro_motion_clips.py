#!/usr/bin/env python3
"""Deterministic normative motion clip generator for Anthro-01 in Godot.

Generates compact, pure-ASCII ``project/data/anthro/motion-clips.json`` using
the exact normative joint-angle formulas from ``humanoid-robotics``
(``rl/reference_gait.py``) and ``project/data/anthro/rig-manifest.json``.

Works 100% offline with Python stdlib only (no third-party packages or sibling
repository required in CI). When ``--source`` points to a sibling
``humanoid-robotics`` checkout (and ``--offline`` is not set), also cross-checks
that the embedded formulas match ``rl/reference_gait.py`` to < 1e-12.

Usage:
  python3 -B tools/build_anthro_motion_clips.py emit
  python3 -B tools/build_anthro_motion_clips.py --check
  python3 -B tools/build_anthro_motion_clips.py --check --offline
"""

from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import math
import os
import sys
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_SOURCE_DIR = REPO_ROOT.parent / "humanoid-robotics"
DEFAULT_RIG_MANIFEST = REPO_ROOT / "project" / "data" / "anthro" / "rig-manifest.json"
DEFAULT_OUT_JSON = REPO_ROOT / "project" / "data" / "anthro" / "motion-clips.json"

SCHEMA_VERSION = "living-settlement-sim/anthro-motion-clips/1"
MAX_OUTPUT_BYTES = 250 * 1024  # 250 KiB strict compact budget
FLOAT_DECIMALS = 5

HAND_POSTURE_NAMES: tuple[str, ...] = (
    "open",
    "power_grasp",
    "pinch",
    "point",
)

CLIP_SPECS: tuple[dict[str, Any], ...] = (
    {
        "name": "stand_neutral",
        "duration_s": 1.0,
        "loop": True,
        "frame_count": 1,
        "default_hand_posture": "open",
        "stride_m": 0.0,
        "ground_stance": False,
        "description": "Upright neutral standing posture matching MyoSim standing reference.",
    },
    {
        "name": "idle_breathing",
        "duration_s": 3.2,
        "loop": True,
        "frame_count": 16,
        "default_hand_posture": "open",
        "stride_m": 0.0,
        "ground_stance": True,
        "description": "Subtle periodic lumbar/thoracic breathing with gentle weight micro-sway.",
    },
    {
        "name": "walk",
        "duration_s": 1.0,
        "loop": True,
        "frame_count": 32,
        "default_hand_posture": "open",
        "stride_m": 1.2,
        "ground_stance": True,
        "description": (
            "Normative bilateral opposite-phase sagittal gait cycle with stance knee yield, "
            "swing clearance, ankle rocker, pelvis bob/tilt/yaw/lateral shift, and contralateral arm swing."
        ),
    },
    {
        "name": "work_reach",
        "duration_s": 2.4,
        "loop": True,
        "frame_count": 24,
        "default_hand_posture": "power_grasp",
        "stride_m": 0.0,
        "ground_stance": True,
        "description": "Balanced dual-arm workbench reaching and manipulation cycle.",
    },
)

# Plantar sole bounding corners on calcn_{r,l} and toes_{r,l} in body-local
# MuJoCo coordinates (matching decimated LOD0 foot bone meshes).
PLANTAR_CORNERS: tuple[tuple[str, tuple[float, float, float]], ...] = (
    ("calcn_r", (-0.0101, -0.0104, 0.0)),
    ("calcn_r", (0.1843, -0.0104, 0.0)),
    ("toes_r", (-0.0361, -0.0104, 0.0)),
    ("toes_r", (0.0769, -0.0104, 0.0)),
    ("calcn_l", (-0.0101, -0.0104, 0.0)),
    ("calcn_l", (0.1843, -0.0104, 0.0)),
    ("toes_l", (-0.0361, -0.0104, 0.0)),
    ("toes_l", (0.0769, -0.0104, 0.0)),
)

FORBIDDEN_HOST_TOKENS: tuple[str, ...] = (
    "/" + "workspace/",
    "/" + "home/",
    "/" + "Users/",
    "C:" + "\\",
)


def _r5(value: float) -> float:
    rounded = round(float(value), FLOAT_DECIMALS)
    return 0.0 if rounded == 0.0 else rounded


def _clamp(value: float, lo: float, hi: float) -> float:
    if value < lo:
        return lo
    if value > hi:
        return hi
    return value


def _quat_mul(
    q1: tuple[float, float, float, float],
    q2: tuple[float, float, float, float],
) -> tuple[float, float, float, float]:
    w1, x1, y1, z1 = q1
    w2, x2, y2, z2 = q2
    return (
        w1 * w2 - x1 * x2 - y1 * y2 - z1 * z2,
        w1 * x2 + x1 * w2 + y1 * z2 - z1 * y2,
        w1 * y2 - x1 * z2 + y1 * w2 + z1 * x2,
        w1 * z2 + x1 * y2 - y1 * x2 + z1 * w2,
    )


def _quat_norm(q: tuple[float, float, float, float]) -> tuple[float, float, float, float]:
    mag = math.sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3])
    if mag < 1e-15:
        return (1.0, 0.0, 0.0, 0.0)
    return (q[0] / mag, q[1] / mag, q[2] / mag, q[3] / mag)


def _quat_rot(
    q: tuple[float, float, float, float],
    v: tuple[float, float, float],
) -> tuple[float, float, float]:
    w, qx, qy, qz = q
    vx, vy, vz = v
    tx = 2.0 * (qy * vz - qz * vy)
    ty = 2.0 * (qz * vx - qx * vz)
    tz = 2.0 * (qx * vy - qy * vx)
    cx = qy * tz - qz * ty
    cy = qz * tx - qx * tz
    cz = qx * ty - qy * tx
    return (vx + w * tx + cx, vy + w * ty + cy, vz + w * tz + cz)


def _axis_angle_quat(
    axis: tuple[float, float, float], angle: float
) -> tuple[float, float, float, float]:
    ax, ay, az = axis
    mag = math.sqrt(ax * ax + ay * ay + az * az)
    if mag < 1e-15:
        return (1.0, 0.0, 0.0, 0.0)
    half = 0.5 * angle
    s = math.sin(half) / mag
    return (math.cos(half), ax * s, ay * s, az * s)


def _quat_from_euler_xyz(
    roll_x: float, pitch_y: float, yaw_z: float
) -> tuple[float, float, float, float]:
    """Build unit scalar-first quaternion [w, x, y, z] from intrinsic Z-Y-X angles."""
    cx = math.cos(0.5 * roll_x)
    sx = math.sin(0.5 * roll_x)
    cy = math.cos(0.5 * pitch_y)
    sy = math.sin(0.5 * pitch_y)
    cz = math.cos(0.5 * yaw_z)
    sz = math.sin(0.5 * yaw_z)
    qz = (cz, 0.0, 0.0, sz)
    qy = (cy, 0.0, sy, 0.0)
    qx = (cx, sx, 0.0, 0.0)
    return _quat_norm(_quat_mul(_quat_mul(qz, qy), qx))


def _periodic_bump(phase: float, center: float, sharpness: float) -> float:
    return math.exp(sharpness * (math.cos(2.0 * math.pi * (phase - center)) - 1.0))


def _joint_index_by_name(rig: dict[str, Any]) -> dict[str, dict[str, Any]]:
    return {str(j["name"]): j for j in rig["joints"]}


def _driven_qpos_indices(rig: dict[str, Any]) -> set[int]:
    return {
        int(eq["driven_qposadr"])
        for eq in rig["equality_couplings"]
        if eq.get("active", True)
    }


def apply_equality_couplings(
    rig: dict[str, Any],
    qpos: list[float],
    clamp_limits: bool = True,
) -> list[float]:
    """Clamp independent joints to declared limits and solve all 51 couplings."""
    out = [float(v) for v in qpos]
    driven_adrs = _driven_qpos_indices(rig)

    if clamp_limits:
        for joint in rig["joints"]:
            if joint["type"] == "free" or not joint.get("limited", False):
                continue
            adr = int(joint["qposadr"])
            if adr in driven_adrs:
                continue
            lo, hi = float(joint["range"][0]), float(joint["range"][1])
            out[adr] = _clamp(out[adr], lo, hi)

    qw, qx, qy, qz = _quat_norm((out[3], out[4], out[5], out[6]))
    out[3], out[4], out[5], out[6] = qw, qx, qy, qz

    for eq in rig["equality_couplings"]:
        if not eq.get("active", True):
            continue
        c0, c1, c2, c3, c4 = (float(c) for c in eq["polycoef"])
        driven_adr = int(eq["driven_qposadr"])
        y0 = float(eq["driven_qpos0"])
        if eq["driver_qposadr"] is None:
            computed_y = y0 + c0
        else:
            driver_adr = int(eq["driver_qposadr"])
            x = out[driver_adr]
            x0 = float(eq["driver_qpos0"])
            dx = x - x0
            computed_y = y0 + c0 + dx * (c1 + dx * (c2 + dx * (c3 + dx * c4)))
        out[driven_adr] = computed_y

    return out


def build_standing_qpos(rig: dict[str, Any]) -> list[float]:
    nq = int(rig["model_summary"]["nq"])
    qpos = [0.0] * nq

    for joint in rig["joints"]:
        adr = int(joint["qposadr"])
        q0 = joint.get("qpos0", 0.0)
        if joint["type"] == "free":
            if isinstance(q0, list) and len(q0) == 7:
                for idx in range(7):
                    qpos[adr + idx] = float(q0[idx])
            else:
                qpos[adr + 3] = 1.0
        else:
            qpos[adr] = float(q0)

    standing = rig["standing_posture"]
    qpos[2] = float(standing["root_z"])

    joint_by_name = _joint_index_by_name(rig)
    for jname, val in standing["joints"].items():
        adr = int(joint_by_name[jname]["qposadr"])
        qpos[adr] = float(val)

    return apply_equality_couplings(rig, qpos)


def _set_joint(
    qpos: list[float],
    joint_by_name: dict[str, dict[str, Any]],
    name: str,
    value: float,
) -> None:
    joint = joint_by_name[name]
    adr = int(joint["qposadr"])
    if joint.get("limited", False):
        lo, hi = float(joint["range"][0]), float(joint["range"][1])
        value = _clamp(value, lo, hi)
    qpos[adr] = float(value)


def _apply_idle_breathing(
    qpos: list[float],
    joint_by_name: dict[str, dict[str, Any]],
    phase: float,
) -> None:
    theta = 2.0 * math.pi * phase
    s1 = math.sin(theta)
    c1 = math.cos(theta)
    breath = 0.5 * (1.0 - c1)

    qpos[0] += 0.004 * s1
    qpos[2] -= 0.0025 * breath
    qw, qx, qy, qz = _quat_from_euler_xyz(
        roll_x=-0.008 * breath,
        pitch_y=0.006 * s1,
        yaw_z=0.008 * s1,
    )
    qpos[3], qpos[4], qpos[5], qpos[6] = qw, qx, qy, qz

    _set_joint(qpos, joint_by_name, "flex_extension", 0.022 * breath)
    _set_joint(qpos, joint_by_name, "lat_bending", 0.012 * s1)
    _set_joint(qpos, joint_by_name, "axial_rotation", 0.010 * s1)

    knee_val = 0.035 + 0.010 * breath
    ankle_val = 0.012 + 0.008 * breath
    for side in ("r", "l"):
        _set_joint(qpos, joint_by_name, f"knee_angle_{side}", knee_val)
        _set_joint(qpos, joint_by_name, f"ankle_angle_{side}", ankle_val)
        _set_joint(qpos, joint_by_name, f"hip_flexion_{side}", 0.018 * breath)
        _set_joint(qpos, joint_by_name, f"shoulder_elv_{side}", 0.105 + 0.018 * breath)
        _set_joint(qpos, joint_by_name, f"elv_angle_{side}", 0.12)
        _set_joint(qpos, joint_by_name, f"elbow_flexion_{side}", 0.14 + 0.020 * breath)


def _apply_walk_cycle(
    qpos: list[float],
    joint_by_name: dict[str, dict[str, Any]],
    phase: float,
) -> None:
    p_r = phase % 1.0
    p_l = (phase + 0.5) % 1.0
    theta = 2.0 * math.pi * p_r

    qpos[0] -= 0.016 * math.sin(theta)
    qpos[2] += 0.006 - 0.014 * math.cos(2.0 * theta)
    pelvis_pitch = 0.035 - 0.014 * math.cos(2.0 * theta)
    pelvis_roll = 0.030 * math.sin(theta)
    pelvis_yaw = 0.055 * math.cos(theta)
    qw, qx, qy, qz = _quat_from_euler_xyz(pelvis_pitch, pelvis_roll, pelvis_yaw)
    qpos[3], qpos[4], qpos[5], qpos[6] = qw, qx, qy, qz

    _set_joint(qpos, joint_by_name, "flex_extension", -0.045 + 0.015 * math.cos(2.0 * theta))
    _set_joint(qpos, joint_by_name, "lat_bending", 0.028 * math.sin(theta))
    _set_joint(qpos, joint_by_name, "axial_rotation", -0.095 * math.cos(theta))

    for side, p_leg in (("r", p_r), ("l", p_l)):
        phi = 2.0 * math.pi * p_leg
        hip_flex = (
            0.10
            + 0.29 * math.cos(phi - 0.12)
            + 0.04 * math.cos(2.0 * phi - 0.30)
        )
        hip_add = 0.038 * math.sin(phi)
        hip_rot = 0.035 * math.cos(phi)
        knee_flex = (
            0.06
            + 0.18 * _periodic_bump(p_leg, 0.14, 4.5)
            + 0.66 * _periodic_bump(p_leg, 0.72, 3.5)
        )
        ankle = (
            0.015
            - 0.085 * _periodic_bump(p_leg, 0.07, 6.0)
            + 0.160 * _periodic_bump(p_leg, 0.42, 3.5)
            - 0.180 * _periodic_bump(p_leg, 0.64, 6.0)
            + 0.075 * _periodic_bump(p_leg, 0.85, 4.0)
        )
        mtp = 0.14 * _periodic_bump(p_leg, 0.55, 6.0)

        _set_joint(qpos, joint_by_name, f"hip_flexion_{side}", hip_flex)
        _set_joint(qpos, joint_by_name, f"hip_adduction_{side}", hip_add)
        _set_joint(qpos, joint_by_name, f"hip_rotation_{side}", hip_rot)
        _set_joint(qpos, joint_by_name, f"knee_angle_{side}", knee_flex)
        _set_joint(qpos, joint_by_name, f"ankle_angle_{side}", ankle)
        _set_joint(qpos, joint_by_name, f"mtp_angle_{side}", mtp)

    for side, p_arm in (("r", p_l), ("l", p_r)):
        swing = math.cos(2.0 * math.pi * p_arm)
        elv_plane = 1.38 * math.tanh(2.5 * swing)
        shoulder_elv = 0.08 + 0.22 * math.sqrt(swing * swing + 0.04) + 0.05 * swing
        elbow_flex = 0.30 + 0.20 * swing
        shoulder_rot = 0.08 * swing

        _set_joint(qpos, joint_by_name, f"elv_angle_{side}", elv_plane)
        _set_joint(qpos, joint_by_name, f"shoulder_elv_{side}", shoulder_elv)
        _set_joint(qpos, joint_by_name, f"shoulder_rot_{side}", shoulder_rot)
        _set_joint(qpos, joint_by_name, f"elbow_flexion_{side}", elbow_flex)
        _set_joint(qpos, joint_by_name, f"pro_sup_{side}", 0.15)


def _apply_work_reach(
    qpos: list[float],
    joint_by_name: dict[str, dict[str, Any]],
    phase: float,
) -> None:
    theta = 2.0 * math.pi * phase
    s1 = math.sin(theta)
    c1 = math.cos(theta)

    qpos[2] -= 0.008 + 0.004 * (0.5 - 0.5 * c1)
    qw, qx, qy, qz = _quat_from_euler_xyz(
        roll_x=0.035 + 0.010 * s1,
        pitch_y=0.010 * c1,
        yaw_z=0.025 * s1,
    )
    qpos[3], qpos[4], qpos[5], qpos[6] = qw, qx, qy, qz

    _set_joint(qpos, joint_by_name, "flex_extension", -0.065 - 0.020 * s1)
    _set_joint(qpos, joint_by_name, "lat_bending", 0.018 * c1)
    _set_joint(qpos, joint_by_name, "axial_rotation", 0.045 * s1)

    for side in ("r", "l"):
        _set_joint(qpos, joint_by_name, f"hip_flexion_{side}", 0.08 + 0.015 * s1)
        _set_joint(qpos, joint_by_name, f"knee_angle_{side}", 0.09 + 0.015 * s1)
        _set_joint(qpos, joint_by_name, f"ankle_angle_{side}", 0.05 + 0.010 * s1)

    _set_joint(qpos, joint_by_name, "elv_angle_r", 1.38 + 0.14 * c1)
    _set_joint(qpos, joint_by_name, "shoulder_elv_r", 0.68 + 0.18 * s1)
    _set_joint(qpos, joint_by_name, "shoulder_rot_r", 0.22 + 0.12 * c1)
    _set_joint(qpos, joint_by_name, "elbow_flexion_r", 0.92 - 0.22 * s1)
    _set_joint(qpos, joint_by_name, "pro_sup_r", 0.35 + 0.25 * c1)

    _set_joint(qpos, joint_by_name, "elv_angle_l", 1.36 - 0.12 * c1)
    _set_joint(qpos, joint_by_name, "shoulder_elv_l", 0.62 - 0.14 * s1)
    _set_joint(qpos, joint_by_name, "shoulder_rot_l", 0.20 - 0.10 * c1)
    _set_joint(qpos, joint_by_name, "elbow_flexion_l", 0.98 + 0.18 * s1)
    _set_joint(qpos, joint_by_name, "pro_sup_l", 0.30 - 0.20 * c1)


def sample_raw_clip_qpos(
    rig: dict[str, Any],
    clip_name: str,
    phase: float,
    hand_posture: str | None = None,
) -> list[float]:
    wrapped_phase = float(phase) % 1.0
    qpos = build_standing_qpos(rig)
    joint_by_name = _joint_index_by_name(rig)

    if clip_name == "stand_neutral":
        pass
    elif clip_name == "idle_breathing":
        _apply_idle_breathing(qpos, joint_by_name, wrapped_phase)
    elif clip_name == "walk":
        _apply_walk_cycle(qpos, joint_by_name, wrapped_phase)
    elif clip_name == "work_reach":
        _apply_work_reach(qpos, joint_by_name, wrapped_phase)
    else:
        raise ValueError(f"Unknown clip_name: {clip_name!r}")

    if hand_posture is not None:
        postures = rig["hand_postures"]
        for jname, val in postures[hand_posture].items():
            adr = int(joint_by_name[jname]["qposadr"])
            qpos[adr] = float(val)

    return apply_equality_couplings(rig, qpos, clamp_limits=True)


def compute_fk_mujoco(
    rig: dict[str, Any], qpos: list[float]
) -> tuple[list[tuple[float, float, float]], list[tuple[float, float, float, float]]]:
    """Pure-stdlib MuJoCo forward kinematics matching mj_fwdPosition."""
    bodies = rig["bodies"]
    joints_by_body: dict[int, list[dict[str, Any]]] = {}
    for joint in rig["joints"]:
        joints_by_body.setdefault(int(joint["body_id"]), []).append(joint)

    xpos: list[tuple[float, float, float]] = [(0.0, 0.0, 0.0)] * len(bodies)
    xquat: list[tuple[float, float, float, float]] = [(1.0, 0.0, 0.0, 0.0)] * len(bodies)

    for body in bodies:
        bid = int(body["id"])
        if bid == 0:
            continue
        pid = int(body["parent_id"])
        p_pos = xpos[pid]
        p_quat = xquat[pid]
        body_joints = joints_by_body.get(bid, [])

        if len(body_joints) == 1 and body_joints[0]["type"] == "free":
            qadr = int(body_joints[0]["qposadr"])
            xpos[bid] = (float(qpos[qadr]), float(qpos[qadr + 1]), float(qpos[qadr + 2]))
            xquat[bid] = _quat_norm(
                (float(qpos[qadr + 3]), float(qpos[qadr + 4]), float(qpos[qadr + 5]), float(qpos[qadr + 6]))
            )
            continue

        b_pos = (float(body["pos"][0]), float(body["pos"][1]), float(body["pos"][2]))
        b_quat = _quat_norm(
            (float(body["quat"][0]), float(body["quat"][1]), float(body["quat"][2]), float(body["quat"][3]))
        )
        rp = _quat_rot(p_quat, b_pos)
        pos = (p_pos[0] + rp[0], p_pos[1] + rp[1], p_pos[2] + rp[2])
        quat = _quat_norm(_quat_mul(p_quat, b_quat))

        for joint in body_joints:
            jtype = joint["type"]
            qadr = int(joint["qposadr"])
            dq = float(qpos[qadr]) - float(joint["ref"])
            axis = (float(joint["axis"][0]), float(joint["axis"][1]), float(joint["axis"][2]))
            if jtype == "slide":
                w_axis = _quat_rot(quat, axis)
                pos = (pos[0] + w_axis[0] * dq, pos[1] + w_axis[1] * dq, pos[2] + w_axis[2] * dq)
            elif jtype == "hinge":
                jpos = (float(joint["pos"][0]), float(joint["pos"][1]), float(joint["pos"][2]))
                rj = _quat_rot(quat, jpos)
                anchor = (pos[0] + rj[0], pos[1] + rj[1], pos[2] + rj[2])
                quat = _quat_norm(_quat_mul(quat, _axis_angle_quat(axis, dq)))
                rj2 = _quat_rot(quat, jpos)
                pos = (anchor[0] - rj2[0], anchor[1] - rj2[1], anchor[2] - rj2[2])
            else:
                raise ValueError(f"Unsupported joint type in FK: {jtype!r}")

        xpos[bid] = pos
        xquat[bid] = quat

    return xpos, xquat


def _build_foot_contact_probes(rig: dict[str, Any]) -> list[tuple[int, tuple[float, float, float]]]:
    body_id_by_name = {str(b["name"]): int(b["id"]) for b in rig["bodies"]}
    probes: list[tuple[int, tuple[float, float, float]]] = []
    for site in rig["sites"]:
        bname = str(site["body"])
        if any(tok in bname for tok in ("calcn", "toes", "talus")):
            pos = site["pos"]
            probes.append((body_id_by_name[bname], (float(pos[0]), float(pos[1]), float(pos[2]))))
    for bname, corner in PLANTAR_CORNERS:
        if bname in body_id_by_name:
            probes.append((body_id_by_name[bname], corner))
    return probes


def compute_min_foot_z(
    rig: dict[str, Any],
    probes: list[tuple[int, tuple[float, float, float]]],
    qpos: list[float],
) -> float:
    xpos, xquat = compute_fk_mujoco(rig, qpos)
    min_z = math.inf
    for bid in range(1, len(xpos)):
        if xpos[bid][2] < min_z:
            min_z = xpos[bid][2]
    for bid, local_pt in probes:
        rot_pt = _quat_rot(xquat[bid], local_pt)
        wz = xpos[bid][2] + rot_pt[2]
        if wz < min_z:
            min_z = wz
    return min_z


def cross_check_against_reference_gait(
    source_dir: Path, rig: dict[str, Any]
) -> None:
    ref_path = source_dir / "rl" / "reference_gait.py"
    if not ref_path.is_file():
        return
    spec = importlib.util.spec_from_file_location("_anthro_ref_gait_check", ref_path)
    if spec is None or spec.loader is None:
        return
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)

    max_diff = 0.0
    for cspec in CLIP_SPECS:
        cname = str(cspec["name"])
        n_frames = int(cspec["frame_count"])
        hp = str(cspec["default_hand_posture"])
        for idx in range(n_frames):
            ph = idx / float(n_frames)
            q_emb = sample_raw_clip_qpos(rig, cname, ph, hp)
            q_ref = mod.sample_reference_qpos(rig, cname, ph, hp)
            for a, b in zip(q_emb, q_ref, strict=True):
                max_diff = max(max_diff, abs(float(a) - float(b)))
    if max_diff > 1e-12:
        raise RuntimeError(
            f"Embedded gait formulas drifted from rl/reference_gait.py (max_diff={max_diff:.3e})"
        )


def build_motion_clips_payload(rig: dict[str, Any], rig_sha256: str) -> dict[str, Any]:
    probes = _build_foot_contact_probes(rig)
    base_qpos = build_standing_qpos(rig)
    standing_min_z = compute_min_foot_z(rig, probes, base_qpos)
    if standing_min_z < 0.0:
        raise ValueError(f"Standing pose min_z < 0: {standing_min_z:.6f}")

    driven_adrs = _driven_qpos_indices(rig)
    independent_joints = [
        j
        for j in rig["joints"]
        if j["type"] != "free" and int(j["qposadr"]) not in driven_adrs
    ]

    clips_out: dict[str, Any] = {}
    for cspec in CLIP_SPECS:
        cname = str(cspec["name"])
        n_frames = int(cspec["frame_count"])
        ground_stance = bool(cspec["ground_stance"])
        frames_qpos: list[list[float]] = []
        clip_min_z = math.inf

        for idx in range(n_frames):
            ph = idx / float(n_frames)
            # Sample body motion without baking hand posture so runtime can
            # overlay open/power_grasp/pinch/point cleanly on any clip.
            q = sample_raw_clip_qpos(rig, cname, ph, hand_posture=None)
            fz = compute_min_foot_z(rig, probes, q)
            if ground_stance and fz < standing_min_z:
                # Lift root_z cleanly so stance foot never penetrates the floor (min_z >= standing_min_z > 0).
                q[2] += standing_min_z - fz
                fz = compute_min_foot_z(rig, probes, q)
            if fz < -1e-6:
                raise ValueError(f"Clip {cname} frame {idx} violated min_z >= 0: {fz:.6f}")
            clip_min_z = min(clip_min_z, fz)
            frames_qpos.append(q)

        root_pos = [
            [_r5(q[0]), _r5(q[1]), _r5(q[2])] for q in frames_qpos
        ]
        root_quat = [
            [_r5(q[3]), _r5(q[4]), _r5(q[5]), _r5(q[6])] for q in frames_qpos
        ]

        tracks: dict[str, list[float]] = {}
        for j in independent_joints:
            jname = str(j["name"])
            adr = int(j["qposadr"])
            base_v = base_qpos[adr]
            if any(abs(q[adr] - base_v) > 1e-6 for q in frames_qpos):
                tracks[jname] = [_r5(q[adr]) for q in frames_qpos]

        clip_entry: dict[str, Any] = {
            "default_hand_posture": str(cspec["default_hand_posture"]),
            "description": str(cspec["description"]),
            "duration_s": _r5(float(cspec["duration_s"])),
            "frame_count": n_frames,
            "loop": bool(cspec["loop"]),
            "min_z_m": _r5(clip_min_z),
            "root_pos": root_pos,
            "root_quat": root_quat,
            "tracks": tracks,
        }
        if float(cspec["stride_m"]) > 0.0:
            clip_entry["stride_m"] = _r5(float(cspec["stride_m"]))
        clips_out[cname] = clip_entry

    hand_postures_out: dict[str, dict[str, float]] = {}
    for hp_name in HAND_POSTURE_NAMES:
        if hp_name not in rig["hand_postures"]:
            raise KeyError(f"rig-manifest.json missing hand posture {hp_name!r}")
        hand_postures_out[hp_name] = {
            str(k): _r5(float(v))
            for k, v in sorted(rig["hand_postures"][hp_name].items())
        }

    return {
        "base_qpos": [_r5(v) for v in base_qpos],
        "clips": clips_out,
        "hand_postures": hand_postures_out,
        "nq": int(rig["model_summary"]["nq"]),
        "rig_manifest_sha256": rig_sha256,
        "robot_id": "anthro-01",
        "schema": SCHEMA_VERSION,
        "standing_min_foot_z_m": _r5(standing_min_z),
    }


def render_json_bytes(payload: dict[str, Any]) -> bytes:
    text = json.dumps(payload, indent=2, sort_keys=True, ensure_ascii=True) + "\n"
    for token in FORBIDDEN_HOST_TOKENS:
        if token in text:
            raise ValueError(f"Forbidden host path token {token!r} found in output")
    raw = text.encode("ascii")
    if len(raw) > MAX_OUTPUT_BYTES:
        raise ValueError(
            f"motion-clips.json exceeds budget: {len(raw)} B > {MAX_OUTPUT_BYTES} B"
        )
    return raw


def write_bytes_atomic(path: Path, payload: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = path.with_name(f".{path.name}.tmp.{os.getpid()}")
    try:
        tmp_path.write_bytes(payload)
        os.replace(tmp_path, path)
    except BaseException:
        tmp_path.unlink(missing_ok=True)
        raise


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Emit or verify deterministic Anthro-01 motion clips JSON."
    )
    parser.add_argument(
        "mode",
        nargs="?",
        choices=("emit", "check"),
        default=None,
        help="Optional positional mode: 'emit' (write JSON) or 'check' (verify byte-for-byte).",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Verify project/data/anthro/motion-clips.json without modifying it.",
    )
    parser.add_argument(
        "--offline",
        action="store_true",
        help="Skip cross-checking sibling humanoid-robotics/rl/reference_gait.py.",
    )
    parser.add_argument(
        "--source",
        type=Path,
        default=DEFAULT_SOURCE_DIR,
        help="Optional path to sibling humanoid-robotics repository for formula parity check.",
    )
    parser.add_argument(
        "--rig-manifest",
        type=Path,
        default=DEFAULT_RIG_MANIFEST,
        help="Path to project/data/anthro/rig-manifest.json.",
    )
    parser.add_argument(
        "--out",
        type=Path,
        default=DEFAULT_OUT_JSON,
        help="Output path for project/data/anthro/motion-clips.json.",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    do_check = bool(args.check) or (args.mode == "check")

    rig_path: Path = args.rig_manifest.resolve()
    if not rig_path.is_file():
        print(f"ERROR: missing rig manifest: {rig_path.name}", file=sys.stderr)
        return 1

    rig_raw = rig_path.read_bytes()
    rig_sha256 = hashlib.sha256(rig_raw).hexdigest()
    rig = json.loads(rig_raw.decode("ascii"))

    if not args.offline and args.source.is_dir():
        cross_check_against_reference_gait(args.source.resolve(), rig)

    payload = build_motion_clips_payload(rig, rig_sha256)
    expected_bytes = render_json_bytes(payload)
    out_path: Path = args.out.resolve()

    clip_summary = ", ".join(
        f"{k}({v['frame_count']}f, min_z={v['min_z_m']:.5f}m)"
        for k, v in sorted(payload["clips"].items())
    )

    if do_check:
        if not out_path.is_file():
            print(f"FAIL: missing {out_path.name}", file=sys.stderr)
            return 1
        actual_bytes = out_path.read_bytes()
        if any(b >= 128 for b in actual_bytes):
            print(f"FAIL: non-ASCII bytes in {out_path.name}", file=sys.stderr)
            return 1
        if actual_bytes != expected_bytes:
            print(
                f"FAIL: {out_path.name} differs from deterministic generator "
                f"(actual={len(actual_bytes)} B, expected={len(expected_bytes)} B)",
                file=sys.stderr,
            )
            return 1
        print(
            f"OK: {out_path.name} verified ({len(actual_bytes)} B / {MAX_OUTPUT_BYTES} B): "
            f"{clip_summary}"
        )
        return 0

    write_bytes_atomic(out_path, expected_bytes)
    print(
        f"EMITTED: {out_path.name} ({len(expected_bytes)} B / {MAX_OUTPUT_BYTES} B): "
        f"{clip_summary}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
