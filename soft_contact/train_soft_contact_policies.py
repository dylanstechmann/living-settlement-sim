#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = ["mujoco==4.1.0", "numpy>=1.26"]
# ///
"""Colab HIGH_RAM CPU trainer for closed-loop soft-contact MuJoCo 4.1.0 MLP policies.

Trains compact pure-Float32 `14 -> 32 -> 32 -> nu` closed-loop controllers for all 3
local soft-contact focus benches (`bioprint_gripper_bench`, `diaper_soft_actuator_bench`,
`drone_fixture_assembly_bench`) using:
  1. Domain-randomized smooth damped-impedance teacher rollouts in real MuJoCo 4.1.0
     (pure NumPy Adam behavior cloning warm-start, computing exact obs normalization).
  2. Multi-core antithetic OpenAI-ES direct MuJoCo 4.1.0 closed-loop optimization
     minimizing steady force tracking error, peak impact overshoot across compliance and
     speed perturbations, rest release residual, and M01 gantry position tracking error.

Produces pure-ASCII `project/data/soft-contact-policies.json` (`<= 128 KiB`), verified
against `soft_contact/verify_policies.py` before writing.

Usage:
  uv run soft_contact/train_soft_contact_policies.py \
    --benches project/data/soft-contact-benches.json \
    --out project/data/soft-contact-policies.json \
    --iterations 35 --pop-size 40
"""

from __future__ import annotations

import argparse
import concurrent.futures
import hashlib
import json
import math
import multiprocessing
import os
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

# Avoid OpenBLAS/MKL thread oversubscription across spawned ES workers
os.environ.setdefault("OMP_NUM_THREADS", "1")
os.environ.setdefault("OPENBLAS_NUM_THREADS", "1")
os.environ.setdefault("MKL_NUM_THREADS", "1")

import mujoco  # noqa: E402
import numpy as np  # noqa: E402

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent
for p in (str(REPO_ROOT), str(SCRIPT_DIR)):
    if p not in sys.path:
        sys.path.insert(0, p)

try:
    from soft_contact import policy_runtime as pr  # noqa: E402
    from soft_contact import verify_policies as vp  # noqa: E402
except ImportError:
    import policy_runtime as pr  # type: ignore[no-redef]  # noqa: E402
    import verify_policies as vp  # type: ignore[no-redef]  # noqa: E402


HIDDEN_DIMS = (32, 32)
OBS_DIM = vp.SOFT_CONTACT_OBS_DIM
FRAME_SKIP = vp.DEFAULT_POLICY_FRAME_SKIP
OBS_CLIP = 10.0

# Wide actuator spans (2.0x-2.5x above hazard limits: zero artificial safety lockouts)
BENCH_ACTION_BOUNDS: dict[str, tuple[list[float], list[float]]] = {
    "bioprint_gripper_bench": ([0.0, 0.0], [30.0, 30.0]),
    "diaper_soft_actuator_bench": ([-0.18, 0.0], [0.18, 70.0]),
    "drone_fixture_assembly_bench": ([0.0, 0.0, 0.0], [60.0, 60.0, 80.0]),
}

BENCH_SEEDS: dict[str, int] = {
    "bioprint_gripper_bench": 20262001,
    "diaper_soft_actuator_bench": 20262002,
    "drone_fixture_assembly_bench": 20262003,
}


def _pack_shapes(obs_dim: int, hidden: tuple[int, ...], action_dim: int) -> list[tuple[int, int, str]]:
    dims = [obs_dim, *hidden, action_dim]
    specs: list[tuple[int, int, str]] = []
    for i in range(len(dims) - 1):
        act = "tanh" if i < len(dims) - 2 else "linear"
        specs.append((dims[i], dims[i + 1], act))
    return specs


def _unpack_theta(
    theta: np.ndarray, layer_specs: list[tuple[int, int, str]]
) -> list[tuple[np.ndarray, np.ndarray, str]]:
    layers: list[tuple[np.ndarray, np.ndarray, str]] = []
    ptr = 0
    for in_d, out_d, act in layer_specs:
        w_sz = out_d * in_d
        w = theta[ptr : ptr + w_sz].astype(np.float32).reshape(out_d, in_d)
        ptr += w_sz
        b = theta[ptr : ptr + out_d].astype(np.float32)
        ptr += out_d
        layers.append((w, b, act))
    return layers


