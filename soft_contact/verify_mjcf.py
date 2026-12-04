#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = ["mujoco>=4.1,<5", "numpy>=1.26"]
# ///
"""Compile, audit, physics-sweep, and emit/verify MuJoCo 4.1.0 soft-contact benches.

Usage:
  uv run soft_contact/verify_mjcf.py emit
  uv run soft_contact/verify_mjcf.py --check
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import sys
import xml.etree.ElementTree as ET
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import mujoco
import numpy as np

REPO_ROOT = Path(__file__).resolve().parent.parent
BENCHES_DIR = REPO_ROOT / "soft_contact" / "benches"
OUTPUT_JSON = REPO_ROOT / "project" / "data" / "soft-contact-benches.json"

SCHEMA_VERSION = "living-settlement-sim/soft-contact-benches/1"
DISCLAIMER_TEXT = (
    "AI-assisted personal hobby and learning soft-contact simulation models verified "
    "with MuJoCo 4.1.0. Models carry no real-world medical, clinical, pediatric, "
    "flight, or structural certification claims; excessive operator commands are "
    "intentionally unclamped to expose honest simulated physical failure consequences."
)

FORBIDDEN_NAMES = {
    "untitled",
    "blender_export",
    "root",
    "world_root",
    "main",
    "model",
    "object",
    "body",
    "geom",
    "default",
    "node_0",
    "mesh_0",
    "visual_00",
    "collision_00",
}

FORBIDDEN_PATH_TOKENS = (
    "/" + "workspace/",
    "/" + "home/" + "vscode/",
    "/" + "Users/",
)
EXTERNAL_ASSET_SUFFIXES = (".obj", ".stl", ".png", ".jpg", ".jpeg", ".msh", ".skn")


@dataclass(frozen=True)
class BenchSpec:
    id: str
    title: str
    description: str
    anchor_zone: str
    provenance: str
    hazard_id: str
    hazard_label: str
    hazard_threshold_n: float
    max_command_n: float
    unclamped_max_command_n: float
    nominal_command_n: float
    overload_command_n: float
    nominal_force_band_n: tuple[float, float]
    specimen_mass_kg: float
    contact_area_m2: float
    workpiece_body_name: str
    force_aggregation_mode: str
    primary_contact_body: str | None
    compliance_joint_name: str | None
    primary_touch_sensor_indices: tuple[int, ...]
    actuator_control_map: tuple[dict[str, Any], ...]
    extra_metadata: dict[str, Any]


BENCH_SPECS: tuple[BenchSpec, ...] = (
    BenchSpec(
        id="bioprint_gripper_bench",
        title="Bioprint Soft-Silicone Gripper Bench",
        description=(
            "Twin opposing soft-silicone robot gripper fingers grasping a compliant "
            "vascularized hydrogel construct (0.045 kg, 60 x 24 x 30 mm) on a sterile "
            "Petri cradle; calibrated for illustrative extrusion-bioprinting soft contact."
        ),
        anchor_zone="bioprinting_lab",
        provenance="illustrative_biology_model",
        hazard_id="mujoco_bioprint_crush",
        hazard_label="Hydrogel Vascular Rupture",
        hazard_threshold_n=12.0,
        max_command_n=100.0,
        unclamped_max_command_n=200.0,
        nominal_command_n=4.0,
        overload_command_n=90.0,
        nominal_force_band_n=(1.5, 8.0),
        specimen_mass_kg=0.045,
        contact_area_m2=0.0008,
        workpiece_body_name="hydrogel_construct",
        force_aggregation_mode="bilateral_average",
        primary_contact_body=None,
        compliance_joint_name=None,
        primary_touch_sensor_indices=(0, 1),
        actuator_control_map=(
            {
                "actuator": "left_jaw_motor",
                "input": "command_force_n",
                "scale": 1.0,
                "offset": 0.0,
            },
            {
                "actuator": "right_jaw_motor",
                "input": "command_force_n",
                "scale": 1.0,
                "offset": 0.0,
            },
        ),
        extra_metadata={
            "rupture_threshold_n": 12.0,
            "nominal_target_mm": 24.0,
        },
    ),
    BenchSpec(
        id="diaper_soft_actuator_bench",
        title="M01 Overhead Gantry Soft-Actuator Bench",
        description=(
            "M01 overhead linear gantry (600 x 400 x 360 mm frame, 360 mm X travel "
            "anchored to m01.json) pressing a compliant silicone wipe/clamp pad onto "
            "a 2.8 kg soft anthropometric foam test phantom."
        ),
        anchor_zone="bio_wing",
        provenance="open_reference_estimate",
        hazard_id="mujoco_diaper_pinch",
        hazard_label="Soft-Tissue Pinch Hazard",
        hazard_threshold_n=35.0,
        max_command_n=100.0,
        unclamped_max_command_n=200.0,
        nominal_command_n=12.0,
        overload_command_n=90.0,
        nominal_force_band_n=(4.0, 18.0),
        specimen_mass_kg=2.8,
        contact_area_m2=0.0060,
        workpiece_body_name="foam_phantom",
        force_aggregation_mode="total_workpiece_normal",
        primary_contact_body="press_head",
        compliance_joint_name="phantom_z_compliance",
        primary_touch_sensor_indices=(0,),
        actuator_control_map=(
            {
                "actuator": "gantry_x_servo",
                "input": "command_position_mm",
                "scale": 0.001,
                "offset": 0.0,
                "clamp_min": -0.18,
                "clamp_max": 0.18,
            },
            {
                "actuator": "head_z_motor",
                "input": "command_force_n",
                "scale": 1.0,
                "offset": 0.0,
            },
        ),
        extra_metadata={
            "rupture_threshold_n": 35.0,
            "gantry_travel_mm": 360.0,
        },
    ),
    BenchSpec(
        id="drone_fixture_assembly_bench",
        title="R2 Drone Tag-Enclosure Assembly Fixture Bench",
        description=(
            "Precision 2-finger centering gripper and vertical seating press inserting "
            "the verified settlement-007 0.01333 kg (13.33 g, 91 x 51 x 16 mm) R2 PLA "
            "tag_enclosure into a machined hollow alignment nest."
        ),
        anchor_zone="drone_lab",
        provenance="verified_settlement_007",
        hazard_id="mujoco_fixture_jam",
        hazard_label="Fixture Jam & Over-Torque",
        hazard_threshold_n=40.0,
        max_command_n=100.0,
        unclamped_max_command_n=200.0,
        nominal_command_n=10.0,
        overload_command_n=90.0,
        nominal_force_band_n=(3.0, 18.0),
        specimen_mass_kg=0.01333,
        contact_area_m2=0.0010,
        workpiece_body_name="tag_enclosure",
        force_aggregation_mode="primary_body_normal",
        primary_contact_body="press_head",
        compliance_joint_name="enclosure_z_seat",
        primary_touch_sensor_indices=(0,),
        actuator_control_map=(
            {
                "actuator": "jaw_left_motor",
                "input": "command_force_n",
                "scale": 0.35,
                "offset": 0.0,
            },
            {
                "actuator": "jaw_right_motor",
                "input": "command_force_n",
                "scale": 0.35,
                "offset": 0.0,
            },
            {
                "actuator": "press_z_motor",
                "input": "command_force_n",
                "scale": 1.0,
                "offset": 0.0,
            },
        ),
        extra_metadata={
            "rupture_threshold_n": 40.0,
            "specimen_dims_mm": [91.0, 51.0, 16.0],
        },
    ),
)


def apply_actuator_controls(
    ctrl: np.ndarray,
    control_map: tuple[dict[str, Any], ...] | list[dict[str, Any]],
    command_force_n: float,
    command_position_mm: float = 0.0,
) -> None:
    """Map user-facing (command_force_n, command_position_mm) identically onto data.ctrl."""
    force_val = max(0.0, float(command_force_n))
    pos_val = float(command_position_mm)
    for idx, mapping in enumerate(control_map):
        src = mapping["input"]
        scale = float(mapping.get("scale", 1.0))
        offset = float(mapping.get("offset", 0.0))
        raw = (force_val if src == "command_force_n" else pos_val) * scale + offset
        if "clamp_min" in mapping:
            raw = max(float(mapping["clamp_min"]), raw)
        if "clamp_max" in mapping:
            raw = min(float(mapping["clamp_max"]), raw)
        ctrl[idx] = raw


def measure_workpiece_contact(
    model: mujoco.MjModel,
    data: mujoco.MjData,
    workpiece_body_id: int,
    mode: str,
    primary_contact_body_id: int,
    compliance_qpos_adr: int,
) -> tuple[float, float, int]:
    """Compute (contact_force_n, compression_mm, active_contacts) from MuJoCo state."""
    c_vec = np.zeros(6, dtype=np.float64)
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
        mujoco.mj_contactForce(model, data, i, c_vec)
        fn = abs(float(c_vec[0]))
        total_fn += fn
        if other_body == primary_contact_body_id:
            primary_fn += fn
        pen = max(0.0, -float(c.dist))
        if pen > max_pen_m:
            max_pen_m = pen
        active_contacts += 1

    if mode == "bilateral_average":
        contact_force_n = 0.5 * total_fn
    elif mode == "primary_body_normal":
        contact_force_n = primary_fn
    else:
        contact_force_n = total_fn

    compliance_m = 0.0
    if compliance_qpos_adr >= 0:
        compliance_m = max(0.0, float(data.qpos[compliance_qpos_adr]))
    compression_mm = (max_pen_m + compliance_m) * 1000.0
    return contact_force_n, compression_mm, active_contacts


def audit_mjcf_static(spec: BenchSpec, xml_path: Path, xml_text: str) -> mujoco.MjModel:
    """Compile model.xml with real MuJoCo 4.1.0 and enforce mujoco_asset_standards.md."""
    errors: list[str] = []

    if not xml_text.isascii():
        errors.append("XML contains non-ASCII characters")
    for token in FORBIDDEN_PATH_TOKENS:
        if token in xml_text:
            errors.append(f"XML leaks forbidden host path token: {token}")
    lower_xml = xml_text.lower()
    for suffix in EXTERNAL_ASSET_SUFFIXES:
        if suffix in lower_xml:
            errors.append(f"XML references external asset suffix {suffix!r} (must be self-contained)")

    root_el = ET.fromstring(xml_text)
    if root_el.tag != "mujoco" or root_el.attrib.get("model") != spec.id:
        errors.append(f"<mujoco model=...> must equal {spec.id!r}")

    for el in root_el.iter():
        if el.tag == "include":
            errors.append("External <include> not permitted in self-contained bench XML")
        if "file" in el.attrib:
            errors.append(f"Element <{el.tag}> has external file attribute {el.attrib['file']!r}")
        el_name = el.attrib.get("name", "")
        if el_name in FORBIDDEN_NAMES:
            errors.append(f"Element <{el.tag}> uses forbidden placeholder name {el_name!r}")

    compiler_el = root_el.find("compiler")
    if compiler_el is None:
        errors.append("Missing <compiler> element")
    else:
        if compiler_el.attrib.get("angle") != "radian":
            errors.append("<compiler> must set angle='radian'")
        if compiler_el.attrib.get("autolimits") != "true":
            errors.append("<compiler> must set autolimits='true'")
        if "settotalmass" in compiler_el.attrib:
            errors.append("<compiler settotalmass=...> is forbidden by mujoco_asset_standards.md")

    # Verify visual geoms in XML never override density/mass to non-zero and default visual has density=0 mass=0
    visual_default_ok = False
    for d_el in root_el.findall(".//default"):
        if d_el.attrib.get("class") == "visual":
            g_def = d_el.find("geom")
            if g_def is not None:
                if (
                    g_def.attrib.get("group") == "2"
                    and g_def.attrib.get("contype") == "0"
                    and g_def.attrib.get("conaffinity") == "0"
                    and float(g_def.attrib.get("density", "1")) == 0.0
                    and float(g_def.attrib.get("mass", "1")) == 0.0
                ):
                    visual_default_ok = True
    if not visual_default_ok:
        errors.append("<default class='visual'> must define group=2 contype=0 conaffinity=0 density=0 mass=0")

    # Enforce mujoco_asset_standards.md Section 2.1: <worldbody> contains ONLY the single semantic root <body>
    worldbody_el = root_el.find("worldbody")
    if worldbody_el is None:
        errors.append("Missing <worldbody> element")
    else:
        direct_children = list(worldbody_el)
        direct_geoms = [child for child in direct_children if child.tag == "geom"]
        direct_bodies = [child for child in direct_children if child.tag == "body"]
        if direct_geoms:
            geom_names = [g.attrib.get("name", "<unnamed>") for g in direct_geoms]
            errors.append(
                f"<worldbody> must contain zero direct <geom> children (no floor planes); found {geom_names}"
            )
        if len(direct_children) != 1 or len(direct_bodies) != 1:
            child_tags = [child.tag for child in direct_children]
            errors.append(
                f"<worldbody> must contain only a single semantic root <body>; found children {child_tags}"
            )

    for g_el in root_el.findall(".//worldbody//geom"):
        g_name = g_el.attrib.get("name", "")
        if not g_name:
            errors.append("Unnamed <geom> found in <worldbody>")
        cls = g_el.attrib.get("class", "")
        if cls == "visual":
            if "mass" in g_el.attrib and float(g_el.attrib["mass"]) != 0.0:
                errors.append(f"Visual geom {g_name!r} sets non-zero mass")
            if "density" in g_el.attrib and float(g_el.attrib["density"]) != 0.0:
                errors.append(f"Visual geom {g_name!r} sets non-zero density")
        elif cls == "collision":
            if float(g_el.attrib.get("mass", "0")) <= 0.0:
                errors.append(f"Collision geom {g_name!r} must declare positive explicit mass")

    # Compile with real MuJoCo 4.1.0 from both XML path and in-memory XML string (WASM parity)
    model = mujoco.MjModel.from_xml_path(str(xml_path))
    model_str = mujoco.MjModel.from_xml_string(xml_text)
    if (
        model_str.nbody != model.nbody
        or model_str.ngeom != model.ngeom
        or model_str.njnt != model.njnt
        or model_str.nu != model.nu
        or model_str.nsensor != model.nsensor
    ):
        errors.append("MjModel.from_xml_string compiled model differs from MjModel.from_xml_path")
    mjspec = mujoco.MjSpec.from_file(str(xml_path))
    first_body = mjspec.worldbody.first_body()
    expected_root_name = f"{spec.id}_root"
    if first_body is None or first_body.name != expected_root_name:
        errors.append(
            f"worldbody.first_body() must be {expected_root_name!r}, got {getattr(first_body, 'name', None)!r}"
        )

    if abs(float(model.opt.timestep) - 0.002) > 1e-9:
        errors.append(f"timestep must be 0.002 s, got {model.opt.timestep}")
    if not np.allclose(model.opt.gravity, [0.0, 0.0, -9.81], atol=1e-9):
        errors.append(f"gravity must be [0, 0, -9.81], got {model.opt.gravity.tolist()}")
    if int(model.opt.integrator) != int(mujoco.mjtIntegrator.mjINT_IMPLICITFAST):
        errors.append("option integrator must be implicitfast")
    if int(model.opt.cone) != int(mujoco.mjtCone.mjCONE_ELLIPTIC):
        errors.append("option cone must be elliptic")

    # Root body transform and zero freejoint checks
    root_id = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_BODY, expected_root_name)
    if root_id != 1:
        errors.append(f"Semantic root body {expected_root_name!r} must be body index 1, got {root_id}")
    else:
        if not np.allclose(model.body_pos[root_id], [0.0, 0.0, 0.0], atol=1e-9):
            errors.append(f"Root body pos must be [0, 0, 0], got {model.body_pos[root_id].tolist()}")
        if not np.allclose(model.body_quat[root_id], [1.0, 0.0, 0.0, 0.0], atol=1e-9):
            errors.append(f"Root body quat must be [1, 0, 0, 0], got {model.body_quat[root_id].tolist()}")
        if int(model.body_jntnum[root_id]) != 0:
            errors.append(f"Root body {expected_root_name!r} must have zero joints (no freejoint)")

    for j in range(int(model.njnt)):
        if int(model.jnt_type[j]) == int(mujoco.mjtJoint.mjJNT_FREE):
            j_body = int(model.jnt_bodyid[j])
            if j_body == root_id:
                errors.append("Root body must not have a <freejoint/>")

    # Geom group, contype/conaffinity, alpha, solref, and margin checks
    min_solref_tc = 2.0 * float(model.opt.timestep)
    for g in range(int(model.ngeom)):
        g_name = model.geom(g).name
        if int(model.geom_bodyid[g]) == 0:
            errors.append(f"Geom {g_name!r} is attached directly to worldbody (body_id=0)")
        grp = int(model.geom_group[g])
        ctype = int(model.geom_contype[g])
        caff = int(model.geom_conaffinity[g])
        alpha = float(model.geom_rgba[g][3])
        if grp == 2:
            if ctype != 0 or caff != 0:
                errors.append(f"Visual geom {g_name!r} (group=2) must have contype=0 conaffinity=0")
        elif grp == 3:
            if ctype != 1 or caff != 1:
                errors.append(f"Collision geom {g_name!r} (group=3) must have contype=1 conaffinity=1")
            if not (0.35 - 1e-6 <= alpha <= 0.60 + 1e-6):
                errors.append(f"Collision geom {g_name!r} (group=3) alpha {alpha:.3f} not in [0.35, 0.60]")
            if int(model.geom_condim[g]) != 4:
                errors.append(f"Collision geom {g_name!r} must have condim=4, got {model.geom_condim[g]}")
            solref_tc = float(model.geom_solref[g][0])
            if solref_tc < min_solref_tc - 1e-9:
                errors.append(
                    f"Collision geom {g_name!r} solref[0]={solref_tc:.6f} < 2*timestep ({min_solref_tc:.6f})"
                )
            margin_val = float(model.geom_margin[g])
            if abs(margin_val) > 1e-9:
                errors.append(f"Collision geom {g_name!r} must have margin=0, got {margin_val}")
        else:
            errors.append(f"Geom {g_name!r} uses disallowed group={grp} (must be 2 or 3)")

    # Body mass & finite positive principal inertia checks
    for b in range(1, int(model.nbody)):
        b_name = model.body(b).name
        mass = float(model.body_mass[b])
        inertia = model.body_inertia[b]
        if not math.isfinite(mass) or mass <= 0.0:
            errors.append(f"Body {b_name!r} must have positive finite mass, got {mass}")
        if not np.all(np.isfinite(inertia)) or not np.all(inertia > 0.0):
            errors.append(f"Body {b_name!r} must have finite positive principal inertia, got {inertia.tolist()}")

    work_id = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_BODY, spec.workpiece_body_name)
    if work_id < 1:
        errors.append(f"Workpiece body {spec.workpiece_body_name!r} not found")
    else:
        actual_mass = float(model.body_mass[work_id])
        if abs(actual_mass - spec.specimen_mass_kg) > 1e-6:
            errors.append(
                f"Workpiece {spec.workpiece_body_name!r} mass mismatch: expected {spec.specimen_mass_kg}, got {actual_mass}"
            )

    # Site group & visible alpha checks
    if int(model.nsite) < 2:
        errors.append("Bench must define at least 2 group=4 sites for touch/force sensors")
    for s in range(int(model.nsite)):
        s_name = model.site(s).name
        s_grp = int(model.site_group[s])
        s_alpha = float(model.site_rgba[s][3])
        if s_grp != 4:
            errors.append(f"Site {s_name!r} must be in group=4, got {s_grp}")
        if not (0.25 - 1e-6 <= s_alpha <= 0.50 + 1e-6):
            errors.append(f"Site {s_name!r} alpha {s_alpha:.3f} must be visible in [0.25, 0.50]")

    # Verify actuator control map aligns 1:1 with compiled actuators
    if int(model.nu) != len(spec.actuator_control_map):
        errors.append(f"Actuator count mismatch: model.nu={model.nu}, map={len(spec.actuator_control_map)}")
    else:
        for i, mapping in enumerate(spec.actuator_control_map):
            a_name = model.actuator(i).name
            if a_name != mapping["actuator"]:
                errors.append(f"Actuator[{i}] mismatch: expected {mapping['actuator']!r}, got {a_name!r}")

    # Verify zero initial interpenetration at qpos0
    data0 = mujoco.MjData(model)
    mujoco.mj_forward(model, data0)
    if int(data0.ncon) != 0:
        errors.append(f"Initial pose qpos0 has {int(data0.ncon)} unexpected contacts (interpenetration)")

    if errors:
        detail = "\n  - ".join(errors)
        raise RuntimeError(f"Static MJCF audit FAILED for {spec.id}:\n  - {detail}")

    return model


def run_sweep(
    model: mujoco.MjModel,
    spec: BenchSpec,
    command_force_n: float,
    steps: int = 500,
    command_position_mm: float = 0.0,
) -> dict[str, Any]:
    """Run deterministic 500-step MuJoCo 4.1.0 sweep and measure contact telemetry."""
    data = mujoco.MjData(model)
    apply_actuator_controls(data.ctrl, spec.actuator_control_map, command_force_n, command_position_mm)

    work_bid = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_BODY, spec.workpiece_body_name)
    primary_bid = (
        mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_BODY, spec.primary_contact_body)
        if spec.primary_contact_body
        else -1
    )
    comp_qpos_adr = -1
    if spec.compliance_joint_name:
        j_id = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_JOINT, spec.compliance_joint_name)
        comp_qpos_adr = int(model.jnt_qposadr[j_id])

    peak_force_n = 0.0
    steady_force_n = 0.0
    compression_mm = 0.0
    active_contacts = 0
    all_finite = True

    for _ in range(steps):
        mujoco.mj_step(model, data)
        if not (
            np.all(np.isfinite(data.qpos))
            and np.all(np.isfinite(data.qvel))
            and np.all(np.isfinite(data.sensordata))
        ):
            all_finite = False
            break
        cur_f, cur_comp_mm, cur_ncon = measure_workpiece_contact(
            model, data, work_bid, spec.force_aggregation_mode, primary_bid, comp_qpos_adr
        )
        steady_force_n = cur_f
        compression_mm = cur_comp_mm
        active_contacts = cur_ncon
        if cur_f > peak_force_n:
            peak_force_n = cur_f

    contact_pressure_kpa = (steady_force_n / spec.contact_area_m2) / 1000.0
    hazard_triggered = peak_force_n > spec.hazard_threshold_n

    # Verify primary <touch> sensor readings agree closely with mj_contactForce (WASM sensordata parity)
    touch_vals = [float(data.sensordata[idx]) for idx in spec.primary_touch_sensor_indices]
    touch_force_n = (
        sum(touch_vals) / len(touch_vals)
        if spec.force_aggregation_mode == "bilateral_average"
        else sum(touch_vals)
    )
    if all_finite and abs(touch_force_n - steady_force_n) > 0.25:
        raise RuntimeError(
            f"{spec.id} touch sensor parity mismatch at {command_force_n} N: "
            f"touch={touch_force_n:.4f} N vs mj_contactForce={steady_force_n:.4f} N"
        )

    return {
        "command_force_n": round(float(command_force_n), 4),
        "steady_force_n": round(float(steady_force_n), 4),
        "peak_force_n": round(float(peak_force_n), 4),
        "compression_mm": round(float(compression_mm), 4),
        "contact_pressure_kpa": round(float(contact_pressure_kpa), 4),
        "active_contacts": int(active_contacts),
        "hazard_triggered": bool(hazard_triggered),
        "steps_run": int(steps),
        "all_finite": bool(all_finite),
    }


def verify_and_build_payload() -> dict[str, Any]:
    """Audit and physics-verify all 3 benches and build deterministic JSON payload."""
    benches_out: list[dict[str, Any]] = []

    for spec in BENCH_SPECS:
        xml_path = BENCHES_DIR / spec.id / "model.xml"
        if not xml_path.exists():
            raise FileNotFoundError(f"Missing MJCF model: {xml_path}")
        xml_bytes = xml_path.read_bytes()
        xml_text = xml_bytes.decode("utf-8")
        xml_sha256 = hashlib.sha256(xml_bytes).hexdigest()

        model = audit_mjcf_static(spec, xml_path, xml_text)

        rest = run_sweep(model, spec, command_force_n=0.0, steps=500)
        single_tick = run_sweep(model, spec, command_force_n=spec.nominal_command_n, steps=25)
        nominal = run_sweep(model, spec, command_force_n=spec.nominal_command_n, steps=500)
        overload = run_sweep(model, spec, command_force_n=spec.overload_command_n, steps=500)
        extreme = run_sweep(model, spec, command_force_n=spec.unclamped_max_command_n, steps=500)

        # Validate rest sweep
        if not rest["all_finite"] or rest["active_contacts"] != 0 or rest["peak_force_n"] > 0.05:
            raise RuntimeError(f"{spec.id} rest sweep failed: {rest}")
        if rest["hazard_triggered"]:
            raise RuntimeError(f"{spec.id} rest sweep unexpectedly triggered hazard")

        # Validate single-tick (25 substeps) nominal engagement
        if not single_tick["all_finite"] or single_tick["active_contacts"] < 1:
            raise RuntimeError(f"{spec.id} 25-substep single-tick nominal sweep made no contact: {single_tick}")
        if single_tick["steady_force_n"] <= 0.25 or single_tick["peak_force_n"] <= 0.25:
            raise RuntimeError(
                f"{spec.id} 25-substep single-tick nominal force too low: {single_tick}"
            )
        if single_tick["peak_force_n"] >= spec.hazard_threshold_n or single_tick["hazard_triggered"]:
            raise RuntimeError(
                f"{spec.id} 25-substep single-tick nominal unexpectedly triggered hazard: {single_tick}"
            )

        # On bioprint_gripper_bench, also verify 6.0 N single-tick + 500-step nominal margin (< 12.0 N)
        if spec.id == "bioprint_gripper_bench":
            nom_6n_tick = run_sweep(model, spec, command_force_n=6.0, steps=25)
            nom_6n_full = run_sweep(model, spec, command_force_n=6.0, steps=500)
            if (
                not nom_6n_tick["all_finite"]
                or nom_6n_tick["active_contacts"] < 1
                or nom_6n_tick["steady_force_n"] <= 0.25
                or nom_6n_tick["hazard_triggered"]
            ):
                raise RuntimeError(f"{spec.id} 6.0 N 25-substep sweep failed: {nom_6n_tick}")
            if not nom_6n_full["all_finite"] or nom_6n_full["hazard_triggered"]:
                raise RuntimeError(f"{spec.id} 6.0 N 500-step nominal sweep failed: {nom_6n_full}")

        # Validate nominal sweep
        band_lo, band_hi = spec.nominal_force_band_n
        if not nominal["all_finite"] or nominal["active_contacts"] < 1:
            raise RuntimeError(f"{spec.id} nominal sweep failed finiteness/contact: {nominal}")
        if not (band_lo <= nominal["steady_force_n"] <= band_hi):
            raise RuntimeError(
                f"{spec.id} nominal steady_force_n={nominal['steady_force_n']} outside band [{band_lo}, {band_hi}]"
            )
        if not (0.5 < nominal["peak_force_n"] < spec.hazard_threshold_n):
            raise RuntimeError(
                f"{spec.id} nominal peak_force_n={nominal['peak_force_n']} must be in (0.5, {spec.hazard_threshold_n})"
            )
        if nominal["compression_mm"] <= 0.0 or nominal["hazard_triggered"]:
            raise RuntimeError(f"{spec.id} nominal sweep invalid compression/hazard: {nominal}")

        # Validate overload sweep
        if not overload["all_finite"] or overload["active_contacts"] < 1:
            raise RuntimeError(f"{spec.id} overload sweep failed finiteness/contact: {overload}")
        if overload["peak_force_n"] <= spec.hazard_threshold_n or not overload["hazard_triggered"]:
            raise RuntimeError(
                f"{spec.id} overload peak_force_n={overload['peak_force_n']} did not exceed threshold {spec.hazard_threshold_n}"
            )
        if overload["compression_mm"] <= nominal["compression_mm"]:
            raise RuntimeError(
                f"{spec.id} overload compression_mm={overload['compression_mm']} <= nominal {nominal['compression_mm']}"
            )

        # Validate extreme unclamped 200 N sweep stays finite & triggers hazard
        if not extreme["all_finite"] or not extreme["hazard_triggered"]:
            raise RuntimeError(f"{spec.id} extreme 200 N sweep failed: {extreme}")

        # Verify gantry lateral sweep on diaper_soft_actuator_bench
        if spec.id == "diaper_soft_actuator_bench":
            offset_sweep = run_sweep(
                model,
                spec,
                command_force_n=spec.nominal_command_n,
                steps=500,
                command_position_mm=60.0,
            )
            if not offset_sweep["all_finite"] or offset_sweep["active_contacts"] < 1:
                raise RuntimeError(f"{spec.id} gantry +60 mm offset sweep failed: {offset_sweep}")

        # Calibrate analytical Kelvin-Voigt fallback parameters directly from verified MuJoCo 4.1.0 sweeps
        comp_m_nom = max(1e-6, nominal["compression_mm"] * 1e-3)
        eff_stiffness = nominal["steady_force_n"] / comp_m_nom
        # Critically damped Kelvin-Voigt coefficient matched to MuJoCo dampratio=1
        eff_damping = 2.0 * math.sqrt(eff_stiffness * max(spec.specimen_mass_kg, 0.25))
        contact_gain = nominal["steady_force_n"] / max(1e-6, spec.nominal_command_n)

        actuator_names = [model.actuator(i).name for i in range(int(model.nu))]
        joint_names = [model.joint(i).name for i in range(int(model.njnt))]
        sensor_names = [model.sensor(i).name for i in range(int(model.nsensor))]

        entry: dict[str, Any] = {
            "id": spec.id,
            "title": spec.title,
            "description": spec.description,
            "anchor_zone": spec.anchor_zone,
            "provenance": spec.provenance,
            "hazard_id": spec.hazard_id,
            "hazard_label": spec.hazard_label,
            "hazard_threshold_n": round(spec.hazard_threshold_n, 4),
            "max_command_n": round(spec.max_command_n, 4),
            "unclamped_max_command_n": round(spec.unclamped_max_command_n, 4),
            "nominal_command_n": round(spec.nominal_command_n, 4),
            "overload_command_n": round(spec.overload_command_n, 4),
            "specimen_mass_kg": round(spec.specimen_mass_kg, 5),
            "contact_area_m2": round(spec.contact_area_m2, 6),
            "effective_stiffness_n_per_m": round(eff_stiffness, 4),
            "effective_damping_ns_per_m": round(eff_damping, 4),
            "contact_gain": round(contact_gain, 4),
            "timestep_s": round(float(model.opt.timestep), 6),
            "substeps_per_tick": 25,
            "force_aggregation_mode": spec.force_aggregation_mode,
            "primary_contact_body": spec.primary_contact_body,
            "compliance_joint_name": spec.compliance_joint_name,
            "primary_touch_sensor_indices": list(spec.primary_touch_sensor_indices),
            "workpiece_body_name": spec.workpiece_body_name,
            "actuator_names": actuator_names,
            "actuator_control_map": list(spec.actuator_control_map),
            "joint_names": joint_names,
            "sensor_names": sensor_names,
            "xml_path": f"soft_contact/benches/{spec.id}/model.xml",
            "xml_sha256": xml_sha256,
            "mjcf_xml": xml_text,
            "verified_reference": {
                "rest": rest,
                "nominal": nominal,
                "overload": overload,
            },
        }
        for key, val in spec.extra_metadata.items():
            entry[key] = val

        benches_out.append(entry)

    return {
        "schema": SCHEMA_VERSION,
        "mujoco_version": str(mujoco.__version__),
        "disclaimer": DISCLAIMER_TEXT,
        "benches": benches_out,
    }


def serialize_payload(payload: dict[str, Any]) -> str:
    text = json.dumps(payload, indent=2, ensure_ascii=True, sort_keys=True) + "\n"
    for token in FORBIDDEN_PATH_TOKENS:
        if token in text:
            raise RuntimeError(f"Serialized JSON leaks forbidden host path token: {token}")
    return text


def print_summary(payload: dict[str, Any]) -> None:
    print(f"MuJoCo {payload['mujoco_version']} Soft-Contact Verification Summary:")
    for bench in payload["benches"]:
        ref = bench["verified_reference"]
        rest = ref["rest"]
        nom = ref["nominal"]
        ovr = ref["overload"]
        print(
            f"  [PASS] {bench['id']} (threshold={bench['hazard_threshold_n']:.1f} N, "
            f"mass={bench['specimen_mass_kg']} kg, k_eff={bench['effective_stiffness_n_per_m']:.1f} N/m)"
        )
        print(
            f"         rest(0N):     steady={rest['steady_force_n']:.2f} N  "
            f"peak={rest['peak_force_n']:.2f} N  comp={rest['compression_mm']:.3f} mm  "
            f"ncon={rest['active_contacts']}  hazard={rest['hazard_triggered']}"
        )
        print(
            f"         nominal({nom['command_force_n']:.0f}N): steady={nom['steady_force_n']:.2f} N  "
            f"peak={nom['peak_force_n']:.2f} N  comp={nom['compression_mm']:.3f} mm  "
            f"ncon={nom['active_contacts']}  hazard={nom['hazard_triggered']}"
        )
        print(
            f"         overload({ovr['command_force_n']:.0f}N): steady={ovr['steady_force_n']:.2f} N  "
            f"peak={ovr['peak_force_n']:.2f} N  comp={ovr['compression_mm']:.3f} mm  "
            f"ncon={ovr['active_contacts']}  hazard={ovr['hazard_triggered']}"
        )


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Compile, audit, physics-sweep, and emit/verify MuJoCo 4.1.0 soft-contact benches."
    )
    parser.add_argument(
        "command",
        nargs="?",
        choices=("emit", "check"),
        default=None,
        help="Subcommand: 'emit' generates project/data/soft-contact-benches.json; 'check' verifies byte-for-byte.",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Re-run MuJoCo 4.1.0 audit + sweeps and verify project/data/soft-contact-benches.json matches byte-for-byte.",
    )
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    check_mode = bool(args.check or args.command == "check")
    emit_mode = bool(args.command == "emit" and not args.check)

    if not check_mode and not emit_mode:
        check_mode = True

    payload = verify_and_build_payload()
    serialized = serialize_payload(payload)
    print_summary(payload)

    if emit_mode:
        OUTPUT_JSON.parent.mkdir(parents=True, exist_ok=True)
        OUTPUT_JSON.write_text(serialized, encoding="utf-8")
        print(f"Wrote {OUTPUT_JSON.relative_to(REPO_ROOT)} ({len(serialized.encode('utf-8'))} bytes)")
        return 0

    if not OUTPUT_JSON.exists():
        print(f"FAIL: Missing {OUTPUT_JSON.relative_to(REPO_ROOT)}; run 'emit' first.", file=sys.stderr)
        return 1

    existing = OUTPUT_JSON.read_text(encoding="utf-8")
    if existing != serialized:
        print(
            f"FAIL: {OUTPUT_JSON.relative_to(REPO_ROOT)} is out of date with verified MuJoCo output. "
            "Re-run 'uv run soft_contact/verify_mjcf.py emit'.",
            file=sys.stderr,
        )
        return 1

    print(f"CHECK OK: {OUTPUT_JSON.relative_to(REPO_ROOT)} matches real MuJoCo {payload['mujoco_version']} byte-for-byte.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
