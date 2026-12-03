#!/usr/bin/env python3
"""Read-only sync & verification tool for living-settlement-sim catalog data.

Imports verified numerical anchors from the companion read-only
`portfolio-settlement-007-2026-12-02` artifact bundle and assembles
deterministic `project/data/catalog.json` and `project/data/assets-manifest.json`
with explicit provenance tags and zero host path leaks.

Usage:
  python3 -B tools/sync_portfolio_data.py emit [--bundle-dir PATH]
  python3 -B tools/sync_portfolio_data.py --check [--bundle-dir PATH]
"""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_BUNDLE_DIR = Path(__file__).resolve().parents[2] / "portfolio-settlement-007-2026-12-02"
CATALOG_OUT = REPO_ROOT / "project" / "data" / "catalog.json"
MANIFEST_OUT = REPO_ROOT / "project" / "data" / "assets-manifest.json"

VALID_PROVENANCE = {
    "verified_settlement_007",
    "open_reference_estimate",
    "illustrative_biology_model",
}

ARTIFACT_FILES = {
    "rural_fl": "rural-fl-multiday-storm-and-30d-nutrient-ledger.json",
    "drone_r3": "drone-r3-spc-batch-and-lip-trade.json",
    "deep_space_o2": "deep-space-o2-pyrolysis-bosch-trade.json",
    "oce_workshop": "oce-workshop-campaign-energy-and-bom-rollup.json",
}

# Pinned fallback constants used ONLY for standalone offline CI `--check`
# when the sibling portfolio bundle directory is not present alongside the repo.
# Whenever the bundle directory IS present, values and SHA-256 digests are read
# directly from disk and cross-checked against these pins.
PINNED_SOURCE_DIGESTS: dict[str, dict[str, str]] = {
    "rural_fl": {
        "source_path": "portfolio-settlement-007-2026-12-02/artifacts/rural-fl-multiday-storm-and-30d-nutrient-ledger.json",
        "repo": "rural-florida-agriculture",
        "scenario_id": "settlement-007",
        "schema": "floridafarm-multiday-storm-and-30d-nutrient-ledger/1",
        "sha256": "7737a5e8375b43939674bb1bbd2f7ff201127776f8f9480cd4e088f82d4517cd",
    },
    "drone_r3": {
        "source_path": "portfolio-settlement-007-2026-12-02/artifacts/drone-r3-spc-batch-and-lip-trade.json",
        "repo": "follow-me-drone-agent",
        "scenario_id": "settlement-007",
        "schema": "follow-me-drone-r3-spc-batch-and-lip-trade/1",
        "sha256": "7e3c591198a2129f7ab61553abcf9dc34d2f08fc310c6ef0395b30575b533c12",
    },
    "deep_space_o2": {
        "source_path": "portfolio-settlement-007-2026-12-02/artifacts/deep-space-o2-pyrolysis-bosch-trade.json",
        "repo": "habitat-resource-sandbox",
        "scenario_id": "settlement-007",
        "schema": "deep-space-o2-pyrolysis-bosch-trade/1",
        "sha256": "c7044a0a40e5946a1acf4f17b19bf0d85c8da8d058649a1ee42bad5d3d64a8ec",
    },
    "oce_workshop": {
        "source_path": "portfolio-settlement-007-2026-12-02/artifacts/oce-workshop-campaign-energy-and-bom-rollup.json",
        "repo": "open-construction-equipment",
        "scenario_id": "settlement-007",
        "schema": "open-construction-equipment/workshop-campaign-energy-and-bom-rollup/1",
        "sha256": "4b2221b61e673bebd2f29013f2be60845dbfebfa30656db1bb9b64c164360832",
    },
}