def _unpack_theta_f64_transposed(
    theta: np.ndarray, layer_specs: list[tuple[int, int, str]]
) -> list[tuple[np.ndarray, np.ndarray, str]]:
    """Pre-cast quantized Float32 weights to contiguous Float64 transposed matrices once per candidate."""
    return [
        (np.ascontiguousarray(w.astype(np.float64).T), b.astype(np.float64), act)
        for w, b, act in _unpack_theta(theta, layer_specs)
    ]


def _pack_theta(layers: list[tuple[np.ndarray, np.ndarray, str]]) -> np.ndarray:
    parts: list[np.ndarray] = []
    for w, b, _ in layers:
        parts.append(w.astype(np.float32).ravel())
        parts.append(b.astype(np.float32).ravel())
    return np.concatenate(parts).astype(np.float32)


def _mlp_forward_np(
    obs: np.ndarray,
    obs_mean: np.ndarray,
    obs_std: np.ndarray,
    layers_f64_t: list[tuple[np.ndarray, np.ndarray, str]],
    action_low: np.ndarray,
    action_high: np.ndarray,
) -> np.ndarray:
    x = np.clip((obs - obs_mean) / obs_std, -OBS_CLIP, OBS_CLIP).astype(np.float64)
    for w_t, b, act in layers_f64_t:
        y = x @ w_t + b
        if act == "tanh":
            y = np.tanh(y)
        x = y
    center = 0.5 * (action_low + action_high)
    half_span = 0.5 * (action_high - action_low)
    u = center + half_span * np.tanh(x)
    return np.clip(u, action_low, action_high)


def _teacher_control(
    bench_id: str,
    qpos: np.ndarray,
    qvel: np.ndarray,
    contact_force_n: float,
    target_force_n: float,
    command_position_mm: float,
    pad_compliance: float,
    actuator_speed: float,
) -> np.ndarray:
    """Smooth closed-loop impedance reference teacher used ONLY to warm-start the MLP."""
    tf = max(0.0, float(target_force_n))
    comp_gain = math.sqrt(max(0.2, min(2.5, pad_compliance)))
    if bench_id == "bioprint_gripper_bench":
        if tf <= 0.05:
            return np.array([0.0, 0.0], dtype=np.float64)
        err = tf - contact_force_n
        v_avg = 0.5 * (float(qvel[0]) + float(qvel[1]))
        # Gentle velocity-damped approach before contact, closed-loop PI-like regulation in contact
        if contact_force_n < 0.15:
            u = min(tf * 0.65, 2.2 * tf / max(0.4, actuator_speed)) - 140.0 * max(0.0, v_avg)
            u = max(0.35 * tf, min(tf * 0.90, u))
        else:
            u = tf + (0.65 * comp_gain) * err - 180.0 * v_avg
            u = max(0.0, min(tf * 1.06, u))
        # Subtle symmetry correction on hydrogel_y_slide
        y_off = float(qpos[2])
        u_l = max(0.0, min(30.0, u - 40.0 * y_off))
        u_r = max(0.0, min(30.0, u + 40.0 * y_off))
        return np.array([u_l, u_r], dtype=np.float64)

    if bench_id == "diaper_soft_actuator_bench":
        pos_m = max(-0.18, min(0.18, float(command_position_mm) * 0.001))
        x_err = pos_m - float(qpos[0])
        gx_cmd = max(-0.18, min(0.18, float(qpos[0]) + max(-0.045, min(0.045, 2.2 * x_err))))
        if tf <= 0.05:
            return np.array([gx_cmd, 0.0], dtype=np.float64)
        # Smooth traverse-before-contact blend (waits for lateral velocity to damp before pressing)
        engage = max(0.0, min(1.0, 1.0 - (abs(x_err) + 0.08 * abs(float(qvel[0]))) / 0.025))
        err = tf - contact_force_n
        vz = float(qvel[1])
        if contact_force_n < 0.25:
            uz = max(0.45 * tf, min(tf * 0.85, 0.72 * tf - 90.0 * max(0.0, vz)))
        else:
            uz = tf + (0.55 * comp_gain) * err - 110.0 * vz
            uz = max(0.0, min(tf * 1.04, uz))
        return np.array([gx_cmd, max(0.0, min(70.0, engage * uz))], dtype=np.float64)

    # drone_fixture_assembly_bench: center jaws gently, ramp vertical press smoothly
    if tf <= 0.05:
        return np.array([0.0, 0.0, 0.0], dtype=np.float64)
    err = tf - contact_force_n
    vp_z = float(qvel[3])
    uj = max(0.0, min(60.0, 0.35 * tf - 45.0 * max(0.0, 0.5 * (float(qvel[1]) + float(qvel[2])))))
    if contact_force_n < 0.25:
        up = max(0.40 * tf, min(tf * 0.82, 0.65 * tf - 110.0 * max(0.0, vp_z)))
    else:
        up = tf + (0.55 * comp_gain) * err - 130.0 * vp_z
        up = max(0.0, min(tf * 1.05, up))
    return np.array([uj, uj, max(0.0, min(80.0, up))], dtype=np.float64)


