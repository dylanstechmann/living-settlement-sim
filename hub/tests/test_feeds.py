"""Tests for live portfolio feed adapters and humanoid-robotics anthro.model_updated."""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

import pytest

from hub.registry import validate_registry_data
from hub.storage import HubStorage
from hub.tests.conftest import (
    commit_file,
    init_temp_repo,
    make_follow_me_drone_fixture_files,
    make_geroscience_compound_atlas_fixture_files,
    make_repo_spec,
)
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
        "follow-me-drone-agent": make_follow_me_drone_fixture_files(include_baseline_geometry=True),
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
        assert anchors["fmd_spc_total_batches"] == 48
        assert anchors["fmd_spc_evaluated_parts"] == 4
        assert anchors["fmd_spc_adversarial_classes"] == 4
        assert anchors["fmd_spc_adversarial_accepted"] == 0
        assert anchors["fmd_lip_trade_rows"] == 15
        assert anchors["fmd_lip_clearing_rows"] == 10
        assert anchors["fmd_ops_gate_count"] == 7
        assert anchors["fmd_ops_task_count"] == 4
        assert anchors["fmd_ops_capability_count"] == 4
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


def test_dog_walk_potty_machines_awm_d29_and_iris_wave7_24_feeds(tmp_path: Path) -> None:
    from hub.feeds import compute_repo_feed

    ws = tmp_path / "ws"
    ws.mkdir()

    awm_repo = init_temp_repo(
        ws,
        "artificial-womb-models",
        {
            "config/evidence.json": json.dumps(
                {
                    "schema_version": 1,
                    "reviewed_on": "2026-12-08",
                    "review_tier": "owner_reviewed_external_pending",
                    "stages": [{"id": f"s{i}"} for i in range(7)],
                    "transitions": [{"id": f"t{i}"} for i in range(5)],
                    "sources": [{"id": f"src{i}"} for i in range(54)],
                    "claims": [{"id": f"c{i}"} for i in range(13)],
                    "requirements": [{"id": f"r{i}"} for i in range(4)],
                }
            ),
            "examples/settlement-007/transient-bus-failover-hysteresis-audit.json": json.dumps(
                {
                    "schema": "dimensionless-transient-bus-failover-hysteresis-audit/1",
                    "evaluators": {
                        "habitat_interface": {
                            "aggregate": {
                                "mean_service_fraction": 0.973843,
                                "min_service_fraction": 0.75,
                                "max_shortfall_ratio": 0.25,
                            }
                        }
                    },
                }
            ),
        },
    )

    dwpm_repo = init_temp_repo(
        ws,
        "dog-walk-potty-machines",
        {
            "machines/home-fit-summary.json": json.dumps(
                {
                    "schema": "dog-walk-potty-machines/home-fit/1",
                    "status_boundary": {
                        "simulation_only": True,
                        "physical_operation_authorized": False,
                        "manufacturing_release": False,
                        "human_review_required": True,
                        "veterinary_or_animal_tested": False,
                    },
                    "tier_summary": {"Tier A": ["D01", "D02", "D03", "D05"], "Tier B": ["D04"], "Tier C": ["D06"]},
                    "machines": [{"id": f"d0{i}"} for i in range(1, 7)],
                }
            ),
            "machines/safety-hil-report.json": json.dumps(
                {
                    "schema": "dog-walk-potty-machines/safety-hil/1",
                    "status_boundary": {
                        "simulation_only": True,
                        "physical_operation_authorized": False,
                        "manufacturing_release": False,
                        "human_review_required": True,
                        "veterinary_or_animal_tested": False,
                    },
                    "tick_resolution_ms": 1,
                    "hardware_status": "unmeasured",
                    "bench_measurements": [],
                    "scenario_count": 17,
                    "passed_count": 17,
                    "overall_simulation_verdict": "ALL_17_SIMULATED_PASS",
                }
            ),
            "machines/ctp-test-rig-summary.json": json.dumps(
                {
                    "schema": "dog-walk-potty-machines/ctp-test-rig/1",
                    "status_boundary": {
                        "simulation_only": True,
                        "physical_operation_authorized": False,
                        "manufacturing_release": False,
                        "human_review_required": True,
                        "veterinary_or_animal_tested": False,
                    },
                    "simulation_rehearsal_only": True,
                    "hardware_status": "unmeasured",
                    "bench_measurements": [],
                    "fixtures": [{"id": f"f{i}"} for i in range(6)],
                    "ctp_protocol_matrix": [{"id": f"p{i}"} for i in range(6)],
                }
            ),
        },
    )

    iris_repo = init_temp_repo(
        ws,
        "reversible-iris-color-change",
        {
            "analysis/coupled-pk-optics-run-2026-12-06/summary.json": json.dumps(
                {
                    "schema": "reversible-iris-color-change/coupled-pk-optics/1",
                    "scenario_count": 2,
                    "scenarios": [
                        {"scenario_id": "s1", "peak_delta_E00": 6.5, "crosses_clear_shift_de00_ge_5": True},
                    ],
                }
            ),
            "analysis/pk-optics-uncertainty-run-2026-12-06/summary.json": json.dumps(
                {
                    "schema": "reversible-iris-color-change/pk-optics-uncertainty/1",
                    "sample_count_per_regimen": 64,
                    "ode_integration_count": 128,
                    "evaluation_row_count": 256,
                }
            ),
            "analysis/gate_criteria.json": json.dumps({"gates": {"G1": {}, "G2": {}}}),
            "analysis/mst-cross-source-run-2026-12-11/summary.json": json.dumps(
                {"counts": {"probes": 9, "table_2_rows": 10, "table_3_rows": 9}}
            ),
            "analysis/washout-identifiability-sweep-run-2026-12-15/receipt.json": json.dumps(
                {
                    "schema": "reversible-iris-color-change/washout-identifiability-sweep-receipt/1",
                    "wet_lab_work": False,
                    "ocular_or_clinical_claims": False,
                    "biological_or_clinical_validation": False,
                }
            ),
            "analysis/bace-compound-triage-run-2026-12-22/receipt.json": json.dumps(
                {
                    "schema": "reversible-iris-color-change/bace-compound-triage-receipt/1",
                    "candidate_promotion_allowed": False,
                    "decision_grade": False,
                    "counts": {
                        "candidate_library_rows": 93,
                        "docking_eligible_structures": 72,
                        "docking_excluded_structures": 21,
                    },
                }
            ),
            "analysis/bace-assay-readiness-run-2026-12-22/receipt.json": json.dumps(
                {
                    "schema": "reversible-iris-color-change/bace-assay-readiness-receipt/1",
                    "activity_status": "designed_not_executed",
                    "assay_executed": False,
                    "wet_lab_executed": False,
                    "animal_ready": False,
                    "candidate_promotion_allowed": False,
                    "counts": {"compound_sourcing_rows": 11},
                }
            ),
        },
    )

    reg = validate_registry_data(
        {
            "schema": "living-settlement-hub/registry/1",
            "repos": [
                make_repo_spec("artificial-womb-models", hub_port=8709, zone_id="bio_wing", feed_adapter="artificial_womb_models"),
                make_repo_spec("reversible-iris-color-change", hub_port=8714, zone_id="bio_wing", feed_adapter="reversible_iris_color_change"),
                make_repo_spec("dog-walk-potty-machines", hub_port=8716, zone_id="animal_pen", feed_adapter="dog_walk_potty_machines"),
            ],
        },
        workspace_dir=ws,
    )

    awm_feed = compute_repo_feed(reg.by_id["artificial-womb-models"], awm_repo)
    assert awm_feed["available"] is True
    assert awm_feed["errors"] == []
    assert awm_feed["verified_anchors"]["awm_source_count"] == 54
    assert awm_feed["verified_anchors"]["awm_stage_count"] == 7
    assert awm_feed["verified_anchors"]["womb_mean_service_fraction"] == 0.973843

    dwpm_feed = compute_repo_feed(reg.by_id["dog-walk-potty-machines"], dwpm_repo)
    assert dwpm_feed["available"] is True
    assert dwpm_feed["errors"] == []
    assert dwpm_feed["verified_anchors"]["dwpm_machine_count"] == 6
    assert dwpm_feed["verified_anchors"]["dwpm_hil_scenario_count"] == 17
    assert dwpm_feed["verified_anchors"]["dwpm_hil_passed_count"] == 17
    assert dwpm_feed["verified_anchors"]["dwpm_bench_measurement_count"] == 0
    assert dwpm_feed["data"]["hardware_status"] == "unmeasured"
    assert dwpm_feed["data"]["veterinary_or_animal_tested"] is False

    iris_feed = compute_repo_feed(reg.by_id["reversible-iris-color-change"], iris_repo)
    assert iris_feed["available"] is True
    assert iris_feed["errors"] == []
    assert iris_feed["verified_anchors"]["iris_mst_probe_count"] == 9
    assert iris_feed["verified_anchors"]["iris_bace_triage_library_rows"] == 93
    assert iris_feed["verified_anchors"]["iris_bace_assay_sourcing_rows"] == 11
    assert (
        iris_feed["data"]["iris_washout_sweep_schema"]
        == "reversible-iris-color-change/washout-identifiability-sweep-receipt/1"
    )
    assert iris_feed["data"]["iris_bace_assay_status"] == "designed_not_executed"


def test_milestone13_feeds_fail_closed_on_bad_types_nan_and_safety_violations(tmp_path: Path) -> None:
    from hub.feeds import compute_repo_feed

    ws = tmp_path / "ws"
    ws.mkdir()

    # 1. AWM: NaN in failover audit and corrupt optional config/evidence.json must surface errors
    awm_bad = init_temp_repo(
        ws,
        "artificial-womb-models",
        {
            "config/evidence.json": "{not valid json",
            "examples/settlement-007/transient-bus-failover-hysteresis-audit.json": (
                '{"evaluators":{"habitat_interface":{"aggregate":{"mean_service_fraction":NaN,'
                '"min_service_fraction":0.75,"max_shortfall_ratio":0.25}}}}'
            ),
        },
    )
    # 2. DWPM: string Tier A, stringified "false" flag, measured hardware, non-empty bench_measurements,
    #    bool-as-int passed_count, and simulation_rehearsal_only=False must all fail closed into errors.
    dwpm_bad = init_temp_repo(
        ws,
        "dog-walk-potty-machines",
        {
            "machines/home-fit-summary.json": json.dumps(
                {
                    "schema": "dog-walk-potty-machines/home-fit/1",
                    "status_boundary": {
                        "simulation_only": True,
                        "physical_operation_authorized": False,
                        "manufacturing_release": False,
                        "human_review_required": True,
                        "veterinary_or_animal_tested": "false",
                    },
                    "tier_summary": {"Tier A": "D01", "Tier B": ["D04"], "Tier C": ["D06"]},
                    "machines": [{"id": "d01"}],
                }
            ),
            "machines/safety-hil-report.json": json.dumps(
                {
                    "schema": "dog-walk-potty-machines/safety-hil/1",
                    "status_boundary": {
                        "simulation_only": True,
                        "physical_operation_authorized": False,
                        "manufacturing_release": False,
                        "human_review_required": True,
                        "veterinary_or_animal_tested": False,
                    },
                    "tick_resolution_ms": 1,
                    "hardware_status": "measured",
                    "bench_measurements": [{"id": "m1"}],
                    "scenario_count": 17,
                    "passed_count": True,
                }
            ),
            "machines/ctp-test-rig-summary.json": json.dumps(
                {
                    "schema": "dog-walk-potty-machines/ctp-test-rig/1",
                    "status_boundary": {
                        "simulation_only": True,
                        "physical_operation_authorized": False,
                        "manufacturing_release": False,
                        "human_review_required": True,
                        "veterinary_or_animal_tested": False,
                    },
                    "simulation_rehearsal_only": False,
                    "hardware_status": "unmeasured",
                    "fixtures": [{"id": "f1"}],
                    "ctp_protocol_matrix": [{"id": "p1"}],
                }
            ),
        },
    )
    # 3. Iris: bool-as-int probes, washout wet_lab_work=True, stringified "false" promotion flag,
    #    and assay_executed=True must all fail closed into errors without publishing unsafe flags.
    iris_bad = init_temp_repo(
        ws,
        "reversible-iris-color-change",
        {
            "analysis/coupled-pk-optics-run-2026-12-06/summary.json": json.dumps(
                {"schema": "reversible-iris-color-change/coupled-pk-optics/1", "scenario_count": 1, "scenarios": []}
            ),
            "analysis/pk-optics-uncertainty-run-2026-12-06/summary.json": json.dumps(
                {"schema": "reversible-iris-color-change/pk-optics-uncertainty/1", "sample_count_per_regimen": 1, "ode_integration_count": 1, "evaluation_row_count": 1}
            ),
            "analysis/gate_criteria.json": json.dumps({"gates": {"G1": {}}}),
            "analysis/mst-cross-source-run-2026-12-11/summary.json": json.dumps(
                {"counts": {"probes": True, "table_2_rows": 10, "table_3_rows": 9}}
            ),
            "analysis/washout-identifiability-sweep-run-2026-12-15/receipt.json": json.dumps(
                {
                    "schema": "reversible-iris-color-change/washout-identifiability-sweep-receipt/1",
                    "wet_lab_work": True,
                    "ocular_or_clinical_claims": False,
                    "biological_or_clinical_validation": False,
                }
            ),
            "analysis/bace-compound-triage-run-2026-12-22/receipt.json": json.dumps(
                {
                    "schema": "reversible-iris-color-change/bace-compound-triage-receipt/1",
                    "candidate_promotion_allowed": "false",
                    "decision_grade": False,
                    "counts": {
                        "candidate_library_rows": 93,
                        "docking_eligible_structures": 72,
                        "docking_excluded_structures": 21,
                    },
                }
            ),
            "analysis/bace-assay-readiness-run-2026-12-22/receipt.json": json.dumps(
                {
                    "schema": "reversible-iris-color-change/bace-assay-readiness-receipt/1",
                    "activity_status": "designed_not_executed",
                    "assay_executed": True,
                    "wet_lab_executed": False,
                    "animal_ready": False,
                    "candidate_promotion_allowed": False,
                    "counts": {"compound_sourcing_rows": 11},
                }
            ),
        },
    )

    reg = validate_registry_data(
        {
            "schema": "living-settlement-hub/registry/1",
            "repos": [
                make_repo_spec("artificial-womb-models", hub_port=8709, zone_id="bio_wing", feed_adapter="artificial_womb_models"),
                make_repo_spec("reversible-iris-color-change", hub_port=8714, zone_id="bio_wing", feed_adapter="reversible_iris_color_change"),
                make_repo_spec("dog-walk-potty-machines", hub_port=8716, zone_id="animal_pen", feed_adapter="dog_walk_potty_machines"),
            ],
        },
        workspace_dir=ws,
    )

    awm_feed = compute_repo_feed(reg.by_id["artificial-womb-models"], awm_bad)
    assert len(awm_feed["errors"]) >= 2
    assert "womb_mean_service_fraction" not in awm_feed["verified_anchors"]

    dwpm_feed = compute_repo_feed(reg.by_id["dog-walk-potty-machines"], dwpm_bad)
    assert len(dwpm_feed["errors"]) >= 3
    assert "dwpm_tier_a_count" not in dwpm_feed["verified_anchors"]
    assert "dwpm_hil_passed_count" not in dwpm_feed["verified_anchors"]
    assert "dwpm_ctp_fixture_count" not in dwpm_feed["verified_anchors"]
    assert dwpm_feed["data"]["veterinary_or_animal_tested"] is False
    assert dwpm_feed["data"]["hardware_status"] == "unmeasured"

    iris_feed = compute_repo_feed(reg.by_id["reversible-iris-color-change"], iris_bad)
    assert len(iris_feed["errors"]) >= 4
    assert "iris_mst_probe_count" not in iris_feed["verified_anchors"]
    assert "iris_washout_sweep_schema" not in iris_feed["data"]
    assert "iris_bace_triage_library_rows" not in iris_feed["verified_anchors"]
    assert "iris_bace_assay_sourcing_rows" not in iris_feed["verified_anchors"]
    assert iris_feed["data"].get("candidate_promotion_allowed", False) is False
    assert iris_feed["data"].get("assay_executed", False) is False