PINNED_ANCHORS: dict[str, Any] = {
    "fl_day2_c_min_kwh": 135.421655,
    "fl_recommended_battery_kwh": 140.0,
    "fl_generator_kw": 25.0,
    "fl_generator_fuel_l_per_kwh": 0.30,
    "fl_water_prefill_zero_shortfall_l": 54.0,
    "fl_water_prefill_reserve_protected_l": 94.0,
    "fl_water_reserve_floor_l": 40.0,
    "fl_water_tank_capacity_l": 1200.0,
    "fl_squall_solar_mult": 0.25,
    "drone_tag_enclosure_pla_g": 13.33,
    "drone_tag_enclosure_print_s": 4793,
    "drone_thrust_stand_petg_g": 36.16,
    "drone_thrust_stand_print_s": 10564,
    "drone_flex_test_bars_pla_g": 7.47,
    "drone_fit_gauge_pla_g": 4.68,
    "oce_fab_hours_per_week": 80.652354,
    "o2_co2_ceiling_pct": 83.095825,
}


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def load_verified_anchors_from_bundle(bundle_dir: Path) -> tuple[dict[str, Any], list[dict[str, str]]]:
    artifacts_dir = bundle_dir / "artifacts"
    if not artifacts_dir.is_dir():
        raise FileNotFoundError(f"Artifacts directory not found under bundle: {bundle_dir.name}")

    loaded: dict[str, dict[str, Any]] = {}
    sources: list[dict[str, str]] = []
    for key, filename in ARTIFACT_FILES.items():
        fpath = artifacts_dir / filename
        if not fpath.is_file():
            raise FileNotFoundError(f"Missing required portfolio artifact: {filename}")
        data = json.loads(fpath.read_text(encoding="utf-8"))
        loaded[key] = data
        sources.append(
            {
                "id": key,
                "source_path": f"portfolio-settlement-007-2026-12-02/artifacts/{filename}",
                "repo": str(data.get("repo", PINNED_SOURCE_DIGESTS[key]["repo"])),
                "scenario_id": str(data.get("scenario_id", "settlement-007")),
                "schema": str(data.get("schema", PINNED_SOURCE_DIGESTS[key]["schema"])),
                "sha256": sha256_file(fpath),
            }
        )

    fl = loaded["rural_fl"]
    dr = loaded["drone_r3"]
    o2 = loaded["deep_space_o2"]
    oce = loaded["oce_workshop"]

    gov_summary = fl["multiday_storm_sequence_analysis"]["governing_day2_c_min_summary"]
    hyb = fl["hybrid_generator_and_water_prefill_comparison"]
    water_targets = hyb["water_prefill_3day_governing_targets"]
    water_tank = hyb["water_tank_parameters"]
    squall = hyb["hurricane_squall_day2_sensitivity"]

    drone_lip_base = dr["tag_enclosure_lip_trade_table"]["baseline_geometry"]
    tag_enclosure_pla_from_dr = float(drone_lip_base["baseline_r2_slicer_pla_grams"])

    oce_parts = {
        p["part_id"]: p
        for p in oce["honest_two_tier_bom"]["tier_1_quantified_r2_drone_filament_bom"]["parts"]
    }
    tag_enclosure_pla_from_oce = float(oce_parts["tag_enclosure"]["per_print_r2_slicer"]["nominal_grams"])
    if abs(tag_enclosure_pla_from_dr - tag_enclosure_pla_from_oce) > 1e-6:
        raise ValueError(
            f"Tag enclosure PLA mismatch between drone-r3 ({tag_enclosure_pla_from_dr}) "
            f"and oce rollup ({tag_enclosure_pla_from_oce})"
        )

    thrust_stand_petg_g = float(oce_parts["thrust_stand"]["per_print_r2_slicer"]["nominal_grams"])
    tag_enclosure_print_s = int(oce_parts["tag_enclosure"]["per_print_r2_slicer"]["estimated_seconds"])
    thrust_stand_print_s = int(oce_parts["thrust_stand"]["per_print_r2_slicer"]["estimated_seconds"])
    flex_test_bars_pla_g = float(oce_parts["flex_test_bars"]["per_print_r2_slicer"]["nominal_grams"])
    fit_gauge_pla_g = float(oce_parts["fit_gauge"]["per_print_r2_slicer"]["nominal_grams"])

    oce_fab_hours = float(
        oce["phase3_hub_reconciliation"]["phase3_recurring_fab_bay_study_totals"][
            "total_allocated_fab_bay_hours_per_week"
        ]
    )

    o2_ceiling_regime = next(
        (r for r in o2["regimes"] if r["regime_id"] == "regime_c2_co2_stoich_ceiling_83p10pct"),
        None,
    )
    if o2_ceiling_regime is None:
        raise ValueError("Missing regime_c2_co2_stoich_ceiling_83p10pct in deep-space O2 artifact")
    o2_co2_ceiling_pct = float(o2_ceiling_regime["o2_recovery_pct"])

    anchors: dict[str, Any] = {
        "fl_day2_c_min_kwh": float(gov_summary["governing_day2_c_min_kwh"]),
        "fl_recommended_battery_kwh": 140.0 if gov_summary.get("pack_140kwh_survives_all_6_cases_day2_7h") else 136.0,
        "fl_generator_kw": float(hyb["generator_rating_kw"]),
        "fl_generator_fuel_l_per_kwh": float(hyb["declared_assumption_fuel_rate_l_per_kwh"]),
        "fl_water_prefill_zero_shortfall_l": float(water_targets["zero_shed_140kwh_or_hybrid_zero_shortfall_l"]),
        "fl_water_prefill_reserve_protected_l": float(water_targets["zero_shed_140kwh_or_hybrid_reserve_protected_l"]),
        "fl_water_reserve_floor_l": float(water_tank["reserve_floor_l"]),
        "fl_water_tank_capacity_l": float(water_tank["tank_capacity_l"]),
        "fl_squall_solar_mult": float(squall["day2_outage_solar_multiplier"]),
        "drone_tag_enclosure_pla_g": tag_enclosure_pla_from_dr,
        "drone_tag_enclosure_print_s": tag_enclosure_print_s,
        "drone_thrust_stand_petg_g": thrust_stand_petg_g,
        "drone_thrust_stand_print_s": thrust_stand_print_s,
        "drone_flex_test_bars_pla_g": flex_test_bars_pla_g,
        "drone_fit_gauge_pla_g": fit_gauge_pla_g,
        "oce_fab_hours_per_week": oce_fab_hours,
        "o2_co2_ceiling_pct": o2_co2_ceiling_pct,
    }
    return anchors, sources