def _make_training_scenarios(bench_spec: dict[str, Any]) -> list[dict[str, float]]:
    bid = str(bench_spec["id"])
    nom = float(bench_spec["nominal_command_n"])
    scenarios = [
        {"target_force_n": nom, "pos_mm": 0.0, "compliance": 1.0, "speed": 0.5, "weight": 2.5},
        {"target_force_n": nom, "pos_mm": 0.0, "compliance": 0.45, "speed": 1.5, "weight": 2.0},
        {"target_force_n": nom, "pos_mm": 0.0, "compliance": 1.8, "speed": 0.5, "weight": 1.5},
        {"target_force_n": nom, "pos_mm": 0.0, "compliance": 0.7, "speed": 2.0, "weight": 1.5},
        {"target_force_n": 0.5 * nom, "pos_mm": 0.0, "compliance": 1.0, "speed": 0.8, "weight": 1.2},
        {"target_force_n": 1.35 * nom, "pos_mm": 0.0, "compliance": 0.8, "speed": 1.0, "weight": 1.2},
        {"target_force_n": 0.0, "pos_mm": 0.0, "compliance": 1.0, "speed": 0.5, "weight": 2.5},
    ]
    if bid == "diaper_soft_actuator_bench":
        scenarios.extend(
            [
                {"target_force_n": nom, "pos_mm": 90.0, "compliance": 1.0, "speed": 0.8, "weight": 3.0},
                {"target_force_n": nom, "pos_mm": -90.0, "compliance": 0.6, "speed": 1.2, "weight": 2.5},
                {"target_force_n": 0.0, "pos_mm": 60.0, "compliance": 1.0, "speed": 0.5, "weight": 2.0},
            ]
        )
    return scenarios


def _build_env_handles(bench_spec: dict[str, Any]) -> dict[str, Any]:
    model = mujoco.MjModel.from_xml_string(str(bench_spec["mjcf_xml"]))
    data = mujoco.MjData(model)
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
    return {
        "model": model,
        "data": data,
        "base_solref": model.geom_solref.copy(),
        "base_damping": model.dof_damping.copy(),
        "wp_id": wp_id,
        "prim_id": prim_id,
        "comp_adr": comp_adr,
        "wp_dofs": wp_dofs,
        "force_mode": str(bench_spec.get("force_aggregation_mode", "total_workpiece_normal")),
        "threshold_n": float(bench_spec.get("hazard_threshold_n", 12.0)),
        "timestep_s": float(bench_spec.get("timestep_s", 0.002)),
        "c_vec": np.zeros(6, dtype=np.float64),
    }


def _collect_teacher_dataset(
    bench_spec: dict[str, Any],
    seed: int,
    episodes: int = 72,
    steps: int = 400,
) -> tuple[np.ndarray, np.ndarray]:
    rng = np.random.default_rng(seed)
    bid = str(bench_spec["id"])
    nom = float(bench_spec["nominal_command_n"])
    env = _build_env_handles(bench_spec)
    model, data = env["model"], env["data"]

    obs_list: list[list[float]] = []
    act_list: list[np.ndarray] = []

    for ep in range(episodes):
        if ep % 4 == 0:
            tf = 0.0
        else:
            tf = float(rng.uniform(0.25 * nom, 1.55 * nom))
        if bid == "diaper_soft_actuator_bench":
            pos_mm = 0.0 if (ep % 2 == 0) else float(rng.uniform(-130.0, 130.0))
        else:
            pos_mm = 0.0
        comp = float(rng.uniform(0.35, 2.1))
        spd = float(rng.uniform(0.25, 2.4))

        mujoco.mj_resetData(model, data)
        vp.apply_material_and_damping_tuning(
            model, env["base_solref"], env["base_damping"], env["wp_dofs"], env["timestep_s"], comp, spd
        )
        mujoco.mj_forward(model, data)

        last_f = 0.0
        last_comp_mm = 0.0
        for s in range(steps):
            if s % FRAME_SKIP == 0:
                obs = vp.build_bench_obs(
                    data.qpos, data.qvel, last_f, last_comp_mm, tf, pos_mm, comp, spd
                )
                u = _teacher_control(bid, data.qpos, data.qvel, last_f, tf, pos_mm, comp, spd)
                obs_list.append(obs)
                act_list.append(u)
                data.ctrl[:] = u
            mujoco.mj_step(model, data)
            last_f, last_comp_mm, _ = vp.measure_workpiece_contact(
                mujoco, model, data, env["wp_id"], env["prim_id"], env["comp_adr"], env["force_mode"], env["c_vec"]
            )

    return np.asarray(obs_list, dtype=np.float64), np.asarray(act_list, dtype=np.float64)