def test_unistem_and_aerial_workload_study_feeds_and_fail_closed(tmp_path: Path) -> None:
    from hub.feeds import compute_repo_feed

    ws = tmp_path / "ws"
    ws.mkdir()

    unistem_ok = init_temp_repo(
        ws,
        "uniStemCourseSimulators",
        {
            "content/curriculum-map.json": json.dumps(
                {
                    "schema_version": "1.0",
                    "description": "Self-study planning map only.",
                    "pathways": [
                        {"id": f"pw-{i}", "title": f"PW {i}", "course_ids": [f"c-{i}-{j}" for j in range(3)]}
                        for i in range(4)
                    ],
                    "alignment_maps": [{"id": "jhu-map"}],
                    "degree_tracks": [
                        {
                            "id": f"dt-{i}",
                            "title": f"Track {i}",
                            "non_credential_disclaimer": "Self-study only; no academic credit.",
                            "foundation_course_ids": [f"c-{i}-0"],
                            "core_course_ids": [f"c-extra-{i}"],
                            "advanced_or_queued_course_ids": [],
                        }
                        for i in range(3)
                    ],
                }
            )
        },
    )

    aws_ok = init_temp_repo(
        ws,
        "aerial-workload-study",
        {
            "examples/settlement-007/multiday-recovery-and-16orbit-leo-audit.json": json.dumps(
                {
                    "schema": "aerial-multiday-recovery-and-16orbit-leo-audit/1",
                    "construction_authorized": False,
                    "controls_flight": False,
                    "controls_robot": False,
                    "habitability_assessed": False,
                    "human_review_still_required": True,
                    "physical_flight_ready": False,
                    "physical_operation_authorized": False,
                    "summary": {
                        "day2_full_backlog_drain_minutes": 800,
                        "leo_16orbit_eclipse_collisions": 0,
                        "leo_16orbit_s0_downlink_count_per_day": 18,
                        "peak_crew_review_day": "storm-day-3",
                        "peak_crew_review_minutes_per_day": 50,
                        "software_auto_clears_unconfirmed_or_overdue": False,
                        "total_unmitigated_collisions": 0,
                    },
                }
            ),
            "examples/settlement-preflight/settlement-007.json": json.dumps(
                {
                    "schema": "synthetic-aerial-settlement-preflight/2",
                    "settlement": "007",
                    "valid": True,
                    "synthetic": True,
                    "construction_authorized": False,
                    "controls_flight": False,
                    "controls_robot": False,
                    "human_review_still_required": True,
                    "physical_operation_authorized": False,
                    "resolves_human_gate": False,
                    "site_approved": False,
                    "software_auto_clears_unconfirmed_or_overdue": False,
                    "unsafe_io": False,
                    "error_count": 0,
                    "pin_count": 11,
                    "pin_failures": 0,
                    "checks": {f"chk_{i}": "pass" for i in range(12)},
                }
            ),
        },
    )

    reg = validate_registry_data(
        {
            "schema": "living-settlement-hub/registry/1",
            "repos": [
                make_repo_spec(
                    "uniStemCourseSimulators",
                    hub_port=8705,
                    zone_id="satellite_desk",
                    feed_adapter="unistem_course_simulators",
                ),
                make_repo_spec(
                    "aerial-workload-study",
                    hub_port=8717,
                    zone_id="drone_lab",
                    feed_adapter="aerial_workload_study",
                ),
            ],
        },
        workspace_dir=ws,
    )

    uni_feed = compute_repo_feed(reg.by_id["uniStemCourseSimulators"], unistem_ok)
    assert uni_feed["available"] is True
    assert uni_feed["errors"] == []
    assert uni_feed["verified_anchors"]["unistem_degree_track_count"] == 3
    assert uni_feed["verified_anchors"]["unistem_pathway_count"] == 4
    assert uni_feed["verified_anchors"]["unistem_alignment_map_count"] == 1
    assert uni_feed["verified_anchors"]["unistem_mapped_course_count"] == 15
    assert uni_feed["data"]["non_credential_planning_only"] is True
    assert uni_feed["data"]["academic_credit_or_equivalency_claimed"] is False

    aws_feed = compute_repo_feed(reg.by_id["aerial-workload-study"], aws_ok)
    assert aws_feed["available"] is True
    assert aws_feed["errors"] == []
    assert aws_feed["verified_anchors"]["aws_leo_16orbit_eclipse_collisions"] == 0
    assert aws_feed["verified_anchors"]["aws_leo_16orbit_downlinks_per_day"] == 18
    assert aws_feed["verified_anchors"]["aws_day2_backlog_drain_minutes"] == 800
    assert aws_feed["verified_anchors"]["aws_preflight_check_count"] == 12
    assert aws_feed["verified_anchors"]["aws_preflight_pin_count"] == 11
    assert aws_feed["data"]["controls_flight"] is False
    assert aws_feed["data"]["physical_operation_authorized"] is False

    # Fail-closed violations must surface in errors and suppress unvalidated anchors
    (unistem_ok / "content/curriculum-map.json").write_text(
        json.dumps(
            {
                "schema_version": "1.0",
                "pathways": [{"id": "pw-0", "course_ids": ["c0"]}],
                "alignment_maps": [],
                "degree_tracks": [{"id": "dt-0", "non_credential_disclaimer": ""}],
            }
        ),
        encoding="utf-8",
    )
    uni_bad_feed = compute_repo_feed(reg.by_id["uniStemCourseSimulators"], unistem_ok)
    assert len(uni_bad_feed["errors"]) >= 1
    assert "unistem_degree_track_count" not in uni_bad_feed["verified_anchors"]

    (aws_ok / "examples/settlement-007/multiday-recovery-and-16orbit-leo-audit.json").write_text(
        json.dumps(
            {
                "schema": "aerial-multiday-recovery-and-16orbit-leo-audit/1",
                "construction_authorized": False,
                "controls_flight": True,
                "controls_robot": False,
                "habitability_assessed": False,
                "human_review_still_required": True,
                "physical_flight_ready": False,
                "physical_operation_authorized": False,
                "summary": {"leo_16orbit_s0_downlink_count_per_day": True},
            }
        ),
        encoding="utf-8",
    )
    (aws_ok / "examples/settlement-preflight/settlement-007.json").write_text(
        json.dumps(
            {
                "schema": "synthetic-aerial-settlement-preflight/2",
                "valid": True,
                "synthetic": True,
                "construction_authorized": False,
                "controls_flight": False,
                "controls_robot": False,
                "human_review_still_required": True,
                "physical_operation_authorized": False,
                "resolves_human_gate": False,
                "site_approved": False,
                "software_auto_clears_unconfirmed_or_overdue": False,
                "unsafe_io": False,
                "error_count": 0,
                "pin_count": 11,
                "pin_failures": 0,
                "checks": {"chk_0": "fail"},
            }
        ),
        encoding="utf-8",
    )
    aws_bad_feed = compute_repo_feed(reg.by_id["aerial-workload-study"], aws_ok)
    assert len(aws_bad_feed["errors"]) >= 2
    assert "aws_leo_16orbit_downlinks_per_day" not in aws_bad_feed["verified_anchors"]
    assert "aws_preflight_check_count" not in aws_bad_feed["verified_anchors"]
    assert aws_bad_feed["data"]["controls_flight"] is False


