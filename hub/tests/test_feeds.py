"""Tests for live portfolio feed adapters and humanoid-robotics anthro.model_updated."""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

import pytest

from hub.registry import validate_registry_data
from hub.storage import HubStorage
from hub.tests.conftest import commit_file, init_temp_repo, make_repo_spec
from hub.worktrees import WorktreeManager


def _portfolio_fixture_files() -> dict[str, dict[str, str]]:
    rural = {
        "schema": "floridafarm-multiday-storm-and-30d-nutrient-ledger/1",
        "scenario_id": "settlement-007",
        "multiday_storm_sequence_analysis": {
            "governing_day2_c_min_summary": {
                "governing_day2_c_min_kwh": 135.421655,
                "pack_140kwh_survives_all_6_cases_day2_7h": True,
            },
            "sequence_days": [
                {"day_index": 1, "label": "storm-day-1", "outage_intervals": [15, 16, 17, 18], "makeup_outage_minutes": [1140, 1320]},
                {"day_index": 2, "label": "storm-day-2", "outage_intervals": [12, 13, 14, 15, 16, 17, 18], "makeup_outage_minutes": None},
            ],
        },
        "hybrid_generator_and_water_prefill_comparison": {
            "generator_rating_kw": 25.0,
            "declared_assumption_fuel_rate_l_per_kwh": 0.30,
            "water_prefill_3day_governing_targets": {
                "zero_shed_140kwh_or_hybrid_zero_shortfall_l": 54.0,
                "zero_shed_140kwh_or_hybrid_reserve_protected_l": 94.0,
            },
            "water_tank_parameters": {"reserve_floor_l": 40.0, "tank_capacity_l": 1200.0},
            "hurricane_squall_day2_sensitivity": {"day2_outage_solar_multiplier": 0.25},
        },
    }
    drone = {
        "schema": "follow-me-drone-r3-spc-batch-and-lip-trade/1",
        "scenario_id": "settlement-007",
        "tag_enclosure_lip_trade_table": {
            "baseline_geometry": {"baseline_r2_slicer_pla_grams": 13.33},
        },
    }
    o2 = {
        "schema": "deep-space-o2-pyrolysis-bosch-trade/1",
        "regimes": [{"regime_id": "regime_c2_co2_stoich_ceiling_83p10pct", "o2_recovery_pct": 83.095825}],
        "baseline_inputs": {
            "pure_chemical_co2_stoichiometric_ceiling_pct": 83.095825,
            "molar_rq_8dp": 0.83095825,
            "passive_290k_fluxes_w_per_m2": {"50K": 340.595349, "200K": 263.779496, "240K": 180.986585},
        },
        "declared_assumptions": {"carbon_cartridge_hardware_tare_kg_per_kg_c": 0.35},
    }
    tbus = {
        "schema": "transient-bus-storage-study/1",
        "sites": [
            {
                "site_id": "moon-subsurface",
                "cases": [
                    {"case_id": "fission_43kwe_n_plus_1", "base_fission_kwe": 43.0, "horizon_hours": 708, "storage_sizing": {"nameplate_capacity_kwh": 1422.586212}},
                    {"case_id": "fission_43kwe_scram_48h_24h_batt", "dispatch_totals": {"shortfall_ratio": 0.033898}},
                ],
            },
            {
                "site_id": "mars-subsurface",
                "cases": [
                    {"case_id": "fission_43kwe_n_plus_1", "base_fission_kwe": 43.0, "horizon_hours": 720, "storage_sizing": {"nameplate_capacity_kwh": 1422.326976}},
                    {"case_id": "fission_43kwe_scram_48h_24h_batt", "dispatch_totals": {"shortfall_ratio": 0.033333}},
                ],
            },
        ],
    }
    oce = {
        "schema": "open-construction-equipment/workshop-campaign-energy-and-bom-rollup/1",
        "honest_two_tier_bom": {
            "tier_1_quantified_r2_drone_filament_bom": {
                "parts": [
                    {"part_id": "tag_enclosure", "per_print_r2_slicer": {"nominal_grams": 13.33, "estimated_seconds": 4793}},
                    {"part_id": "thrust_stand", "per_print_r2_slicer": {"nominal_grams": 36.16, "estimated_seconds": 10564}},
                    {"part_id": "flex_test_bars", "per_print_r2_slicer": {"nominal_grams": 7.47}},
                    {"part_id": "fit_gauge", "per_print_r2_slicer": {"nominal_grams": 4.68}},
                ]
            }
        },
        "phase3_hub_reconciliation": {
            "phase3_recurring_fab_bay_study_totals": {"total_allocated_fab_bay_hours_per_week": 80.652354}
        },
    }
    womb = {
        "schema": "dimensionless-transient-bus-failover-hysteresis-audit/1",
        "evaluators": {
            "habitat_interface": {
                "aggregate": {
                    "mean_service_fraction": 0.973843123,
                    "min_service_fraction": 0.75,
                    "max_shortfall_ratio": 0.25,
                }
            }
        },
    }
    bioprint = {
        "schema": "bioprinting-workbench/research-exchange/1",
        "bundleId": "bundle-test-1",
        "hypotheses": [{"id": "h1", "title": "Hyp 1"}, {"id": "h2", "title": "Hyp 2"}],
    }
    regen = {
        "schema_version": "regen-virtual-cell-adapters/1",
        "remote_execution_via_desk_allowed": False,
        "adapters": [
            {
                "adapter_id": "cellgemma",
                "foundation_model_id": "cellgemma-e4b",
                "request_schema": "cellgemma-perturbation-request/1",
                "providers": ["local_sglang"],
                "loopback_http_allowed": True,
                "evidence_tier_ceiling": "in_silico_or_synthetic_only",
                "confirmatory_claim_allowed": False,
                "clinical_or_cosmetic_intervention_authorized": False,
            },
            {
                "adapter_id": "bionemo-nim",
                "foundation_model_id": "nvidia-openfold3",
                "request_schema": "bionemo-nim-request/1",
                "providers": ["nvidia_nim"],
                "loopback_http_allowed": False,
                "evidence_tier_ceiling": "in_silico_or_synthetic_only",
                "confirmatory_claim_allowed": False,
                "clinical_or_cosmetic_intervention_authorized": False,
            },
        ],
    }
    return {
        "rural-florida-agriculture": {
            "examples/settlement-007/multiday-storm-and-30d-nutrient-ledger.json": json.dumps(rural)
        },
        "follow-me-drone-agent": {
            "examples/settlement-007/r3-spc-batch-and-lip-trade.json": json.dumps(drone)
        },
        "habitat-resource-sandbox": {
            "examples/settlement-007/deep-space-o2-pyrolysis-bosch-trade.json": json.dumps(o2),
            "examples/settlement-007/transient-bus-storage-study.json": json.dumps(tbus),
        },
        "open-construction-equipment": {
            "examples/settlement-007/workshop-campaign-energy-and-bom-rollup.json": json.dumps(oce)
        },
        "artificial-womb-models": {
            "examples/settlement-007/transient-bus-failover-hysteresis-audit.json": json.dumps(womb)
        },
        "bioprinting-workbench": {
            "examples/settlement-007/virtual-cell-exchange/bundle.json": json.dumps(bioprint)
        },
        "regen-workbench": {
            "config/virtual-cell-adapters.json": json.dumps(regen)
        },
    }