def _train_bc_adam(
    obs_x: np.ndarray,
    act_y: np.ndarray,
    obs_mean: np.ndarray,
    obs_std: np.ndarray,
    action_low: np.ndarray,
    action_high: np.ndarray,
    layer_specs: list[tuple[int, int, str]],
    seed: int,
    epochs: int = 220,
    batch_size: int = 128,
    lr: float = 3e-3,
) -> np.ndarray:
    """Pure-NumPy Adam behavior cloning warm-start matching exact tanh-mapped output."""
    rng = np.random.default_rng(seed + 17)
    x_norm = np.clip((obs_x - obs_mean) / obs_std, -OBS_CLIP, OBS_CLIP)
    center = 0.5 * (action_low + action_high)
    half_span = 0.5 * (action_high - action_low)
    y_scaled = np.clip((act_y - center) / half_span, -0.9995, 0.9995)

    # Xavier init
    weights: list[np.ndarray] = []
    biases: list[np.ndarray] = []
    for in_d, out_d, _ in layer_specs:
        scale = math.sqrt(2.0 / (in_d + out_d))
        weights.append(rng.normal(0.0, scale, size=(out_d, in_d)))
        biases.append(np.zeros(out_d, dtype=np.float64))

    mw = [np.zeros_like(w) for w in weights]
    vw = [np.zeros_like(w) for w in weights]
    mb = [np.zeros_like(b) for b in biases]
    vb = [np.zeros_like(b) for b in biases]
    n = x_norm.shape[0]
    step = 0

    for _ep in range(epochs):
        perm = rng.permutation(n)
        for start in range(0, n, batch_size):
            idx = perm[start : start + batch_size]
            xb = x_norm[idx]
            yb = y_scaled[idx]
            bsz = float(xb.shape[0])

            # Forward
            hs = [xb]
            cur = xb
            for li, (_, _, act) in enumerate(layer_specs):
                z = cur @ weights[li].T + biases[li]
                cur = np.tanh(z) if act == "tanh" else z
                hs.append(cur)

            pred = np.tanh(cur)
            diff = pred - yb
            grad = (2.0 / bsz) * diff * (1.0 - pred * pred)

            step += 1
            for li in range(len(layer_specs) - 1, -1, -1):
                _, _, act = layer_specs[li]
                if act == "tanh":
                    t = hs[li + 1]
                    grad = grad * (1.0 - t * t)
                gw = grad.T @ hs[li] + 1e-4 * weights[li]
                gb = np.sum(grad, axis=0)
                grad = grad @ weights[li]

                mw[li] = 0.9 * mw[li] + 0.1 * gw
                vw[li] = 0.999 * vw[li] + 0.001 * (gw * gw)
                mb[li] = 0.9 * mb[li] + 0.1 * gb
                vb[li] = 0.999 * vb[li] + 0.001 * (gb * gb)
                mwh = mw[li] / (1.0 - 0.9**step)
                vwh = vw[li] / (1.0 - 0.999**step)
                mbh = mb[li] / (1.0 - 0.9**step)
                vbh = vb[li] / (1.0 - 0.999**step)
                weights[li] -= lr * mwh / (np.sqrt(vwh) + 1e-8)
                biases[li] -= lr * mbh / (np.sqrt(vbh) + 1e-8)

    layers = [(w.astype(np.float32), b.astype(np.float32), spec[2]) for w, b, spec in zip(weights, biases, layer_specs, strict=True)]
    return _pack_theta(layers)


# Process-pool globals for fast parallel MuJoCo 4.1.0 ES evaluation
_WORKER_CTX: dict[str, Any] = {}