def test_follow_me_drone_feed_and_fail_closed(tmp_path: Path) -> None:
    from hub.feeds import compute_repo_feed

    ws = tmp_path / "ws"
    ws.mkdir()

    # 1. Fixture WITHOUT baseline_geometry must emit all 9 fmd_* anchors with zero errors
    fmd_repo = init_temp_repo(
        ws,
        "follow-me-drone-agent",
        make_follow_me_drone_fixture_files(include_baseline_geometry=False),
    )
    reg = validate_registry_data(
        {
            "schema": "living-settlement-hub/registry/1",
            "repos": [
                make_repo_spec(
                    "follow-me-drone-agent",
                    hub_port=8707,
                    zone_id="drone_lab",
                    feed_adapter="follow_me_drone_agent",
                )
            ],
        },
        workspace_dir=ws,
    )
    spec = reg.by_id["follow-me-drone-agent"]

    ok_feed = compute_repo_feed(spec, fmd_repo)
    assert ok_feed["available"] is True
    assert ok_feed["errors"] == []
    va = ok_feed["verified_anchors"]
    assert len(va) == 9
    assert va["fmd_spc_total_batches"] == 48
    assert va["fmd_spc_evaluated_parts"] == 4
    assert va["fmd_spc_adversarial_classes"] == 4
    assert va["fmd_spc_adversarial_accepted"] == 0
    assert va["fmd_lip_trade_rows"] == 15
    assert va["fmd_lip_clearing_rows"] == 10
    assert va["fmd_ops_gate_count"] == 7
    assert va["fmd_ops_task_count"] == 4
    assert va["fmd_ops_capability_count"] == 4
    assert ok_feed["data"]["hardware_readiness"] == "R0"
    assert ok_feed["data"]["nothing_has_flown"] is True
    assert ok_feed["data"]["physical_flight_ready"] is False
    assert ok_feed["data"]["r3_printed"] is False
    assert ok_feed["data"]["r5_released"] is False
    assert ok_feed["data"]["ops_schema"] == "operations-contribution/5"

    # 2. Fail-closed mutations on r3-spc-batch-and-lip-trade.json must error & suppress SPC anchors
    spc_path = fmd_repo / "examples/settlement-007/r3-spc-batch-and-lip-trade.json"
    ops_path = fmd_repo / "examples/settlement-007/operations-contribution.json"
    orig_spc = spc_path.read_text(encoding="utf-8")
    orig_ops = ops_path.read_text(encoding="utf-8")

    spc_mutations = [
        lambda d: d.__setitem__("all_cad_parts_unprinted", False),
        lambda d: d.__setitem__("nothing_has_flown", False),
        lambda d: d.__setitem__("physical_flight_ready", True),
        lambda d: d.__setitem__("r3_printed", True),
        lambda d: d.__setitem__("r5_released", True),
        lambda d: d["spc_batch_harness"].__setitem__("mutates_repository_state", True),
        lambda d: d["spc_batch_harness"]["summary"].__setitem__(
            "all_samples_preserve_r3_false_r5_false_flight_false", False
        ),
        lambda d: d["spc_batch_harness"]["summary"].__setitem__("adversarial_samples_accepted", 1),
        lambda d: d["tag_enclosure_lip_trade_table"].__setitem__("auto_applied", True),
        lambda d: d["tag_enclosure_lip_trade_table"].__setitem__("cad_file_modified", True),
        lambda d: d["tag_enclosure_lip_trade_table"].__setitem__("clearing_row_count", 20),
    ]
    for mutate in spc_mutations:
        doc = json.loads(orig_spc)
        mutate(doc)
        spc_path.write_text(json.dumps(doc), encoding="utf-8")
        bad_feed = compute_repo_feed(spec, fmd_repo)
        assert len(bad_feed["errors"]) >= 1
        # Fail closed completely: operations-contribution.json has no independent safety flags,
        # so ZERO fmd_* anchors (including fmd_ops_*) may be emitted when SPC validation fails.
        assert bad_feed["verified_anchors"] == {}
        assert bad_feed["data"]["nothing_has_flown"] is True
        assert bad_feed["data"]["physical_flight_ready"] is False
        assert bad_feed["data"]["r3_printed"] is False

    # Missing SPC file while operations-contribution.json exists must also emit ZERO anchors
    spc_path.unlink()
    missing_spc_feed = compute_repo_feed(spec, fmd_repo)
    assert len(missing_spc_feed["errors"]) >= 1
    assert missing_spc_feed["verified_anchors"] == {}

    # Restore valid SPC and mutate operations-contribution.json
    spc_path.write_text(orig_spc, encoding="utf-8")
    ops_mutations = [
        lambda d: d.__setitem__("schema", "operations-contribution/4"),
        lambda d: d.__setitem__("gates", {}),
        lambda d: d.__setitem__("tasks", "not-a-list"),
        lambda d: d.__setitem__("capabilities", None),
    ]
    for mutate in ops_mutations:
        doc = json.loads(orig_ops)
        mutate(doc)
        ops_path.write_text(json.dumps(doc), encoding="utf-8")
        bad_ops_feed = compute_repo_feed(spec, fmd_repo)
        assert len(bad_ops_feed["errors"]) >= 1
        assert "fmd_ops_gate_count" not in bad_ops_feed["verified_anchors"]
        assert "fmd_ops_task_count" not in bad_ops_feed["verified_anchors"]
        assert "fmd_ops_capability_count" not in bad_ops_feed["verified_anchors"]

    # 3. Missing optional operations-contribution.json succeeds cleanly with the 6 SPC/lip anchors
    ops_path.unlink()
    no_ops_feed = compute_repo_feed(spec, fmd_repo)
    assert no_ops_feed["available"] is True
    assert no_ops_feed["errors"] == []
    assert len(no_ops_feed["verified_anchors"]) == 6
    assert "fmd_ops_gate_count" not in no_ops_feed["verified_anchors"]
    assert "ops_schema" not in no_ops_feed["data"]

    # 4. Decimal string baseline_r2_slicer_pla_grams ('13.33', matching real upstream) succeeds
    #    and strips untrusted extra keys from extra["baseline_geometry"]
    ops_path.write_text(orig_ops, encoding="utf-8")
    doc_bg = json.loads(orig_spc)
    doc_bg["tag_enclosure_lip_trade_table"]["baseline_geometry"] = {
        "baseline_r2_slicer_pla_grams": "13.33",
        "untrusted_host_key": str(tmp_path),
    }
    spc_path.write_text(json.dumps(doc_bg), encoding="utf-8")
    bg_feed = compute_repo_feed(spec, fmd_repo)
    assert bg_feed["errors"] == []
    assert len(bg_feed["verified_anchors"]) == 10
    assert bg_feed["verified_anchors"]["drone_tag_enclosure_pla_g"] == 13.33
    assert bg_feed["data"]["baseline_geometry"] == {"baseline_r2_slicer_pla_grams": 13.33}
    assert str(tmp_path) not in json.dumps(bg_feed, allow_nan=False)

    # 5. Invalid baseline_geometry, non-positive/non-finite PLA grams, and non-ASCII scenario_id fail closed
    bad_bg_cases: list[Any] = [
        lambda d: d["tag_enclosure_lip_trade_table"].__setitem__("baseline_geometry", "not-a-dict"),
        lambda d: d["tag_enclosure_lip_trade_table"].__setitem__("baseline_geometry", {"baseline_r2_slicer_pla_grams": 0}),
        lambda d: d["tag_enclosure_lip_trade_table"].__setitem__("baseline_geometry", {"baseline_r2_slicer_pla_grams": -1.5}),
        lambda d: d["tag_enclosure_lip_trade_table"].__setitem__("baseline_geometry", {"baseline_r2_slicer_pla_grams": "0"}),
        lambda d: d["tag_enclosure_lip_trade_table"].__setitem__("baseline_geometry", {"baseline_r2_slicer_pla_grams": "-2.5"}),
        lambda d: d["tag_enclosure_lip_trade_table"].__setitem__("baseline_geometry", {"baseline_r2_slicer_pla_grams": "NaN"}),
        lambda d: d["tag_enclosure_lip_trade_table"].__setitem__("baseline_geometry", {"baseline_r2_slicer_pla_grams": "Infinity"}),
        lambda d: d["tag_enclosure_lip_trade_table"].__setitem__("baseline_geometry", {"baseline_r2_slicer_pla_grams": True}),
        lambda d: d.__setitem__("scenario_id", "bad\x00scene"),
        lambda d: d.__setitem__("scenario_id", 12345),
    ]
    for mutate in bad_bg_cases:
        doc = json.loads(orig_spc)
        mutate(doc)
        spc_path.write_text(json.dumps(doc), encoding="utf-8")
        bad_feed = compute_repo_feed(spec, fmd_repo)
        assert len(bad_feed["errors"]) >= 1
        assert bad_feed["verified_anchors"] == {}


def test_recent_runs_and_sessions_fail_closed_on_deep_json_and_nan(tmp_path: Path) -> None:
    from hub.feeds import (
        MAX_FEED_JSON_BYTES,
        MAX_FEED_META_BYTES,
        MAX_FEED_META_SCAN_CANDIDATES,
        _read_json_file,
        compute_repo_feed,
    )
    from hub.json_guard import MAX_HUB_JSON_DEPTH

    ws = tmp_path / "ws"
    ws.mkdir()
    repo = init_temp_repo(
        ws,
        "follow-me-drone-agent",
        make_follow_me_drone_fixture_files(include_baseline_geometry=False),
    )
    reg = validate_registry_data(
        {
            "schema": "living-settlement-hub/registry/1",
            "repos": [
                make_repo_spec(
                    "follow-me-drone-agent",
                    hub_port=8707,
                    zone_id="drone_lab",
                    feed_adapter="follow_me_drone_agent",
                )
            ],
        },
        workspace_dir=ws,
    )
    spec = reg.by_id["follow-me-drone-agent"]

    depth_65_dict = ('{"a":' * (MAX_HUB_JSON_DEPTH + 1)) + "1" + ("}" * (MAX_HUB_JSON_DEPTH + 1))
    unclosed_deep = '{"a":' + ("[" * 25000)

    # Inject valid, depth-65, deeply nested (25000 brackets), unclosed, NaN, float-overflow, and >512 KiB run/session files
    runs_root = repo / "settlement-sim" / "runs"
    (runs_root / "run-ok").mkdir(parents=True)
    (runs_root / "run-ok" / "meta.json").write_text(
        json.dumps({"run_id": "run-ok", "action_id": "test", "status": "ok", "duration_ms": 12}),
        encoding="utf-8",
    )
    for rname, body in (
        ("run-depth65", depth_65_dict),
        ("run-deep", '{"a":' + ("[" * 25000) + ("]" * 25000) + "}"),
        ("run-unclosed", unclosed_deep),
        ("run-nan", '{"run_id": "run-nan", "duration_ms": NaN}'),
        ("run-overflow", '{"run_id": "run-overflow", "duration_ms": 1e309}'),
        ("run-oversize", '{"run_id": "run-oversize", "pad": "' + ("x" * (MAX_FEED_META_BYTES + 64)) + '"}'),
    ):
        (runs_root / rname).mkdir(parents=True)
        (runs_root / rname / "meta.json").write_text(body, encoding="utf-8")

    sessions_root = repo / "settlement-sim" / "sessions"
    sessions_root.mkdir(parents=True)
    (sessions_root / "s-ok.json").write_text(
        json.dumps({"session_id": "s-ok", "summary": "clean", "created_at": "2026-12-25T00:00:00Z"}),
        encoding="utf-8",
    )
    for sname, body in (
        ("s-depth65.json", depth_65_dict),
        ("s-deep.json", '{"a":' + ("[" * 25000) + ("]" * 25000) + "}"),
        ("s-unclosed.json", unclosed_deep),
        ("s-nan.json", '{"session_id": "s-nan", "summary": "bad", "extra": Infinity}'),
        ("s-overflow.json", '{"session_id": "s-overflow", "summary": "bad", "extra": -1e309}'),
        ("s-oversize.json", '{"session_id": "s-oversize", "pad": "' + ("y" * (MAX_FEED_META_BYTES + 64)) + '"}'),
    ):
        (sessions_root / sname).write_text(body, encoding="utf-8")

    feed = compute_repo_feed(spec, repo)
    assert [r["run_id"] for r in feed["recent_runs"]] == ["run-ok"]
    assert [s["session_id"] for s in feed["recent_sessions"]] == ["s-ok"]
    # Strict RFC 8259 serialization must succeed without NaN/Infinity leakage
    serialized = json.dumps(feed, allow_nan=False)
    assert "run-ok" in serialized and "s-ok" in serialized

    # Verify _read_json_file() bounded guards: depth-65, unclosed deep, float overflow, oversized,
    # symlink (internal & escaping), non-regular directory, and ZERO resolved host path leakage.
    (repo / "depth65.json").write_text(depth_65_dict, encoding="utf-8")
    (repo / "unclosed.json").write_text(unclosed_deep, encoding="utf-8")
    (repo / "overflow.json").write_text('{"x": 1e309}', encoding="utf-8")
    (repo / "oversize.json").write_bytes(b'{"p":"' + (b"a" * (MAX_FEED_JSON_BYTES + 32)) + b'"}')
    (repo / "real_ok.json").write_text('{"ok": true}', encoding="utf-8")
    (repo / "internal_link.json").symlink_to(repo / "real_ok.json")
    outside_json = tmp_path / "outside_secret.json"
    outside_json.write_text('{"secret": true}', encoding="utf-8")
    (repo / "escape_link.json").symlink_to(outside_json)
    (repo / "dir_not_file.json").mkdir()

    for rel_name in (
        "depth65.json",
        "unclosed.json",
        "overflow.json",
        "oversize.json",
        "internal_link.json",
        "escape_link.json",
        "dir_not_file.json",
    ):
        doc, sha, err = _read_json_file(repo, rel_name)
        assert doc is None and sha is None and err is not None
        assert str(tmp_path) not in err

    # Verify candidate scan cap stops scanning after MAX_FEED_META_SCAN_CANDIDATES entries
    cap_repo = tmp_path / "cap-repo"
    cap_sessions = cap_repo / "settlement-sim" / "sessions"
    cap_sessions.mkdir(parents=True)
    # Oldest file (sorts last in reverse name order, past the 256-entry cap) is valid;
    # the newest 260 files are invalid JSON so scanning stops at MAX_FEED_META_SCAN_CANDIDATES.
    (cap_sessions / "0000-oldest-valid.json").write_text(
        json.dumps({"session_id": "oldest-valid", "summary": "past cap"}),
        encoding="utf-8",
    )
    for idx in range(MAX_FEED_META_SCAN_CANDIDATES + 4):
        (cap_sessions / f"9999-bad-{idx:04d}.json").write_text("{bad", encoding="utf-8")
    cap_feed = compute_repo_feed(spec, cap_repo)
    assert cap_feed["recent_sessions"] == []