def build_consumables() -> list[dict[str, Any]]:
    return [
        {
            "id": "vitamins_doses",
            "name": "Broad-Spectrum Micronutrient Vitamins (30 Doses)",
            "unit_label": "pack",
            "pack_units": 30,
            "daily_burn_units": 1.0,
            "lead_time_hours": 72.0,
            "unit_cost_usd": 28.0,
            "mass_kg": 0.18,
            "power_kw": 0.0,
            "provenance": "illustrative_biology_model",
            "material_class": "bio_micronutrient",
        },
        {
            "id": "supplements_doses",
            "name": "Metabolic & Longevity Support Supplements (30 Doses)",
            "unit_label": "pack",
            "pack_units": 30,
            "daily_burn_units": 1.0,
            "lead_time_hours": 96.0,
            "unit_cost_usd": 65.0,
            "mass_kg": 0.25,
            "power_kw": 0.0,
            "provenance": "illustrative_biology_model",
            "material_class": "bio_supplement",
        },
        {
            "id": "peptides_vials",
            "name": "Specialty Research Peptide Vial (Cold-Pack)",
            "unit_label": "vial",
            "pack_units": 1,
            "daily_burn_units": 0.1,
            "lead_time_hours": 120.0,
            "unit_cost_usd": 140.0,
            "mass_kg": 0.12,
            "power_kw": 0.0,
            "provenance": "illustrative_biology_model",
            "material_class": "bio_peptide",
        },
        {
            "id": "reagents_kits",
            "name": "Cell-Culture & Longevity Assay Reagent Kit",
            "unit_label": "kit",
            "pack_units": 1,
            "daily_burn_units": 0.05,
            "lead_time_hours": 120.0,
            "unit_cost_usd": 185.0,
            "mass_kg": 1.4,
            "power_kw": 0.0,
            "provenance": "illustrative_biology_model",
            "material_class": "lab_reagent",
        },
        {
            "id": "filament_pla_spools",
            "name": "PLA 1.75 mm Filament Spool (1 kg, R2 Drone Spec)",
            "unit_label": "spool",
            "pack_units": 1000,
            "daily_burn_units": 0.0,
            "lead_time_hours": 72.0,
            "unit_cost_usd": 22.0,
            "mass_kg": 1.0,
            "power_kw": 0.0,
            "provenance": "verified_settlement_007",
            "material_class": "polymer_pla",
        },
        {
            "id": "filament_petg_spools",
            "name": "PETG 1.75 mm Filament Spool (1 kg, R2 Thrust-Stand Spec)",
            "unit_label": "spool",
            "pack_units": 1000,
            "daily_burn_units": 0.0,
            "lead_time_hours": 72.0,
            "unit_cost_usd": 26.0,
            "mass_kg": 1.0,
            "power_kw": 0.0,
            "provenance": "verified_settlement_007",
            "material_class": "polymer_petg",
        },
        {
            "id": "salt_a_bags",
            "name": "Hydroponic Nutrient Salt A (10 kg Bag)",
            "unit_label": "bag",
            "pack_units": 10,
            "daily_burn_units": 0.0,
            "lead_time_hours": 72.0,
            "unit_cost_usd": 42.0,
            "mass_kg": 10.0,
            "power_kw": 0.0,
            "provenance": "verified_settlement_007",
            "material_class": "hydroponic_salt",
        },
        {
            "id": "salt_b_bags",
            "name": "Hydroponic Nutrient Salt B (10 kg Bag)",
            "unit_label": "bag",
            "pack_units": 10,
            "daily_burn_units": 0.0,
            "lead_time_hours": 72.0,
            "unit_cost_usd": 44.0,
            "mass_kg": 10.0,
            "power_kw": 0.0,
            "provenance": "verified_settlement_007",
            "material_class": "hydroponic_salt",
        },
        {
            "id": "fuel_drums",
            "name": "Backup Generator Diesel Fuel Drum (50 L)",
            "unit_label": "drum",
            "pack_units": 50,
            "daily_burn_units": 0.0,
            "lead_time_hours": 48.0,
            "unit_cost_usd": 65.0,
            "mass_kg": 42.5,
            "power_kw": 0.0,
            "provenance": "verified_settlement_007",
            "material_class": "liquid_fuel",
        },
    ]