@pytest.mark.asyncio
async def test_all_seven_portfolio_feed_adapters_match_catalog_anchor_keys(tmp_path: Path) -> None:
    ws = tmp_path / "ws"
    ws.mkdir()
    fixtures = _portfolio_fixture_files()
    specs: list[dict[str, Any]] = []
    adapter_map = {
        "rural-florida-agriculture": ("grow_room", "rural_florida_agriculture"),
        "follow-me-drone-agent": ("drone_lab", "follow_me_drone_agent"),
        "habitat-resource-sandbox": ("utility_core", "habitat_resource_sandbox"),
        "open-construction-equipment": ("surface_yard", "open_construction_equipment"),
        "artificial-womb-models": ("bio_wing", "artificial_womb_models"),
        "bioprinting-workbench": ("bioprinting_lab", "bioprinting_workbench"),
        "regen-workbench": ("regen_lab", "regen_workbench"),
    }
    for idx, (repo_id, files) in enumerate(fixtures.items()):
        init_temp_repo(ws, repo_id, files)
        zone_id, adapter_name = adapter_map[repo_id]
        specs.append(make_repo_spec(repo_id, hub_port=8701 + idx, zone_id=zone_id, feed_adapter=adapter_name))

    reg = validate_registry_data({"schema": "living-settlement-hub/registry/1", "repos": specs}, workspace_dir=ws)
    storage = HubStorage(tmp_path / "data" / "hub.db")
    events: list[tuple[str, dict[str, Any]]] = []

    async def _emit(ev_type: str, payload: dict[str, Any]) -> None:
        events.append((ev_type, payload))

    mgr = WorktreeManager(
        workspace_dir=ws,
        data_dir=tmp_path / "data",
        registry=reg,
        storage=storage,
        emit_event=_emit,
    )
    try:
        await mgr.initialize()
        all_feeds = mgr.get_all_feeds()
        anchors = all_feeds["verified_anchors"]
        assert anchors["fl_day2_c_min_kwh"] == 135.421655
        assert anchors["fl_recommended_battery_kwh"] == 140.0
        assert anchors["drone_tag_enclosure_pla_g"] == 13.33
        assert anchors["drone_thrust_stand_petg_g"] == 36.16
        assert anchors["oce_fab_hours_per_week"] == 80.652354
        assert anchors["o2_co2_ceiling_pct"] == 83.095825
        assert anchors["moon_subsurface_fission_kwe"] == 43.0
        assert anchors["mars_subsurface_horizon_hours"] == 720
        assert anchors["womb_mean_service_fraction"] == 0.973843
        assert anchors["bioprint_hypothesis_count"] == 2
        assert anchors["regen_virtual_cell_adapter_count"] == 2
        assert len(all_feeds["repos"]["regen-workbench"]["data"]["regen_adapters"]) == 2
        for repo_id in fixtures:
            assert all_feeds["repos"][repo_id]["available"] is True
            assert all_feeds["repos"][repo_id]["errors"] == []
    finally:
        storage.close()