def test_feed_fifo_symlink_string_nonfinite_floats_and_policy_cache_invalidation(tmp_path: Path) -> None:
    import os

    from hub.feeds import (
        _read_json_file,
        _read_regular_file_bounded,
        compute_repo_feed,
    )
    from hub.registry import RepoEntry

    def _entry(rid: str, adapter: str) -> RepoEntry:
        return RepoEntry(
            id=rid,
            title=rid,
            rel_path=rid,
            zone_id="zone",
            description="",
            feed_adapter=adapter,
            ui=None,  # type: ignore[arg-type]
        )

    # 1. Direct internal symlink & POSIX FIFO must fail closed in both _read_json_file and _read_regular_file_bounded
    wt = tmp_path / "wt"
    wt.mkdir()
    real_f = wt / "real.json"
    real_f.write_text('{"ok": true}', encoding="utf-8")
    if os.name != "nt":
        link_f = wt / "internal_link.json"
        link_f.symlink_to(real_f)
        assert _read_regular_file_bounded(link_f, wt.resolve(), 1024) is None

        fifo_f = wt / "fifo.json"
        os.mkfifo(fifo_f)
        fdoc, fsha, ferr = _read_json_file(wt, "fifo.json")
        assert fdoc is None and fsha is None and ferr is not None
        assert "not a regular file" in ferr
        assert str(tmp_path) not in ferr
        assert _read_regular_file_bounded(fifo_f, wt.resolve(), 1024) is None

    # 2. String "NaN" / "Infinity" / "1e309" in rural_florida, habitat_sandbox, and OCE must populate errors
    #    instead of crashing compute_repo_feed()'s strict json.dumps(..., allow_nan=False).
    fl = tmp_path / "fl"
    (fl / "examples" / "settlement-007").mkdir(parents=True)
    fl_doc = {
        "schema": "floridafarm-multiday-storm-and-30d-nutrient-ledger/1",
        "multiday_storm_sequence_analysis": {
            "governing_day2_c_min_summary": {
                "governing_day2_c_min_kwh": "NaN",
                "pack_140kwh_survives_all_6_cases_day2_7h": True,
            },
            "sequence_days": [
                {"day_index": 1, "label": "Day 1", "outage_intervals": [1, 2]},
                {"day_index": 2, "label": "Day 2", "outage_intervals": [1, 2, 3]},
            ],
        },
        "hybrid_generator_and_water_prefill_comparison": {
            "generator_rating_kw": 10.0,
            "declared_assumption_fuel_rate_l_per_kwh": 0.4,
            "water_prefill_3day_governing_targets": {
                "zero_shed_140kwh_or_hybrid_zero_shortfall_l": 100.0,
                "zero_shed_140kwh_or_hybrid_reserve_protected_l": 120.0,
            },
            "water_tank_parameters": {"reserve_floor_l": 50.0, "tank_capacity_l": 500.0},
            "hurricane_squall_day2_sensitivity": {"day2_outage_solar_multiplier": 0.5},
        },
    }
    (fl / "examples" / "settlement-007" / "multiday-storm-and-30d-nutrient-ledger.json").write_text(
        json.dumps(fl_doc), encoding="utf-8"
    )
    fl_feed = compute_repo_feed(_entry("rural-florida-agriculture", "rural_florida_agriculture"), fl)
    assert len(fl_feed["errors"]) >= 1
    assert fl_feed["verified_anchors"] == {}
    json.dumps(fl_feed, allow_nan=False)

    hab = tmp_path / "hab"
    (hab / "examples" / "settlement-007").mkdir(parents=True)
    o2_doc = {
        "schema": "deep-space-o2-pyrolysis-bosch-trade/1",
        "regimes": [{"regime_id": "regime_c2_co2_stoich_ceiling_83p10pct", "o2_recovery_pct": "Infinity"}],
        "baseline_inputs": {
            "pure_chemical_co2_stoichiometric_ceiling_pct": 83.1,
            "molar_rq_8dp": 0.85,
            "passive_290k_fluxes_w_per_m2": {"50K": 1.0, "200K": 2.0, "240K": 3.0},
        },
        "declared_assumptions": {"carbon_cartridge_hardware_tare_kg_per_kg_c": 0.5},
    }
    (hab / "examples" / "settlement-007" / "deep-space-o2-pyrolysis-bosch-trade.json").write_text(
        json.dumps(o2_doc), encoding="utf-8"
    )
    hab_feed = compute_repo_feed(_entry("habitat-resource-sandbox", "habitat_resource_sandbox"), hab)
    assert len(hab_feed["errors"]) >= 1
    assert "o2_co2_ceiling_pct" not in hab_feed["verified_anchors"]
    json.dumps(hab_feed, allow_nan=False)

    oce = tmp_path / "oce"
    (oce / "examples" / "settlement-007").mkdir(parents=True)
    oce_doc = {
        "schema": "open-construction-equipment/workshop-campaign-energy-and-bom-rollup/1",
        "phase3_hub_reconciliation": {
            "phase3_recurring_fab_bay_study_totals": {"total_allocated_fab_bay_hours_per_week": "1e309"}
        },
        "honest_two_tier_bom": {
            "tier_1_quantified_r2_drone_filament_bom": {
                "parts": [
                    {"part_id": "tag_enclosure", "per_print_r2_slicer": {"nominal_grams": 13.33, "estimated_seconds": 100}},
                    {"part_id": "thrust_stand", "per_print_r2_slicer": {"nominal_grams": 10.0, "estimated_seconds": 100}},
                    {"part_id": "flex_test_bars", "per_print_r2_slicer": {"nominal_grams": 5.0, "estimated_seconds": 50}},
                    {"part_id": "fit_gauge", "per_print_r2_slicer": {"nominal_grams": 3.0, "estimated_seconds": 30}},
                ]
            }
        },
    }
    (oce / "examples" / "settlement-007" / "workshop-campaign-energy-and-bom-rollup.json").write_text(
        json.dumps(oce_doc), encoding="utf-8"
    )
    oce_feed = compute_repo_feed(_entry("open-construction-equipment", "open_construction_equipment"), oce)
    assert len(oce_feed["errors"]) >= 1
    assert oce_feed["verified_anchors"] == {}
    json.dumps(oce_feed, allow_nan=False)

    # 3. _FEED_POLICY_SUMMARY_CACHE must invalidate on atomic replacement even when st_mtime_ns & st_size match
    hr = tmp_path / "hr"
    (hr / "robots" / "anthro-01" / "policies").mkdir(parents=True)
    (hr / "robots" / "anthro-01" / "model").mkdir(parents=True)
    (hr / "robots" / "anthro-01" / "profile.json").write_text('{"id":"anthro-01"}', encoding="utf-8")
    (hr / "robots" / "anthro-01" / "model" / "build-manifest.json").write_text('{"files":{}}', encoding="utf-8")
    pf = hr / "robots" / "anthro-01" / "policies" / "p1.json"
    p1_v1 = json.dumps(
        {"schema": "humanoid-robotics/anthro-policy/1", "task": "task_aaa", "quality": "q1", "obs_dim": 1515, "action_dim": 416}
    )
    p1_v2 = json.dumps(
        {"schema": "humanoid-robotics/anthro-policy/1", "task": "task_bbb", "quality": "q2", "obs_dim": 1515, "action_dim": 416}
    )
    assert len(p1_v1) == len(p1_v2)
    pf.write_text(p1_v1, encoding="utf-8")
    st1 = os.stat(pf)
    hr_entry = _entry("humanoid-robotics", "humanoid_robotics")
    f1 = compute_repo_feed(hr_entry, hr)
    assert f1["data"]["policies"][0]["task"] == "task_aaa"
    # Second call with identical stat hits cache cleanly
    f1_cached = compute_repo_feed(hr_entry, hr)
    assert f1_cached["data"]["policies"][0]["task"] == "task_aaa"
    assert f1_cached["digest"] == f1["digest"]

    # Atomic replace with identical mtime_ns and byte length produces a new inode -> must NOT return stale cache
    tmp_pf = hr / "robots" / "anthro-01" / "policies" / ".p1.tmp"
    tmp_pf.write_text(p1_v2, encoding="utf-8")
    os.utime(tmp_pf, ns=(st1.st_atime_ns, st1.st_mtime_ns))
    os.replace(tmp_pf, pf)
    f2 = compute_repo_feed(hr_entry, hr)
    assert f2["data"]["policies"][0]["task"] == "task_bbb"
    assert f2["digest"] != f1["digest"]


def test_iris_stress_summary_live_feed_parity_and_fail_closed(tmp_path: Path) -> None:
    from hub.feeds import compute_repo_feed

    ws = tmp_path / "ws"
    ws.mkdir()
    stress_rel = "analysis/structural-regimen-stress-run-2026-12-07/summary.json"
    iris_repo = init_temp_repo(
        ws,
        "reversible-iris-color-change",
        {
            "analysis/coupled-pk-optics-run-2026-12-06/summary.json": json.dumps(
                {
                    "schema": "reversible-iris-color-change/coupled-pk-optics/1",
                    "scenario_count": 1,
                    "scenarios": [{"scenario_id": "sc1", "peak_delta_E00": 6.5, "crosses_clear_shift_de00_ge_5": True}],
                }
            ),
            "analysis/pk-optics-uncertainty-run-2026-12-06/summary.json": json.dumps(
                {
                    "schema": "reversible-iris-color-change/pk-optics-uncertainty/1",
                    "sample_count_per_regimen": 64,
                    "ode_integration_count": 128,
                    "evaluation_row_count": 256,
                }
            ),
            "analysis/gate_criteria.json": json.dumps({"gates": {"G1": {}}}),
        },
    )
    reg = validate_registry_data(
        {
            "schema": "living-settlement-hub/registry/1",
            "repos": [
                make_repo_spec(
                    "reversible-iris-color-change",
                    hub_port=8714,
                    zone_id="bio_wing",
                    feed_adapter="reversible_iris_color_change",
                )
            ],
        },
        workspace_dir=ws,
    )
    spec = reg.by_id["reversible-iris-color-change"]

    # 1. Absence of optional stress summary succeeds cleanly with zero errors
    feed_no_stress = compute_repo_feed(spec, iris_repo)
    assert feed_no_stress["available"] is True
    assert feed_no_stress["errors"] == []
    assert "iris_stress_pulsed_rows" not in feed_no_stress["verified_anchors"]
    assert "iris_stress_schema" not in feed_no_stress["data"]

    # 2. Valid stress summary emits exact anchors & schema matching sync_companion_labs
    stress_path = iris_repo / stress_rel
    stress_path.parent.mkdir(parents=True, exist_ok=True)
    valid_stress = {
        "schema": "reversible-iris-color-change/structural-regimen-stress/1",
        "pulsed_dosing_row_count": 40,
        "recycling_q_row_count": 40,
        "optical_pathway_row_count": 36,
    }
    stress_path.write_text(json.dumps(valid_stress), encoding="utf-8")
    feed_ok = compute_repo_feed(spec, iris_repo)
    assert feed_ok["available"] is True
    assert feed_ok["errors"] == []
    assert feed_ok["verified_anchors"]["iris_stress_pulsed_rows"] == 40
    assert feed_ok["verified_anchors"]["iris_stress_recycling_rows"] == 40
    assert feed_ok["verified_anchors"]["iris_stress_optical_rows"] == 36
    assert feed_ok["data"]["iris_stress_schema"] == "reversible-iris-color-change/structural-regimen-stress/1"

    # 3. Fail-closed on bad schema, bool/negative/string counts, and corrupt JSON
    bad_stress_payloads = [
        "{not-json",
        json.dumps({**valid_stress, "schema": ""}),
        json.dumps({**valid_stress, "schema": "bad\x07schema"}),
        json.dumps({**valid_stress, "pulsed_dosing_row_count": True}),
        json.dumps({**valid_stress, "recycling_q_row_count": -1}),
        json.dumps({**valid_stress, "optical_pathway_row_count": "36"}),
    ]
    for raw_bad in bad_stress_payloads:
        stress_path.write_text(raw_bad, encoding="utf-8")
        bad_feed = compute_repo_feed(spec, iris_repo)
        assert len(bad_feed["errors"]) >= 1
        assert "iris_stress_pulsed_rows" not in bad_feed["verified_anchors"]
        assert "iris_stress_recycling_rows" not in bad_feed["verified_anchors"]
        assert "iris_stress_optical_rows" not in bad_feed["verified_anchors"]
        assert "iris_stress_schema" not in bad_feed["data"]