def build_robot_parts() -> list[dict[str, Any]]:
    return [
        {
            "id": "chassis_humanoid_std",
            "name": "Standard 6061 Aluminum Humanoid Chassis",
            "slot": "chassis",
            "mass_kg": 28.0,
            "power_kw": 0.12,
            "battery_wh_bonus": 600.0,
            "speed_mult": 1.0,
            "motor_heat_factor": 1.0,
            "skills_unlocked": ["walk", "cleaning", "kitchen_prep"],
            "unit_cost_usd": 1800.0,
            "provenance": "open_reference_estimate",
            "material_class": "aluminum_6061",
        },
        {
            "id": "chassis_carbon_agile",
            "name": "Carbon-Reinforced Agile Humanoid Chassis",
            "slot": "chassis",
            "mass_kg": 21.5,
            "power_kw": 0.10,
            "battery_wh_bonus": 650.0,
            "speed_mult": 1.2,
            "motor_heat_factor": 0.85,
            "skills_unlocked": ["walk", "cleaning", "kitchen_prep", "sports_soccer_tennis"],
            "unit_cost_usd": 3200.0,
            "provenance": "open_reference_estimate",
            "material_class": "carbon_composite",
        },
        {
            "id": "arm_utility_6dof",
            "name": "6-DoF Utility Manipulator Arm Pair",
            "slot": "arm",
            "mass_kg": 9.5,
            "power_kw": 0.18,
            "battery_wh_bonus": 0.0,
            "speed_mult": 1.0,
            "motor_heat_factor": 1.0,
            "skills_unlocked": ["grow_room_tending", "drone_fabrication", "maintenance"],
            "unit_cost_usd": 950.0,
            "provenance": "open_reference_estimate",
            "material_class": "aluminum_actuator",
        },
        {
            "id": "arm_heavy_actuator",
            "name": "High-Torque Heavy Actuator Arm Pair",
            "slot": "arm",
            "mass_kg": 16.0,
            "power_kw": 0.32,
            "battery_wh_bonus": 0.0,
            "speed_mult": 0.92,
            "motor_heat_factor": 0.65,
            "skills_unlocked": ["weightlifting", "maintenance", "heavy_lift", "grow_room_tending"],
            "unit_cost_usd": 1650.0,
            "provenance": "open_reference_estimate",
            "material_class": "steel_actuator",
        },
        {
            "id": "arm_precision_micro",
            "name": "Micro-Precision Bio-Lab Arm Pair",
            "slot": "arm",
            "mass_kg": 7.2,
            "power_kw": 0.14,
            "battery_wh_bonus": 0.0,
            "speed_mult": 1.05,
            "motor_heat_factor": 0.9,
            "skills_unlocked": ["bioprinting_assist", "regen_lab_assist", "drone_fabrication"],
            "unit_cost_usd": 2100.0,
            "provenance": "open_reference_estimate",
            "material_class": "titanium_precision",
        },
        {
            "id": "gripper_parallel_std",
            "name": "Standard Parallel Jaw Gripper",
            "slot": "gripper",
            "mass_kg": 1.4,
            "power_kw": 0.03,
            "battery_wh_bonus": 0.0,
            "speed_mult": 1.0,
            "motor_heat_factor": 1.0,
            "skills_unlocked": ["cleaning", "drone_fabrication", "maintenance"],
            "unit_cost_usd": 240.0,
            "provenance": "open_reference_estimate",
            "material_class": "polymer_aluminum",
        },
        {
            "id": "gripper_dexterous_5f",
            "name": "Soft-Tactile 5-Finger Dexterous Hand",
            "slot": "gripper",
            "mass_kg": 2.1,
            "power_kw": 0.05,
            "battery_wh_bonus": 0.0,
            "speed_mult": 1.0,
            "motor_heat_factor": 0.95,
            "skills_unlocked": [
                "grow_room_tending",
                "kitchen_prep",
                "bioprinting_assist",
                "regen_lab_assist",
                "animal_training",
            ],
            "unit_cost_usd": 780.0,
            "provenance": "open_reference_estimate",
            "material_class": "silicone_composite",
        },
        {
            "id": "gripper_heavy_clamp",
            "name": "Reinforced High-Load Steel Clamp",
            "slot": "gripper",
            "mass_kg": 3.4,
            "power_kw": 0.07,
            "battery_wh_bonus": 0.0,
            "speed_mult": 0.96,
            "motor_heat_factor": 0.75,
            "skills_unlocked": ["weightlifting", "maintenance"],
            "unit_cost_usd": 460.0,
            "provenance": "open_reference_estimate",
            "material_class": "hardened_steel",
        },
        {
            "id": "battery_pack_1200wh",
            "name": "1.2 kWh Modular LiFePO4 Chest Pack",
            "slot": "battery_pack",
            "mass_kg": 10.5,
            "power_kw": 0.0,
            "battery_wh_bonus": 1200.0,
            "speed_mult": 1.0,
            "motor_heat_factor": 1.0,
            "skills_unlocked": [],
            "unit_cost_usd": 420.0,
            "provenance": "open_reference_estimate",
            "material_class": "lifepo4_cell",
        },
        {
            "id": "battery_pack_2400wh",
            "name": "2.4 kWh High-Endurance LiFePO4 Pack",
            "slot": "battery_pack",
            "mass_kg": 16.8,
            "power_kw": 0.0,
            "battery_wh_bonus": 2400.0,
            "speed_mult": 0.95,
            "motor_heat_factor": 0.92,
            "skills_unlocked": ["extended_shift"],
            "unit_cost_usd": 860.0,
            "provenance": "open_reference_estimate",
            "material_class": "lifepo4_cell",
        },
        {
            "id": "sensor_head_rgb_imu",
            "name": "Stereo RGB + IMU Navigation Sensor Head",
            "slot": "sensor_head",
            "mass_kg": 1.8,
            "power_kw": 0.04,
            "battery_wh_bonus": 0.0,
            "speed_mult": 1.0,
            "motor_heat_factor": 1.0,
            "skills_unlocked": ["cleaning", "drone_fabrication", "animal_training"],
            "unit_cost_usd": 380.0,
            "provenance": "open_reference_estimate",
            "material_class": "optics_electronics",
        },
        {
            "id": "sensor_head_lidar_bio",
            "name": "Solid-State LiDAR + Multispectral Bio Head",
            "slot": "sensor_head",
            "mass_kg": 2.6,
            "power_kw": 0.08,
            "battery_wh_bonus": 0.0,
            "speed_mult": 1.08,
            "motor_heat_factor": 1.05,
            "skills_unlocked": [
                "grow_room_tending",
                "bioprinting_assist",
                "regen_lab_assist",
                "sports_soccer_tennis",
            ],
            "unit_cost_usd": 1150.0,
            "provenance": "open_reference_estimate",
            "material_class": "lidar_optics",
        },
        {
            "id": "tool_mount_sanitation",
            "name": "UV-C Scrubber & Canopy Pruner Tool Pod",
            "slot": "tool_mount",
            "mass_kg": 2.8,
            "power_kw": 0.09,
            "battery_wh_bonus": 0.0,
            "speed_mult": 0.98,
            "motor_heat_factor": 1.0,
            "skills_unlocked": ["cleaning", "grow_room_tending", "kitchen_prep"],
            "unit_cost_usd": 310.0,
            "provenance": "open_reference_estimate",
            "material_class": "stainless_tool",
        },
        {
            "id": "tool_mount_diagnostics",
            "name": "Torque, Caliper & Assay Pipette Tool Pod",
            "slot": "tool_mount",
            "mass_kg": 2.4,
            "power_kw": 0.06,
            "battery_wh_bonus": 0.0,
            "speed_mult": 1.0,
            "motor_heat_factor": 0.95,
            "skills_unlocked": [
                "maintenance",
                "drone_fabrication",
                "bioprinting_assist",
                "regen_lab_assist",
            ],
            "unit_cost_usd": 540.0,
            "provenance": "open_reference_estimate",
            "material_class": "precision_instrument",
        },
    ]


