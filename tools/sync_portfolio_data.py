#!/usr/bin/env python3
"""Read-only sync & verification tool for living-settlement-sim catalog data.

Imports verified numerical anchors from the companion read-only
`portfolio-settlement-007-2026-12-02` artifact bundle and assembles
deterministic `project/data/catalog.json` and `project/data/assets-manifest.json`
with explicit provenance tags and zero host path leaks.

Usage:
  python3 -B tools/sync_portfolio_data.py emit [--bundle-dir PATH] [--ref REF]
  python3 -B tools/sync_portfolio_data.py --check [--bundle-dir PATH] [--ref REF]
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[1]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from hub.json_guard import loads_bounded  # noqa: E402

DEFAULT_BUNDLE_DIR = Path(__file__).resolve().parents[2] / "portfolio-settlement-007-2026-12-02"
CATALOG_OUT = REPO_ROOT / "project" / "data" / "catalog.json"
MANIFEST_OUT = REPO_ROOT / "project" / "data" / "assets-manifest.json"
TIER1_DIR = REPO_ROOT / "project" / "assets" / "tier1"
TIER1_REPORT_PATH = REPO_ROOT / "project" / "data" / "tier1-build-report.json"
MAX_TIER1_PACK_BYTES = int(10.0 * 1024 * 1024)
VALID_TIER1_PROVENANCE = {"sibling_cad_import", "blender_bpy_pbr", "ai_ingested"}

VALID_PROVENANCE = {
    "verified_settlement_007",
    "open_reference_estimate",
    "illustrative_biology_model",
}

ARTIFACT_FILES = {
    "rural_fl": "rural-fl-multiday-storm-and-30d-nutrient-ledger.json",
    "drone_r3": "drone-r3-spc-batch-and-lip-trade.json",
    "deep_space_o2": "deep-space-o2-pyrolysis-bosch-trade.json",
    "transient_bus": "transient-bus-storage-study.json",
    "oce_workshop": "oce-workshop-campaign-energy-and-bom-rollup.json",
    "womb_audit": "womb-transient-bus-failover-hysteresis-audit.json",
    "bioprint_exchange": "bioprinting-virtual-cell-exchange-bundle.json",
    "regen_adapters": "regen-virtual-cell-adapters.json",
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
    "transient_bus": {
        "source_path": "portfolio-settlement-007-2026-12-02/artifacts/transient-bus-storage-study.json",
        "repo": "habitat-resource-sandbox",
        "scenario_id": "settlement-007",
        "schema": "transient-bus-storage-study/1",
        "sha256": "2e7e06dd901ac2b4972e8a9ca5dfe1a20b97c11fa08adcfc6154f9bf55c8058b",
    },
    "oce_workshop": {
        "source_path": "portfolio-settlement-007-2026-12-02/artifacts/oce-workshop-campaign-energy-and-bom-rollup.json",
        "repo": "open-construction-equipment",
        "scenario_id": "settlement-007",
        "schema": "open-construction-equipment/workshop-campaign-energy-and-bom-rollup/1",
        "sha256": "4b2221b61e673bebd2f29013f2be60845dbfebfa30656db1bb9b64c164360832",
    },
    "womb_audit": {
        "source_path": "portfolio-settlement-007-2026-12-02/artifacts/womb-transient-bus-failover-hysteresis-audit.json",
        "repo": "artificial-womb-models",
        "scenario_id": "settlement-007",
        "schema": "dimensionless-transient-bus-failover-hysteresis-audit/1",
        "sha256": "21dcbf709260176e50b2c28a685b7e61f672e88590b78b27f4ddb069e7589086",
    },
    "bioprint_exchange": {
        "source_path": "portfolio-settlement-007-2026-12-02/artifacts/bioprinting-virtual-cell-exchange-bundle.json",
        "repo": "bioprinting-workbench",
        "scenario_id": "settlement-007",
        "schema": "bioprinting-workbench/research-exchange/1",
        "sha256": "3cff6b67dd222241d83042abe0577b2b644e0b4b9e0526278742db9d190d838e",
    },
    "regen_adapters": {
        "source_path": "portfolio-settlement-007-2026-12-02/artifacts/regen-virtual-cell-adapters.json",
        "repo": "regen-workbench",
        "scenario_id": "settlement-007",
        "schema": "regen-virtual-cell-adapters/1",
        "sha256": "dfe708976c80548e7461a1fb339664057edce9e6729e2744d58c03ff7e8222bd",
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
    "womb_mean_service_fraction": 0.973843,
    "womb_min_service_fraction": 0.75,
    "womb_max_shortfall_ratio": 0.25,
    "fl_storm_day1_outage_hours": 4,
    "fl_storm_day2_outage_hours": 7,
    "regen_virtual_cell_adapter_count": 11,
    "bioprint_hypothesis_count": 2,
    "moon_subsurface_fission_kwe": 43.0,
    "moon_subsurface_24h_battery_kwh": 1422.586212,
    "moon_subsurface_horizon_hours": 708,
    "moon_subsurface_48h_scram_shortfall_ratio": 0.033898,
    "mars_subsurface_fission_kwe": 43.0,
    "mars_subsurface_24h_battery_kwh": 1422.326976,
    "mars_subsurface_horizon_hours": 720,
    "mars_subsurface_48h_scram_shortfall_ratio": 0.033333,
    "deep_space_stoichiometric_co2_ceiling_pct": 83.095825,
    "deep_space_molar_rq": 0.83095825,
    "deep_space_radiator_flux_50k_w_m2": 340.595349,
    "deep_space_radiator_flux_200k_w_m2": 263.779496,
    "deep_space_radiator_flux_240k_w_m2": 180.986585,
    "deep_space_carbon_cartridge_tare_kg_per_kg_c": 0.35,
}

PINNED_REGEN_ADAPTERS: list[dict[str, Any]] = [
    {
        "id": "cellgemma",
        "name": "CellGemma Perturbation Screen (cellgemma-e4b)",
        "foundation_models": ["cellgemma-e4b"],
        "request_schema": "cellgemma-perturbation-request/1",
        "providers": ["local_sglang", "nvidia_nim", "omtx"],
        "loopback_http_allowed": True,
        "evidence_tier_ceiling": "in_silico_or_synthetic_only",
        "confirmatory_claim_allowed": False,
        "clinical_or_cosmetic_intervention_authorized": False,
        "remote_execution_allowed": False,
        "provenance": "verified_settlement_007",
        "disclaimer": "Offline dry-run adapter metadata only; weights and remote endpoints are not executed.",
    },
    {
        "id": "arc-state-st",
        "name": "Arc State ST Transition Model",
        "foundation_models": ["arc-state-st"],
        "request_schema": "arc-state-st-request/1",
        "providers": ["local_gpu", "cloud_https", "nvidia_nim"],
        "loopback_http_allowed": True,
        "evidence_tier_ceiling": "in_silico_or_synthetic_only",
        "confirmatory_claim_allowed": False,
        "clinical_or_cosmetic_intervention_authorized": False,
        "remote_execution_allowed": False,
        "provenance": "verified_settlement_007",
        "disclaimer": "Offline dry-run adapter metadata only; weights and remote endpoints are not executed.",
    },
    {
        "id": "arc-state-se",
        "name": "Arc State SE Embedding Model",
        "foundation_models": ["arc-state-se"],
        "request_schema": "arc-state-se-request/1",
        "providers": ["local_gpu", "cloud_https", "nvidia_nim"],
        "loopback_http_allowed": True,
        "evidence_tier_ceiling": "in_silico_or_synthetic_only",
        "confirmatory_claim_allowed": False,
        "clinical_or_cosmetic_intervention_authorized": False,
        "remote_execution_allowed": False,
        "provenance": "verified_settlement_007",
        "disclaimer": "Offline dry-run adapter metadata only; weights and remote endpoints are not executed.",
    },
    {
        "id": "arc-stack",
        "name": "Arc Stack In-Context Cell Representation",
        "foundation_models": ["arc-stack"],
        "request_schema": "arc-stack-request/1",
        "providers": ["local_gpu", "cloud_https"],
        "loopback_http_allowed": True,
        "evidence_tier_ceiling": "in_silico_or_synthetic_only",
        "confirmatory_claim_allowed": False,
        "clinical_or_cosmetic_intervention_authorized": False,
        "remote_execution_allowed": False,
        "provenance": "verified_settlement_007",
        "disclaimer": "Offline dry-run adapter metadata only; weights and remote endpoints are not executed.",
    },
    {
        "id": "tahoe-x1",
        "name": "Tahoe-x1 Perturbation Panel",
        "foundation_models": ["tahoe-x1"],
        "request_schema": "tahoe-x1-request/1",
        "providers": ["local_gpu", "cloud_https", "nvidia_nim"],
        "loopback_http_allowed": True,
        "evidence_tier_ceiling": "in_silico_or_synthetic_only",
        "confirmatory_claim_allowed": False,
        "clinical_or_cosmetic_intervention_authorized": False,
        "remote_execution_allowed": False,
        "provenance": "verified_settlement_007",
        "disclaimer": "Offline dry-run adapter metadata only; weights and remote endpoints are not executed.",
    },
    {
        "id": "luna",
        "name": "LUNA 3D Spatial Prior (luna-epfl)",
        "foundation_models": ["luna-epfl"],
        "request_schema": "luna-spatial-request/1",
        "providers": ["local_gpu", "cloud_https"],
        "loopback_http_allowed": True,
        "evidence_tier_ceiling": "in_silico_or_synthetic_only",
        "confirmatory_claim_allowed": False,
        "clinical_or_cosmetic_intervention_authorized": False,
        "remote_execution_allowed": False,
        "provenance": "verified_settlement_007",
        "disclaimer": "Offline dry-run adapter metadata only; weights and remote endpoints are not executed.",
    },
    {
        "id": "c2s-scale",
        "name": "C2S-Scale Cell Sentence Model",
        "foundation_models": ["c2s-scale"],
        "request_schema": "c2s-scale-request/1",
        "providers": ["local_gpu", "cloud_https"],
        "loopback_http_allowed": True,
        "evidence_tier_ceiling": "in_silico_or_synthetic_only",
        "confirmatory_claim_allowed": False,
        "clinical_or_cosmetic_intervention_authorized": False,
        "remote_execution_allowed": False,
        "provenance": "verified_settlement_007",
        "disclaimer": "Offline dry-run adapter metadata only; weights and remote endpoints are not executed.",
    },
    {
        "id": "bionemo-nim",
        "name": "BioNeMo NIM Structure & Affinity (OpenFold3 / Boltz2)",
        "foundation_models": ["nvidia-openfold3", "nvidia-boltz2"],
        "request_schema": "bionemo-nim-request/1",
        "providers": ["nvidia_nim"],
        "loopback_http_allowed": False,
        "evidence_tier_ceiling": "in_silico_or_synthetic_only",
        "confirmatory_claim_allowed": False,
        "clinical_or_cosmetic_intervention_authorized": False,
        "remote_execution_allowed": False,
        "provenance": "verified_settlement_007",
        "disclaimer": "Offline dry-run adapter metadata only; weights and remote endpoints are not executed.",
    },
    {
        "id": "fold-japanfold",
        "name": "JapanFold OpenFold3 Polymer Predictor",
        "foundation_models": ["japanfold-openfold3"],
        "request_schema": "japanfold-fasta/1",
        "providers": ["japanfold_hosted_api"],
        "loopback_http_allowed": False,
        "evidence_tier_ceiling": "in_silico_or_synthetic_only",
        "confirmatory_claim_allowed": False,
        "clinical_or_cosmetic_intervention_authorized": False,
        "remote_execution_allowed": False,
        "provenance": "verified_settlement_007",
        "disclaimer": "Offline dry-run adapter metadata only; weights and remote endpoints are not executed.",
    },
    {
        "id": "omtx",
        "name": "OMTX Hosted Bio Screening Adapter",
        "foundation_models": ["omtx-hosted-bio"],
        "request_schema": "omtx-screen-request/1",
        "providers": ["omtx"],
        "loopback_http_allowed": False,
        "evidence_tier_ceiling": "in_silico_or_synthetic_only",
        "confirmatory_claim_allowed": False,
        "clinical_or_cosmetic_intervention_authorized": False,
        "remote_execution_allowed": False,
        "provenance": "verified_settlement_007",
        "disclaimer": "Offline dry-run adapter metadata only; weights and remote endpoints are not executed.",
    },
]

PINNED_STORM_SEQUENCE_DAYS: list[dict[str, Any]] = [
    {
        "day_index": 1,
        "label": "storm-day-1",
        "base_regime": "cloudy",
        "outage_regime": "convective_storm",
        "outage_intervals": [15, 16, 17, 18],
        "makeup_outage_minutes": [1140, 1320],
    },
    {
        "day_index": 2,
        "label": "storm-day-2",
        "base_regime": "cloudy",
        "outage_regime": "hurricane_squall",
        "outage_intervals": [12, 13, 14, 15, 16, 17, 18],
        "makeup_outage_minutes": None,
    },
    {
        "day_index": 3,
        "label": "storm-day-3",
        "base_regime": "cloudy",
        "outage_regime": "convective_storm",
        "outage_intervals": [15, 16, 17, 18],
        "makeup_outage_minutes": None,
    },
]


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def validate_git_ref(ref: str) -> str:
    cleaned = ref.strip()
    if not cleaned or cleaned != ref:
        raise ValueError(f"Invalid git ref: {ref!r}")
    if cleaned.startswith("-") or "\x00" in cleaned or any(ch.isspace() for ch in cleaned):
        raise ValueError(f"Invalid git ref: {ref!r}")
    return cleaned


def detect_git_repo_for_bundle(bundle_dir: Path) -> tuple[bool, Path | None, str | None]:
    proc = subprocess.run(
        ["git", "-C", str(bundle_dir), "rev-parse", "--is-inside-work-tree"],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0 or proc.stdout.strip() != "true":
        return False, None, None
    top_proc = subprocess.run(
        ["git", "-C", str(bundle_dir), "rev-parse", "--show-toplevel"],
        capture_output=True,
        text=True,
        check=False,
    )
    if top_proc.returncode != 0:
        raise RuntimeError(f"Failed to resolve git top-level for {bundle_dir.name}: {top_proc.stderr.strip()}")
    repo_root = Path(top_proc.stdout.strip()).resolve()
    resolved_bundle = bundle_dir.resolve()
    rel_bundle = resolved_bundle.relative_to(repo_root)
    rel_artifacts = "artifacts" if rel_bundle == Path(".") else f"{rel_bundle.as_posix()}/artifacts"
    return True, repo_root, rel_artifacts


def resolve_git_commit_sha(repo_root: Path, ref: str = "HEAD") -> str:
    validated_ref = validate_git_ref(ref)
    proc = subprocess.run(
        ["git", "-C", str(repo_root), "rev-parse", "--verify", f"{validated_ref}^{{commit}}"],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"Failed to resolve git ref {validated_ref!r} in {repo_root.name}: {proc.stderr.strip()}"
        )
    sha = proc.stdout.strip().lower()
    if not re.fullmatch(r"[0-9a-f]{40}", sha) or sha == ("0" * 40):
        raise RuntimeError(f"Unexpected git commit SHA from {repo_root.name}: {sha!r}")
    return sha


def read_git_blob(repo_root: Path, commit_sha: str, repo_rel: str) -> bytes:
    proc = subprocess.run(
        ["git", "-C", str(repo_root), "show", f"{commit_sha}:{repo_rel}"],
        capture_output=True,
        check=False,
    )
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        raise FileNotFoundError(f"Missing git object {commit_sha[:12]}:{repo_rel} in {repo_root.name}: {err}")
    return proc.stdout


def load_verified_anchors_from_bundle(
    bundle_dir: Path,
    ref: str | None = None,
) -> tuple[dict[str, Any], list[dict[str, str]], list[dict[str, Any]], list[dict[str, Any]]]:
    is_git, repo_root, rel_artifacts = detect_git_repo_for_bundle(bundle_dir)
    commit_sha: str | None = None
    artifacts_dir: Path | None = None

    if is_git:
        assert repo_root is not None and rel_artifacts is not None
        commit_sha = resolve_git_commit_sha(repo_root, ref if ref is not None else "HEAD")
    else:
        if ref is not None:
            raise ValueError(f"--ref cannot be used with non-git static bundle directory: {bundle_dir.name}")
        artifacts_dir = bundle_dir / "artifacts"
        if not artifacts_dir.is_dir():
            raise FileNotFoundError(f"Artifacts directory not found under bundle: {bundle_dir.name}")

    loaded: dict[str, dict[str, Any]] = {}
    sources: list[dict[str, str]] = []
    for key, filename in ARTIFACT_FILES.items():
        if is_git:
            assert repo_root is not None and rel_artifacts is not None and commit_sha is not None
            raw_bytes = read_git_blob(repo_root, commit_sha, f"{rel_artifacts}/{filename}")
        else:
            assert artifacts_dir is not None
            fpath = artifacts_dir / filename
            if not fpath.is_file():
                raise FileNotFoundError(f"Missing required portfolio artifact: {filename}")
            raw_bytes = fpath.read_bytes()

        digest = sha256_bytes(raw_bytes)
        pin_sha = PINNED_SOURCE_DIGESTS[key]["sha256"]
        if digest != pin_sha:
            raise ValueError(
                f"Source SHA-256 drift detected for {key}: bundle={digest} vs pinned={pin_sha}"
            )
        data = loads_bounded(raw_bytes.decode("utf-8"))
        if not isinstance(data, dict):
            raise ValueError(f"Expected JSON object in portfolio artifact: {filename}")
        loaded[key] = data
        sources.append(
            {
                "id": key,
                "source_path": f"portfolio-settlement-007-2026-12-02/artifacts/{filename}",
                "repo": str(data.get("repo") or PINNED_SOURCE_DIGESTS[key]["repo"]),
                "scenario_id": str(data.get("scenario_id") or PINNED_SOURCE_DIGESTS[key]["scenario_id"]),
                "schema": str(data.get("schema") or data.get("schema_version") or PINNED_SOURCE_DIGESTS[key]["schema"]),
                "sha256": digest,
            }
        )

    fl = loaded["rural_fl"]
    dr = loaded["drone_r3"]
    o2 = loaded["deep_space_o2"]
    tbus = loaded["transient_bus"]
    oce = loaded["oce_workshop"]
    womb = loaded["womb_audit"]
    bioprint = loaded["bioprint_exchange"]
    regen = loaded["regen_adapters"]

    multiday = fl["multiday_storm_sequence_analysis"]
    gov_summary = multiday["governing_day2_c_min_summary"]
    seq_days_raw = multiday["sequence_days"]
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

    o2_base = o2["baseline_inputs"]
    o2_fluxes = o2_base["passive_290k_fluxes_w_per_m2"]
    deep_space_stoichiometric_co2_ceiling_pct = float(o2_base["pure_chemical_co2_stoichiometric_ceiling_pct"])
    deep_space_molar_rq = float(o2_base["molar_rq_8dp"])
    deep_space_radiator_flux_50k = float(o2_fluxes["50K"])
    deep_space_radiator_flux_200k = float(o2_fluxes["200K"])
    deep_space_radiator_flux_240k = float(o2_fluxes["240K"])
    deep_space_carbon_tare = float(o2["declared_assumptions"]["carbon_cartridge_hardware_tare_kg_per_kg_c"])

    tbus_sites = {s["site_id"]: s for s in tbus["sites"]}
    for req_site in ("moon-subsurface", "mars-subsurface"):
        if req_site not in tbus_sites:
            raise ValueError(f"Missing required site {req_site!r} in transient-bus-storage-study.json")

    def _get_tbus_case(site_id: str, case_id: str) -> dict[str, Any]:
        for c in tbus_sites[site_id]["cases"]:
            if c["case_id"] == case_id:
                return c
        raise ValueError(f"Missing case {case_id!r} under {site_id!r} in transient-bus-storage-study.json")

    moon_n1 = _get_tbus_case("moon-subsurface", "fission_43kwe_n_plus_1")
    moon_scram48 = _get_tbus_case("moon-subsurface", "fission_43kwe_scram_48h_24h_batt")
    mars_n1 = _get_tbus_case("mars-subsurface", "fission_43kwe_n_plus_1")
    mars_scram48 = _get_tbus_case("mars-subsurface", "fission_43kwe_scram_48h_24h_batt")

    moon_subsurface_fission_kwe = float(moon_n1["base_fission_kwe"])
    moon_subsurface_24h_battery_kwh = float(moon_n1["storage_sizing"]["nameplate_capacity_kwh"])
    moon_subsurface_horizon_hours = int(moon_n1["horizon_hours"])
    moon_subsurface_48h_scram_shortfall = float(moon_scram48["dispatch_totals"]["shortfall_ratio"])

    mars_subsurface_fission_kwe = float(mars_n1["base_fission_kwe"])
    mars_subsurface_24h_battery_kwh = float(mars_n1["storage_sizing"]["nameplate_capacity_kwh"])
    mars_subsurface_horizon_hours = int(mars_n1["horizon_hours"])
    mars_subsurface_48h_scram_shortfall = float(mars_scram48["dispatch_totals"]["shortfall_ratio"])

    womb_agg = womb["evaluators"]["habitat_interface"]["aggregate"]
    womb_mean_service = round(float(womb_agg["mean_service_fraction"]), 6)
    womb_min_service = float(womb_agg["min_service_fraction"])
    womb_max_shortfall = float(womb_agg["max_shortfall_ratio"])

    storm_days_by_idx = {int(d["day_index"]): d for d in seq_days_raw}
    fl_storm_day1_hours = len(storm_days_by_idx[1]["outage_intervals"])
    fl_storm_day2_hours = len(storm_days_by_idx[2]["outage_intervals"])

    storm_sequence_days: list[dict[str, Any]] = []
    for day_entry in seq_days_raw:
        day_idx = int(day_entry["day_index"])
        storm_sequence_days.append(
            {
                "day_index": day_idx,
                "label": str(day_entry["label"]),
                "base_regime": "cloudy",
                "outage_regime": "hurricane_squall" if day_idx == 2 else "convective_storm",
                "outage_intervals": [int(h) for h in day_entry["outage_intervals"]],
                "makeup_outage_minutes": (
                    [int(m) for m in day_entry["makeup_outage_minutes"]]
                    if day_entry.get("makeup_outage_minutes") is not None
                    else None
                ),
            }
        )

    regen_raw_adapters = regen["adapters"]
    regen_adapter_count = len(regen_raw_adapters)
    bioprint_hypothesis_count = len(bioprint["hypotheses"])

    # Group live adapter entries by adapter_id while preserving deterministic order & metadata
    pinned_meta_by_id = {a["id"]: a for a in PINNED_REGEN_ADAPTERS}
    grouped_adapters: dict[str, dict[str, Any]] = {}
    for entry in regen_raw_adapters:
        aid = str(entry["adapter_id"])
        model_id = str(entry["foundation_model_id"])
        if aid not in grouped_adapters:
            pin = pinned_meta_by_id.get(aid, {})
            grouped_adapters[aid] = {
                "id": aid,
                "name": str(pin.get("name", aid)),
                "foundation_models": [model_id],
                "request_schema": str(entry["request_schema"]),
                "providers": list(entry["providers"]),
                "loopback_http_allowed": bool(entry["loopback_http_allowed"]),
                "evidence_tier_ceiling": str(entry["evidence_tier_ceiling"]),
                "confirmatory_claim_allowed": bool(entry["confirmatory_claim_allowed"]),
                "clinical_or_cosmetic_intervention_authorized": bool(
                    entry["clinical_or_cosmetic_intervention_authorized"]
                ),
                "remote_execution_allowed": bool(regen.get("remote_execution_via_desk_allowed", False)),
                "provenance": "verified_settlement_007",
                "disclaimer": str(
                    pin.get(
                        "disclaimer",
                        "Offline dry-run adapter metadata only; weights and remote endpoints are not executed.",
                    )
                ),
            }
        else:
            if model_id not in grouped_adapters[aid]["foundation_models"]:
                grouped_adapters[aid]["foundation_models"].append(model_id)

    regen_adapters_list = list(grouped_adapters.values())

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
        "womb_mean_service_fraction": womb_mean_service,
        "womb_min_service_fraction": womb_min_service,
        "womb_max_shortfall_ratio": womb_max_shortfall,
        "fl_storm_day1_outage_hours": fl_storm_day1_hours,
        "fl_storm_day2_outage_hours": fl_storm_day2_hours,
        "regen_virtual_cell_adapter_count": regen_adapter_count,
        "bioprint_hypothesis_count": bioprint_hypothesis_count,
        "moon_subsurface_fission_kwe": moon_subsurface_fission_kwe,
        "moon_subsurface_24h_battery_kwh": moon_subsurface_24h_battery_kwh,
        "moon_subsurface_horizon_hours": moon_subsurface_horizon_hours,
        "moon_subsurface_48h_scram_shortfall_ratio": moon_subsurface_48h_scram_shortfall,
        "mars_subsurface_fission_kwe": mars_subsurface_fission_kwe,
        "mars_subsurface_24h_battery_kwh": mars_subsurface_24h_battery_kwh,
        "mars_subsurface_horizon_hours": mars_subsurface_horizon_hours,
        "mars_subsurface_48h_scram_shortfall_ratio": mars_subsurface_48h_scram_shortfall,
        "deep_space_stoichiometric_co2_ceiling_pct": deep_space_stoichiometric_co2_ceiling_pct,
        "deep_space_molar_rq": deep_space_molar_rq,
        "deep_space_radiator_flux_50k_w_m2": deep_space_radiator_flux_50k,
        "deep_space_radiator_flux_200k_w_m2": deep_space_radiator_flux_200k,
        "deep_space_radiator_flux_240k_w_m2": deep_space_radiator_flux_240k,
        "deep_space_carbon_cartridge_tare_kg_per_kg_c": deep_space_carbon_tare,
    }
    return anchors, sources, regen_adapters_list, storm_sequence_days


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


def build_lab_benches() -> list[dict[str, Any]]:
    return [
        {
            "id": "bioprinting_bench",
            "name": "Extrusion Bioprinting & UV Crosslinking Workbench",
            "zone": "bioprinting_lab",
            "size_m": [2.4, 1.35, 1.1],
            "unit_cost_usd": 6400.0,
            "mass_kg": 95.0,
            "power_kw": 0.85,
            "provenance": "illustrative_biology_model",
            "material_class": "sterile_bioprinter",
            "disclaimer": (
                "In-silico and synthetic extrusion bioprinting workbench model; "
                "claimsTissueViability=false, claimsPrintability=false, non-clinical hobby simulation only."
            ),
        },
        {
            "id": "regen_incubator_bench",
            "name": "Regenerative Cell-Culture Incubator & Virtual-Cell Bench",
            "zone": "regen_lab",
            "size_m": [2.2, 1.45, 1.0],
            "unit_cost_usd": 5800.0,
            "mass_kg": 110.0,
            "power_kw": 0.65,
            "provenance": "illustrative_biology_model",
            "material_class": "cell_culture_incubator",
            "disclaimer": (
                "Synthetic regenerative cell-culture and virtual-cell dry-run bench; "
                "in_silico_or_synthetic_only with zero clinical or cosmetic intervention claims."
            ),
        },
        {
            "id": "artificial_womb_bench",
            "name": "Synthetic Transient-Bus Failover & Hysteresis Womb Bench",
            "zone": "bio_wing",
            "size_m": [2.6, 1.5, 1.2],
            "unit_cost_usd": 12500.0,
            "mass_kg": 165.0,
            "power_kw": 1.2,
            "provenance": "verified_settlement_007",
            "material_class": "synthetic_life_support_bus",
            "disclaimer": (
                "Strictly synthetic dimensionless life-support bus failover and hysteresis bench "
                "(mean_service_fraction=0.973843, min=0.75); runtime is never equated to gestational time "
                "and zero biological, gestational, or clinical readiness is claimed."
            ),
        },
        {
            "id": "diaper_machine_m01_gantry",
            "name": "Automated Diaper-Changing Prototype Bench (M01 Gantry)",
            "zone": "bio_wing",
            "size_m": [1.8, 1.3, 1.0],
            "unit_cost_usd": 3900.0,
            "mass_kg": 140.0,
            "power_kw": 0.55,
            "provenance": "open_reference_estimate",
            "material_class": "mechatronic_gantry",
            "disclaimer": (
                "Open-reference M01 dual-arm gantry prototype bench; simulation-only mechanical force "
                "and thermal concept with zero physical safety or pediatric certification."
            ),
        },
        {
            "id": "kitchen_galley",
            "name": "Colony Kitchen Prep & Cold-Chain Galley",
            "zone": "kitchen",
            "size_m": [3.2, 1.1, 1.2],
            "unit_cost_usd": 4200.0,
            "mass_kg": 210.0,
            "power_kw": 1.4,
            "provenance": "open_reference_estimate",
            "material_class": "stainless_galley",
            "disclaimer": (
                "Open-reference colony kitchen prep, cold-chain refrigeration, and crew nutrition tracking galley."
            ),
        },
    ]


def build_diaper_machine_concepts() -> list[dict[str, Any]]:
    return [
        {
            "id": "M01_gantry",
            "name": "M01 Dual-Arm Overhead Cartesian Gantry",
            "architecture": "dual_arm_cartesian_gantry",
            "nominal_force_n": 18.0,
            "nominal_dryer_temp_c": 38.0,
            "unit_cost_usd": 3900.0,
            "mass_kg": 140.0,
            "power_kw": 0.55,
            "provenance": "open_reference_estimate",
            "material_class": "aluminum_gantry",
            "disclaimer": (
                "Open-reference mechanical concept metadata for simulation only; "
                "zero physical safety or pediatric certification."
            ),
        },
        {
            "id": "M02_changepod",
            "name": "M02 Enclosed Rotary Clamshell ChangePod",
            "architecture": "rotary_clamshell_pod",
            "nominal_force_n": 14.0,
            "nominal_dryer_temp_c": 37.0,
            "unit_cost_usd": 4600.0,
            "mass_kg": 155.0,
            "power_kw": 0.62,
            "provenance": "open_reference_estimate",
            "material_class": "polymer_composite_pod",
            "disclaimer": (
                "Open-reference mechanical concept metadata for simulation only; "
                "zero physical safety or pediatric certification."
            ),
        },
        {
            "id": "M03_robonanny",
            "name": "M03 Articulated Bimanual RoboNanny Cradle",
            "architecture": "articulated_bimanual_cradle",
            "nominal_force_n": 16.0,
            "nominal_dryer_temp_c": 38.0,
            "unit_cost_usd": 6200.0,
            "mass_kg": 170.0,
            "power_kw": 0.72,
            "provenance": "open_reference_estimate",
            "material_class": "actuated_bimanual_frame",
            "disclaimer": (
                "Open-reference mechanical concept metadata for simulation only; "
                "zero physical safety or pediatric certification."
            ),
        },
        {
            "id": "M09_neopod",
            "name": "M09 Compact Low-Force NeoPod",
            "architecture": "compact_infant_care_pod",
            "nominal_force_n": 12.0,
            "nominal_dryer_temp_c": 36.5,
            "unit_cost_usd": 5100.0,
            "mass_kg": 125.0,
            "power_kw": 0.48,
            "provenance": "open_reference_estimate",
            "material_class": "soft_silicone_pod",
            "disclaimer": (
                "Open-reference mechanical concept metadata for simulation only; "
                "zero physical safety or pediatric certification."
            ),
        },
    ]


def build_weather_sequences(storm_days: list[dict[str, Any]]) -> list[dict[str, Any]]:
    return [
        {
            "id": "storm_3d_fl",
            "name": "3-Day Florida Tropical Storm Sequence (settlement-007)",
            "duration_h": 72.0,
            "provenance": "verified_settlement_007",
            "description": (
                "Consecutive 3-day storm schedule from rural-florida-agriculture settlement-007: "
                "Day 1 15:00-19:00 convective storm + 19:00-22:00 water-makeup outage, "
                "Day 2 12:00-19:00 7h hurricane squall, Day 3 15:00-19:00 recovery squall."
            ),
            "days": storm_days,
        },
        {
            "id": "heatwave_3d",
            "name": "3-Day Subtropical Heatwave Sequence",
            "duration_h": 72.0,
            "provenance": "open_reference_estimate",
            "description": (
                "3-day clear-sky heatwave raising afternoon ambient peaks by +10.5 C (38-42.5 C) "
                "and stressing subsurface cooling, kitchen cold-chain, and surface animal shelter."
            ),
            "days": [
                {
                    "day_index": 1,
                    "label": "heatwave-day-1",
                    "base_regime": "clear",
                    "peak_hours": [11, 12, 13, 14, 15, 16, 17, 18],
                    "temp_bonus_c": 10.5,
                    "off_peak_bonus_c": 4.0,
                },
                {
                    "day_index": 2,
                    "label": "heatwave-day-2",
                    "base_regime": "clear",
                    "peak_hours": [11, 12, 13, 14, 15, 16, 17, 18],
                    "temp_bonus_c": 10.5,
                    "off_peak_bonus_c": 4.0,
                },
                {
                    "day_index": 3,
                    "label": "heatwave-day-3",
                    "base_regime": "clear",
                    "peak_hours": [11, 12, 13, 14, 15, 16, 17, 18],
                    "temp_bonus_c": 10.5,
                    "off_peak_bonus_c": 4.0,
                },
            ],
        },
    ]


def build_offworld_biomes(anchors: dict[str, Any]) -> list[dict[str, Any]]:
    disclaimer = (
        "AI-assisted personal hobby and learning habitat scenario anchored to settlement-007 "
        "studies; physical_flight_ready=false, habitability_assessed=false, with zero flight, "
        "life-support, structural, nuclear, or clinical certification claims."
    )
    return [
        {
            "id": "earth_underground_fl",
            "title": "Earth Underground Bell Labs (FL)",
            "short_label": "Earth FL (1.0g)",
            "gravity_m_s2": 9.81,
            "gravity_scale": 1.0,
            "exterior_pressure_kpa": 101.3,
            "pressurized_habitat": False,
            "sink_temp_k": 295.0,
            "radiator_flux_w_per_m2": 0.0,
            "fission_nominal_kwe": 0.0,
            "battery_buffer_kwh": round(float(anchors["fl_recommended_battery_kwh"]), 2),
            "solar_multiplier": 1.0,
            "dust_storm_possible": False,
            "default_weather": "clear",
            "sky_top_hex": "#3d73b8",
            "sky_horizon_hex": "#adc4db",
            "ground_hex": "#3f5938",
            "fog_enabled": True,
            "fog_color_hex": "#a6b8c7",
            "fog_density": 0.0035,
            "sun_color_hex": "#fff5e0",
            "sun_energy": 1.35,
            "surface_title": "CONCEALED FLORIDA SURFACE PARCEL",
            "physical_flight_ready": False,
            "habitability_assessed": False,
            "provenance": "verified_settlement_007",
            "disclaimer": disclaimer,
        },
        {
            "id": "lunar_south_pole",
            "title": "Lunar South Pole Subsurface Crater",
            "short_label": "Lunar Pole (0.17g)",
            "gravity_m_s2": 1.62,
            "gravity_scale": 0.165,
            "exterior_pressure_kpa": 0.0,
            "pressurized_habitat": True,
            "sink_temp_k": 200.0,
            "radiator_flux_w_per_m2": float(anchors["deep_space_radiator_flux_200k_w_m2"]),
            "fission_nominal_kwe": float(anchors["moon_subsurface_fission_kwe"]),
            "battery_buffer_kwh": round(float(anchors["moon_subsurface_24h_battery_kwh"]), 2),
            "solar_multiplier": 0.45,
            "dust_storm_possible": False,
            "default_weather": "clear",
            "sky_top_hex": "#04060b",
            "sky_horizon_hex": "#0b101a",
            "ground_hex": "#696d73",
            "fog_enabled": False,
            "fog_color_hex": "#10141c",
            "fog_density": 0.0,
            "sun_color_hex": "#f5f8ff",
            "sun_energy": 1.85,
            "surface_title": "LUNAR SOUTH POLE PRESSURIZED AIRLOCK",
            "physical_flight_ready": False,
            "habitability_assessed": False,
            "provenance": "verified_settlement_007",
            "disclaimer": disclaimer,
        },
        {
            "id": "martian_lava_tube",
            "title": "Martian Subsurface Lava Tube",
            "short_label": "Mars Tube (0.38g)",
            "gravity_m_s2": 3.72,
            "gravity_scale": 0.379,
            "exterior_pressure_kpa": 0.65,
            "pressurized_habitat": True,
            "sink_temp_k": 240.0,
            "radiator_flux_w_per_m2": float(anchors["deep_space_radiator_flux_240k_w_m2"]),
            "fission_nominal_kwe": float(anchors["mars_subsurface_fission_kwe"]),
            "battery_buffer_kwh": round(float(anchors["mars_subsurface_24h_battery_kwh"]), 2),
            "solar_multiplier": 0.43,
            "dust_storm_possible": True,
            "default_weather": "clear",
            "sky_top_hex": "#73422c",
            "sky_horizon_hex": "#c4845a",
            "ground_hex": "#8c4a30",
            "fog_enabled": True,
            "fog_color_hex": "#b87a52",
            "fog_density": 0.008,
            "sun_color_hex": "#ffd8b8",
            "sun_energy": 1.15,
            "surface_title": "MARTIAN LAVA TUBE PRESSURIZED AIRLOCK",
            "physical_flight_ready": False,
            "habitability_assessed": False,
            "provenance": "verified_settlement_007",
            "disclaimer": disclaimer,
        },
        {
            "id": "orbital_spin_ring",
            "title": "Deep-Space Orbital Spin-Ring Habitat",
            "short_label": "Orbital Ring (0.65g)",
            "gravity_m_s2": 6.38,
            "gravity_scale": 0.65,
            "exterior_pressure_kpa": 0.0,
            "pressurized_habitat": True,
            "sink_temp_k": 50.0,
            "radiator_flux_w_per_m2": float(anchors["deep_space_radiator_flux_50k_w_m2"]),
            "fission_nominal_kwe": float(anchors["moon_subsurface_fission_kwe"]),
            "battery_buffer_kwh": round(float(anchors["moon_subsurface_24h_battery_kwh"]), 2),
            "solar_multiplier": 1.25,
            "dust_storm_possible": False,
            "default_weather": "clear",
            "sky_top_hex": "#02040a",
            "sky_horizon_hex": "#0a1628",
            "ground_hex": "#3b434d",
            "fog_enabled": False,
            "fog_color_hex": "#08101c",
            "fog_density": 0.0,
            "sun_color_hex": "#eef6ff",
            "sun_energy": 1.65,
            "surface_title": "ORBITAL SPIN-RING PRESSURIZED DECK",
            "physical_flight_ready": False,
            "habitability_assessed": False,
            "provenance": "verified_settlement_007",
            "disclaimer": disclaimer,
        },
    ]


def build_eclss_architectures(anchors: dict[str, Any]) -> list[dict[str, Any]]:
    disclaimer = (
        "IUPAC stoichiometric O2 closure trade model imported read-only from settlement-007 "
        "(habitat-resource-sandbox); physical_flight_ready=false, habitability_assessed=false, "
        "hobby and learning simulation only with zero ECLSS flight or clinical qualification claims."
    )
    co2_ceiling_pct = float(anchors["deep_space_stoichiometric_co2_ceiling_pct"])
    cartridge_tare = float(anchors["deep_space_carbon_cartridge_tare_kg_per_kg_c"])
    return [
        {
            "id": "oga_sabatier_baseline",
            "name": "OGA + Sabatier Baseline (50% O2)",
            "min_o2_recovery_pct": 50.0,
            "max_o2_recovery_pct": 50.0,
            "max_alpha": 0.0,
            "produces_solid_carbon": False,
            "carbon_cartridge_tare_kg_per_kg_c": 0.0,
            "fixed_reactor_dry_mass_kg": 0.0,
            "oga_specific_energy_kwh_per_kg_o2": 7.0,
            "reactor_specific_energy_kwh_per_kg": 0.0,
            "physical_flight_ready": False,
            "habitability_assessed": False,
            "provenance": "verified_settlement_007",
            "disclaimer": disclaimer,
        },
        {
            "id": "sabatier_plus_ppa",
            "name": "Sabatier + Plasma Pyrolysis Assembly (PPA)",
            "min_o2_recovery_pct": 50.0,
            "max_o2_recovery_pct": 80.0,
            "max_alpha": 0.75,
            "produces_solid_carbon": False,
            "carbon_cartridge_tare_kg_per_kg_c": 0.0,
            "fixed_reactor_dry_mass_kg": 120.0,
            "oga_specific_energy_kwh_per_kg_o2": 7.0,
            "reactor_specific_energy_kwh_per_kg": 12.0,
            "physical_flight_ready": False,
            "habitability_assessed": False,
            "provenance": "verified_settlement_007",
            "disclaimer": disclaimer,
        },
        {
            "id": "sabatier_plus_ch4_pyrolysis_mode_a",
            "name": "Mode A: Sabatier + CH4 Pyrolysis",
            "min_o2_recovery_pct": 50.0,
            "max_o2_recovery_pct": co2_ceiling_pct,
            "max_alpha": 0.79657,
            "produces_solid_carbon": True,
            "carbon_cartridge_tare_kg_per_kg_c": cartridge_tare,
            "fixed_reactor_dry_mass_kg": 160.0,
            "oga_specific_energy_kwh_per_kg_o2": 7.0,
            "reactor_specific_energy_kwh_per_kg": 8.0,
            "physical_flight_ready": False,
            "habitability_assessed": False,
            "provenance": "verified_settlement_007",
            "disclaimer": disclaimer,
        },
        {
            "id": "standalone_bosch_mode_b",
            "name": "Mode B: Standalone Bosch Reactor",
            "min_o2_recovery_pct": 50.0,
            "max_o2_recovery_pct": co2_ceiling_pct,
            "max_alpha": 0.79657,
            "produces_solid_carbon": True,
            "carbon_cartridge_tare_kg_per_kg_c": cartridge_tare,
            "fixed_reactor_dry_mass_kg": 180.0,
            "oga_specific_energy_kwh_per_kg_o2": 7.0,
            "reactor_specific_energy_kwh_per_kg": 3.5,
            "physical_flight_ready": False,
            "habitability_assessed": False,
            "provenance": "verified_settlement_007",
            "disclaimer": disclaimer,
        },
    ]


def build_catalog(
    anchors: dict[str, Any],
    sources: list[dict[str, str]],
    regen_adapters: list[dict[str, Any]],
    storm_days: list[dict[str, Any]],
) -> dict[str, Any]:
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
        "lab_benches": build_lab_benches(),
        "regen_adapters": regen_adapters,
        "diaper_machine_concepts": build_diaper_machine_concepts(),
        "weather_sequences": build_weather_sequences(storm_days),
        "offworld_biomes": build_offworld_biomes(anchors),
        "eclss_architectures": build_eclss_architectures(anchors),
    }


def load_tier1_build_report() -> dict[str, dict[str, Any]]:
    """Read and disk-verify project/data/tier1-build-report.json and all referenced .glb files."""
    if not TIER1_REPORT_PATH.is_file():
        return {}

    raw_text = TIER1_REPORT_PATH.read_text(encoding="utf-8")
    for forbidden in ("/" + "workspace/", "/" + "home/", "/" + "Users/", "C:\\"):
        if forbidden in raw_text:
            raise ValueError(f"Forbidden host path token {forbidden!r} found in tier1-build-report.json")

    report = loads_bounded(raw_text)
    if not isinstance(report, dict):
        raise ValueError(f"Expected JSON object in tier1-build-report.json, got {type(report).__name__}")
    if report.get("schema") != "living-settlement-sim/tier1-build-report/1":
        raw_schema = report.get("schema")
        schema_preview = repr(raw_schema[:120]) if isinstance(raw_schema, str) and len(raw_schema) > 120 else repr(raw_schema)[:120]
        raise ValueError(f"Unexpected tier1-build-report schema: {schema_preview}")

    rep_assets = report.get("assets", {})
    if not isinstance(rep_assets, dict):
        raise ValueError("tier1-build-report.json 'assets' must be a dict")

    verified: dict[str, dict[str, Any]] = {}
    total_bytes = 0
    for aid in sorted(rep_assets.keys()):
        entry = rep_assets[aid]
        glb_path = TIER1_DIR / f"{aid}.glb"
        if not glb_path.is_file():
            raise FileNotFoundError(f"Missing Tier-1 GLB referenced by build report: project/assets/tier1/{aid}.glb")

        actual_bytes = glb_path.stat().st_size
        actual_sha = sha256_file(glb_path)
        rep_bytes = int(entry.get("bytes", -1))
        rep_sha = str(entry.get("sha256", ""))
        if actual_bytes != rep_bytes:
            raise ValueError(f"Byte-size drift on {aid}.glb: disk={actual_bytes} vs report={rep_bytes}")
        if actual_sha != rep_sha:
            raise ValueError(f"SHA-256 drift on {aid}.glb: disk={actual_sha} vs report={rep_sha}")

        lod_tris = entry.get("lod_tris", {})
        t0 = int(lod_tris.get("lod0", 0))
        t1 = int(lod_tris.get("lod1", 0))
        t2 = int(lod_tris.get("lod2", 0))
        if not (t0 >= t1 >= t2 > 0):
            raise ValueError(f"Invalid lod_tris on {aid}: {lod_tris}")

        lod_dists = [float(x) for x in entry.get("lod_distances_m", [0.0, 14.0, 28.0])]
        if len(lod_dists) != 3 or not (lod_dists[0] == 0.0 and lod_dists[1] > lod_dists[0] and lod_dists[2] > lod_dists[1]):
            raise ValueError(f"Invalid lod_distances_m on {aid}: {lod_dists}")

        src_prov = str(entry.get("source_provenance", ""))
        if src_prov not in VALID_TIER1_PROVENANCE:
            raise ValueError(f"Invalid source_provenance on {aid}: {src_prov!r}")

        total_bytes += actual_bytes
        verified_entry: dict[str, Any] = {
            "tier1_glb": f"res://assets/tier1/{aid}.glb",
            "tier1_sha256": actual_sha,
            "tier1_bytes": actual_bytes,
            "lod_distances_m": lod_dists,
            "lod_tris": {"lod0": t0, "lod1": t1, "lod2": t2},
            "source_provenance": src_prov,
        }
        source_kind = entry.get("source_kind")
        if isinstance(source_kind, str) and source_kind.strip():
            verified_entry["source_kind"] = source_kind.strip()
        verified[aid] = verified_entry

    rep_asset_count = report.get("asset_count")
    if isinstance(rep_asset_count, bool) or rep_asset_count != len(verified):
        raise ValueError(
            f"tier1-build-report.json asset_count drift: report={rep_asset_count!r} vs verified={len(verified)}"
        )

    rep_total_bytes = report.get("total_bytes")
    if isinstance(rep_total_bytes, bool) or rep_total_bytes != total_bytes:
        raise ValueError(
            f"tier1-build-report.json total_bytes drift: report={rep_total_bytes!r} vs verified={total_bytes}"
        )

    if total_bytes > MAX_TIER1_PACK_BYTES:
        raise ValueError(f"Total Tier-1 GLB bytes ({total_bytes}) exceeds 10.0 MiB budget ({MAX_TIER1_PACK_BYTES})")

    return verified


def build_assets_manifest(
    catalog: dict[str, Any],
    tier1_assets: dict[str, dict[str, Any]] | None = None,
) -> dict[str, Any]:
    tier1_map = tier1_assets or {}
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

    lab_bench_style: dict[str, tuple[str, float, float]] = {
        "bioprinting_bench": ("#d8e2ec", 0.34, 0.36),
        "regen_incubator_bench": ("#c5ddd8", 0.38, 0.35),
        "artificial_womb_bench": ("#b8cde0", 0.32, 0.38),
        "diaper_machine_m01_gantry": ("#d7cfc2", 0.44, 0.40),
        "kitchen_galley": ("#c9d0d6", 0.36, 0.36),
    }

    activity_props: dict[str, tuple[list[float], str, float, float]] = {
        "animal_pen_shelter": ([4.2, 2.2, 3.0], "#7c654d", 0.78, 0.42),
        "sports_court_ball": ([0.24, 0.24, 0.24], "#f0f3f6", 0.45, 0.25),
        "weightlifting_rack": ([1.6, 2.2, 1.3], "#464e57", 0.46, 0.40),
    }

    fabricated_parts: dict[str, tuple[list[float], str, float, float]] = {
        "drone_part_tag_enclosure": ([0.051, 0.016, 0.091], "#1f4bb8", 0.45, 0.34),
    }

    characters: dict[str, tuple[list[float], str, float, float]] = {
        "researcher_avatar": ([0.58, 1.75, 0.34], "#46646e", 0.62, 0.36),
        "robot_atlas_01": ([0.68, 1.65, 0.38], "#9ea6b0", 0.34, 0.38),
        "robot_pocketpal_02": ([0.58, 1.44, 0.36], "#e4e8ec", 0.32, 0.36),
    }

    animals: dict[str, tuple[list[float], str, float, float]] = {
        "animal_rover_01": ([0.36, 0.78, 0.94], "#1e2329", 0.68, 0.36),
        "animal_clover_02": ([0.38, 0.85, 0.88], "#e8dfd1", 0.76, 0.36),
    }

    offworld_props: dict[str, tuple[list[float], str, float, float]] = {
        "offworld_fission_pod": ([2.4, 3.3, 2.4], "#a2aab4", 0.34, 0.40),
        "offworld_airlock_collar": ([4.8, 3.6, 4.8], "#8f9aa6", 0.38, 0.42),
    }

    surface_props: dict[str, tuple[list[float], str, float, float]] = {
        "surface_hatch_house": ([4.2, 3.2, 4.2], "#566750", 0.72, 0.42),
        "florida_pine_tree": ([3.2, 6.2, 3.2], "#3d683b", 0.78, 0.42),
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

    for bench in catalog["lab_benches"]:
        bid = bench["id"]
        hex_col, rough, ao = lab_bench_style[bid]
        assets[bid] = {
            "tier0_procedural": {
                "size_m": list(bench["size_m"]),
                "albedo_hex": hex_col,
                "roughness": rough,
                "ao_strength": ao,
                "category": "lab_bench",
            },
            "tier1_glb": None,
        }

    for prop_id, (size_m, hex_col, rough, ao) in activity_props.items():
        assets[prop_id] = {
            "tier0_procedural": {
                "size_m": size_m,
                "albedo_hex": hex_col,
                "roughness": rough,
                "ao_strength": ao,
                "category": "activity_prop",
            },
            "tier1_glb": None,
        }

    for part_id, (size_m, hex_col, rough, ao) in fabricated_parts.items():
        assets[part_id] = {
            "tier0_procedural": {
                "size_m": size_m,
                "albedo_hex": hex_col,
                "roughness": rough,
                "ao_strength": ao,
                "category": "drone_part",
            },
            "tier1_glb": None,
        }

    for char_id, (size_m, hex_col, rough, ao) in characters.items():
        assets[char_id] = {
            "tier0_procedural": {
                "size_m": size_m,
                "albedo_hex": hex_col,
                "roughness": rough,
                "ao_strength": ao,
                "category": "character",
            },
            "tier1_glb": None,
        }

    for anim_id, (size_m, hex_col, rough, ao) in animals.items():
        assets[anim_id] = {
            "tier0_procedural": {
                "size_m": size_m,
                "albedo_hex": hex_col,
                "roughness": rough,
                "ao_strength": ao,
                "category": "animal",
            },
            "tier1_glb": None,
        }

    for ow_id, (size_m, hex_col, rough, ao) in offworld_props.items():
        assets[ow_id] = {
            "tier0_procedural": {
                "size_m": size_m,
                "albedo_hex": hex_col,
                "roughness": rough,
                "ao_strength": ao,
                "category": "offworld_prop",
            },
            "tier1_glb": None,
        }

    for surf_id, (size_m, hex_col, rough, ao) in surface_props.items():
        assets[surf_id] = {
            "tier0_procedural": {
                "size_m": size_m,
                "albedo_hex": hex_col,
                "roughness": rough,
                "ao_strength": ao,
                "category": "surface_prop",
            },
            "tier1_glb": None,
        }

    for aid, t1_meta in tier1_map.items():
        if aid not in assets:
            raise ValueError(f"tier1-build-report references unknown manifest asset_id: {aid}")
        assets[aid].update(t1_meta)

    return {
        "schema": "living-settlement-sim/assets-manifest/1",
        "description": (
            "Tier-0 metric procedural asset registry and Milestone 3/5 Tier-1 Blender/CAD PBR .glb "
            "drop-in manifest with deterministic SHA-256 checksums, baked vertex AO, and 3-tier LOD metadata."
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
        "lab_benches",
        "diaper_machine_concepts",
    ):
        for entry in catalog[group]:
            if entry["provenance"] not in VALID_PROVENANCE:
                raise ValueError(f"Invalid provenance {entry['provenance']!r} on {entry['id']}")
            if float(entry["unit_cost_usd"]) < 0.0 or float(entry["mass_kg"]) < 0.0:
                raise ValueError(f"Negative cost or mass on {entry['id']}")

    for adapter in catalog["regen_adapters"]:
        if adapter["provenance"] != "verified_settlement_007":
            raise ValueError(f"Invalid provenance on regen_adapter {adapter['id']}")
        if adapter["confirmatory_claim_allowed"] or adapter["clinical_or_cosmetic_intervention_authorized"]:
            raise ValueError(f"Dry-run epistemic boundary violated on regen_adapter {adapter['id']}")

    for seq in catalog["weather_sequences"]:
        if seq["provenance"] not in VALID_PROVENANCE:
            raise ValueError(f"Invalid provenance on weather_sequence {seq['id']}")
        if float(seq["duration_h"]) <= 0.0 or len(seq["days"]) != 3:
            raise ValueError(f"Invalid weather_sequence schedule on {seq['id']}")

    for biome in catalog["offworld_biomes"]:
        if biome["provenance"] not in VALID_PROVENANCE:
            raise ValueError(f"Invalid provenance on offworld_biome {biome['id']}")
        if biome.get("physical_flight_ready") is not False or biome.get("habitability_assessed") is not False:
            raise ValueError(f"Non-flight/non-habitability boundary violated on offworld_biome {biome['id']}")
        if not str(biome.get("disclaimer", "")).strip():
            raise ValueError(f"Missing disclaimer on offworld_biome {biome['id']}")

    for arch in catalog["eclss_architectures"]:
        if arch["provenance"] not in VALID_PROVENANCE:
            raise ValueError(f"Invalid provenance on eclss_architecture {arch['id']}")
        if arch.get("physical_flight_ready") is not False or arch.get("habitability_assessed") is not False:
            raise ValueError(f"Non-flight/non-habitability boundary violated on eclss_architecture {arch['id']}")
        if not str(arch.get("disclaimer", "")).strip():
            raise ValueError(f"Missing disclaimer on eclss_architecture {arch['id']}")

    assets = manifest["assets"]
    for item in catalog["buildables"]:
        if item["id"] not in assets:
            raise ValueError(f"assets-manifest missing buildable {item['id']}")
    for part in catalog["robot_parts"]:
        if part["id"] not in assets:
            raise ValueError(f"assets-manifest missing robot part {part['id']}")
    for bench in catalog["lab_benches"]:
        if bench["id"] not in assets:
            raise ValueError(f"assets-manifest missing lab_bench {bench['id']}")
    total_tier1_bytes = 0
    for aid, entry in assets.items():
        t1_glb = entry["tier1_glb"]
        if t1_glb is None:
            continue
        expected_path = f"res://assets/tier1/{aid}.glb"
        if t1_glb != expected_path:
            raise ValueError(f"Unexpected tier1_glb path on {aid}: {t1_glb!r} != {expected_path!r}")
        sha = str(entry.get("tier1_sha256", ""))
        if len(sha) != 64 or any(c not in "0123456789abcdef" for c in sha):
            raise ValueError(f"Invalid tier1_sha256 on {aid}: {sha!r}")
        t1_bytes = int(entry.get("tier1_bytes", 0))
        if t1_bytes <= 0:
            raise ValueError(f"Invalid tier1_bytes on {aid}: {t1_bytes}")
        total_tier1_bytes += t1_bytes
        lt = entry.get("lod_tris", {})
        if not (int(lt.get("lod0", 0)) >= int(lt.get("lod1", 0)) >= int(lt.get("lod2", 0)) > 0):
            raise ValueError(f"Invalid lod_tris on {aid}: {lt}")
        if entry.get("source_provenance") not in VALID_TIER1_PROVENANCE:
            raise ValueError(f"Invalid source_provenance on {aid}: {entry.get('source_provenance')!r}")
    if total_tier1_bytes > MAX_TIER1_PACK_BYTES:
        raise ValueError(f"Total Tier-1 pack bytes ({total_tier1_bytes}) exceeds budget ({MAX_TIER1_PACK_BYTES})")


def render_json(payload: dict[str, Any]) -> str:
    return json.dumps(payload, indent=2, allow_nan=False) + "\n"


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
    parser.add_argument(
        "--ref",
        type=str,
        default=None,
        help="Optional git ref (branch, tag, or commit SHA) when --bundle-dir is inside a git repository (default: HEAD).",
    )
    parser.add_argument(
        "--offline",
        action="store_true",
        help="Force pinned-offline verification mode (ignoring sibling portfolio bundle directory).",
    )
    args = parser.parse_args(argv)
    if args.offline and args.ref is not None:
        parser.error("--offline cannot be used together with --ref")
    if args.ref is not None:
        try:
            validate_git_ref(args.ref)
        except ValueError as exc:
            parser.error(str(exc))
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

    if (not args.offline) and bundle_dir.is_dir():
        try:
            anchors, sources, regen_adapters, storm_days = load_verified_anchors_from_bundle(
                bundle_dir, ref=args.ref
            )
            for k, pinned_val in PINNED_ANCHORS.items():
                if abs(float(anchors[k]) - float(pinned_val)) > 1e-6:
                    raise ValueError(f"Anchor drift detected for {k}: bundle={anchors[k]} vs pinned={pinned_val}")
            for src in sources:
                pin_sha = PINNED_SOURCE_DIGESTS[src["id"]]["sha256"]
                if src["sha256"] != pin_sha:
                    raise ValueError(
                        f"Source SHA-256 drift detected for {src['id']}: bundle={src['sha256']} vs pinned={pin_sha}"
                    )
            if regen_adapters != PINNED_REGEN_ADAPTERS:
                raise ValueError("Regen adapters drift detected between live bundle and pinned offline fallback")
            if storm_days != PINNED_STORM_SEQUENCE_DAYS:
                raise ValueError("Storm sequence days drift detected between live bundle and pinned offline fallback")
        except (FileNotFoundError, ValueError, RuntimeError, json.JSONDecodeError) as exc:
            print(f"ERROR: {exc}", file=sys.stderr)
            return 1
        source_mode = "portfolio-bundle"
    else:
        if explicit_bundle or args.effective_mode == "emit" or args.ref is not None:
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
        regen_adapters = [dict(a) for a in PINNED_REGEN_ADAPTERS]
        storm_days = [dict(d) for d in PINNED_STORM_SEQUENCE_DAYS]
        source_mode = "pinned-offline"

    tier1_assets = load_tier1_build_report()
    catalog = build_catalog(anchors, sources, regen_adapters, storm_days)
    manifest = build_assets_manifest(catalog, tier1_assets)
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