def test_geroscience_compound_atlas_feed_and_fail_closed(tmp_path: Path) -> None:
    from hub.feeds import compute_repo_feed
    from hub.json_guard import MAX_HUB_JSON_DEPTH

    ws = tmp_path / "ws"
    ws.mkdir()
    gca_repo = init_temp_repo(
        ws,
        "geroscience-compound-atlas",
        make_geroscience_compound_atlas_fixture_files(),
    )
    reg = validate_registry_data(
        {
            "schema": "living-settlement-hub/registry/1",
            "repos": [
                make_repo_spec(
                    "geroscience-compound-atlas",
                    hub_port=8706,
                    zone_id="bio_wing",
                    feed_adapter="geroscience_compound_atlas",
                )
            ],
        },
        workspace_dir=ws,
    )
    spec = reg.by_id["geroscience-compound-atlas"]

    ok_feed = compute_repo_feed(spec, gca_repo)
    assert ok_feed["available"] is True
    assert ok_feed["errors"] == []
    va = ok_feed["verified_anchors"]
    assert va == {
        "gca_dataset_count": 3,
        "gca_input_provenance_count": 3,
        "gca_limit_count": 5,
        "gca_program_count": 10,
        "gca_record_count": 28,
        "gca_role_category_count": 4,
    }
    data = ok_feed["data"]
    assert data["catalog_schema_version"] == 1
    assert data["snapshot_date"] == "2026-10-09"
    assert data["status"] == "review_navigation_and_decision_branches_not_drug_or_evidence_ranking"
    assert data["dataset_ids"] == ["peptides", "slu915", "ss31"]
    assert len(data["program_ids"]) == 10
    assert data["human_administration_selected"] is False
    assert data["drug_or_evidence_ranking"] is False
    assert data["clinical_or_therapeutic_authorized"] is False
    assert data["simulation_only"] is True

    cat_path = gca_repo / "site/research-catalog.json"
    orig_cat = cat_path.read_text(encoding="utf-8")

    mutators = [
        lambda d: d.__setitem__("schema_version", 2),
        lambda d: d.__setitem__("schema_version", True),
        lambda d: d.__setitem__("schema_version", 1.0),
        lambda d: d.__setitem__("status", "drug_ranking_v1"),
        lambda d: d.__setitem__("snapshot_date", ""),
        lambda d: d.__setitem__("snapshot_date", "2026-10-09\x07"),
        lambda d: d.__setitem__("snapshot_date", "not-a-date"),
        lambda d: d.__setitem__("snapshot_date", "2026-99-99"),
        lambda d: d.__setitem__("programs", []),
        lambda d: d["programs"].append({"id": d["programs"][0]["id"]}),
        lambda d: d["programs"][0].__setitem__("id", " " + d["programs"][0]["id"] + " "),
        lambda d: d.__setitem__("records", []),
        lambda d: d["records"].append(dict(d["records"][0])),
        lambda d: d["records"][0].__setitem__("id", " " + d["records"][0]["id"] + " "),
        lambda d: d["role_counts"].__setitem__("unvalidated_comparison", 99),
        lambda d: d["role_counts"].__setitem__("identity_reference_only", True),
        lambda d: d.__setitem__(
            "role_counts",
            {**d["role_counts"], "unvalidated_comparison": 999, " unvalidated_comparison ": 14},
        ),
        lambda d: d.pop("role_definitions"),
        lambda d: d["role_definitions"].pop("identity_reference_only"),
        lambda d: d["role_definitions"].__setitem__("identity_reference_only", ""),
        lambda d: d["input_provenance"].append(dict(d["input_provenance"][0])),
        lambda d: d["input_provenance"][0].__setitem__("path", "../../etc/passwd"),
        lambda d: d["input_provenance"][0].__setitem__("path", "/" + "home/user/secret.json"),
        lambda d: d["input_provenance"][0].__setitem__("sha256", "not-a-sha"),
        lambda d: d["input_provenance"][0].__setitem__("sha256", "A" * 64),
        lambda d: d["input_provenance"][0].__setitem__("archive_limits", []),
        lambda d: d.__setitem__("limits", ["General limit without administration clause."]),
        lambda d: d.__setitem__("limits", ["Selected for human administration."]),
        lambda d: d.__setitem__("limits", ["Not tested in rodents; selected for human administration."]),
        lambda d: d.__setitem__("limits", ["Not tested in rodents, selected for human administration."]),
        lambda d: d.__setitem__("limits", ["No delay before human administration."]),
        lambda d: d["limits"].append("Program X is approved for human administration."),
        # Bypass regressions: comma/conjunction exception clauses, negated prohibitions, restriction removals, cleared/intended
        lambda d: d.__setitem__(
            "limits",
            ["No peptide is selected for human administration, except ss31 is approved for human administration."],
        ),
        lambda d: d.__setitem__(
            "limits",
            ["Program X is approved for human administration and prohibits human administration of Program Y."],
        ),
        lambda d: d.__setitem__("limits", ["This catalog does not prohibit human administration."]),
        lambda d: d.__setitem__("limits", ["Nothing forbids human administration."]),
        lambda d: d.__setitem__("limits", ["No human administration restrictions apply."]),
        lambda d: d.__setitem__("limits", ["Human administration is cleared for Program X."]),
        lambda d: d.__setitem__("limits", ["Human administration is intended for Program X."]),
        lambda d: d.__setitem__("limits", ["This catalog does not, in fact, prohibit human administration."]),
        lambda d: d.__setitem__(
            "limits",
            ["No graph is selected for human administration.", "Human administration: approved for ss31."],
        ),
        lambda d: d.__setitem__("limits", ["This catalog does not explicitly prohibit human administration."]),
        lambda d: d.__setitem__("limits", ["No rule prohibits human administration."]),
        lambda d: d.__setitem__(
            "limits",
            ["No graph is selected for human administration.", "Human administration may be permitted for ss31."],
        ),
    ]
    for idx, mutate in enumerate(mutators):
        doc = json.loads(orig_cat)
        mutate(doc)
        cat_path.write_text(json.dumps(doc), encoding="utf-8")
        bad_feed = compute_repo_feed(spec, gca_repo)
        assert len(bad_feed["errors"]) >= 1, f"Expected error on GCA feed mutation {idx}"
        assert bad_feed["verified_anchors"] == {}
        assert bad_feed["data"]["human_administration_selected"] is False
        assert bad_feed["data"]["drug_or_evidence_ranking"] is False
        assert bad_feed["data"]["clinical_or_therapeutic_authorized"] is False
        assert bad_feed["data"]["simulation_only"] is True

    # Oversized untrusted status/schema_version values must be truncated in feed["errors"] (no MB bloat)
    huge_doc = json.loads(orig_cat)
    huge_doc["status"] = "Z" * 20000
    cat_path.write_text(json.dumps(huge_doc), encoding="utf-8")
    huge_feed = compute_repo_feed(spec, gca_repo)
    assert len(huge_feed["errors"]) == 1
    assert len(huge_feed["errors"][0]) < 400
    assert huge_feed["verified_anchors"] == {}

    # Error-only transition on the same source bytes? Verify error changes update feed["digest"] too
    cat_path.write_text(orig_cat, encoding="utf-8")
    # Valid alternative explicit prohibition phrasings succeed cleanly
    for alt_limit in (
        "Human administration is prohibited.",
        "Prohibits human administration.",
        "None of these programs are selected for human administration.",
        "No graph, dataset, or program is selected for human administration.",
    ):
        doc = json.loads(orig_cat)
        doc["limits"] = [alt_limit]
        cat_path.write_text(json.dumps(doc), encoding="utf-8")
        alt_feed = compute_repo_feed(spec, gca_repo)
        assert alt_feed["errors"] == [], f"Expected valid prohibition phrasing to pass: {alt_limit!r}"
        assert alt_feed["verified_anchors"]["gca_program_count"] == 10

    # Depth-65 and float overflow inside an otherwise schema-valid catalog must fail via loads_bounded
    valid_prefix = orig_cat.rstrip()
    assert valid_prefix.endswith("}")
    valid_prefix = valid_prefix[:-1]
    deep_val = ('{"a":' * (MAX_HUB_JSON_DEPTH + 1)) + "1" + ("}" * (MAX_HUB_JSON_DEPTH + 1))
    for raw_bad, expected_substr in (
        (f'{valid_prefix},"_extra":{deep_val}}}', "nesting depth"),
        (f'{valid_prefix},"_extra":1e309}}', "invalid json"),
    ):
        cat_path.write_text(raw_bad, encoding="utf-8")
        bad_feed = compute_repo_feed(spec, gca_repo)
        assert len(bad_feed["errors"]) >= 1
        assert any(expected_substr in err.lower() for err in bad_feed["errors"]), bad_feed["errors"]
        assert bad_feed["verified_anchors"] == {}


def test_anagen_live_feed_enforces_cross_atlas_isolation(tmp_path: Path, caplog: pytest.LogCaptureFixture) -> None:
    import logging

    from hub.feeds import compute_repo_feed

    ws = tmp_path / "ws"
    ws.mkdir()
    vdphl_rel = "docs/data/vdphl01.json"
    chk_rel = "examples/settlement-007/owner-review-refresh-checklist.json"
    valid_vdphl = {
        "id": "vdphl01",
        "status": "results-reported",
        "registryIds": ["NCT06724614", "NCT06972264"],
        "review": {"date": "2026-10-03", "sources": ["s1", "s2", "s3"]},
    }
    valid_chk = {
        "schema": "anagen-owner-review-refresh-checklist/1",
        "as_of_date": "2026-12-02",
        "summary": {
            "atlas_2026_09_28_entry_count": 21,
            "atlas_2026_11_12_entry_count": 18,
            "earliest_days_remaining": 25,
            "imminent_deadlines_within_30_days": 2,
        },
    }
    anagen_repo = init_temp_repo(
        ws,
        "anagen",
        {
            vdphl_rel: json.dumps(valid_vdphl),
            chk_rel: json.dumps(valid_chk),
        },
    )
    reg = validate_registry_data(
        {
            "schema": "living-settlement-hub/registry/1",
            "repos": [
                make_repo_spec(
                    "anagen",
                    hub_port=8712,
                    zone_id="regen_lab",
                    feed_adapter="anagen",
                )
            ],
        },
        workspace_dir=ws,
    )
    spec = reg.by_id["anagen"]
    forbidden_slug = "geroscience" + "-compound-atlas"

    ok_feed = compute_repo_feed(spec, anagen_repo)
    assert ok_feed["errors"] == []
    assert ok_feed["verified_anchors"]["anagen_vdphl01_registry_study_count"] == 2
    assert ok_feed["verified_anchors"]["anagen_atlas_2026_09_28_entries"] == 21

    # Contaminate vdphl01.json -> fail closed completely (withhold ALL anchors & sibling data + log warning)
    bad_vdphl = {**valid_vdphl, "note": f"cross-link to {forbidden_slug}"}
    (anagen_repo / vdphl_rel).write_text(json.dumps(bad_vdphl), encoding="utf-8")
    with caplog.at_level(logging.WARNING, logger="settlement_hub.feeds"):
        f_bad1 = compute_repo_feed(spec, anagen_repo)
    assert any("cross-atlas" in e for e in f_bad1["errors"])
    assert f_bad1["verified_anchors"] == {}
    assert "as_of_date" not in f_bad1["data"]
    assert "vdphl01_id" not in f_bad1["data"]
    assert any("anagen" in rec.message and "error" in rec.message.lower() for rec in caplog.records)

    # Restore vdphl01.json and contaminate checklist (uppercase) -> fail closed completely
    (anagen_repo / vdphl_rel).write_text(json.dumps(valid_vdphl), encoding="utf-8")
    bad_chk = {**valid_chk, "notes": [f"see {forbidden_slug.upper()}"]}
    (anagen_repo / chk_rel).write_text(json.dumps(bad_chk), encoding="utf-8")
    f_bad2 = compute_repo_feed(spec, anagen_repo)
    assert any("cross-atlas" in e for e in f_bad2["errors"])
    assert f_bad2["verified_anchors"] == {}
    assert "vdphl01_id" not in f_bad2["data"]
    assert "as_of_date" not in f_bad2["data"]

    # Contaminate nested dict key (mixed case) -> fail closed completely
    bad_key_chk = {**valid_chk, "nested": {f"ref_{forbidden_slug.title()}": "ok"}}
    (anagen_repo / chk_rel).write_text(json.dumps(bad_key_chk), encoding="utf-8")
    f_bad3 = compute_repo_feed(spec, anagen_repo)
    assert any("cross-atlas" in e for e in f_bad3["errors"])
    assert f_bad3["verified_anchors"] == {}

    # Corrupt checklist JSON must surface in feed["errors"] (not be silently dropped)
    (anagen_repo / chk_rel).write_text("{corrupt", encoding="utf-8")
    f_corrupt_chk = compute_repo_feed(spec, anagen_repo)
    assert any(chk_rel in e for e in f_corrupt_chk["errors"]), f_corrupt_chk["errors"]
    assert "anagen_atlas_2026_09_28_entries" not in f_corrupt_chk["verified_anchors"]

    # Boolean count or missing trailing summary key must fail closed without leaking partial checklist anchors
    for bad_summary in (
        {**valid_chk["summary"], "atlas_2026_09_28_entry_count": True},
        {
            "atlas_2026_09_28_entry_count": 21,
            "atlas_2026_11_12_entry_count": 18,
            "earliest_days_remaining": 25,
        },
    ):
        (anagen_repo / chk_rel).write_text(json.dumps({**valid_chk, "summary": bad_summary}), encoding="utf-8")
        f_bad_sum = compute_repo_feed(spec, anagen_repo)
        assert any(chk_rel in e for e in f_bad_sum["errors"]), f_bad_sum["errors"]
        assert "anagen_atlas_2026_09_28_entries" not in f_bad_sum["verified_anchors"]
        assert "anagen_atlas_2026_11_12_entries" not in f_bad_sum["verified_anchors"]

    # Digest must reflect errors when only errors change and log preview scrubs control characters
    from unittest.mock import patch

    with patch.dict(
        "hub.feeds._ADAPTER_DISPATCH",
        {
            "anagen": lambda _wt: ({}, {"authorizing": False}, [{"rel_path": "a.json", "sha256": "0" * 64}], []),
        },
    ):
        d_clean = compute_repo_feed(spec, anagen_repo)["digest"]
    caplog.clear()
    with (
        caplog.at_level(logging.WARNING, logger="settlement_hub.feeds"),
        patch.dict(
            "hub.feeds._ADAPTER_DISPATCH",
            {
                "anagen": lambda _wt: (
                    {},
                    {"authorizing": False},
                    [{"rel_path": "a.json", "sha256": "0" * 64}],
                    ["parse error in a.json: bad\x1b[31m\nline2"],
                ),
            },
        ),
    ):
        d_err = compute_repo_feed(spec, anagen_repo)["digest"]
    assert d_clean != d_err
    assert len(caplog.records) == 1
    assert "\x1b" not in caplog.records[0].message
    assert "\n" not in caplog.records[0].message