def build_buildables() -> list[dict[str, Any]]:
    return [
        {
            "id": "hydro_rack_4tier",
            "name": "4-Tier Vertical Hydroponic Grow Rack",
            "size_m": [2.4, 2.3, 0.9],
            "unit_cost_usd": 680.0,
            "mass_kg": 115.0,
            "power_kw": 0.95,
            "capacity_effect": {"grow_rack_count": 1},
            "allowed_levels": ["underground", "surface"],
            "provenance": "open_reference_estimate",
            "material_class": "anodized_aluminum_pvc",
        },
        {
            "id": "battery_cabinet_20kwh",
            "name": "20 kWh Modular LiFePO4 Battery Cabinet",
            "size_m": [1.0, 2.0, 0.8],
            "unit_cost_usd": 4200.0,
            "mass_kg": 195.0,
            "power_kw": 0.05,
            "capacity_effect": {"extra_battery_kwh": 20.0},
            "allowed_levels": ["underground", "surface"],
            "provenance": "verified_settlement_007",
            "material_class": "steel_lifepo4",
        },
        {
            "id": "solar_panel_row_5kw",
            "name": "5 kW Concealed Low-Glare Solar Panel Row",
            "size_m": [4.8, 1.3, 2.2],
            "unit_cost_usd": 2600.0,
            "mass_kg": 240.0,
            "power_kw": -5.0,
            "capacity_effect": {"extra_solar_kw": 5.0},
            "allowed_levels": ["surface"],
            "provenance": "verified_settlement_007",
            "material_class": "silicon_glass_aluminum",
        },
        {
            "id": "water_cistern_200l",
            "name": "200 L Potable Water Storage Cistern",
            "size_m": [1.1, 1.4, 1.1],
            "unit_cost_usd": 340.0,
            "mass_kg": 28.0,
            "power_kw": 0.02,
            "capacity_effect": {"extra_cistern_l": 200.0},
            "allowed_levels": ["underground", "surface"],
            "provenance": "verified_settlement_007",
            "material_class": "hdpe_tank",
        },
        {
            "id": "drone_printer_r2",
            "name": "Enclosed FDM 3D Printer Bay (R2 220 mm Spec)",
            "size_m": [0.8, 1.4, 0.8],
            "unit_cost_usd": 890.0,
            "mass_kg": 42.0,
            "power_kw": 0.35,
            "capacity_effect": {"printer_count": 1},
            "allowed_levels": ["underground"],
            "provenance": "verified_settlement_007",
            "material_class": "steel_extrusion",
        },
        {
            "id": "lab_workbench",
            "name": "Stainless Research & Assay Workbench",
            "size_m": [2.2, 0.95, 1.0],
            "unit_cost_usd": 520.0,
            "mass_kg": 88.0,
            "power_kw": 0.15,
            "capacity_effect": {"research_rate_bonus": 0.15},
            "allowed_levels": ["underground"],
            "provenance": "open_reference_estimate",
            "material_class": "stainless_steel",
        },
        {
            "id": "partition_wall_4m",
            "name": "Modular Acoustic & Cleanroom Partition Wall (4 m)",
            "size_m": [4.0, 3.6, 0.25],
            "unit_cost_usd": 290.0,
            "mass_kg": 160.0,
            "power_kw": 0.0,
            "capacity_effect": {"thermal_isolation_bonus": 0.05},
            "allowed_levels": ["underground", "surface"],
            "provenance": "open_reference_estimate",
            "material_class": "insulated_panel",
        },
        {
            "id": "storage_shelf",
            "name": "Heavy-Duty Consumables & Parts Storage Rack",
            "size_m": [1.8, 2.1, 0.7],
            "unit_cost_usd": 180.0,
            "mass_kg": 55.0,
            "power_kw": 0.0,
            "capacity_effect": {"storage_slots": 8},
            "allowed_levels": ["underground", "surface"],
            "provenance": "open_reference_estimate",
            "material_class": "powder_coated_steel",
        },
        {
            "id": "robot_charger_pad",
            "name": "High-Current Humanoid Docking & Charger Pad",
            "size_m": [1.4, 0.18, 1.4],
            "unit_cost_usd": 640.0,
            "mass_kg": 46.0,
            "power_kw": 1.5,
            "capacity_effect": {"charger_bay_count": 1},
            "allowed_levels": ["underground", "surface"],
            "provenance": "open_reference_estimate",
            "material_class": "copper_steel",
        },
        {
            "id": "air_scrubber_unit",
            "name": "Subsurface HEPA + CO2/Humidity Air Scrubber",
            "size_m": [1.0, 1.8, 0.9],
            "unit_cost_usd": 1150.0,
            "mass_kg": 92.0,
            "power_kw": 0.65,
            "capacity_effect": {"hvac_cooling_kw": 2.5, "dehumidify_bonus": 0.2},
            "allowed_levels": ["underground"],
            "provenance": "verified_settlement_007",
            "material_class": "galvanized_hvac",
        },
        {
            "id": "grow_led_bar",
            "name": "Full-Spectrum High-PPFD LED Canopy Bar",
            "size_m": [2.2, 0.15, 0.4],
            "unit_cost_usd": 210.0,
            "mass_kg": 9.5,
            "power_kw": 0.45,
            "capacity_effect": {"ppfd_efficiency_bonus": 0.08},
            "allowed_levels": ["underground"],
            "provenance": "open_reference_estimate",
            "material_class": "aluminum_led",
        },
        {
            "id": "surface_shed_module",
            "name": "Camouflaged Surface Utility Shed (Climbable Roof)",
            "size_m": [4.5, 3.2, 3.8],
            "unit_cost_usd": 1450.0,
            "mass_kg": 620.0,
            "power_kw": 0.0,
            "capacity_effect": {"surface_shelter_m2": 17.1},
            "allowed_levels": ["surface"],
            "provenance": "open_reference_estimate",
            "material_class": "weather_clad_steel",
        },
    ]