def _init_es_worker(
    bench_spec: dict[str, Any],
    scenarios: list[dict[str, float]],
    obs_mean: np.ndarray,
    obs_std: np.ndarray,
    action_low: np.ndarray,
    action_high: np.ndarray,
    layer_specs: list[tuple[int, int, str]],
) -> None:
    _WORKER_CTX.clear()
    _WORKER_CTX["spec"] = bench_spec
    _WORKER_CTX["env"] = _build_env_handles(bench_spec)
    _WORKER_CTX["scenarios"] = scenarios
    _WORKER_CTX["obs_mean"] = obs_mean
    _WORKER_CTX["obs_std"] = obs_std
    _WORKER_CTX["action_low"] = action_low
    _WORKER_CTX["action_high"] = action_high
    _WORKER_CTX["layer_specs"] = layer_specs


def _eval_theta_score(theta: np.ndarray, steps: int = 450) -> float:
    spec = _WORKER_CTX["spec"]
    bid = str(spec["id"])
    env = _WORKER_CTX["env"]
    model, data = env["model"], env["data"]
    obs_mean = _WORKER_CTX["obs_mean"]
    obs_std = _WORKER_CTX["obs_std"]
    action_low = _WORKER_CTX["action_low"]
    action_high = _WORKER_CTX["action_high"]
    layers = _unpack_theta_f64_transposed(theta, _WORKER_CTX["layer_specs"])
    thresh_n = env["threshold_n"]

    total_reward = 0.0
    total_w = 0.0
    for sc in _WORKER_CTX["scenarios"]:
        tf = sc["target_force_n"]
        pos_mm = sc["pos_mm"]
        comp = sc["compliance"]
        spd = sc["speed"]
        w = sc["weight"]
        total_w += w

        mujoco.mj_resetData(model, data)
        vp.apply_material_and_damping_tuning(
            model, env["base_solref"], env["base_damping"], env["wp_dofs"], env["timestep_s"], comp, spd
        )
        mujoco.mj_forward(model, data)

        last_f = 0.0
        last_comp_mm = 0.0
        peak_f = 0.0
        prev_u: np.ndarray | None = None
        smooth_pen = 0.0
        track_err_sum = 0.0
        track_cnt = 0
        gantry_err_sum = 0.0
        finite_ok = True

        for s in range(steps):
            if s % FRAME_SKIP == 0:
                obs = np.asarray(
                    vp.build_bench_obs(data.qpos, data.qvel, last_f, last_comp_mm, tf, pos_mm, comp, spd),
                    dtype=np.float64,
                )
                u = _mlp_forward_np(obs, obs_mean, obs_std, layers, action_low, action_high)
                if prev_u is not None:
                    smooth_pen += float(np.mean(np.abs(u - prev_u)))
                prev_u = u
                data.ctrl[:] = u

            mujoco.mj_step(model, data)
            if not (np.all(np.isfinite(data.qpos)) and np.all(np.isfinite(data.qvel))):
                finite_ok = False
                break
            last_f, last_comp_mm, _ = vp.measure_workpiece_contact(
                mujoco, model, data, env["wp_id"], env["prim_id"], env["comp_adr"], env["force_mode"], env["c_vec"]
            )
            if last_f > peak_f:
                peak_f = last_f
            if s >= 200:
                track_err_sum += abs(last_f - tf)
                track_cnt += 1
                if bid == "diaper_soft_actuator_bench":
                    gantry_err_sum += abs(float(data.qpos[0]) - pos_mm * 0.001)

        if not finite_ok:
            total_reward -= 1000.0 * w
            continue

        mean_track_err = track_err_sum / max(1, track_cnt)
        scale_f = max(4.0, tf if tf > 0.1 else float(spec["nominal_command_n"]))
        if tf <= 0.05:
            sc_reward = -18.0 * (peak_f / scale_f) - 28.0 * (mean_track_err / scale_f)
        else:
            overshoot = max(0.0, peak_f - tf)
            excess_over = max(0.0, peak_f - 1.03 * tf)
            hazard_pen = 50.0 * max(0.0, peak_f - 0.85 * thresh_n) / thresh_n
            if peak_f > thresh_n:
                hazard_pen += 120.0
            track_w = 12.0 if bid == "diaper_soft_actuator_bench" else 4.5
            sc_reward = (
                -track_w * (mean_track_err / scale_f)
                - 6.5 * (overshoot / scale_f)
                - 12.0 * (excess_over / scale_f)
                - hazard_pen
                - 0.015 * (smooth_pen / max(1.0, steps / FRAME_SKIP))
            )
        if bid == "diaper_soft_actuator_bench":
            sc_reward -= 110.0 * (gantry_err_sum / max(1, track_cnt))
        total_reward += w * sc_reward

    return total_reward / max(1e-6, total_w)