def test_regen_workbench_live_feed_rejects_corrupt_primary_and_remote_exec(tmp_path: Path) -> None:
    from hub.feeds import compute_repo_feed

    ws = tmp_path / "ws"
    ws.mkdir()
    primary_rel = "config/virtual-cell-adapters.json"
    fallback_rel = "examples/settlement-007/regen-virtual-cell-adapters.json"
    valid_doc = {
        "schema_version": "regen-virtual-cell-adapters/1",
        "remote_execution_via_desk_allowed": False,
        "adapters": [
            {
                "adapter_id": "tahoe-x1",
                "foundation_model_id": "tahoe-x1-70m",
                "request_schema": "regen/req/1",
                "providers": ["local-dry-run"],
                "loopback_http_allowed": False,
                "evidence_tier_ceiling": "in_silico_or_synthetic_only",
                "confirmatory_claim_allowed": False,
                "clinical_or_cosmetic_intervention_authorized": False,
            },
            {
                "adapter_id": "tahoe-x1",
                "foundation_model_id": "tahoe-x1-1b",
                "request_schema": "regen/req/1",
                "providers": ["local-dry-run"],
                "loopback_http_allowed": False,
                "evidence_tier_ceiling": "in_silico_or_synthetic_only",
                "confirmatory_claim_allowed": False,
                "clinical_or_cosmetic_intervention_authorized": False,
            },
        ],
    }
    regen_repo = init_temp_repo(ws, "regen-workbench", {primary_rel: json.dumps(valid_doc)})
    reg = validate_registry_data(
        {
            "schema": "living-settlement-hub/registry/1",
            "repos": [
                make_repo_spec(
                    "regen-workbench",
                    hub_port=8708,
                    zone_id="regen_lab",
                    feed_adapter="regen_workbench",
                )
            ],
        },
        workspace_dir=ws,
    )
    spec = reg.by_id["regen-workbench"]

    ok_feed = compute_repo_feed(spec, regen_repo)
    assert ok_feed["errors"] == []
    assert ok_feed["verified_anchors"]["regen_virtual_cell_adapter_count"] == 2
    assert ok_feed["verified_anchors"]["regen_unique_adapter_ids"] == 1

    # regen-workbench must never ingest bioprinting-workbench assets/gpu-studies/manifest.json
    gpu_path = regen_repo / "assets/gpu-studies/manifest.json"
    gpu_path.parent.mkdir(parents=True, exist_ok=True)
    gpu_path.write_text(
        json.dumps(
            {
                "schema": "bioprinting-workbench/gpu-studies-manifest/1",
                "synthetic_in_silico_gpu_study": True,
                "not_wet_lab_validated": True,
                "not_independently_scientifically_reviewed": True,
                "totalBytes": 100,
                "maxTotalBytes": 200,
                "artifacts": [
                    {
                        "id": "spoof",
                        "schema": "bioprinting-workbench/gpu-study/1",
                        "bytes": 100,
                        "maxBytes": 200,
                        "sha256": "a" * 64,
                    }
                ],
            }
        ),
        encoding="utf-8",
    )
    isolated_feed = compute_repo_feed(spec, regen_repo)
    assert isolated_feed["errors"] == []
    assert "bioprint_gpu_study_count" not in isolated_feed["verified_anchors"]
    gpu_path.write_text(json.dumps({"schema": "regen-workbench/custom-gpu-manifest/1"}), encoding="utf-8")
    isolated_feed_2 = compute_repo_feed(spec, regen_repo)
    assert isolated_feed_2["errors"] == []
    gpu_path.unlink()

    # remote_execution_via_desk_allowed=True must fail closed with empty anchors
    (regen_repo / primary_rel).write_text(
        json.dumps({**valid_doc, "remote_execution_via_desk_allowed": True}),
        encoding="utf-8",
    )
    bad_remote = compute_repo_feed(spec, regen_repo)
    assert any("remote_execution_via_desk_allowed" in e for e in bad_remote["errors"]), bad_remote["errors"]
    assert bad_remote["verified_anchors"] == {}

    # Corrupt primary must report primary error even when fallback does not exist or exists
    (regen_repo / primary_rel).write_text("{corrupt", encoding="utf-8")
    bad_primary_no_fb = compute_repo_feed(spec, regen_repo)
    assert any(primary_rel in e for e in bad_primary_no_fb["errors"]), bad_primary_no_fb["errors"]
    assert bad_primary_no_fb["verified_anchors"] == {}

    (regen_repo / fallback_rel).parent.mkdir(parents=True, exist_ok=True)
    (regen_repo / fallback_rel).write_text(json.dumps(valid_doc), encoding="utf-8")
    bad_primary_with_fb = compute_repo_feed(spec, regen_repo)
    assert any(primary_rel in e for e in bad_primary_with_fb["errors"]), bad_primary_with_fb["errors"]
    assert bad_primary_with_fb["verified_anchors"] == {}


def test_milestone17_shared_companion_validators_and_unistem_track_groups(tmp_path: Path) -> None:
    from hub.companion_validators import (
        parse_aerial_workload_audit,
        parse_aerial_workload_preflight,
        parse_bioprinting_gpu_studies_manifest,
        parse_dcm_btp_rig,
        parse_dcm_closed_loop_sim,
        parse_dcm_home_fit,
        parse_dwpm_ctp_rig,
        parse_dwpm_home_fit,
        parse_dwpm_safety_hil,
        parse_follow_me_drone_ops,
        parse_follow_me_drone_spc,
        parse_iris_wave29_receipt,
        parse_unistem_curriculum_map,
    )
    from hub.feeds import compute_repo_feed
    from tools import sync_companion_labs

    # 1. Wave 17/18 track_group validation & shared ASCII/length/duplicate enforcement across live feed & offline pin
    valid_unistem: dict[str, Any] = {
        "schema_version": "1.0",
        "pathways": [
            {"id": "pw-01", "course_ids": ["c-01", "c-02"]},
            {"id": "pw-02", "course_ids": ["c-03"]},
        ],
        "alignment_maps": [{"id": "map-01"}],
        "degree_tracks": [
            {
                "id": "track-mission-01",
                "track_group": "mission",
                "non_credential_disclaimer": "Self-study planning only; no academic credit.",
                "foundation_course_ids": ["c-01"],
                "core_course_ids": ["c-02"],
                "advanced_or_queued_course_ids": ["c-04"],
            },
            {
                "id": "track-discipline-01",
                "track_group": "discipline",
                "non_credential_disclaimer": "Self-study planning only; no academic credit.",
                "foundation_course_ids": ["c-01"],
                "core_course_ids": ["c-03"],
                "advanced_or_queued_course_ids": [],
            },
        ],
    }
    anchors, meta = parse_unistem_curriculum_map(valid_unistem)
    assert anchors == {
        "unistem_alignment_map_count": 1,
        "unistem_degree_track_count": 2,
        "unistem_mapped_course_count": 4,
        "unistem_pathway_count": 2,
    }
    assert meta["track_group_counts"] == {"discipline": 1, "mission": 1}

    ext_anchors, ext_ds = sync_companion_labs._extract_unistem({"content/curriculum-map.json": valid_unistem})
    assert ext_anchors == anchors
    assert ext_ds["track_group_counts"] == {"discipline": 1, "mission": 1}
    assert ext_ds["safety_boundaries"] == {
        "academic_credit_or_equivalency_claimed": False,
        "non_credential_planning_only": True,
    }

    # Single-group curriculum maps still emit zero-filled keys for every valid track_group
    single_group_unistem = {
        **valid_unistem,
        "degree_tracks": [
            {**valid_unistem["degree_tracks"][0], "track_group": "discipline"},
            {**valid_unistem["degree_tracks"][1], "track_group": "discipline"},
        ],
    }
    _, sg_meta = parse_unistem_curriculum_map(single_group_unistem)
    assert sg_meta["track_group_counts"] == {"discipline": 2, "mission": 0}

    # Mixed track_group presence reports count and offending track ID
    mixed_tg_doc = {
        **valid_unistem,
        "degree_tracks": [
            valid_unistem["degree_tracks"][0],
            {k: v for k, v in valid_unistem["degree_tracks"][1].items() if k != "track_group"},
        ],
    }
    with pytest.raises(ValueError, match=r"missing track_group on 1/2 track\(s\).*track-discipline-01"):
        parse_unistem_curriculum_map(mixed_tg_doc)

    ws = tmp_path / "ws"
    ws.mkdir()
    uni_repo = init_temp_repo(ws, "uniStemCourseSimulators", {"content/curriculum-map.json": json.dumps(valid_unistem)})
    reg = validate_registry_data(
        {
            "schema": "living-settlement-hub/registry/1",
            "repos": [
                make_repo_spec(
                    "uniStemCourseSimulators",
                    hub_port=8705,
                    zone_id="satellite_desk",
                    feed_adapter="unistem_course_simulators",
                )
            ],
        },
        workspace_dir=ws,
    )
    spec = reg.by_id["uniStemCourseSimulators"]
    live_ok = compute_repo_feed(spec, uni_repo)
    assert live_ok["errors"] == []
    assert live_ok["verified_anchors"] == anchors
    assert live_ok["data"]["track_group_counts"] == {"discipline": 1, "mission": 1}

    bad_unistem_cases: list[dict[str, Any]] = [
        # Invalid track_group value
        {
            **valid_unistem,
            "degree_tracks": [{**valid_unistem["degree_tracks"][0], "track_group": "capstone"}],
        },
        # Mixed track_group presence (one track has it, another omits it)
        mixed_tg_doc,
        # Untrimmed / non-ASCII / over-length IDs and course IDs
        {**valid_unistem, "pathways": [{"id": " pw-padded ", "course_ids": ["c-01"]}]},
        {**valid_unistem, "pathways": [{"id": "pw-\u2014bad", "course_ids": ["c-01"]}]},
        {**valid_unistem, "pathways": [{"id": "p" * 81, "course_ids": ["c-01"]}]},
        {**valid_unistem, "pathways": [{"id": "pw-01", "course_ids": ["c-\x07"]}]},
        {**valid_unistem, "pathways": [{"id": "pw-01", "course_ids": [123]}]},
        # Duplicate pathway and degree_track IDs
        {**valid_unistem, "pathways": [valid_unistem["pathways"][0], valid_unistem["pathways"][0]]},
        {
            **valid_unistem,
            "degree_tracks": [valid_unistem["degree_tracks"][0], valid_unistem["degree_tracks"][0]],
        },
        # Non-ASCII disclaimer
        {
            **valid_unistem,
            "degree_tracks": [
                {**valid_unistem["degree_tracks"][0], "non_credential_disclaimer": "Not credit \u2014 bad"}
            ],
        },
    ]
    for bad_doc in bad_unistem_cases:
        with pytest.raises(ValueError):
            parse_unistem_curriculum_map(bad_doc)
        with pytest.raises(ValueError):
            sync_companion_labs._extract_unistem({"content/curriculum-map.json": bad_doc})
        (uni_repo / "content/curriculum-map.json").write_text(json.dumps(bad_doc), encoding="utf-8")
        bad_feed = compute_repo_feed(spec, uni_repo)
        assert len(bad_feed["errors"]) >= 1
        assert bad_feed["verified_anchors"] == {}

    # 2. Every single-document shared parser directly rejects non-object roots
    for parser_fn in (
        parse_unistem_curriculum_map,
        parse_follow_me_drone_spc,
        parse_follow_me_drone_ops,
        parse_dwpm_home_fit,
        parse_dwpm_safety_hil,
        parse_dwpm_ctp_rig,
        parse_aerial_workload_audit,
        parse_aerial_workload_preflight,
        parse_bioprinting_gpu_studies_manifest,
        parse_dcm_btp_rig,
        parse_dcm_closed_loop_sim,
        parse_dcm_home_fit,
        parse_iris_wave29_receipt,
    ):
        for bad_root in (["not-an-object"], "bad", 42, None):
            with pytest.raises(ValueError, match=r"root must be a JSON object"):
                parser_fn(bad_root)