@pytest.mark.asyncio
async def test_humanoid_robotics_feed_and_anthro_model_updated_event(tmp_path: Path) -> None:
    ws = tmp_path / "ws"
    ws.mkdir()
    humanoid_repo = init_temp_repo(
        ws,
        "humanoid-robotics",
        {
            "robots/anthro-01/profile.json": json.dumps(
                {"id": "anthro-01", "name": "Anthro-01", "schema": "humanoid-robotics/profile/1", "covering_default": "none"}
            ),
            "robots/anthro-01/model/build-manifest.json": json.dumps(
                {"schema": "humanoid-robotics/build/1", "total_bytes": 1000, "budget_bytes": 4000000, "files": {"a": 1}}
            ),
            "robots/anthro-01/policies/smoke_untrained.json": json.dumps(
                {"schema": "humanoid-robotics/anthro-policy/1", "task": "stand_balance", "quality": "smoke_untrained", "obs_dim": 12, "action_dim": 6}
            ),
            "robots/anthro-01/policies/smoke_untrained_parity_fixture.json": json.dumps(
                {"schema": "humanoid-robotics/anthro-policy-parity/1", "task": "stand_balance", "quality": "smoke_untrained", "obs_dim": 12, "action_dim": 6, "cases": []}
            ),
            "bump_policy.py": (
                "import json; from pathlib import Path\n"
                "p = Path('robots/anthro-01/policies/smoke_untrained.json')\n"
                "d = json.loads(p.read_text()); d['quality'] = 'action_updated'; p.write_text(json.dumps(d))\n"
            ),
        },
    )
    spec = make_repo_spec(
        "humanoid-robotics",
        hub_port=8701,
        zone_id="robot_workshop",
        feed_adapter="humanoid_robotics",
        actions=[
            {
                "id": "bump_policy",
                "argv": [sys.executable, "bump_policy.py"],
                "params": {},
                "timeout_sec": 30,
            }
        ],
    )
    reg = validate_registry_data({"schema": "living-settlement-hub/registry/1", "repos": [spec]}, workspace_dir=ws)
    storage = HubStorage(tmp_path / "data" / "hub.db")
    events: list[tuple[str, dict[str, Any]]] = []

    async def _emit(ev_type: str, payload: dict[str, Any]) -> None:
        events.append((ev_type, payload))

    mgr = WorktreeManager(
        workspace_dir=ws,
        data_dir=tmp_path / "data",
        registry=reg,
        storage=storage,
        emit_event=_emit,
    )
    try:
        await mgr.initialize()
        feed0 = mgr.get_repo_feed("humanoid-robotics")
        assert feed0["available"] is True
        digest0 = feed0["data"]["anthro_digest"]
        assert isinstance(digest0, str) and len(digest0) == 64
        assert len(feed0["data"]["policies"]) == 1
        assert feed0["data"]["policies"][0]["kind"] == "policy"
        assert len(feed0["data"]["parity_fixtures"]) == 1
        assert feed0["data"]["parity_fixtures"][0]["kind"] == "parity_fixture"
        assert "robots/anthro-01/policies/smoke_untrained_parity_fixture.json" in feed0["data"]["file_digests"]
        assert events == []

        # Symlink escaping worktree inside settlement-sim/runs is ignored cleanly
        outside_meta = tmp_path / "outside-meta.json"
        outside_meta.write_text(json.dumps({"run_id": "escaped", "action_id": "evil"}), encoding="utf-8")
        wt = mgr.get_worktree_path("humanoid-robotics")
        evil_run_dir = wt / "settlement-sim" / "runs" / "99999999T000000Z-escape"
        evil_run_dir.mkdir(parents=True, exist_ok=True)
        evil_run_dir.joinpath("meta.json").symlink_to(outside_meta)
        from hub.feeds import compute_repo_feed
        feed_escape = compute_repo_feed(reg.get("humanoid-robotics"), wt)
        assert all(r["run_id"] != "escaped" for r in feed_escape["recent_runs"])
        evil_run_dir.joinpath("meta.json").unlink()
        evil_run_dir.rmdir()

        # User commits an updated policy -> watcher syncs and emits anthro.model_updated
        commit_file(
            humanoid_repo,
            "robots/anthro-01/policies/gait_v2.json",
            json.dumps({"schema": "humanoid-robotics/policy/1", "task": "track_reference_gait", "quality": "trained", "obs_dim": 12, "action_dim": 6}),
            "add gait_v2 policy",
        )
        await mgr.sync_repo_once("humanoid-robotics", emit_events=True)
        anthro_evs = [p for t, p in events if t == "anthro.model_updated"]
        assert len(anthro_evs) == 1
        assert anthro_evs[0]["previous_digest"] == digest0
        assert anthro_evs[0]["anthro_digest"] != digest0
        assert len(anthro_evs[0]["policies"]) == 2

        # Action updating policy also emits anthro.model_updated
        events.clear()
        await mgr.run_action("humanoid-robotics", "bump_policy", {})
        anthro_evs_2 = [p for t, p in events if t == "anthro.model_updated"]
        assert len(anthro_evs_2) == 1
        assert anthro_evs_2[0]["anthro_digest"] != anthro_evs[0]["anthro_digest"]
    finally:
        storage.close()