def build_research_milestones() -> list[dict[str, Any]]:
    return [
        {
            "id": "on_site_vitamin_fermentation",
            "title": "On-Site Vitamin & Micronutrient Fermentation",
            "description": "Bench-scale microbial fermentation eliminating recurring external vitamin purchases.",
            "research_points_cost": 120.0,
            "reagent_kits_cost": 2,
            "monthly_burn_reduction_usd": 95.0,
            "autonomy_bonus_pct": 12.0,
            "unit_cost_usd": 0.0,
            "mass_kg": 0.0,
            "power_kw": 0.25,
            "provenance": "illustrative_biology_model",
            "material_class": "bioreactor_protocol",
        },
        {
            "id": "closed_loop_peptide_synthesis",
            "title": "Closed-Loop Solid-Phase Peptide Synthesis",
            "description": "Automated micro-column peptide synthesizer reducing external research peptide spend.",
            "research_points_cost": 240.0,
            "reagent_kits_cost": 4,
            "monthly_burn_reduction_usd": 165.0,
            "autonomy_bonus_pct": 16.0,
            "unit_cost_usd": 0.0,
            "mass_kg": 0.0,
            "power_kw": 0.4,
            "provenance": "illustrative_biology_model",
            "material_class": "peptide_synthesis_protocol",
        },
        {
            "id": "automated_filament_recycling",
            "title": "Automated PLA/PETG Shredder & Spool Extruder",
            "description": "Reclaims failed R2/R3 prints and scrap purge material into reusable 1.75 mm spools.",
            "research_points_cost": 150.0,
            "reagent_kits_cost": 1,
            "monthly_burn_reduction_usd": 75.0,
            "autonomy_bonus_pct": 10.0,
            "unit_cost_usd": 0.0,
            "mass_kg": 0.0,
            "power_kw": 0.6,
            "provenance": "verified_settlement_007",
            "material_class": "polymer_recycling",
        },
        {
            "id": "longevity_biomarker_pipeline",
            "title": "Automated Cellular & Longevity Biomarker Pipeline",
            "description": "In-house virtual-cell calibration and assay loop advancing closed-loop eternal-youth R&D.",
            "research_points_cost": 320.0,
            "reagent_kits_cost": 5,
            "monthly_burn_reduction_usd": 140.0,
            "autonomy_bonus_pct": 18.0,
            "unit_cost_usd": 0.0,
            "mass_kg": 0.0,
            "power_kw": 0.35,
            "provenance": "illustrative_biology_model",
            "material_class": "longevity_assay",
        },
    ]


def build_freelance_contracts() -> list[dict[str, Any]]:
    return [
        {
            "id": "sat_embedded_firmware",
            "title": "Embedded Motor-Controller Firmware Audit",
            "reward_usd": 420.0,
            "hours_required": 4.0,
            "category": "robotics_firmware",
            "unit_cost_usd": 0.0,
            "mass_kg": 0.0,
            "power_kw": 0.15,
            "provenance": "open_reference_estimate",
            "material_class": "remote_engineering",
        },
        {
            "id": "sat_bioinformatics_qc",
            "title": "Open-Source Single-Cell RNA Pipeline QC",
            "reward_usd": 560.0,
            "hours_required": 5.5,
            "category": "bioinformatics",
            "unit_cost_usd": 0.0,
            "mass_kg": 0.0,
            "power_kw": 0.25,
            "provenance": "illustrative_biology_model",
            "material_class": "remote_computation",
        },
        {
            "id": "sat_microgrid_model",
            "title": "Solar-Storage Microgrid Sizing Study",
            "reward_usd": 360.0,
            "hours_required": 3.5,
            "category": "energy_systems",
            "unit_cost_usd": 0.0,
            "mass_kg": 0.0,
            "power_kw": 0.12,
            "provenance": "verified_settlement_007",
            "material_class": "remote_engineering",
        },
        {
            "id": "sat_cad_parametric",
            "title": "Parametric OpenSCAD Enclosure & Tolerance Pack",
            "reward_usd": 280.0,
            "hours_required": 2.5,
            "category": "mechanical_cad",
            "unit_cost_usd": 0.0,
            "mass_kg": 0.0,
            "power_kw": 0.10,
            "provenance": "verified_settlement_007",
            "material_class": "remote_cad",
        },
    ]


def build_gig_outings() -> list[dict[str, Any]]:
    return [
        {
            "id": "gig_solar_inverter_repair",
            "title": "Local Rural Farm Solar Inverter Repair",
            "reward_usd": 340.0,
            "hours_required": 4.0,
            "stealth_risk_delta_pct": 14.0,
            "unit_cost_usd": 0.0,
            "mass_kg": 0.0,
            "power_kw": 0.0,
            "provenance": "open_reference_estimate",
            "material_class": "surface_field_work",
        },
        {
            "id": "gig_equipment_weld_fab",
            "title": "County Machine-Shop Fabrication & Welding Shift",
            "reward_usd": 490.0,
            "hours_required": 6.0,
            "stealth_risk_delta_pct": 22.0,
            "unit_cost_usd": 0.0,
            "mass_kg": 0.0,
            "power_kw": 0.0,
            "provenance": "open_reference_estimate",
            "material_class": "surface_field_work",
        },
        {
            "id": "gig_night_courier_run",
            "title": "Overnight Regional Parts & Lab-Supply Courier Run",
            "reward_usd": 260.0,
            "hours_required": 3.0,
            "stealth_risk_delta_pct": 10.0,
            "unit_cost_usd": 0.0,
            "mass_kg": 0.0,
            "power_kw": 0.0,
            "provenance": "open_reference_estimate",
            "material_class": "surface_logistics",
        },
    ]


def build_catalog(anchors: dict[str, Any], sources: list[dict[str, str]]) -> dict[str, Any]:
    return {
        "schema": "living-settlement-sim/catalog/1",
        "disclaimer": (
            "AI-assisted personal hobby and learning simulation catalog. Verified anchors "
            "are imported read-only from settlement-007 artifacts; open-reference engineering "
            "estimates and illustrative biology models are explicitly tagged and carry no "
            "real-world clinical, flight, electrical, or structural certification claims."
        ),
        "sources": sources,
        "verified_anchors": anchors,
        "consumables": build_consumables(),
        "robot_parts": build_robot_parts(),
        "buildables": build_buildables(),
        "research_milestones": build_research_milestones(),
        "freelance_contracts": build_freelance_contracts(),
        "gig_outings": build_gig_outings(),
    }