def test_milestone17_ascii_safe_and_dwpm_strict_validation(tmp_path: Path) -> None:
    from hub.companion_validators import (
        GCA_SAFETY_BOUNDARIES,
        ascii_safe,
        parse_aerial_workload_audit,
        parse_aerial_workload_preflight,
        parse_dwpm_ctp_rig,
        parse_dwpm_home_fit,
        parse_dwpm_safety_hil,
    )
    from hub.feeds import compute_repo_feed

    # 0. Exported safety-boundary constants are immutable MappingProxyType views
    with pytest.raises(TypeError):
        GCA_SAFETY_BOUNDARIES["simulation_only"] = False  # type: ignore[index]

    # 1. ascii_safe scrubs C0/DEL control bytes and rejects non-str containers
    assert ascii_safe("\x1b]52;c;abc\x07ok\x00\x7f", 64) == "?]52;c;abc?ok??"
    assert "\x1b" not in ascii_safe("esc:\x1b[31mred\x1b[0m", 64)
    assert "\x00" not in ascii_safe("nul:\x00tail", 64)
    assert ascii_safe({"nested": "container"}, 64) == ""
    assert ascii_safe(["a", "b"], 64) == ""
    assert ascii_safe(12345, 64) == ""
    assert ascii_safe("  hello\r\n\tworld  ", 64) == "hello   world"
    assert len(ascii_safe("A" * 50000, 16)) == 16

    # 2. peak_crew_review_day rejects non-str containers & scrubs ESC cleanly
    audit_base = {
        "schema": "aerial-multiday-recovery-and-16orbit-leo-audit/1",
        "construction_authorized": False,
        "controls_flight": False,
        "controls_robot": False,
        "habitability_assessed": False,
        "human_review_still_required": True,
        "physical_flight_ready": False,
        "physical_operation_authorized": False,
        "summary": {
            "software_auto_clears_unconfirmed_or_overdue": False,
            "leo_16orbit_eclipse_collisions": 0,
            "leo_16orbit_s0_downlink_count_per_day": 14,
            "day2_full_backlog_drain_minutes": 45,
            "peak_crew_review_minutes_per_day": 30,
            "total_unmitigated_collisions": 0,
            "peak_crew_review_day": {"evil": "container"},
        },
    }
    _, audit_meta_obj = parse_aerial_workload_audit(audit_base)
    assert audit_meta_obj["peak_crew_review_day"] == ""
    audit_esc = {**audit_base, "summary": {**audit_base["summary"], "peak_crew_review_day": "day-2\x1b[31m"}}
    _, audit_meta_esc = parse_aerial_workload_audit(audit_esc)
    assert "\x1b" not in audit_meta_esc["peak_crew_review_day"]

    # 3. DWPM strict live/offline checks: bad schema, empty machines, tick_resolution_ms <= 0
    sb_ok = {
        "simulation_only": True,
        "physical_operation_authorized": False,
        "manufacturing_release": False,
        "human_review_required": True,
        "veterinary_or_animal_tested": False,
    }
    hf_bad_schema = {"schema": "wrong/1", "status_boundary": sb_ok, "machines": [{"id": "d01"}], "tier_summary": {}}
    hf_empty_machines = {
        "schema": "dog-walk-potty-machines/home-fit/1",
        "status_boundary": sb_ok,
        "machines": [],
        "tier_summary": {},
    }
    hil_bad_schema = {
        "schema": "wrong/1",
        "status_boundary": sb_ok,
        "hardware_status": "unmeasured",
        "bench_measurements": [],
        "scenario_count": 5,
        "passed_count": 5,
        "tick_resolution_ms": 1,
    }
    hil_zero_tick = {**hil_bad_schema, "schema": "dog-walk-potty-machines/safety-hil/1", "tick_resolution_ms": 0}
    ctp_bad_schema = {
        "schema": "wrong/1",
        "status_boundary": sb_ok,
        "hardware_status": "unmeasured",
        "simulation_rehearsal_only": True,
        "fixtures": [],
        "ctp_protocol_matrix": [],
    }
    with pytest.raises(ValueError, match="unexpected home-fit schema"):
        parse_dwpm_home_fit(hf_bad_schema)
    with pytest.raises(ValueError, match="non-empty machines"):
        parse_dwpm_home_fit(hf_empty_machines)
    with pytest.raises(ValueError, match="unexpected safety-hil schema"):
        parse_dwpm_safety_hil(hil_bad_schema)
    with pytest.raises(ValueError, match="tick_resolution_ms must be > 0"):
        parse_dwpm_safety_hil(hil_zero_tick)
    with pytest.raises(ValueError, match="unexpected ctp-test-rig schema"):
        parse_dwpm_ctp_rig(ctp_bad_schema)

    ws = tmp_path / "ws"
    ws.mkdir()
    dwpm_repo = init_temp_repo(
        ws,
        "dog-walk-potty-machines",
        {
            "machines/home-fit-summary.json": json.dumps(hf_empty_machines),
            "machines/safety-hil-report.json": json.dumps(hil_zero_tick),
            "machines/ctp-test-rig-summary.json": json.dumps(ctp_bad_schema),
        },
    )
    reg = validate_registry_data(
        {
            "schema": "living-settlement-hub/registry/1",
            "repos": [
                make_repo_spec(
                    "dog-walk-potty-machines",
                    hub_port=8716,
                    zone_id="animal_pen",
                    feed_adapter="dog_walk_potty_machines",
                )
            ],
        },
        workspace_dir=ws,
    )
    feed = compute_repo_feed(reg.by_id["dog-walk-potty-machines"], dwpm_repo)
    assert len(feed["errors"]) >= 3
    assert feed["verified_anchors"] == {}

    # 4. parse_dwpm_home_fit filters non-str/blank machine_ids and non-str tier_summary keys/items cleanly
    hf_mixed = {
        "schema": "dog-walk-potty-machines/home-fit/1",
        "status_boundary": sb_ok,
        "machines": [
            {"id": "d01\x1b[31m"},
            {"id": "   "},
            {"id": {"evil": 1}},
            {"machine_id": "d02"},
        ],
        "tier_summary": {
            "Tier A": ["d01\x1b[0m", 123, {"bad": True}],
            "Tier B": ["d02"],
            "Tier C": [],
            99: ["ignored-non-str-key"],
        },
    }
    _, hf_mixed_meta = parse_dwpm_home_fit(hf_mixed)
    assert hf_mixed_meta["machine_ids"] == ["d01?[31m", "d02"]
    assert all("\x1b" not in m for m in hf_mixed_meta["machine_ids"])
    assert hf_mixed_meta["tier_summary"]["Tier A"] == ["d01?[0m"]
    assert 99 not in hf_mixed_meta["tier_summary"]

    # 5. parse_aerial_workload_preflight falls back to "007" for missing/blank/non-str settlement and scrubs ESC
    pre_base = {
        "schema": "synthetic-aerial-settlement-preflight/2",
        "construction_authorized": False,
        "controls_flight": False,
        "controls_robot": False,
        "physical_operation_authorized": False,
        "resolves_human_gate": False,
        "site_approved": False,
        "software_auto_clears_unconfirmed_or_overdue": False,
        "unsafe_io": False,
        "valid": True,
        "synthetic": True,
        "human_review_still_required": True,
        "error_count": 0,
        "pin_count": 11,
        "pin_failures": 0,
        "checks": {"c1": "pass"},
    }
    for fallback_val in (None, "   ", {"evil": 1}):
        _, pre_meta = parse_aerial_workload_preflight({**pre_base, "settlement": fallback_val})
        assert pre_meta["settlement"] == "007"
    _, pre_esc = parse_aerial_workload_preflight({**pre_base, "settlement": "007\x1b[31m"})
    assert "\x1b" not in pre_esc["settlement"]


def test_milestone19_bioprint_gpu_studies_and_iris_wave29_validators(tmp_path: Path) -> None:
    from hub.companion_validators import (
        BIOPRINT_GPU_SAFETY_BOUNDARIES,
        IRIS_WAVE29_SAFETY_BOUNDARIES,
        parse_bioprinting_gpu_studies_manifest,
        parse_iris_wave29_receipt,
    )
    from hub.feeds import compute_repo_feed

    valid_gpu = {
        "schema": "bioprinting-workbench/gpu-studies-manifest/1",
        "synthetic_in_silico_gpu_study": True,
        "not_wet_lab_validated": True,
        "not_independently_scientifically_reviewed": True,
        "generatedAt": "2026-12-28T19:30:33Z",
        "totalBytes": 43829,
        "maxTotalBytes": 262144,
        "artifacts": [
            {
                "id": "pde-convergence-atlas",
                "file": "assets/gpu-studies/pde-convergence-atlas.json",
                "schema": "bioprinting-workbench/gpu-pde-convergence-atlas/1",
                "bytes": 28328,
                "maxBytes": 49152,
                "sha256": "a" * 64,
            },
            {
                "id": "oxygen-surrogate-weights",
                "file": "assets/gpu-studies/oxygen-surrogate-weights.json",
                "schema": "bioprinting-workbench/gpu-oxygen-surrogate/1",
                "bytes": 15501,
                "maxBytes": 102400,
                "sha256": "b" * 64,
            },
        ],
    }
    gpu_anchors, gpu_meta = parse_bioprinting_gpu_studies_manifest(valid_gpu)
    assert gpu_anchors == {
        "bioprint_gpu_study_count": 2,
        "bioprint_gpu_study_max_bytes": 262144,
        "bioprint_gpu_study_total_bytes": 43829,
    }
    assert gpu_meta["gpu_study_ids"] == ["oxygen-surrogate-weights", "pde-convergence-atlas"]
    assert BIOPRINT_GPU_SAFETY_BOUNDARIES["not_wet_lab_validated"] is True

    # Fail-closed GPU manifest mutations
    for bad_gpu in (
        {**valid_gpu, "schema": "wrong/1"},
        {**valid_gpu, "synthetic_in_silico_gpu_study": False},
        {**valid_gpu, "not_wet_lab_validated": False},
        {**valid_gpu, "not_independently_scientifically_reviewed": False},
        {**valid_gpu, "totalBytes": 262145},
        {**valid_gpu, "totalBytes": 100},
        {**valid_gpu, "artifacts": [{**valid_gpu["artifacts"][0], "sha256": "BAD"}]},
        {**valid_gpu, "artifacts": [valid_gpu["artifacts"][0], valid_gpu["artifacts"][0]]},
    ):
        with pytest.raises(ValueError):
            parse_bioprinting_gpu_studies_manifest(bad_gpu)

    valid_w29 = {
        "schema": "reversible-iris-color-change/bace-wave29-receipt/1",
        "wave": 29,
        "output_count": 4,
        "claims": {
            "candidate_promotion_allowed": False,
            "colab_allowed": False,
            "distance_contacts_are_not_hbond_validation": True,
            "docking_executed": False,
            "native_gate_cleared": False,
        },
        "flags": {
            "candidate_promotion_allowed": False,
            "colab_allowed": False,
            "docking_executed": False,
            "native_gate_cleared": False,
        },
    }
    w29_anchors, w29_meta = parse_iris_wave29_receipt(valid_w29)
    assert w29_anchors == {"iris_bace_wave29_output_count": 4}
    assert w29_meta["iris_bace_wave29_schema"] == "reversible-iris-color-change/bace-wave29-receipt/1"
    assert IRIS_WAVE29_SAFETY_BOUNDARIES["native_gate_cleared"] is False

    for bad_w29 in (
        {**valid_w29, "schema": "wrong/1"},
        {**valid_w29, "wave": 28},
        {**valid_w29, "claims": {**valid_w29["claims"], "native_gate_cleared": True}},
        {**valid_w29, "claims": {**valid_w29["claims"], "colab_allowed": True}},
        {**valid_w29, "claims": {**valid_w29["claims"], "distance_contacts_are_not_hbond_validation": False}},
        {**valid_w29, "flags": {**valid_w29["flags"], "candidate_promotion_allowed": True}},
        {**valid_w29, "flags": {**valid_w29["flags"], "colab_allowed": True}},
        {**valid_w29, "flags": {**valid_w29["flags"], "docking_executed": True}},
    ):
        with pytest.raises(ValueError):
            parse_iris_wave29_receipt(bad_w29)

    for bad_gpu_extra in (
        {**valid_gpu, "artifacts": []},
        {
            **valid_gpu,
            "artifacts": [
                {**valid_gpu["artifacts"][0], "bytes": 70000, "maxBytes": 65536},
                valid_gpu["artifacts"][1],
            ],
            "totalBytes": 130000,
        },
        {
            **valid_gpu,
            "artifacts": [
                {**valid_gpu["artifacts"][0], "sha256": "A" * 64},
                valid_gpu["artifacts"][1],
            ],
        },
    ):
        with pytest.raises(ValueError):
            parse_bioprinting_gpu_studies_manifest(bad_gpu_extra)

    # Live Hub feed integration for optional bioprinting GPU studies manifest & Iris Wave 29 receipt
    ws = tmp_path / "ws"
    ws.mkdir()
    bp_repo = init_temp_repo(
        ws,
        "bioprinting-workbench",
        {
            "examples/settlement-007/virtual-cell-exchange/bundle.json": json.dumps(
                {"schema": "bioprinting-workbench/research-exchange/1", "bundleId": "b1", "hypotheses": [{"id": "h1"}]}
            ),
            "assets/gpu-studies/manifest.json": json.dumps(valid_gpu),
        },
    )
    iris_repo = init_temp_repo(
        ws,
        "reversible-iris-color-change",
        {
            "analysis/coupled-pk-optics-run-2026-12-06/summary.json": json.dumps(
                {"scenario_count": 1, "scenarios": [{"scenario_id": "s1", "peak_delta_E00": 6.1, "crosses_clear_shift_de00_ge_5": True}]}
            ),
            "analysis/pk-optics-uncertainty-run-2026-12-06/summary.json": json.dumps(
                {"sample_count_per_regimen": 100, "ode_integration_count": 200, "evaluation_row_count": 300}
            ),
            "analysis/gate_criteria.json": json.dumps({"gates": {"g1": {}}}),
            "analysis/bace-wave29-native-recognition-audit-run-2026-12-25/receipt.json": json.dumps(valid_w29),
        },
    )
    reg = validate_registry_data(
        {
            "schema": "living-settlement-hub/registry/1",
            "repos": [
                make_repo_spec("bioprinting-workbench", hub_port=8703, zone_id="bioprinting_lab", feed_adapter="bioprinting_workbench"),
                make_repo_spec("reversible-iris-color-change", hub_port=8714, zone_id="bio_wing", feed_adapter="reversible_iris_color_change"),
            ],
        },
        workspace_dir=ws,
    )
    bp_feed = compute_repo_feed(reg.by_id["bioprinting-workbench"], bp_repo)
    assert bp_feed["errors"] == []
    assert bp_feed["verified_anchors"]["bioprint_gpu_study_count"] == 2
    assert bp_feed["data"]["not_wet_lab_validated"] is True

    iris_feed = compute_repo_feed(reg.by_id["reversible-iris-color-change"], iris_repo)
    assert iris_feed["errors"] == []
    assert iris_feed["verified_anchors"]["iris_bace_wave29_output_count"] == 4
    assert iris_feed["data"]["native_gate_cleared"] is False

    # Live feed failure modes: mutated optional manifests fail closed without emitting unsafe anchors; missing optional files leave errors == []
    (bp_repo / "assets/gpu-studies/manifest.json").write_text(
        json.dumps({**valid_gpu, "not_wet_lab_validated": False}), encoding="utf-8"
    )
    bp_bad_feed = compute_repo_feed(reg.by_id["bioprinting-workbench"], bp_repo)
    assert len(bp_bad_feed["errors"]) >= 1
    assert "bioprint_gpu_study_count" not in bp_bad_feed["verified_anchors"]
    assert "not_wet_lab_validated" not in bp_bad_feed["data"]
    (bp_repo / "assets/gpu-studies/manifest.json").unlink()
    bp_no_gpu = compute_repo_feed(reg.by_id["bioprinting-workbench"], bp_repo)
    assert bp_no_gpu["errors"] == []
    assert "bioprint_gpu_study_count" not in bp_no_gpu["verified_anchors"]

    w29_rel = "analysis/bace-wave29-native-recognition-audit-run-2026-12-25/receipt.json"
    (iris_repo / w29_rel).write_text(
        json.dumps({**valid_w29, "flags": {**valid_w29["flags"], "native_gate_cleared": True}}),
        encoding="utf-8",
    )
    iris_bad_feed = compute_repo_feed(reg.by_id["reversible-iris-color-change"], iris_repo)
    assert len(iris_bad_feed["errors"]) >= 1
    assert "iris_bace_wave29_output_count" not in iris_bad_feed["verified_anchors"]
    (iris_repo / w29_rel).unlink()
    iris_no_w29 = compute_repo_feed(reg.by_id["reversible-iris-color-change"], iris_repo)
    assert iris_no_w29["errors"] == []
    assert "iris_bace_wave29_output_count" not in iris_no_w29["verified_anchors"]