def _train_single_bench(
    bench_spec: dict[str, Any],
    *,
    iterations: int,
    pop_size: int,
    workers: int,
    sigma: float,
    es_lr: float,
) -> dict[str, Any]:
    bid = str(bench_spec["id"])
    seed = BENCH_SEEDS[bid]
    nu = len(bench_spec["actuator_names"])
    low_list, high_list = BENCH_ACTION_BOUNDS[bid]
    assert len(low_list) == nu and len(high_list) == nu
    action_low = np.asarray(low_list, dtype=np.float64)
    action_high = np.asarray(high_list, dtype=np.float64)
    layer_specs = _pack_shapes(OBS_DIM, HIDDEN_DIMS, nu)

    print(f"[{bid}] Stage 1: Collecting MuJoCo 4.1.0 teacher dataset (seed={seed})...", flush=True)
    bc_eps = 120 if bid == "diaper_soft_actuator_bench" else 72
    bc_epochs = 400 if bid == "diaper_soft_actuator_bench" else 220
    bc_lr = 4e-3 if bid == "diaper_soft_actuator_bench" else 3e-3
    obs_x, act_y = _collect_teacher_dataset(bench_spec, seed=seed, episodes=bc_eps)
    obs_mean = np.mean(obs_x, axis=0).astype(np.float32)
    obs_std = np.maximum(np.std(obs_x, axis=0), 1e-2).astype(np.float32)

    theta = _train_bc_adam(
        obs_x,
        act_y,
        obs_mean.astype(np.float64),
        obs_std.astype(np.float64),
        action_low,
        action_high,
        layer_specs,
        seed=seed,
        epochs=bc_epochs,
        lr=bc_lr,
    )
    bench_sigma = min(sigma, 0.018) if bid == "diaper_soft_actuator_bench" else sigma
    bench_es_lr = min(es_lr, 0.008) if bid == "diaper_soft_actuator_bench" else es_lr

    scenarios = _make_training_scenarios(bench_spec)
    rng = np.random.default_rng(seed + 999)
    half_pop = max(4, pop_size // 2)
    total_rollouts = 0

    _init_es_worker(
        bench_spec,
        scenarios,
        obs_mean.astype(np.float64),
        obs_std.astype(np.float64),
        action_low,
        action_high,
        layer_specs,
    )
    best_score = _eval_theta_score(theta)
    best_theta = theta.copy()
    print(f"[{bid}] Stage 1 BC warm-start score = {best_score:.4f}", flush=True)

    m_es = np.zeros_like(theta, dtype=np.float64)
    v_es = np.zeros_like(theta, dtype=np.float64)

    print(
        f"[{bid}] Stage 2: Antithetic OpenAI-ES ({iterations} iters x {2 * half_pop} candidates, "
        f"sigma={bench_sigma}, es_lr={bench_es_lr}, workers={workers})...",
        flush=True,
    )
    mp_ctx = multiprocessing.get_context("spawn")
    with concurrent.futures.ProcessPoolExecutor(
        max_workers=workers,
        mp_context=mp_ctx,
        initializer=_init_es_worker,
        initargs=(
            bench_spec,
            scenarios,
            obs_mean.astype(np.float64),
            obs_std.astype(np.float64),
            action_low,
            action_high,
            layer_specs,
        ),
    ) as pool:
        for it in range(1, iterations + 1):
            cur_sigma = bench_sigma * (0.985 ** (it - 1))
            eps = rng.normal(0.0, 1.0, size=(half_pop, theta.size)).astype(np.float32)
            cands = []
            for k in range(half_pop):
                cands.append((theta + cur_sigma * eps[k]).astype(np.float32))
                cands.append((theta - cur_sigma * eps[k]).astype(np.float32))
            scores = list(pool.map(_eval_theta_score, cands))
            total_rollouts += len(cands) * len(scenarios)

            for idx_c, sc in enumerate(scores):
                if sc > best_score:
                    best_score = sc
                    best_theta = cands[idx_c].copy()

            # Rank-centered antithetic ES gradient
            s_arr = np.asarray(scores, dtype=np.float64)
            ranks = np.empty_like(s_arr)
            order = np.argsort(s_arr)
            ranks[order] = np.linspace(-0.5, 0.5, len(s_arr))
            diff_r = ranks[0::2] - ranks[1::2]
            grad = (diff_r @ eps.astype(np.float64)) / (half_pop * cur_sigma)

            m_es = 0.9 * m_es + 0.1 * grad
            v_es = 0.999 * v_es + 0.001 * (grad * grad)
            mh = m_es / (1.0 - 0.9**it)
            vh = v_es / (1.0 - 0.999**it)
            theta = (theta.astype(np.float64) + bench_es_lr * mh / (np.sqrt(vh) + 1e-8)).astype(np.float32)

            if it % 10 == 0 or it == iterations:
                cur_eval = _eval_theta_score(theta)
                if cur_eval > best_score:
                    best_score = cur_eval
                    best_theta = theta.copy()
                print(
                    f"[{bid}] iter {it:03d}/{iterations} | cur={cur_eval:.4f} | best={best_score:.4f} | rollouts={total_rollouts}",
                    flush=True,
                )

    layers_best = _unpack_theta(best_theta, layer_specs)
    layer_dicts = []
    for idx_l, (w, b, act) in enumerate(layers_best):
        name = f"fc{idx_l + 1}" if idx_l < len(layers_best) - 1 else "out"
        layer_dicts.append(
            {
                "name": name,
                "in_dim": int(w.shape[1]),
                "out_dim": int(w.shape[0]),
                "activation": act,
                "weight_f32_b64": vp.encode_f32_b64(w.ravel().tolist()),
                "bias_f32_b64": vp.encode_f32_b64(b.ravel().tolist()),
            }
        )

    policy_entry: dict[str, Any] = {
        "bench_id": bid,
        "policy_id": f"{bid}_mlp_v1",
        "xml_sha256": str(bench_spec["xml_sha256"]),
        "obs_dim": OBS_DIM,
        "action_dim": nu,
        "policy_frame_skip": FRAME_SKIP,
        "obs_clip": OBS_CLIP,
        "obs_mean": [round(float(v), 6) for v in obs_mean.tolist()],
        "obs_std": [round(float(v), 6) for v in obs_std.tolist()],
        "action_low": [float(v) for v in low_list],
        "action_high": [float(v) for v in high_list],
        "layers": layer_dicts,
        "training_provenance": {
            "backend": "colab_mujoco_4.1.0",
            "algorithm": "impedance_bc_plus_antithetic_es",
            "seed": seed,
            "iterations": int(iterations),
            "rollouts": int(total_rollouts),
            "trained_at_utc": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        },
        "eval_metrics": {},
        "parity_fixtures": [],
    }

    # Exact MuJoCo 4.1.0 baseline-vs-neural evaluation table
    nom_f = float(bench_spec["nominal_command_n"])
    base_nom = vp.rollout_bench_mujoco(bench_spec, None, target_force_n=nom_f, pad_compliance=1.0, actuator_speed=0.5)
    base_stiff = vp.rollout_bench_mujoco(bench_spec, None, target_force_n=nom_f, pad_compliance=0.45, actuator_speed=1.5)
    neur_nom = vp.rollout_bench_mujoco(bench_spec, policy_entry, target_force_n=nom_f, pad_compliance=1.0, actuator_speed=0.5)
    neur_stiff = vp.rollout_bench_mujoco(bench_spec, policy_entry, target_force_n=nom_f, pad_compliance=0.45, actuator_speed=1.5)
    neur_soft = vp.rollout_bench_mujoco(bench_spec, policy_entry, target_force_n=nom_f, pad_compliance=1.8, actuator_speed=0.5)
    neur_rest = vp.rollout_bench_mujoco(bench_spec, policy_entry, target_force_n=0.0, pad_compliance=1.0, actuator_speed=0.5)

    hazards_cnt = sum(1 for r in (neur_nom, neur_stiff, neur_soft, neur_rest) if r["hazard_triggered"])
    base_ov = max(0.0, (base_nom["peak_force_n"] - nom_f) / max(1e-6, nom_f) * 100.0)
    neur_ov = max(0.0, (neur_nom["peak_force_n"] - nom_f) / max(1e-6, nom_f) * 100.0)

    policy_entry["eval_metrics"] = {
        "baseline_nominal_peak_n": round(float(base_nom["peak_force_n"]), 4),
        "neural_nominal_peak_n": round(float(neur_nom["peak_force_n"]), 4),
        "baseline_nominal_overshoot_pct": round(float(base_ov), 2),
        "neural_nominal_overshoot_pct": round(float(neur_ov), 2),
        "baseline_stiff_peak_n": round(float(base_stiff["peak_force_n"]), 4),
        "neural_stiff_peak_n": round(float(neur_stiff["peak_force_n"]), 4),
        "neural_steady_force_n": round(float(neur_nom["steady_force_n"]), 4),
        "neural_rest_force_n": round(float(neur_rest["steady_force_n"]), 4),
        "neural_hazards_nominal_suite": int(hazards_cnt),
        "all_finite": bool(
            neur_nom["all_finite"] and neur_stiff["all_finite"] and neur_soft["all_finite"] and neur_rest["all_finite"]
        ),
    }

    # Deterministic 3-observation cross-runtime parity fixtures
    fixture_obs = [
        ("rest_0n", [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.5]),
        ("nominal_contact", [0.0025, 0.0025, 0.0004, 0.0, 0.004, -0.003, 0.001, 0.0, nom_f * 0.85, 1.05, nom_f, 0.0, 1.0, 0.5]),
        ("stiff_fast_offset", [0.045, 0.005, 0.002, 0.001, 0.02, 0.015, -0.005, 0.008, nom_f * 1.05, 1.65, nom_f, 65.0, 0.45, 1.8]),
    ]
    for label, obs in fixture_obs:
        exp = [round(float(v), 6) for v in vp.evaluate_mlp_f32(policy_entry, obs)]
        policy_entry["parity_fixtures"].append({"label": label, "obs": obs, "expected_action": exp})

    print(
        f"[{bid}] DONE | base_peak={base_nom['peak_force_n']:.2f}N ({base_ov:.1f}% ov) "
        f"-> neural_peak={neur_nom['peak_force_n']:.2f}N ({neur_ov:.1f}% ov) "
        f"| stiff: {base_stiff['peak_force_n']:.2f}N -> {neur_stiff['peak_force_n']:.2f}N "
        f"| steady={neur_nom['steady_force_n']:.2f}N (target {nom_f:.1f}N) | rest={neur_rest['steady_force_n']:.3f}N",
        flush=True,
    )
    return policy_entry


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Train MuJoCo 4.1.0 soft-contact closed-loop MLP policies.",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )
    parser.add_argument(
        "--benches",
        type=Path,
        default=pr.DEFAULT_BENCHES_JSON,
        help="Path to soft-contact-benches.json definitions.",
    )
    parser.add_argument(
        "--out",
        type=Path,
        default=pr.DEFAULT_POLICIES_JSON,
        help="Destination path for soft-contact-policies.json.",
    )
    parser.add_argument(
        "--iterations",
        type=int,
        default=35,
        help="OpenAI-ES optimization iterations per bench (committed bundle used 35).",
    )
    parser.add_argument(
        "--pop-size",
        type=int,
        default=40,
        help="Antithetic ES population size (rounded down to an even count >= 8; committed bundle used 40).",
    )
    parser.add_argument(
        "--sigma",
        type=float,
        default=0.035,
        help="Initial ES parameter noise std (capped at 0.018 on diaper_soft_actuator_bench).",
    )
    parser.add_argument(
        "--es-lr",
        type=float,
        default=0.012,
        help="Adam ES learning rate (capped at 0.008 on diaper_soft_actuator_bench).",
    )
    parser.add_argument(
        "--workers",
        type=int,
        default=max(1, min(8, os.cpu_count() or 2)),
        help="Parallel spawned worker processes for MuJoCo ES rollouts.",
    )
    args = parser.parse_args(argv)

    benches = vp.load_benches_by_id(args.benches)
    policies: dict[str, Any] = {}
    for bid in sorted(benches.keys()):
        policies[bid] = _train_single_bench(
            benches[bid],
            iterations=args.iterations,
            pop_size=args.pop_size,
            workers=args.workers,
            sigma=args.sigma,
            es_lr=args.es_lr,
        )

    bundle = {
        "schema": vp.SOFT_CONTACT_POLICY_SCHEMA,
        "mujoco_version": "4.1.0",
        "obs_dim": OBS_DIM,
        "policy_frame_skip": FRAME_SKIP,
        "simulation_only": True,
        "physical_operation_authorized": False,
        "clinical_or_pediatric_authorized": False,
        "manufacturing_release": False,
        "disclaimer": (
            "Personal hobby AI-assisted simulation-only soft-contact neural policies "
            "trained in MuJoCo 4.1.0 via Google Colab. Carries zero clinical, medical, "
            "pediatric, flight, structural, or physical hardware authorization."
        ),
        "policies": policies,
    }
    raw = (json.dumps(bundle, sort_keys=True, separators=(",", ":"), ensure_ascii=True) + "\n").encode("ascii")
    vp.validate_policy_bundle_bytes(raw, benches)
    vp.verify_physics_rollouts(bundle, benches)

    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_bytes(raw)
    sha = hashlib.sha256(raw).hexdigest()
    print(f"WROTE {args.out} ({len(raw)} bytes, sha256={sha})", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