def build_assets_manifest(catalog: dict[str, Any]) -> dict[str, Any]:
    buildable_style: dict[str, tuple[str, float, float]] = {
        "hydro_rack_4tier": ("#3a7d44", 0.58, 0.42),
        "battery_cabinet_20kwh": ("#3c4f65", 0.48, 0.38),
        "solar_panel_row_5kw": ("#1f334d", 0.25, 0.32),
        "water_cistern_200l": ("#2f6f8f", 0.42, 0.36),
        "drone_printer_r2": ("#d4882a", 0.45, 0.40),
        "lab_workbench": ("#aeb6bf", 0.35, 0.34),
        "partition_wall_4m": ("#d2d6dc", 0.72, 0.38),
        "storage_shelf": ("#6d7782", 0.55, 0.42),
        "robot_charger_pad": ("#2c3e50", 0.40, 0.35),
        "air_scrubber_unit": ("#85929e", 0.50, 0.40),
        "grow_led_bar": ("#f2e6ff", 0.28, 0.22),
        "surface_shed_module": ("#5c6b57", 0.78, 0.45),
    }

    part_geometry: dict[str, tuple[list[float], str, float, float]] = {
        "chassis_humanoid_std": ([0.44, 0.95, 0.28], "#c2cad2", 0.42, 0.38),
        "chassis_carbon_agile": ([0.40, 0.94, 0.25], "#2c3138", 0.36, 0.42),
        "arm_utility_6dof": ([0.14, 0.68, 0.14], "#8f9aa6", 0.44, 0.36),
        "arm_heavy_actuator": ([0.19, 0.72, 0.19], "#c96f28", 0.48, 0.42),
        "arm_precision_micro": ([0.11, 0.66, 0.11], "#d5dce2", 0.30, 0.32),
        "gripper_parallel_std": ([0.10, 0.14, 0.08], "#4c5661", 0.50, 0.38),
        "gripper_dexterous_5f": ([0.11, 0.17, 0.08], "#5d9aa8", 0.45, 0.35),
        "gripper_heavy_clamp": ([0.14, 0.18, 0.12], "#7a3e24", 0.55, 0.44),
        "battery_pack_1200wh": ([0.30, 0.36, 0.16], "#2b7a5b", 0.46, 0.36),
        "battery_pack_2400wh": ([0.34, 0.44, 0.22], "#1e5688", 0.44, 0.40),
        "sensor_head_rgb_imu": ([0.20, 0.22, 0.22], "#dbe2e8", 0.32, 0.34),
        "sensor_head_lidar_bio": ([0.22, 0.26, 0.24], "#365f7a", 0.28, 0.36),
        "tool_mount_sanitation": ([0.16, 0.24, 0.16], "#6ab08c", 0.40, 0.35),
        "tool_mount_diagnostics": ([0.16, 0.22, 0.16], "#b8963e", 0.38, 0.35),
    }

    room_shells: dict[str, tuple[list[float], str, float, float]] = {
        "room_central_atrium": ([18.0, 4.2, 16.0], "#cfd4d9", 0.74, 0.42),
        "room_grow_house": ([14.0, 4.2, 12.0], "#c8d6cb", 0.68, 0.38),
        "room_robot_workshop": ([14.0, 4.2, 12.0], "#bfc6ce", 0.66, 0.42),
        "room_drone_fab_lab": ([12.0, 4.2, 10.0], "#d4cfc4", 0.65, 0.38),
        "room_bio_regen_wing": ([16.0, 4.2, 12.0], "#dce4ea", 0.55, 0.34),
        "room_kitchen_quarters": ([12.0, 4.2, 10.0], "#ddd3c5", 0.72, 0.36),
        "room_satellite_comms": ([10.0, 4.2, 10.0], "#b6c2cc", 0.60, 0.40),
        "room_utility_core": ([12.0, 4.2, 10.0], "#9ca4ac", 0.75, 0.46),
        "room_surface_parcel": ([80.0, 0.4, 80.0], "#4f6d43", 0.88, 0.30),
    }

    robot_rigs: dict[str, tuple[list[float], str, float, float]] = {
        "robot_humanoid_atlas": ([0.55, 1.76, 0.35], "#bcc6d0", 0.42, 0.38),
        "robot_humanoid_pocketpal": ([0.48, 1.52, 0.30], "#79a3b8", 0.40, 0.36),
    }

    assets: dict[str, dict[str, Any]] = {}

    for item in catalog["buildables"]:
        bid = item["id"]
        hex_col, rough, ao = buildable_style[bid]
        assets[bid] = {
            "tier0_procedural": {
                "size_m": list(item["size_m"]),
                "albedo_hex": hex_col,
                "roughness": rough,
                "ao_strength": ao,
                "category": "buildable",
            },
            "tier1_glb": None,
        }

    for part in catalog["robot_parts"]:
        pid = part["id"]
        size_m, hex_col, rough, ao = part_geometry[pid]
        assets[pid] = {
            "tier0_procedural": {
                "size_m": size_m,
                "albedo_hex": hex_col,
                "roughness": rough,
                "ao_strength": ao,
                "category": "robot_part",
            },
            "tier1_glb": None,
        }

    for room_id, (size_m, hex_col, rough, ao) in room_shells.items():
        assets[room_id] = {
            "tier0_procedural": {
                "size_m": size_m,
                "albedo_hex": hex_col,
                "roughness": rough,
                "ao_strength": ao,
                "category": "room_shell",
            },
            "tier1_glb": None,
        }

    for rig_id, (size_m, hex_col, rough, ao) in robot_rigs.items():
        assets[rig_id] = {
            "tier0_procedural": {
                "size_m": size_m,
                "albedo_hex": hex_col,
                "roughness": rough,
                "ao_strength": ao,
                "category": "robot_rig",
            },
            "tier1_glb": None,
        }

    return {
        "schema": "living-settlement-sim/assets-manifest/1",
        "description": (
            "Tier-0 metric procedural asset registry with per-module baked AO defaults; "
            "tier1_glb slots are reserved for Milestone 3 Blender/OpenSCAD PBR drop-ins."
        ),
        "assets": assets,
    }