def test_milestone19_diaper_changing_machines_validator_and_live_feed(tmp_path: Path) -> None:
    from hub.companion_validators import (
        DCM_BASE_SAFETY_BOUNDARIES,
        DCM_SAFETY_BOUNDARIES,
        parse_dcm_btp_rig,
        parse_dcm_closed_loop_sim,
        parse_dcm_home_fit,
        parse_diaper_changing_machines_docs,
    )
    from hub.feeds import compute_repo_feed

    sb_ok = {
        "simulation_only": True,
        "physical_operation_authorized": False,
        "manufacturing_release": False,
        "human_review_required": True,
        "ordinary_task_benchmarks_accepted_as_proof": False,
    }
    valid_hf = {
        "schema": "diaper-changing-machines/home-fit/1",
        "status_boundary": sb_ok,
        "machines": [{"machine_id": f"m{i:02d}", "code": f"M{i:02d}"} for i in range(1, 15)],
        "track_summary": {
            "tier_a_automated_home": ["M02", "M05", "M06", "M11", "M12"],
            "tier_a_zero_electronics_home": ["M08", "M14"],
            "tier_b_conditional_home": ["M01", "M03", "M13"],
            "tier_c_not_home_class": ["M04", "M07", "M09", "M10"],
            "doorway_pass_count": 10,
            "single_person_carryable_count": 3,
            "home_stability_tested_count": 11,
        },
    }
    valid_btp = {
        "schema": "diaper-changing-machines/btp-test-rig-summary/1",
        "mujoco_version": "4.1.0",
        "status_boundary": sb_ok,
        "simulation_rehearsal_only": True,
        "hardware_status": "unmeasured",
        "mujoco_virtual_rehearsals": {
            "passed_checks": 30,
            "total_checks": 30,
            "simulation_rehearsal_only": True,
            "hardware_status": "unmeasured",
        },
        "rig_cad_summary": {
            "part_count": 76,
            "subassembly_count": 6,
            "floor_clip_count": 0,
            "interference_count": 0,
        },
    }
    valid_cl = {
        "schema": "diaper-changing-machines/closed-loop-sim-summary/1",
        "hardware_status": "unmeasured",
        "mujoco_version": "4.1.0",
        "overall_status": "pass",
        "software_safety_reliance": False,
        "bench_measurements": [],
        "status_boundary": sb_ok,
        "active_faults": {
            "fault_stuck_blower_on": {"status": "pass"},
            "fault_motor_stall": [{"status": "pass"}, {"status": "pass"}],
        },
    }

    anchors, meta = parse_diaper_changing_machines_docs(valid_hf, valid_btp, valid_cl)
    assert anchors == {
        "dcm_btp_floor_clip_count": 0,
        "dcm_btp_interference_count": 0,
        "dcm_btp_rehearsal_passed": 30,
        "dcm_btp_rehearsal_total": 30,
        "dcm_btp_rig_part_count": 76,
        "dcm_btp_rig_subassembly_count": 6,
        "dcm_carryable_count": 3,
        "dcm_closed_loop_fault_scenario_count": 3,
        "dcm_doorway_pass_count": 10,
        "dcm_machine_count": 14,
        "dcm_stability_tested_count": 11,
        "dcm_tier_a_automated_count": 5,
        "dcm_tier_a_zero_elec_count": 2,
        "dcm_tier_b_count": 3,
        "dcm_tier_c_count": 4,
    }
    assert meta["mujoco_version"] == "4.1.0"
    assert meta["overall_closed_loop_status"] == "pass"
    assert DCM_BASE_SAFETY_BOUNDARIES["ordinary_task_benchmarks_accepted_as_proof"] is False
    assert "hardware_status" not in DCM_BASE_SAFETY_BOUNDARIES
    assert DCM_SAFETY_BOUNDARIES["simulation_rehearsal_only"] is True
    assert DCM_SAFETY_BOUNDARIES["hardware_status"] == "unmeasured"

    # Fail-closed boundary mutations across all 3 parsers
    for flag, bad_val in (
        ("simulation_only", False),
        ("physical_operation_authorized", True),
        ("manufacturing_release", True),
        ("human_review_required", False),
        ("ordinary_task_benchmarks_accepted_as_proof", True),
    ):
        bad_sb = {**sb_ok, flag: bad_val}
        with pytest.raises(ValueError):
            parse_dcm_home_fit({**valid_hf, "status_boundary": bad_sb})
        with pytest.raises(ValueError):
            parse_dcm_btp_rig({**valid_btp, "status_boundary": bad_sb})
        with pytest.raises(ValueError):
            parse_dcm_closed_loop_sim({**valid_cl, "status_boundary": bad_sb})

    with pytest.raises(ValueError):
        parse_dcm_btp_rig({**valid_btp, "hardware_status": "measured"})
    with pytest.raises(ValueError):
        parse_dcm_btp_rig({**valid_btp, "simulation_rehearsal_only": False})
    with pytest.raises(ValueError):
        parse_dcm_btp_rig(
            {
                **valid_btp,
                "mujoco_virtual_rehearsals": {**valid_btp["mujoco_virtual_rehearsals"], "passed_checks": 31},
            }
        )
    with pytest.raises(ValueError):
        parse_dcm_btp_rig(
            {
                **valid_btp,
                "mujoco_virtual_rehearsals": {
                    **valid_btp["mujoco_virtual_rehearsals"],
                    "simulation_rehearsal_only": False,
                },
            }
        )
    with pytest.raises(ValueError):
        parse_dcm_btp_rig(
            {
                **valid_btp,
                "mujoco_virtual_rehearsals": {
                    **valid_btp["mujoco_virtual_rehearsals"],
                    "hardware_status": "measured",
                },
            }
        )
    with pytest.raises(ValueError):
        parse_dcm_closed_loop_sim({**valid_cl, "hardware_status": "measured"})
    with pytest.raises(ValueError):
        parse_dcm_closed_loop_sim({**valid_cl, "bench_measurements": [{"n": 1}]})
    with pytest.raises(ValueError):
        parse_dcm_closed_loop_sim({**valid_cl, "software_safety_reliance": True})
    for bad_af in ({}, {"f": []}, {"f": ["bad"]}):
        with pytest.raises(ValueError):
            parse_dcm_closed_loop_sim({**valid_cl, "active_faults": bad_af})
    # Huge crafted active_faults key must be bounded in error message (no multi-MB amplification)
    with pytest.raises(ValueError) as exc_big:
        parse_dcm_closed_loop_sim({**valid_cl, "active_faults": {"K" * 5000: None}})
    assert len(str(exc_big.value)) < 400

    # Live Hub feed parity
    ws = tmp_path / "ws"
    ws.mkdir()
    dcm_repo = init_temp_repo(
        ws,
        "diaper-changing-machines",
        {
            "machines/home-fit-summary.json": json.dumps(valid_hf),
            "machines/btp-test-rig-summary.json": json.dumps(valid_btp),
            "machines/closed-loop-sim-summary.json": json.dumps(valid_cl),
        },
    )
    reg = validate_registry_data(
        {
            "schema": "living-settlement-hub/registry/1",
            "repos": [
                make_repo_spec(
                    "diaper-changing-machines",
                    hub_port=8710,
                    zone_id="bio_wing",
                    feed_adapter="diaper_changing_machines",
                )
            ],
        },
        workspace_dir=ws,
    )
    feed = compute_repo_feed(reg.by_id["diaper-changing-machines"], dcm_repo)
    assert feed["errors"] == []
    assert feed["verified_anchors"]["dcm_machine_count"] == 14
    assert feed["verified_anchors"]["dcm_btp_rehearsal_passed"] == 30
    assert feed["verified_anchors"]["dcm_closed_loop_fault_scenario_count"] == 3
    assert feed["data"]["simulation_rehearsal_only"] is True
    assert feed["data"]["hardware_status"] == "unmeasured"

    # Fail-closed live feed parity: mutated safety boundary in BTP clears all anchors and never fabricates hardware_status='unmeasured'
    (dcm_repo / "machines/btp-test-rig-summary.json").write_text(
        json.dumps({**valid_btp, "hardware_status": "measured"}), encoding="utf-8"
    )
    bad_btp_feed = compute_repo_feed(reg.by_id["diaper-changing-machines"], dcm_repo)
    assert len(bad_btp_feed["errors"]) >= 1
    assert bad_btp_feed["verified_anchors"] == {}
    assert "hardware_status" not in bad_btp_feed["data"]
    (dcm_repo / "machines/btp-test-rig-summary.json").write_text(json.dumps(valid_btp), encoding="utf-8")

    # Missing required closed-loop-sim-summary.json must fail closed with error & zero partial anchors
    (dcm_repo / "machines/closed-loop-sim-summary.json").unlink()
    missing_cl_feed = compute_repo_feed(reg.by_id["diaper-changing-machines"], dcm_repo)
    assert any("closed-loop-sim-summary.json" in e for e in missing_cl_feed["errors"]), missing_cl_feed["errors"]
    assert missing_cl_feed["verified_anchors"] == {}
    assert "hardware_status" not in missing_cl_feed["data"]
