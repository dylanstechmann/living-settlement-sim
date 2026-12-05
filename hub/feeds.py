"""Read-only live feed adapters reading structured data from repo worktrees."""

from __future__ import annotations

import hashlib
import json
from pathlib import Path
from typing import Any

from hub.registry import RepoEntry


def _sha256_bytes(raw: bytes) -> str:
    return hashlib.sha256(raw).hexdigest()


def _read_json_file(worktree: Path, rel_path: str) -> tuple[dict[str, Any] | None, str | None, str | None]:
    """Read a JSON object from inside `worktree`, returning (data, sha256, error)."""
    root_real = worktree.resolve()
    target = (root_real / rel_path).resolve()
    if not target.is_relative_to(root_real):
        return None, None, f"path escapes worktree: {rel_path}"
    if not target.is_file():
        return None, None, f"missing file: {rel_path}"
    try:
        raw = target.read_bytes()
        data = json.loads(raw.decode("utf-8"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as exc:
        return None, None, f"unreadable JSON in {rel_path}: {exc}"
    if not isinstance(data, dict):
        return None, None, f"expected JSON object in {rel_path}"
    return data, _sha256_bytes(raw), None


def _read_recent_runs(worktree: Path, *, limit: int = 20) -> list[dict[str, Any]]:
    worktree_real = worktree.resolve()
    runs_dir = worktree_real / "settlement-sim" / "runs"
    try:
        runs_real = runs_dir.resolve()
    except (RuntimeError, OSError):
        return []
    if not runs_real.is_relative_to(worktree_real) or not runs_real.is_dir():
        return []
    entries: list[dict[str, Any]] = []
    for child in sorted(runs_real.iterdir(), key=lambda p: p.name, reverse=True):
        try:
            child_real = child.resolve()
        except (RuntimeError, OSError):
            continue
        if not child_real.is_relative_to(worktree_real) or not child_real.is_dir():
            continue
        meta_path = child_real / "meta.json"
        try:
            meta_real = meta_path.resolve()
        except (RuntimeError, OSError):
            continue
        if not meta_real.is_relative_to(worktree_real) or not meta_real.is_file():
            continue
        try:
            meta = json.loads(meta_real.read_text(encoding="utf-8"))
        except (OSError, UnicodeDecodeError, json.JSONDecodeError):
            continue
        if isinstance(meta, dict):
            entries.append(
                {
                    "run_id": meta.get("run_id", child.name),
                    "action_id": meta.get("action_id", ""),
                    "status": meta.get("status", ""),
                    "exit_code": meta.get("exit_code"),
                    "started_at": meta.get("started_at", ""),
                    "finished_at": meta.get("finished_at", ""),
                    "duration_ms": meta.get("duration_ms", 0),
                    "artifact_rel_path": f"settlement-sim/runs/{child.name}",
                }
            )
        if len(entries) >= limit:
            break
    return entries


def _read_recent_sessions(worktree: Path, *, limit: int = 20) -> list[dict[str, Any]]:
    worktree_real = worktree.resolve()
    sessions_dir = worktree_real / "settlement-sim" / "sessions"
    try:
        sessions_real = sessions_dir.resolve()
    except (RuntimeError, OSError):
        return []
    if not sessions_real.is_relative_to(worktree_real) or not sessions_real.is_dir():
        return []
    entries: list[dict[str, Any]] = []
    for child in sorted(sessions_real.iterdir(), key=lambda p: p.name, reverse=True):
        try:
            child_real = child.resolve()
        except (RuntimeError, OSError):
            continue
        if not child_real.is_relative_to(worktree_real) or not child_real.is_file() or child_real.suffix != ".json":
            continue
        try:
            payload = json.loads(child_real.read_text(encoding="utf-8"))
        except (OSError, UnicodeDecodeError, json.JSONDecodeError):
            continue
        if isinstance(payload, dict):
            entries.append(
                {
                    "session_id": payload.get("session_id", child.stem),
                    "summary": payload.get("summary", ""),
                    "created_at": payload.get("created_at", ""),
                    "artifact_rel_path": f"settlement-sim/sessions/{child.name}",
                }
            )
        if len(entries) >= limit:
            break
    return entries


def _adapt_rural_florida(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    rel = "examples/settlement-007/multiday-storm-and-30d-nutrient-ledger.json"
    doc, sha, err = _read_json_file(worktree, rel)
    if doc is None or sha is None:
        return {}, {}, [], [err or f"missing {rel}"]

    sources = [{"rel_path": rel, "sha256": sha}]
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {}

    try:
        multiday = doc["multiday_storm_sequence_analysis"]
        gov_summary = multiday["governing_day2_c_min_summary"]
        seq_days_raw = multiday["sequence_days"]
        hyb = doc["hybrid_generator_and_water_prefill_comparison"]
        water_targets = hyb["water_prefill_3day_governing_targets"]
        water_tank = hyb["water_tank_parameters"]
        squall = hyb["hurricane_squall_day2_sensitivity"]

        storm_days_by_idx = {int(d["day_index"]): d for d in seq_days_raw}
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

        anchors = {
            "fl_day2_c_min_kwh": float(gov_summary["governing_day2_c_min_kwh"]),
            "fl_recommended_battery_kwh": (
                140.0 if gov_summary.get("pack_140kwh_survives_all_6_cases_day2_7h") else 136.0
            ),
            "fl_generator_kw": float(hyb["generator_rating_kw"]),
            "fl_generator_fuel_l_per_kwh": float(hyb["declared_assumption_fuel_rate_l_per_kwh"]),
            "fl_water_prefill_zero_shortfall_l": float(
                water_targets["zero_shed_140kwh_or_hybrid_zero_shortfall_l"]
            ),
            "fl_water_prefill_reserve_protected_l": float(
                water_targets["zero_shed_140kwh_or_hybrid_reserve_protected_l"]
            ),
            "fl_water_reserve_floor_l": float(water_tank["reserve_floor_l"]),
            "fl_water_tank_capacity_l": float(water_tank["tank_capacity_l"]),
            "fl_squall_solar_mult": float(squall["day2_outage_solar_multiplier"]),
            "fl_storm_day1_outage_hours": len(storm_days_by_idx[1]["outage_intervals"]),
            "fl_storm_day2_outage_hours": len(storm_days_by_idx[2]["outage_intervals"]),
        }
        extra = {
            "schema": str(doc.get("schema") or "floridafarm-multiday-storm-and-30d-nutrient-ledger/1"),
            "scenario_id": str(doc.get("scenario_id") or "settlement-007"),
            "storm_sequence_days": storm_sequence_days,
        }
    except (KeyError, TypeError, ValueError) as exc:
        errors.append(f"parse error in {rel}: {exc}")

    return anchors, extra, sources, errors


def _adapt_follow_me_drone(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    rel = "examples/settlement-007/r3-spc-batch-and-lip-trade.json"
    doc, sha, err = _read_json_file(worktree, rel)
    if doc is None or sha is None:
        return {}, {}, [], [err or f"missing {rel}"]

    sources = [{"rel_path": rel, "sha256": sha}]
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {}
    try:
        base_geom = doc["tag_enclosure_lip_trade_table"]["baseline_geometry"]
        anchors["drone_tag_enclosure_pla_g"] = float(base_geom["baseline_r2_slicer_pla_grams"])
        extra = {
            "schema": str(doc.get("schema") or "follow-me-drone-r3-spc-batch-and-lip-trade/1"),
            "scenario_id": str(doc.get("scenario_id") or "settlement-007"),
            "baseline_geometry": base_geom,
        }
    except (KeyError, TypeError, ValueError) as exc:
        errors.append(f"parse error in {rel}: {exc}")
    return anchors, extra, sources, errors


def _adapt_habitat_sandbox(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    o2_rel = "examples/settlement-007/deep-space-o2-pyrolysis-bosch-trade.json"
    bus_rel = "examples/settlement-007/transient-bus-storage-study.json"
    sources: list[dict[str, str]] = []
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {}

    o2_doc, o2_sha, o2_err = _read_json_file(worktree, o2_rel)
    if o2_doc is not None and o2_sha is not None:
        sources.append({"rel_path": o2_rel, "sha256": o2_sha})
        try:
            o2_ceiling = next(
                (r for r in o2_doc["regimes"] if r["regime_id"] == "regime_c2_co2_stoich_ceiling_83p10pct"),
                None,
            )
            if o2_ceiling is None:
                raise KeyError("regime_c2_co2_stoich_ceiling_83p10pct")
            o2_base = o2_doc["baseline_inputs"]
            o2_fluxes = o2_base["passive_290k_fluxes_w_per_m2"]
            anchors.update(
                {
                    "o2_co2_ceiling_pct": float(o2_ceiling["o2_recovery_pct"]),
                    "deep_space_stoichiometric_co2_ceiling_pct": float(
                        o2_base["pure_chemical_co2_stoichiometric_ceiling_pct"]
                    ),
                    "deep_space_molar_rq": float(o2_base["molar_rq_8dp"]),
                    "deep_space_radiator_flux_50k_w_m2": float(o2_fluxes["50K"]),
                    "deep_space_radiator_flux_200k_w_m2": float(o2_fluxes["200K"]),
                    "deep_space_radiator_flux_240k_w_m2": float(o2_fluxes["240K"]),
                    "deep_space_carbon_cartridge_tare_kg_per_kg_c": float(
                        o2_doc["declared_assumptions"]["carbon_cartridge_hardware_tare_kg_per_kg_c"]
                    ),
                }
            )
            extra["deep_space_o2_schema"] = str(o2_doc.get("schema") or "deep-space-o2-pyrolysis-bosch-trade/1")
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {o2_rel}: {exc}")
    else:
        errors.append(o2_err or f"missing {o2_rel}")

    bus_doc, bus_sha, bus_err = _read_json_file(worktree, bus_rel)
    if bus_doc is not None and bus_sha is not None:
        sources.append({"rel_path": bus_rel, "sha256": bus_sha})
        try:
            sites = {s["site_id"]: s for s in bus_doc["sites"]}

            def _case(site_id: str, case_id: str) -> dict[str, Any]:
                for c in sites[site_id]["cases"]:
                    if c["case_id"] == case_id:
                        return c
                raise KeyError(f"{site_id}/{case_id}")

            moon_n1 = _case("moon-subsurface", "fission_43kwe_n_plus_1")
            moon_scram = _case("moon-subsurface", "fission_43kwe_scram_48h_24h_batt")
            mars_n1 = _case("mars-subsurface", "fission_43kwe_n_plus_1")
            mars_scram = _case("mars-subsurface", "fission_43kwe_scram_48h_24h_batt")

            anchors.update(
                {
                    "moon_subsurface_fission_kwe": float(moon_n1["base_fission_kwe"]),
                    "moon_subsurface_24h_battery_kwh": float(moon_n1["storage_sizing"]["nameplate_capacity_kwh"]),
                    "moon_subsurface_horizon_hours": int(moon_n1["horizon_hours"]),
                    "moon_subsurface_48h_scram_shortfall_ratio": float(
                        moon_scram["dispatch_totals"]["shortfall_ratio"]
                    ),
                    "mars_subsurface_fission_kwe": float(mars_n1["base_fission_kwe"]),
                    "mars_subsurface_24h_battery_kwh": float(mars_n1["storage_sizing"]["nameplate_capacity_kwh"]),
                    "mars_subsurface_horizon_hours": int(mars_n1["horizon_hours"]),
                    "mars_subsurface_48h_scram_shortfall_ratio": float(
                        mars_scram["dispatch_totals"]["shortfall_ratio"]
                    ),
                }
            )
            extra["transient_bus_schema"] = str(bus_doc.get("schema") or "transient-bus-storage-study/1")
            extra["site_ids"] = sorted(sites.keys())
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {bus_rel}: {exc}")
    else:
        errors.append(bus_err or f"missing {bus_rel}")

    return anchors, extra, sources, errors


def _adapt_oce(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    rel = "examples/settlement-007/workshop-campaign-energy-and-bom-rollup.json"
    doc, sha, err = _read_json_file(worktree, rel)
    if doc is None or sha is None:
        return {}, {}, [], [err or f"missing {rel}"]

    sources = [{"rel_path": rel, "sha256": sha}]
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {}
    try:
        parts = {
            p["part_id"]: p
            for p in doc["honest_two_tier_bom"]["tier_1_quantified_r2_drone_filament_bom"]["parts"]
        }
        fab_hours = float(
            doc["phase3_hub_reconciliation"]["phase3_recurring_fab_bay_study_totals"][
                "total_allocated_fab_bay_hours_per_week"
            ]
        )
        anchors = {
            "oce_fab_hours_per_week": fab_hours,
            "drone_tag_enclosure_pla_g": float(parts["tag_enclosure"]["per_print_r2_slicer"]["nominal_grams"]),
            "drone_tag_enclosure_print_s": int(parts["tag_enclosure"]["per_print_r2_slicer"]["estimated_seconds"]),
            "drone_thrust_stand_petg_g": float(parts["thrust_stand"]["per_print_r2_slicer"]["nominal_grams"]),
            "drone_thrust_stand_print_s": int(parts["thrust_stand"]["per_print_r2_slicer"]["estimated_seconds"]),
            "drone_flex_test_bars_pla_g": float(parts["flex_test_bars"]["per_print_r2_slicer"]["nominal_grams"]),
            "drone_fit_gauge_pla_g": float(parts["fit_gauge"]["per_print_r2_slicer"]["nominal_grams"]),
        }
        extra = {
            "schema": str(
                doc.get("schema") or "open-construction-equipment/workshop-campaign-energy-and-bom-rollup/1"
            ),
            "part_ids": sorted(parts.keys()),
        }
    except (KeyError, TypeError, ValueError) as exc:
        errors.append(f"parse error in {rel}: {exc}")
    return anchors, extra, sources, errors


def _adapt_artificial_womb(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    rel = "examples/settlement-007/transient-bus-failover-hysteresis-audit.json"
    doc, sha, err = _read_json_file(worktree, rel)
    if doc is None or sha is None:
        return {}, {}, [], [err or f"missing {rel}"]

    sources = [{"rel_path": rel, "sha256": sha}]
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {}
    try:
        agg = doc["evaluators"]["habitat_interface"]["aggregate"]
        anchors = {
            "womb_mean_service_fraction": round(float(agg["mean_service_fraction"]), 6),
            "womb_min_service_fraction": float(agg["min_service_fraction"]),
            "womb_max_shortfall_ratio": float(agg["max_shortfall_ratio"]),
        }
        extra = {
            "schema": str(doc.get("schema") or "dimensionless-transient-bus-failover-hysteresis-audit/1"),
            "disclaimer": str(doc.get("disclaimer") or ""),
        }
    except (KeyError, TypeError, ValueError) as exc:
        errors.append(f"parse error in {rel}: {exc}")
    return anchors, extra, sources, errors


def _adapt_bioprinting(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    candidates = (
        "examples/settlement-007/virtual-cell-exchange/bundle.json",
        "examples/settlement-007/bioprinting-virtual-cell-exchange-bundle.json",
    )
    doc = None
    sha = None
    used_rel = candidates[0]
    last_err = None
    for rel in candidates:
        doc, sha, last_err = _read_json_file(worktree, rel)
        if doc is not None and sha is not None:
            used_rel = rel
            break
    if doc is None or sha is None:
        return {}, {}, [], [last_err or f"missing {used_rel}"]

    sources = [{"rel_path": used_rel, "sha256": sha}]
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {}
    try:
        hypotheses = doc["hypotheses"]
        if not isinstance(hypotheses, list):
            raise TypeError("hypotheses must be a list")
        anchors["bioprint_hypothesis_count"] = len(hypotheses)
        extra = {
            "schema": str(doc.get("schema") or "bioprinting-workbench/research-exchange/1"),
            "bundle_id": str(doc.get("bundleId") or ""),
            "hypotheses": [
                {
                    "id": str(h.get("id", f"hyp_{idx}")),
                    "title": str(h.get("title") or h.get("statement") or ""),
                }
                for idx, h in enumerate(hypotheses)
                if isinstance(h, dict)
            ],
        }
    except (KeyError, TypeError, ValueError) as exc:
        errors.append(f"parse error in {used_rel}: {exc}")
    return anchors, extra, sources, errors


def _adapt_regen_workbench(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    candidates = (
        "config/virtual-cell-adapters.json",
        "examples/settlement-007/regen-virtual-cell-adapters.json",
    )
    doc = None
    sha = None
    used_rel = candidates[0]
    last_err = None
    for rel in candidates:
        doc, sha, last_err = _read_json_file(worktree, rel)
        if doc is not None and sha is not None:
            used_rel = rel
            break
    if doc is None or sha is None:
        return {}, {}, [], [last_err or f"missing {used_rel}"]

    sources = [{"rel_path": used_rel, "sha256": sha}]
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {}
    try:
        raw_adapters = doc["adapters"]
        if not isinstance(raw_adapters, list):
            raise TypeError("adapters must be a list")
        anchors["regen_virtual_cell_adapter_count"] = len(raw_adapters)

        grouped: dict[str, dict[str, Any]] = {}
        for entry in raw_adapters:
            aid = str(entry["adapter_id"])
            model_id = str(entry["foundation_model_id"])
            if aid not in grouped:
                grouped[aid] = {
                    "id": aid,
                    "foundation_models": [model_id],
                    "request_schema": str(entry["request_schema"]),
                    "providers": list(entry["providers"]),
                    "loopback_http_allowed": bool(entry["loopback_http_allowed"]),
                    "evidence_tier_ceiling": str(entry["evidence_tier_ceiling"]),
                    "confirmatory_claim_allowed": bool(entry["confirmatory_claim_allowed"]),
                    "clinical_or_cosmetic_intervention_authorized": bool(
                        entry["clinical_or_cosmetic_intervention_authorized"]
                    ),
                    "remote_execution_allowed": bool(doc.get("remote_execution_via_desk_allowed", False)),
                    "provenance": "verified_settlement_007",
                }
            elif model_id not in grouped[aid]["foundation_models"]:
                grouped[aid]["foundation_models"].append(model_id)

        extra = {
            "schema": str(doc.get("schema_version") or doc.get("schema") or "regen-virtual-cell-adapters/1"),
            "regen_adapters": list(grouped.values()),
        }
    except (KeyError, TypeError, ValueError) as exc:
        errors.append(f"parse error in {used_rel}: {exc}")
    return anchors, extra, sources, errors


def _adapt_humanoid_robotics(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    sources: list[dict[str, str]] = []
    errors: list[str] = []
    file_digests: dict[str, str] = {}

    profile_rel = "robots/anthro-01/profile.json"
    manifest_rel = "robots/anthro-01/model/build-manifest.json"

    profile_doc, profile_sha, profile_err = _read_json_file(worktree, profile_rel)
    if profile_doc is not None and profile_sha is not None:
        sources.append({"rel_path": profile_rel, "sha256": profile_sha})
        file_digests[profile_rel] = profile_sha
    else:
        errors.append(profile_err or f"missing {profile_rel}")

    manifest_doc, manifest_sha, manifest_err = _read_json_file(worktree, manifest_rel)
    if manifest_doc is not None and manifest_sha is not None:
        sources.append({"rel_path": manifest_rel, "sha256": manifest_sha})
        file_digests[manifest_rel] = manifest_sha
    else:
        errors.append(manifest_err or f"missing {manifest_rel}")

    # Also track physics XML & rig-manifest hashes if present for comprehensive model change detection.
    for opt_rel in ("robots/anthro-01/model/anthro01_physics.xml", "robots/anthro-01/model/rig-manifest.json"):
        opt_path = (worktree.resolve() / opt_rel).resolve()
        if opt_path.is_relative_to(worktree.resolve()) and opt_path.is_file():
            try:
                sha = _sha256_bytes(opt_path.read_bytes())
                sources.append({"rel_path": opt_rel, "sha256": sha})
                file_digests[opt_rel] = sha
            except OSError as exc:
                errors.append(f"unreadable {opt_rel}: {exc}")

    policies: list[dict[str, Any]] = []
    parity_fixtures: list[dict[str, Any]] = []
    policies_dir = (worktree.resolve() / "robots" / "anthro-01" / "policies").resolve()
    if policies_dir.is_relative_to(worktree.resolve()) and policies_dir.is_dir():
        for pf in sorted(policies_dir.glob("*.json"), key=lambda p: p.name):
            if not pf.is_file():
                continue
            rel = f"robots/anthro-01/policies/{pf.name}"
            pdoc, psha, perr = _read_json_file(worktree, rel)
            if pdoc is not None and psha is not None:
                sources.append({"rel_path": rel, "sha256": psha})
                file_digests[rel] = psha
                schema_str = str(pdoc.get("schema", ""))
                is_parity = (
                    schema_str == "humanoid-robotics/anthro-policy-parity/1"
                    or "policy-parity" in schema_str
                )
                item = {
                    "name": pf.stem,
                    "kind": "parity_fixture" if is_parity else "policy",
                    "rel_path": rel,
                    "sha256": psha,
                    "schema": schema_str,
                    "task": str(pdoc.get("task", "")),
                    "quality": str(pdoc.get("quality", "")),
                    "obs_dim": pdoc.get("obs_dim"),
                    "action_dim": pdoc.get("action_dim"),
                }
                if is_parity:
                    parity_fixtures.append(item)
                else:
                    policies.append(item)
            elif perr:
                errors.append(perr)

    anthro_digest: str | None = None
    if file_digests:
        canonical = json.dumps(sorted(file_digests.items()), separators=(",", ":"), ensure_ascii=True)
        anthro_digest = _sha256_bytes(canonical.encode("ascii"))

    profile_summary: dict[str, Any] = {}
    if profile_doc is not None:
        profile_summary = {
            "id": str(profile_doc.get("id", "anthro-01")),
            "name": str(profile_doc.get("name", "")),
            "schema": str(profile_doc.get("schema", "")),
            "stage": str(profile_doc.get("stage", "")),
            "covering_default": str(profile_doc.get("covering_default", "none")),
            "anatomical_inventory": profile_doc.get("anatomical_inventory", {}),
        }

    manifest_summary: dict[str, Any] = {}
    if manifest_doc is not None:
        manifest_summary = {
            "schema": str(manifest_doc.get("schema", "")),
            "total_bytes": manifest_doc.get("total_bytes"),
            "budget_bytes": manifest_doc.get("budget_bytes"),
            "lod_total_tris": manifest_doc.get("lod_total_tris", {}),
            "file_count": len(manifest_doc.get("files", {}))
            if isinstance(manifest_doc.get("files"), (dict, list))
            else 0,
        }

    extra: dict[str, Any] = {
        "anthro_digest": anthro_digest,
        "profile": profile_summary,
        "build_manifest": manifest_summary,
        "policies": policies,
        "parity_fixtures": parity_fixtures,
        "file_digests": file_digests,
    }
    return {}, extra, sources, errors


_ADAPTER_DISPATCH = {
    "rural_florida_agriculture": _adapt_rural_florida,
    "follow_me_drone_agent": _adapt_follow_me_drone,
    "habitat_resource_sandbox": _adapt_habitat_sandbox,
    "open_construction_equipment": _adapt_oce,
    "artificial_womb_models": _adapt_artificial_womb,
    "bioprinting_workbench": _adapt_bioprinting,
    "regen_workbench": _adapt_regen_workbench,
    "humanoid_robotics": _adapt_humanoid_robotics,
}


def compute_repo_feed(
    repo: RepoEntry,
    worktree_path: Path | None,
    *,
    repo_status: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Compute a read-only structured live feed for a repository worktree."""
    if worktree_path is None or not worktree_path.is_dir():
        return {
            "repo_id": repo.id,
            "zone_id": repo.zone_id,
            "adapter": repo.feed_adapter,
            "available": False,
            "digest": None,
            "verified_anchors": {},
            "data": {"status": repo_status or {}},
            "recent_runs": [],
            "recent_sessions": [],
            "sources": [],
            "errors": ["worktree_unavailable"],
        }

    adapter_fn = _ADAPTER_DISPATCH.get(repo.feed_adapter)
    anchors: dict[str, Any] = {}
    data: dict[str, Any] = {}
    sources: list[dict[str, str]] = []
    errors: list[str] = []

    if adapter_fn is not None:
        anchors, data, sources, errors = adapter_fn(worktree_path)

    recent_runs = _read_recent_runs(worktree_path)
    recent_sessions = _read_recent_sessions(worktree_path)
    if repo_status is not None:
        data = {
            **data,
            "git_status": {
                "sync_state": repo_status.get("sync_state"),
                "sim_head": repo_status.get("sim_head"),
                "user_head": repo_status.get("user_head"),
                "ahead": repo_status.get("ahead", 0),
                "behind": repo_status.get("behind", 0),
            },
        }

    digest_payload = json.dumps(
        {
            "anchors": anchors,
            "data": data,
            "sources": sources,
            "recent_runs": [r["run_id"] for r in recent_runs],
            "recent_sessions": [s["session_id"] for s in recent_sessions],
        },
        sort_keys=True,
        separators=(",", ":"),
        ensure_ascii=True,
    )
    available = (len(sources) > 0) if adapter_fn is not None else True
    return {
        "repo_id": repo.id,
        "zone_id": repo.zone_id,
        "adapter": repo.feed_adapter,
        "available": available,
        "digest": _sha256_bytes(digest_payload.encode("ascii")),
        "verified_anchors": anchors,
        "data": data,
        "recent_runs": recent_runs,
        "recent_sessions": recent_sessions,
        "sources": sources,
        "errors": errors,
    }