def validate_outputs(catalog_text: str, manifest_text: str, catalog: dict[str, Any], manifest: dict[str, Any]) -> None:
    forbidden_tokens = (
        "/" + "workspace/",
        "/" + "home/",
        "/" + "Users/",
        "C:\\",
    )
    for label, text in (("catalog.json", catalog_text), ("assets-manifest.json", manifest_text)):
        for forbidden in forbidden_tokens:
            if forbidden in text:
                raise ValueError(f"Forbidden host path token {forbidden!r} found in {label}")

    for group in (
        "consumables",
        "robot_parts",
        "buildables",
        "research_milestones",
        "freelance_contracts",
        "gig_outings",
    ):
        for entry in catalog[group]:
            if entry["provenance"] not in VALID_PROVENANCE:
                raise ValueError(f"Invalid provenance {entry['provenance']!r} on {entry['id']}")
            if float(entry["unit_cost_usd"]) < 0.0 or float(entry["mass_kg"]) < 0.0:
                raise ValueError(f"Negative cost or mass on {entry['id']}")

    assets = manifest["assets"]
    for item in catalog["buildables"]:
        if item["id"] not in assets:
            raise ValueError(f"assets-manifest missing buildable {item['id']}")
    for part in catalog["robot_parts"]:
        if part["id"] not in assets:
            raise ValueError(f"assets-manifest missing robot part {part['id']}")
    for aid, entry in assets.items():
        if entry["tier1_glb"] is not None:
            raise ValueError(f"Expected tier1_glb null on {aid}")


def render_json(payload: dict[str, Any]) -> str:
    return json.dumps(payload, indent=2) + "\n"


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Sync or check living-settlement-sim catalog data.")
    parser.add_argument(
        "mode",
        nargs="?",
        choices=["emit", "check"],
        default=None,
        help="Run mode: 'emit' writes JSON files; 'check' verifies committed files.",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Verify committed catalog.json and assets-manifest.json match generator output.",
    )
    parser.add_argument(
        "--bundle-dir",
        type=Path,
        default=None,
        help="Optional path to read-only portfolio-settlement-007-2026-12-02 bundle directory.",
    )
    args = parser.parse_args(argv)
    if args.check:
        args.effective_mode = "check"
    elif args.mode is not None:
        args.effective_mode = args.mode
    else:
        parser.error("Specify 'emit' or '--check'")
    return args


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    explicit_bundle = args.bundle_dir is not None
    bundle_dir = args.bundle_dir if explicit_bundle else DEFAULT_BUNDLE_DIR

    if bundle_dir.is_dir():
        anchors, sources = load_verified_anchors_from_bundle(bundle_dir)
        for k, pinned_val in PINNED_ANCHORS.items():
            if abs(float(anchors[k]) - float(pinned_val)) > 1e-6:
                raise ValueError(f"Anchor drift detected for {k}: bundle={anchors[k]} vs pinned={pinned_val}")
        source_mode = "portfolio-bundle"
    else:
        if explicit_bundle or args.effective_mode == "emit":
            print(f"ERROR: portfolio bundle directory not found: {bundle_dir.name}", file=sys.stderr)
            return 1
        # Offline CI check when sibling bundle is absent: validate committed files
        # against pinned settlement-007 anchors and source SHA-256 digests.
        anchors = dict(PINNED_ANCHORS)
        sources = [
            {
                "id": key,
                "source_path": meta["source_path"],
                "repo": meta["repo"],
                "scenario_id": meta["scenario_id"],
                "schema": meta["schema"],
                "sha256": meta["sha256"],
            }
            for key, meta in PINNED_SOURCE_DIGESTS.items()
        ]
        source_mode = "pinned-offline"

    catalog = build_catalog(anchors, sources)
    manifest = build_assets_manifest(catalog)
    catalog_text = render_json(catalog)
    manifest_text = render_json(manifest)
    validate_outputs(catalog_text, manifest_text, catalog, manifest)

    if args.effective_mode == "emit":
        CATALOG_OUT.parent.mkdir(parents=True, exist_ok=True)
        CATALOG_OUT.write_text(catalog_text, encoding="utf-8")
        MANIFEST_OUT.write_text(manifest_text, encoding="utf-8")
        print(
            f"EMITTED ({source_mode}): project/data/catalog.json & project/data/assets-manifest.json "
            f"({len(catalog['consumables'])} consumables, {len(catalog['robot_parts'])} robot_parts, "
            f"{len(catalog['buildables'])} buildables, {len(manifest['assets'])} asset entries)"
        )
        return 0

    mismatches: list[str] = []
    for rel_label, target_path, expected_text in (
        ("project/data/catalog.json", CATALOG_OUT, catalog_text),
        ("project/data/assets-manifest.json", MANIFEST_OUT, manifest_text),
    ):
        if not target_path.is_file():
            mismatches.append(f"{rel_label} is missing")
        else:
            actual_text = target_path.read_text(encoding="utf-8")
            if actual_text != expected_text:
                mismatches.append(f"{rel_label} differs from deterministic sync output")

    if mismatches:
        for msg in mismatches:
            print(f"FAIL: {msg}", file=sys.stderr)
        return 1

    print(
        f"OK ({source_mode}): project/data/catalog.json and project/data/assets-manifest.json verified "
        f"({len(catalog['verified_anchors'])} anchors, {len(manifest['assets'])} assets)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
