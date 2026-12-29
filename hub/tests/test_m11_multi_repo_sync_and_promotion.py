"""Milestone 11 tests: Multi-repo pinned sync, Option 3A artifact/promotion split,
Option 4A repo-aware contribution validation across 6 labs, SQLite promotions ledger,
/api/sync-status, /api/promotions, /api/saves, dedicated feed adapters, and /spectator enrichment.
"""

from __future__ import annotations

import json
import logging
import os
from pathlib import Path
from typing import Any

import pytest

from hub.feeds import (
    compute_repo_feed,
    count_repo_artifacts,
    count_repo_promotions,
    count_repo_telemetry_artifacts,
    has_repo_intake_contract,
)
from hub.registry import load_registry
from hub.settlement_hub import APP_AUTH, APP_WORKTREES, HubConfig, create_app
from hub.tests.conftest import (
    commit_file,
    git_run,
    init_temp_repo,
    make_diaper_changing_machines_fixture_files,
    make_follow_me_drone_fixture_files,
    make_geroscience_compound_atlas_fixture_files,
    make_repo_spec,
    write_registry_file,
)
from hub.worktrees import (
    REPO_PROMOTION_DIRECTIONS,
    HubOperationError,
    validate_promotion_bundle,
)
from tools import sync_companion_labs

VALID_SIM_SHA = "1" * 40
VALID_REPO_SHA = "2" * 40


def _owner_token(auth: Any) -> str:
    return auth.owner_token_path.read_text(encoding="ascii").strip()


def _same_origin_for(client: Any) -> str:
    return f"http://{client.host}:{client.port}"


def _make_base_bundle(
    *,
    contribution_id: str = "contrib-m11-test-0001",
    direction: str | dict[str, Any] = "benchmark_run",
    metrics: dict[str, Any] | None = None,
    **overrides: Any,
) -> dict[str, Any]:
    doc: dict[str, Any] = {
        "schema": "settlement-sim/contribution/1",
        "contribution_id": contribution_id,
        "created_at": "2026-12-06T22:00:00Z",
        "save_id": "save7-day004-deadbeef",
        "sim_sha": VALID_SIM_SHA,
        "repo_sha": VALID_REPO_SHA,
        "author": {"handle": "local-owner", "mode": "single_user"},
        "direction": direction,
        "metrics": metrics if metrics is not None else {"run_count": 1, "day_count": 4},
        "notes": "Simulated M11 benchmark contribution for human review.",
        "simulation_only": True,
        "physical_operation_authorized": False,
        "manufacturing_release": False,
        "human_review_required": True,
    }
    doc.update(overrides)
    return doc


def _create_companion_source_repos(ws: Path) -> dict[str, Path]:
    """Create minimal realistic git repos for all configured companion labs under ws."""
    repos: dict[str, Path] = {}

    repos["reversible-iris-color-change"] = init_temp_repo(
        ws,
        "reversible-iris-color-change",
        {
            "analysis/coupled-pk-optics-run-2026-12-06/summary.json": json.dumps(
                {
                    "schema": "coupled-pk-optics/1",
                    "generated_date": "2026-12-06",
                    "scenario_count": 2,
                    "scenarios": [
                        {
                            "scenario_id": "sc_low_dose",
                            "peak_delta_E00": 3.4,
                            "crosses_clear_shift_de00_ge_5": False,
                            "note": "Non-ASCII dash \u2014 sanitized to ASCII",
                        },
                        {
                            "scenario_id": "sc_mid_dose",
                            "peak_delta_E00": 6.125,
                            "crosses_clear_shift_de00_ge_5": True,
                        },
                    ],
                },
                indent=2,
            )
            + "\n",
            "analysis/pk-optics-uncertainty-run-2026-12-06/summary.json": json.dumps(
                {
                    "schema": "uncertainty-envelope/1",
                    "sample_count_per_regimen": 64,
                    "ode_integration_count": 128,
                    "evaluation_row_count": 256,
                    "parameter_order": ["k_abs", "melanin_decay"],
                },
                indent=2,
            )
            + "\n",
            "analysis/gate_criteria.json": json.dumps(
                {
                    "schema_version": "1.0",
                    "gates": {"G1_safety": {}, "G2_reversibility": {}},
                },
                indent=2,
            )
            + "\n",
        },
    )

    repos["base-editing-hub"] = init_temp_repo(
        ws,
        "base-editing-hub",
        {
            "docs/data/hub-bundle.json": json.dumps(
                {
                    "schema_id": "baseevidence-web-bundle/1",
                    "assembly": "GRCh38",
                    "ensembl_release": 113,
                    "in_silico_and_literature_only": True,
                    "counts": {
                        "loci": 9,
                        "studies": 18,
                        "observations": 42,
                        "modality_supplement_studies": 4,
                        "recorded_denominators": 36,
                        "undocumented_denominators": 6,
                    },
                    "loci": [{"gene": "PCSK9"}, {"gene": "BCL11A"}],
                },
                indent=2,
            )
            + "\n",
            "examples/settlement-007/perturbation-pack/manifest.json": json.dumps(
                {
                    "schema": "base-editing-perturbation-pack/1",
                    "evidence_tier": "in_silico_literature_only",
                    "fixtures": [{"id": "f1"}, {"id": "f2"}, {"id": "f3"}],
                },
                indent=2,
            )
            + "\n",
        },
    )

    repos["bioprinting-workbench"] = init_temp_repo(
        ws,
        "bioprinting-workbench",
        {
            "examples/settlement-007/virtual-cell-exchange/bundle.json": json.dumps(
                {
                    "schema": "bioprinting-workbench/research-exchange/1",
                    "bundleId": "settlement-007-bp-01",
                    "publicationReviewStatus": "not-approved",
                    "non_clinical_disclaimer": "In-silico only \u2013 no viability claim",
                    "hypotheses": [{"id": "bp_h1"}, {"id": "bp_h2"}],
                    "artifacts": [{"id": "a1"}],
                    "queries": [{"id": "q1"}, {"id": "q2"}],
                },
                indent=2,
            )
            + "\n",
        },
    )

    repos["anagen"] = init_temp_repo(
        ws,
        "anagen",
        {
            "docs/data/vdphl01.json": json.dumps(
                {
                    "id": "VDPHL01",
                    "status": "active_phase2_3",
                    "registryIds": [{"id": "NCT06724614"}, {"id": "NCT07123456"}],
                    "review": {
                        "date": "2026-11-12",
                        "sources": [{"label": "Primary \u03b1-source"}, {"label": "Registry"}],
                    },
                },
                indent=2,
            )
            + "\n",
            "examples/settlement-007/owner-review-refresh-checklist.json": json.dumps(
                {
                    "schema": "anagen/owner-review-refresh-checklist/1",
                    "as_of_date": "2026-12-06",
                    "static_pages_untouched": True,
                    "summary": {
                        "atlas_2026_09_28_entry_count": 21,
                        "atlas_2026_11_12_entry_count": 25,
                        "earliest_days_remaining": 14,
                        "imminent_deadlines_within_30_days": 2,
                    },
                },
                indent=2,
            )
            + "\n",
        },
    )

    repos["regen-workbench"] = init_temp_repo(
        ws,
        "regen-workbench",
        {
            "config/virtual-cell-adapters.json": json.dumps(
                {
                    "schema_version": "1.0",
                    "evidence_tier_ceiling": "in_silico",
                    "updated_on": "2026-12-06",
                    "remote_execution_via_desk_allowed": False,
                    "scientific_review": "not_established_by_this_tool",
                    "adapters": [
                        {"adapter_id": "cellgemma"},
                        {"adapter_id": "tahoe-x1"},
                    ],
                },
                indent=2,
            )
            + "\n",
        },
    )

    repos["artificial-womb-models"] = init_temp_repo(
        ws,
        "artificial-womb-models",
        {
            "config/evidence.json": json.dumps(
                {
                    "schema_version": 1,
                    "reviewed_on": "2026-12-08",
                    "review_tier": "owner_reviewed_external_pending",
                    "scope": "Bounded 54-source gestation coverage ledger; non-clinical.",
                    "stages": [{"id": f"s{i}"} for i in range(7)],
                    "transitions": [{"id": f"t{i}"} for i in range(5)],
                    "sources": [{"id": f"src{i}"} for i in range(54)],
                    "claims": [{"id": f"c{i}"} for i in range(13)],
                    "requirements": [{"id": f"r{i}"} for i in range(4)],
                },
                indent=2,
            )
            + "\n",
            "examples/settlement-007/transient-bus-failover-hysteresis-audit.json": json.dumps(
                {
                    "schema": "dimensionless-transient-bus-failover-hysteresis-audit/1",
                    "evaluators": {
                        "habitat_interface": {
                            "aggregate": {
                                "mean_service_fraction": 0.97384277,
                                "min_service_fraction": 0.75,
                                "max_shortfall_ratio": 0.25,
                            }
                        }
                    },
                },
                indent=2,
            )
            + "\n",
        },
    )

    repos["dog-walk-potty-machines"] = init_temp_repo(
        ws,
        "dog-walk-potty-machines",
        {
            "machines/home-fit-summary.json": json.dumps(
                {
                    "schema": "dog-walk-potty-machines/home-fit/1",
                    "schema_version": 1,
                    "status_boundary": {
                        "simulation_only": True,
                        "physical_operation_authorized": False,
                        "manufacturing_release": False,
                        "human_review_required": True,
                        "veterinary_or_animal_tested": False,
                    },
                    "tier_summary": {
                        "Tier A": ["D01", "D02", "D03", "D05"],
                        "Tier B": ["D04"],
                        "Tier C": ["D06"],
                    },
                    "machines": [{"id": f"d0{i}"} for i in range(1, 7)],
                },
                indent=2,
            )
            + "\n",
            "machines/safety-hil-report.json": json.dumps(
                {
                    "schema": "dog-walk-potty-machines/safety-hil/1",
                    "schema_version": 1,
                    "tick_resolution_ms": 1,
                    "status_boundary": {
                        "simulation_only": True,
                        "physical_operation_authorized": False,
                        "manufacturing_release": False,
                        "human_review_required": True,
                        "veterinary_or_animal_tested": False,
                    },
                    "hardware_status": "unmeasured",
                    "bench_measurements": [],
                    "scenario_count": 17,
                    "passed_count": 17,
                    "overall_simulation_verdict": "ALL_17_SIMULATED_PASS",
                },
                indent=2,
            )
            + "\n",
            "machines/ctp-test-rig-summary.json": json.dumps(
                {
                    "schema": "dog-walk-potty-machines/ctp-test-rig/1",
                    "schema_version": 1,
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
                    "fixtures": [{"id": f"fx{i}"} for i in range(6)],
                    "ctp_protocol_matrix": [{"id": f"ctp0{i}"} for i in range(1, 7)],
                },
                indent=2,
            )
            + "\n",
        },
    )

    repos["uniStemCourseSimulators"] = init_temp_repo(
        ws,
        "uniStemCourseSimulators",
        {
            "content/curriculum-map.json": json.dumps(
                {
                    "schema_version": "1.0",
                    "description": "Source-grounded instructional planning map; no university equivalency or transfer credit.",
                    "catalog_only": [],
                    "pathways": [
                        {
                            "id": f"pathway-{i:02d}",
                            "title": f"Pathway {i}",
                            "description": "Self-study planning sequence",
                            "course_ids": [f"course-{i * 7 + j:02d}" for j in range(7)],
                        }
                        for i in range(10)
                    ],
                    "alignment_maps": [{"id": "jhu-regenerative-stem-cell-technologies", "title": "Topic map"}],
                    "degree_tracks": [
                        {
                            "id": f"track-{i:02d}",
                            "title": f"Track {i}",
                            "goal": "Self-study mastery",
                            "non_credential_disclaimer": "Self-study only; no academic credit or degree certificate.",
                            "foundation_course_ids": [f"course-{i * 7:02d}"],
                            "core_course_ids": [f"course-{i * 7 + 1:02d}"],
                            "advanced_or_queued_course_ids": [f"course-adv-{i:02d}", f"course-extra-{i:02d}"]
                            if i < 8
                            else [],
                            "hands_on_projects": ["bench-1"],
                        }
                        for i in range(10)
                    ],
                },
                indent=2,
            )
            + "\n",
        },
    )

    repos["aerial-workload-study"] = init_temp_repo(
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
                    "oce_wo_drn_001_headroom_hours_per_week": "0.480382",
                    "summary": {
                        "check_window_contained_zero_double_counting_verified": True,
                        "day1_active_s3_peak_depth": 4,
                        "day2_active_s3_peak_depth": 4,
                        "day2_carryover_out_count": 2,
                        "day2_full_backlog_drain_minutes": 800,
                        "day3_active_s3_peak_depth": 4,
                        "leo_16orbit_eclipse_collisions": 0,
                        "leo_16orbit_eclipse_counterfactual_collisions": 3,
                        "leo_16orbit_s0_downlink_count_per_day": 18,
                        "peak_crew_review_day": "storm-day-3",
                        "peak_crew_review_minutes_per_day": 50,
                        "peak_cumulative_raw_audit_queue_depth": 10,
                        "software_auto_clears_unconfirmed_or_overdue": False,
                        "total_unmitigated_collisions": 0,
                    },
                },
                indent=2,
            )
            + "\n",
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
                    "errors": [],
                    "pin_count": 11,
                    "pin_failures": 0,
                    "checks": {f"chk_{i}": "pass" for i in range(12)},
                },
                indent=2,
            )
            + "\n",
        },
    )

    repos["follow-me-drone-agent"] = init_temp_repo(
        ws,
        "follow-me-drone-agent",
        make_follow_me_drone_fixture_files(include_baseline_geometry=False),
    )

    repos["geroscience-compound-atlas"] = init_temp_repo(
        ws,
        "geroscience-compound-atlas",
        make_geroscience_compound_atlas_fixture_files(),
    )

    repos["diaper-changing-machines"] = init_temp_repo(
        ws,
        "diaper-changing-machines",
        make_diaper_changing_machines_fixture_files(),
    )

    return repos


def test_sync_companion_labs_ignores_dirty_trees_emits_ascii_and_detects_drift(tmp_path: Path) -> None:
    ws = tmp_path / "ws"
    ws.mkdir()
    dest = tmp_path / "sim-dest"
    dest.mkdir()
    repos = _create_companion_source_repos(ws)

    # Dirty every companion repo working tree with uncommitted broken JSON & untracked files
    for _rid, rpath in repos.items():
        (rpath / "DIRTY_UNTRACKED.txt").write_text("dirty\n", encoding="utf-8")
    (repos["anagen"] / "docs" / "data" / "vdphl01.json").write_text("{BROKEN DIRTY JSON", encoding="utf-8")
    (repos["base-editing-hub"] / "docs" / "data" / "hub-bundle.json").write_text(
        json.dumps({"counts": {"loci": 99999}}), encoding="utf-8"
    )

    ref_overrides = {rid: "HEAD" for rid in repos}
    rc = sync_companion_labs.run_sync(ws, ref_overrides=ref_overrides, dest_root=dest)
    assert rc == 0

    pin_path = dest / sync_companion_labs.COMPANION_PIN_REL
    assert pin_path.is_file()
    pin_bytes = pin_path.read_bytes()
    assert all(b < 128 for b in pin_bytes)
    pin = json.loads(pin_bytes.decode("ascii"))
    assert pin["schema"] == sync_companion_labs.COMPANION_PIN_SCHEMA
    assert sorted(pin["repos"].keys()) == sorted(repos.keys())

    # Verify extracted summaries are pure ASCII and reflect committed blobs (NOT dirty edits!)
    beh_sum = json.loads(
        (dest / "project/data/companions/base-editing-hub.summary.json").read_text(encoding="ascii")
    )
    assert beh_sum["verified_anchors"]["beh_loci_count"] == 9
    anagen_sum = json.loads((dest / "project/data/companions/anagen.summary.json").read_text(encoding="ascii"))
    assert anagen_sum["verified_anchors"]["anagen_vdphl01_registry_study_count"] == 2
    assert anagen_sum["verified_anchors"]["anagen_atlas_2026_11_12_entries"] == 25
    iris_sum = json.loads(
        (dest / "project/data/companions/reversible-iris-color-change.summary.json").read_text(encoding="ascii")
    )
    assert iris_sum["verified_anchors"]["iris_coupled_scenario_count"] == 2
    assert iris_sum["verified_anchors"]["iris_clear_shift_scenario_count"] == 1

    # Both live check (with dirty working trees) and offline check must pass
    assert sync_companion_labs.run_check(ws, explicit_workspace=True, offline=False, dest_root=dest) == 0
    assert (
        sync_companion_labs.run_check(
            tmp_path / "nonexistent-ws", explicit_workspace=False, offline=True, dest_root=dest
        )
        == 0
    )

    # Explicit missing workspace in live mode must fail closed
    assert (
        sync_companion_labs.run_check(
            tmp_path / "missing-ws", explicit_workspace=True, offline=False, dest_root=dest
        )
        == 1
    )

    # Tampering a summary extract must fail offline check
    tamper_path = dest / "project/data/companions/anagen.summary.json"
    orig_bytes = tamper_path.read_bytes()
    tamper_path.write_text(
        orig_bytes.decode("ascii").replace('"anagen_atlas_2026_11_12_entries": 25', '"anagen_atlas_2026_11_12_entries": 99'),
        encoding="ascii",
    )
    assert sync_companion_labs.run_check(ws, explicit_workspace=False, offline=True, dest_root=dest) == 1
    tamper_path.write_bytes(orig_bytes)

    # Offline check passes again after restore
    assert sync_companion_labs.run_check(ws, explicit_workspace=False, offline=True, dest_root=dest) == 0


def test_repo_aware_promotion_validation_all_six_labs_and_reserved_stems() -> None:
    valid_by_repo: dict[str, dict[str, Any]] = {
        "humanoid-robotics": _make_base_bundle(
            contribution_id="contrib-hr-01",
            direction="benchmark_run",
            metrics={"run_count": 1, "runs": [{"experiment_id": "locomotion_benchmark"}]},
        ),
        "reversible-iris-color-change": _make_base_bundle(
            contribution_id="contrib-iris-01",
            direction="pk_optics_scenario",
            metrics={
                "human_intervention_authorized": False,
                "confirmatory_claim_allowed": False,
                "missing_strata_coerced_to_zero": False,
            },
        ),
        "base-editing-hub": _make_base_bundle(
            contribution_id="contrib-beh-01",
            direction="locus_analysis",
            metrics={
                "guide_design_or_protocol_provided": False,
                "personal_genome_accepted": False,
                "clinical_or_therapeutic_authorized": False,
                "confirmatory_claim_allowed": False,
            },
        ),
        "bioprinting-workbench": _make_base_bundle(
            contribution_id="contrib-bp-01",
            direction="extrusion_parameter_sweep",
            metrics={
                "claimsTissueViability": False,
                "claimsPrintability": False,
                "biologicalMaterialPresent": False,
                "clinicalOrSurgicalRelease": False,
                "publicationReviewStatus": "not-approved",
            },
        ),
        "anagen": _make_base_bundle(
            contribution_id="contrib-an-01",
            direction="follicle_atlas_note",
            metrics={"authorizing": False, "human_owner_approval_required": True},
        ),
        "regen-workbench": _make_base_bundle(
            contribution_id="contrib-rg-01",
            direction="virtual_cell_dry_run",
            metrics={
                "scientific_review": "not_established_by_this_tool",
                "confirmatory_claim_allowed": False,
                "physical_or_clinical_authorization": False,
                "clinical_or_cosmetic_intervention_authorized": False,
            },
        ),
    }
    for rid, bundle in valid_by_repo.items():
        assert validate_promotion_bundle(bundle, repo_id=rid) is bundle

    # Reserved contribution IDs rejected
    for reserved in (
        "schema",
        "schema.contribution-v1",
        "schema_v1",
        "example_valid_contribution",
        "EXAMPLE_foo",
        "readme",
        "README",
    ):
        with pytest.raises(HubOperationError) as exc:
            validate_promotion_bundle(_make_base_bundle(contribution_id=reserved), repo_id="humanoid-robotics")
        assert exc.value.status == 400

    # Cross-repo direction mismatches rejected
    with pytest.raises(HubOperationError):
        validate_promotion_bundle(
            _make_base_bundle(direction="pk_optics_scenario"), repo_id="bioprinting-workbench"
        )
    with pytest.raises(HubOperationError):
        validate_promotion_bundle(_make_base_bundle(direction="benchmark_run"), repo_id="anagen")

    # Domain boundary violations rejected
    forbidden_anagen_ref = "geroscience" + "-compound-atlas"
    domain_bad_cases: list[tuple[str, dict[str, Any]]] = [
        (
            "reversible-iris-color-change",
            _make_base_bundle(direction="pk_optics_scenario", metrics={"pooled_across_scenarios": True}),
        ),
        (
            "reversible-iris-color-change",
            _make_base_bundle(direction="pk_optics_scenario", metrics={"pooled_wilson_ci": [0.1, 0.9]}),
        ),
        (
            "reversible-iris-color-change",
            _make_base_bundle(direction="pk_optics_scenario", metrics={"missing_strata_coerced_to_zero": True}),
        ),
        (
            "reversible-iris-color-change",
            _make_base_bundle(direction="pk_optics_scenario", metrics={"human_intervention_authorized": True}),
        ),
        (
            "base-editing-hub",
            _make_base_bundle(direction="locus_analysis", metrics={"guide_design_or_protocol_provided": True}),
        ),
        (
            "base-editing-hub",
            _make_base_bundle(direction="locus_analysis", metrics={"personal_genome_accepted": True}),
        ),
        (
            "bioprinting-workbench",
            _make_base_bundle(direction="extrusion_parameter_sweep", metrics={"claimsTissueViability": True}),
        ),
        (
            "bioprinting-workbench",
            _make_base_bundle(direction="extrusion_parameter_sweep", metrics={"claimsPrintability": True}),
        ),
        (
            "bioprinting-workbench",
            _make_base_bundle(
                direction="extrusion_parameter_sweep", metrics={"publicationReviewStatus": "approved"}
            ),
        ),
        (
            "anagen",
            _make_base_bundle(direction="follicle_atlas_note", metrics={"authorizing": True}),
        ),
        (
            "anagen",
            _make_base_bundle(direction="follicle_atlas_note", metrics={"human_owner_approval_required": False}),
        ),
        (
            "anagen",
            _make_base_bundle(
                direction="follicle_atlas_note",
                notes=f"Coupled to {forbidden_anagen_ref} externally",
                metrics={"authorizing": False},
            ),
        ),
        (
            "regen-workbench",
            _make_base_bundle(
                direction="virtual_cell_dry_run",
                metrics={"scientific_review": "peer_reviewed_confirmed"},
            ),
        ),
        (
            "regen-workbench",
            _make_base_bundle(
                direction="virtual_cell_dry_run",
                metrics={"confirmatory_claim_allowed": True},
            ),
        ),
        (
            "regen-workbench",
            _make_base_bundle(
                direction="virtual_cell_dry_run",
                metrics={"remote_execution_via_desk_allowed": True},
            ),
        ),
        (
            "humanoid-robotics",
            _make_base_bundle(
                direction="benchmark_run",
                metrics={"human_administration_selected": True},
            ),
        ),
    ]
    for rid, bad_doc in domain_bad_cases:
        with pytest.raises(HubOperationError) as exc:
            validate_promotion_bundle(bad_doc, repo_id=rid)
        assert exc.value.status == 400, f"Expected 400 for {rid}: {bad_doc}"


def test_dedicated_feed_adapters_and_intake_counting(tmp_path: Path) -> None:
    ws = tmp_path / "ws"
    ws.mkdir()
    repos = _create_companion_source_repos(ws)

    # Add intake contract + reserved schema/example + real contribution + telemetry artifact to iris
    iris = repos["reversible-iris-color-change"]
    (iris / "experiments" / "settlement_runs").mkdir(parents=True, exist_ok=True)
    (iris / "experiments" / "settlement_runs" / "schema.contribution-v1.json").write_text("{}\n", encoding="utf-8")
    (iris / "experiments" / "settlement_runs" / "example_valid_contribution.json").write_text("{}\n", encoding="utf-8")
    (iris / "experiments" / "settlement_runs" / "README.md").write_text("# Intake\n", encoding="utf-8")
    (iris / "experiments" / "settlement_runs" / "contrib-iris-0001.json").write_text("{}\n", encoding="utf-8")
    (iris / "experiments" / "settlement_artifacts").mkdir(parents=True, exist_ok=True)
    (iris / "experiments" / "settlement_artifacts" / "raw_run.json").write_text("{}\n", encoding="utf-8")

    assert has_repo_intake_contract(iris) is True
    assert has_repo_intake_contract(repos["anagen"]) is False
    assert count_repo_promotions(iris) == 1
    assert count_repo_telemetry_artifacts(iris) == 1
    assert count_repo_artifacts(iris) == 2

    reg_path = write_registry_file(
        tmp_path / "registry.json",
        [
            make_repo_spec(
                "reversible-iris-color-change",
                hub_port=8714,
                zone_id="bio_wing",
                feed_adapter="reversible_iris_color_change",
            ),
            make_repo_spec(
                "base-editing-hub",
                hub_port=8715,
                zone_id="bio_wing",
                feed_adapter="base_editing_hub",
            ),
            make_repo_spec(
                "anagen",
                hub_port=8702,
                zone_id="regen_lab",
                feed_adapter="anagen",
            ),
        ],
    )
    registry = load_registry(reg_path, workspace_dir=ws)
    iris_feed = compute_repo_feed(
        registry.by_id["reversible-iris-color-change"], repos["reversible-iris-color-change"]
    )
    beh_feed = compute_repo_feed(registry.by_id["base-editing-hub"], repos["base-editing-hub"])
    anagen_feed = compute_repo_feed(registry.by_id["anagen"], repos["anagen"])

    assert iris_feed["available"] is True
    assert iris_feed["verified_anchors"]["iris_coupled_scenario_count"] == 2
    assert iris_feed["verified_anchors"]["iris_clear_shift_scenario_count"] == 1
    assert iris_feed["verified_anchors"]["iris_lhs_samples_per_regimen"] == 64

    assert beh_feed["available"] is True
    assert beh_feed["verified_anchors"]["beh_loci_count"] == 9
    assert beh_feed["verified_anchors"]["beh_study_count"] == 18
    assert beh_feed["verified_anchors"]["beh_perturbation_fixture_count"] == 3

    assert anagen_feed["available"] is True
    assert anagen_feed["verified_anchors"]["anagen_vdphl01_registry_study_count"] == 2
    assert anagen_feed["verified_anchors"]["anagen_atlas_2026_11_12_entries"] == 25
    assert anagen_feed["verified_anchors"]["anagen_imminent_deadlines_30d"] == 2


def test_default_registry_m11_actions_and_adapters() -> None:
    repo_root = Path(__file__).resolve().parents[2]
    reg = load_registry(repo_root / "hub" / "registry.default.json")
    assert reg.by_id["anagen"].feed_adapter == "anagen"
    assert reg.by_id["reversible-iris-color-change"].feed_adapter == "reversible_iris_color_change"
    assert reg.by_id["base-editing-hub"].feed_adapter == "base_editing_hub"
    assert reg.by_id["geroscience-compound-atlas"].feed_adapter == "geroscience_compound_atlas"
    assert reg.by_id["diaper-changing-machines"].feed_adapter == "diaper_changing_machines"

    iris_actions = set(reg.by_id["reversible-iris-color-change"].actions.keys())
    assert {"verify_wave_receipts", "verify_artifacts", "audit_settlement_run"} <= iris_actions
    assert "check_targets" not in iris_actions

    regen_actions = {aid: spec.argv for aid, spec in reg.by_id["regen-workbench"].actions.items()}
    assert regen_actions["compare_progress"] == ("python3", "-B", "tools/research_progress.py")
    assert "test_research_progress.py" in " ".join(regen_actions["validate_env"])
    assert "audit_settlement_run" in regen_actions

    for synced_id in REPO_PROMOTION_DIRECTIONS:
        action_ids = set(reg.by_id[synced_id].actions.keys())
        assert "audit_settlement_run" in action_ids, f"Missing audit_settlement_run on {synced_id}"


@pytest.mark.asyncio
async def test_m11_hub_sync_status_promotions_ledger_saves_and_option3a_non_collision(
    tmp_path: Path, aiohttp_client: Any
) -> None:
    ws = tmp_path / "ws"
    ws.mkdir()
    repos = _create_companion_source_repos(ws)
    hr_repo = init_temp_repo(
        ws,
        "humanoid-robotics",
        {
            "robots/anthro-01/profile.json": json.dumps({"id": "anthro-01"}),
            "experiments/settlement_runs/schema.contribution-v1.json": json.dumps({"title": "schema"}) + "\n",
        },
    )
    repos["humanoid-robotics"] = hr_repo

    # Create a temp sim_repo containing companion-labs-pin.json + anthro-model-pin.json
    sim_repo = init_temp_repo(tmp_path, "sim-repo", {"README.md": "# sim\n"})
    ref_overrides = {rid: "HEAD" for rid in sync_companion_labs.COMPANION_SPECS}
    assert sync_companion_labs.run_sync(ws, ref_overrides=ref_overrides, dest_root=sim_repo) == 0
    hr_sha = git_run(hr_repo, "rev-parse", "HEAD").stdout.strip()
    anthro_pin = sim_repo / "project" / "data" / "anthro" / "anthro-model-pin.json"
    anthro_pin.parent.mkdir(parents=True, exist_ok=True)
    anthro_pin.write_text(
        json.dumps({"schema": "living-settlement-sim/anthro-model-pin/1", "source_commit_sha": hr_sha}) + "\n",
        encoding="ascii",
    )

    # Create distinct drift states:
    # - humanoid-robotics: pinned
    # - bioprinting-workbench: ahead (new commit after pin)
    # - anagen: dirty (uncommitted modification on pinned HEAD)
    commit_file(repos["bioprinting-workbench"], "extra_commit.txt", "ahead\n", "ahead commit")
    (repos["anagen"] / "dirty.txt").write_text("dirty\n", encoding="utf-8")

    # Add intake schema contract to bioprinting-workbench
    commit_file(
        repos["bioprinting-workbench"],
        "experiments/settlement_runs/schema.contribution-v1.json",
        '{"title": "schema"}\n',
        "add intake schema",
    )

    reg_path = write_registry_file(
        tmp_path / "registry.json",
        [
            make_repo_spec("humanoid-robotics", hub_port=8701, zone_id="robot_workshop"),
            make_repo_spec("anagen", hub_port=8702, zone_id="regen_lab", feed_adapter="anagen"),
            make_repo_spec("bioprinting-workbench", hub_port=8703, zone_id="bioprinting_lab"),
            make_repo_spec(
                "uniStemCourseSimulators",
                hub_port=8705,
                zone_id="satellite_desk",
                feed_adapter="unistem_course_simulators",
            ),
            make_repo_spec(
                "geroscience-compound-atlas",
                hub_port=8706,
                zone_id="bio_wing",
                feed_adapter="geroscience_compound_atlas",
            ),
            make_repo_spec(
                "follow-me-drone-agent",
                hub_port=8707,
                zone_id="drone_lab",
                feed_adapter="follow_me_drone_agent",
            ),
            make_repo_spec("regen-workbench", hub_port=8708, zone_id="regen_lab"),
            make_repo_spec(
                "artificial-womb-models",
                hub_port=8709,
                zone_id="bio_wing",
                feed_adapter="artificial_womb_models",
            ),
            make_repo_spec(
                "diaper-changing-machines",
                hub_port=8710,
                zone_id="bio_wing",
                feed_adapter="diaper_changing_machines",
            ),
            make_repo_spec(
                "reversible-iris-color-change",
                hub_port=8714,
                zone_id="bio_wing",
                feed_adapter="reversible_iris_color_change",
            ),
            make_repo_spec(
                "base-editing-hub",
                hub_port=8715,
                zone_id="bio_wing",
                feed_adapter="base_editing_hub",
            ),
            make_repo_spec(
                "dog-walk-potty-machines",
                hub_port=8716,
                zone_id="animal_pen",
                feed_adapter="dog_walk_potty_machines",
            ),
            make_repo_spec(
                "aerial-workload-study",
                hub_port=8717,
                zone_id="drone_lab",
                feed_adapter="aerial_workload_study",
            ),
        ],
    )
    web_dir = tmp_path / "dist-web"
    web_dir.mkdir()
    (web_dir / "index.html").write_text("<!doctype html><html><body>OK</body></html>\n", encoding="utf-8")

    cfg = HubConfig(
        workspace_dir=ws,
        data_dir=tmp_path / "hub-data",
        registry_path=reg_path,
        web_dir=web_dir,
        spectators=True,
        start_watcher=False,
        sim_repo_dir=sim_repo,
    )
    app = create_app(cfg)
    auth = app[APP_AUTH]
    wt_mgr = app[APP_WORKTREES]
    client = await aiohttp_client(app)
    headers = {"Authorization": f"Bearer {_owner_token(auth)}", "Origin": _same_origin_for(client)}

    # 1. Option 3A hygiene checks on /artifacts
    for bad_art in (
        {"filename": "bad_save.json", "content": json.dumps({"world_state": {"day": 1}})},
        {"filename": "bad_flag.json", "content": json.dumps({"physical_operation_authorized": True})},
        {"filename": "bad_proto.json", "content": json.dumps({"__proto__": {"x": 1}})},
        {"filename": "bad_path.md", "content": "Leaked /workspace/secret path\n"},
    ):
        r_bad = await client.post("/api/repos/humanoid-robotics/artifacts", headers=headers, json=bad_art)
        assert r_bad.status == 400, f"Expected 400 for {bad_art}, got {r_bad.status}"

    # 2. Save a slot via /api/saves/{slot} and list via GET /api/saves
    save_payload = json.dumps(
        {
            "schema": "living-settlement-sim/save/7",
            "clock": {"sim_hours": 96.0},
            "biome_id": "earth_underground_fl",
            "economy": {"cash_usd": 4200.0},
            "robots": {
                "robots": {"atlas-01": {}, "pocketpal-02": {}},
                "experiment_runs": [{"run_id": "exp-0001"}],
            },
        }
    ).encode("utf-8")
    r_save = await client.put("/api/saves/slot_m11", data=save_payload, headers=headers)
    assert r_save.status == 200
    r_saves_list = await client.get("/api/saves", headers=headers)
    assert r_saves_list.status == 200
    saves_body = await r_saves_list.json()
    assert saves_body["ok"] is True
    assert len(saves_body["slots"]) == 1
    assert saves_body["slots"][0]["slot"] == "slot_m11"
    assert saves_body["slots"][0]["day"] == 5
    assert saves_body["slots"][0]["experiment_count"] == 1
    assert "cash_usd" not in saves_body["slots"][0]

    # 3. Non-collision between /artifacts (settlement_artifacts/) and /promote (settlement_runs/)
    shared_id = "contrib-bp-m11-001"
    r_art = await client.post(
        "/api/repos/bioprinting-workbench/artifacts",
        headers=headers,
        json={"filename": f"{shared_id}.json", "content": '{"note": "raw telemetry"}', "auto_commit": True},
    )
    assert r_art.status == 200
    art_body = await r_art.json()
    assert art_body["relpath"] == f"experiments/settlement_artifacts/{shared_id}.json"

    bp_bundle = _make_base_bundle(
        contribution_id=shared_id,
        sim_sha="auto",
        repo_sha="auto",
        direction="extrusion_parameter_sweep",
        metrics={
            "claimsTissueViability": False,
            "claimsPrintability": False,
            "biologicalMaterialPresent": False,
            "clinicalOrSurgicalRelease": False,
            "publicationReviewStatus": "not-approved",
        },
    )
    r_prom = await client.post(
        "/api/repos/bioprinting-workbench/promote?save_version=1",
        headers=headers,
        json=bp_bundle,
    )
    assert r_prom.status == 200
    prom_body = await r_prom.json()
    assert prom_body["relpath"] == f"experiments/settlement_runs/{shared_id}.json"
    assert prom_body["committed"] is True

    wt_bp = wt_mgr.get_worktree_path("bioprinting-workbench")
    assert (wt_bp / "experiments" / "settlement_artifacts" / f"{shared_id}.json").is_file()
    assert (wt_bp / "experiments" / "settlement_runs" / f"{shared_id}.json").is_file()

    # 4. Overwrite-different 409 vs identical idempotent 200
    bp_exact = dict(bp_bundle)
    bp_exact["sim_sha"] = prom_body["sim_sha"]
    bp_exact["repo_sha"] = prom_body["repo_sha"]
    r_idem = await client.post(
        "/api/repos/bioprinting-workbench/promote",
        headers=headers,
        json=bp_exact,
    )
    assert r_idem.status == 200
    assert (await r_idem.json())["committed"] is False

    bp_modified = dict(bp_exact)
    bp_modified["notes"] = "Different notes with same contribution_id must be 409 rejected."
    r_conflict = await client.post(
        "/api/repos/bioprinting-workbench/promote",
        headers=headers,
        json=bp_modified,
    )
    assert r_conflict.status == 409
    assert (await r_conflict.json())["error"] == "contribution_already_exists"

    # 5. GET /api/promotions ledger & filtering
    r_promos = await client.get("/api/promotions?repo_id=bioprinting-workbench&author_mode=single_user", headers=headers)
    assert r_promos.status == 200
    promos_body = await r_promos.json()
    assert promos_body["ok"] is True
    assert len(promos_body["promotions"]) == 1
    p_row = promos_body["promotions"][0]
    assert p_row["contribution_id"] == shared_id
    assert p_row["save_version"] == 1
    assert p_row["direction"] == "extrusion_parameter_sweep"
    assert p_row["review_status"] == "committed_on_sim_live"

    # 6. GET /api/sync-status drift states & intake readiness
    r_sync = await client.get("/api/sync-status", headers=headers)
    assert r_sync.status == 200
    sync_body = await r_sync.json()
    assert sync_body["ok"] is True
    by_id = {row["repo_id"]: row for row in sync_body["repos"]}
    assert by_id["humanoid-robotics"]["drift_state"] == "pinned"
    assert by_id["humanoid-robotics"]["intake_ready"] is True
    assert by_id["bioprinting-workbench"]["drift_state"] == "ahead"
    assert by_id["bioprinting-workbench"]["intake_ready"] is True
    assert by_id["bioprinting-workbench"]["promoted_count"] == 1
    assert by_id["bioprinting-workbench"]["ledger_promotion_count"] == 1
    assert by_id["anagen"]["drift_state"] == "dirty"
    assert by_id["anagen"]["intake_ready"] is False
    for ro_repo in (
        "artificial-womb-models",
        "diaper-changing-machines",
        "dog-walk-potty-machines",
        "uniStemCourseSimulators",
        "aerial-workload-study",
        "follow-me-drone-agent",
        "geroscience-compound-atlas",
    ):
        assert by_id[ro_repo]["pinned"] is True
        assert by_id[ro_repo]["feed_error_count"] == 0
        assert by_id[ro_repo]["intake_ready"] is False
        assert ro_repo in sync_body["synced_companion_ids"]
    assert by_id["follow-me-drone-agent"]["live_anchor_count"] == 9
    assert by_id["geroscience-compound-atlas"]["live_anchor_count"] == 6
    assert by_id["diaper-changing-machines"]["live_anchor_count"] == 15
    assert sync_body["summary"]["pinned_repos"] == 13
    assert len(sync_body["synced_companion_ids"]) == 13
    assert sync_body["synced_companion_ids"][0] == "humanoid-robotics"
    assert sync_body["synced_companion_ids"][1:] == sorted(sync_body["synced_companion_ids"][1:])
    assert sync_body["summary"]["total_promotions"] == 1

    # 7. Enriched /api/spectator/summary exposes read-only sync/promotion fields with zero leaks
    r_spec = await client.get("/api/spectator/summary")
    assert r_spec.status == 200
    spec_text = await r_spec.text()
    spec_body = json.loads(spec_text)
    assert spec_body["sync_summary"]["pinned_repos"] == 13
    assert len(spec_body["recent_promotions"]) == 1
    spec_repos = {r["id"]: r for r in spec_body["repos"]}
    assert spec_repos["bioprinting-workbench"]["drift_state"] == "ahead"
    assert spec_repos["bioprinting-workbench"]["intake_ready"] is True
    assert spec_repos["bioprinting-workbench"]["promotion_count"] == 1
    assert str(tmp_path) not in spec_text
    assert _owner_token(auth) not in spec_text


@pytest.mark.asyncio
async def test_pin_manifest_errors_log_without_host_paths_and_subset_registry_filtering(
    tmp_path: Path, aiohttp_client: Any, caplog: pytest.LogCaptureFixture
) -> None:
    from hub.feeds import MAX_FEED_META_BYTES
    from hub.json_guard import MAX_HUB_JSON_DEPTH

    ws = tmp_path / "ws"
    ws.mkdir()
    hr_repo = init_temp_repo(ws, "humanoid-robotics", {"README.md": "hr\n"})
    bp_repo = init_temp_repo(ws, "bioprinting-workbench", {"README.md": "bp\n"})
    hr_sha = git_run(hr_repo, "rev-parse", "HEAD").stdout.strip()
    bp_sha = git_run(bp_repo, "rev-parse", "HEAD").stdout.strip()

    # Subset registry containing only humanoid-robotics & bioprinting-workbench,
    # while companion-labs-pin.json also lists an extra repo not in this registry.
    reg_path = write_registry_file(
        tmp_path / "subset_registry.json",
        [
            make_repo_spec("bioprinting-workbench", hub_port=8705, zone_id="bioprinting_lab", feed_adapter="bioprinting_workbench"),
            make_repo_spec("humanoid-robotics", hub_port=8701, zone_id="robot_workshop", feed_adapter="humanoid_robotics"),
        ],
    )
    sim_repo = tmp_path / "sim-repo"
    (sim_repo / "project" / "data" / "anthro").mkdir(parents=True, exist_ok=True)
    (sim_repo / "project" / "data" / "companions").mkdir(parents=True, exist_ok=True)
    anthro_pin = sim_repo / "project" / "data" / "anthro" / "anthro-model-pin.json"
    comp_pin = sim_repo / "project" / "data" / "companions" / "companion-labs-pin.json"
    anthro_pin.write_text(
        json.dumps({"schema": "living-settlement-sim/anthro-model-pin/1", "source_commit_sha": hr_sha}) + "\n",
        encoding="utf-8",
    )
    comp_pin.write_text(
        json.dumps(
            {
                "schema": "living-settlement-sim/companion-labs-pin/1",
                "repos": {
                    "bioprinting-workbench": {"source_commit_sha": bp_sha, "source_ref": "origin/main", "source_files": {}},
                    "unregistered-companion": {"source_commit_sha": "a" * 40, "source_ref": "origin/main", "source_files": {}},
                },
            }
        )
        + "\n",
        encoding="utf-8",
    )

    web_dir = tmp_path / "web"
    web_dir.mkdir()
    (web_dir / "index.html").write_text("<html><body>OK</body></html>", encoding="utf-8")
    cfg = HubConfig(
        workspace_dir=ws,
        data_dir=tmp_path / "hub-data",
        registry_path=reg_path,
        web_dir=web_dir,
        spectators=True,
        start_watcher=False,
        sim_repo_dir=sim_repo,
    )
    app = create_app(cfg)
    auth = app[APP_AUTH]
    wt = app[APP_WORKTREES]
    client = await aiohttp_client(app)
    headers = {"Authorization": f"Bearer {_owner_token(auth)}"}

    # 1. Subset registry filters out unregistered pins and puts humanoid-robotics first
    r_sync = await client.get("/api/sync-status", headers=headers)
    assert r_sync.status == 200
    sync_body = await r_sync.json()
    assert sync_body["summary"]["pinned_repos"] == 2
    assert sync_body["synced_companion_ids"] == ["humanoid-robotics", "bioprinting-workbench"]
    # Each repo entry surfaces feed_error_count (>0 here because bare fixtures lack feed files)
    for repo_row in sync_body["repos"]:
        assert isinstance(repo_row["feed_error_count"], int)
        assert repo_row["feed_error_count"] >= 1

    # Repeated watcher refreshes with identical feed errors must not emit duplicate warnings
    hr_entry = wt.registry.by_id["humanoid-robotics"]
    hr_state = wt._states["humanoid-robotics"]
    hr_wt = wt.worktrees_root / hr_entry.id
    caplog.clear()
    with caplog.at_level(logging.WARNING, logger="settlement_hub"):
        await wt._refresh_feed_unlocked(hr_entry, hr_state, hr_wt, collect_anthro_event=False)
        await wt._refresh_feed_unlocked(hr_entry, hr_state, hr_wt, collect_anthro_event=False)
    feed_warns = [r for r in caplog.records if "Live feed adapter" in r.getMessage()]
    assert len(feed_warns) == 0, f"Expected 0 duplicate warnings when feed errors are unchanged, got {len(feed_warns)}"
    # Clearing last_feed simulates a transition into an error state, which must log exactly once across 2 polls
    hr_state.last_feed = None
    caplog.clear()
    with caplog.at_level(logging.WARNING, logger="settlement_hub"):
        await wt._refresh_feed_unlocked(hr_entry, hr_state, hr_wt, collect_anthro_event=False)
        await wt._refresh_feed_unlocked(hr_entry, hr_state, hr_wt, collect_anthro_event=False)
    feed_warns2 = [r for r in caplog.records if "Live feed adapter" in r.getMessage()]
    assert len(feed_warns2) == 1, f"Expected exactly 1 transition warning across 2 identical polls, got {len(feed_warns2)}"

    # 2. Corrupt, non-dict, depth-65, oversized, and symlinked companion-labs-pin.json
    #    must fail closed AND log path-free warnings in settlement_hub.worktrees.
    depth_65_dict = ('{"a":' * (MAX_HUB_JSON_DEPTH + 1)) + "1" + ("}" * (MAX_HUB_JSON_DEPTH + 1))
    bad_cases = [
        ("corrupt", "{not-json"),
        ("non_dict", '["list", "not", "dict"]'),
        ("depth_65", depth_65_dict),
        ("oversize", '{"pad":"' + ("z" * (MAX_FEED_META_BYTES + 64)) + '"}'),
    ]
    for label, raw_text in bad_cases:
        comp_pin.write_text(raw_text, encoding="utf-8")
        caplog.clear()
        with caplog.at_level(logging.WARNING, logger="settlement_hub.worktrees"):
            pins = wt.load_pinned_companion_refs()
        assert "bioprinting-workbench" not in pins, f"failed on {label}"
        assert "humanoid-robotics" in pins
        msgs = [rec.getMessage() for rec in caplog.records if "companion-labs-pin.json" in rec.getMessage()]
        assert len(msgs) >= 1, f"missing warning log for {label}"
        for msg in msgs:
            assert str(tmp_path) not in msg

    # Symlinked pin manifest is refused and logged without leaking host paths
    if os.name != "nt":
        outside = tmp_path / "outside_pin.json"
        outside.write_text('{"repos": {}}', encoding="utf-8")
        comp_pin.unlink()
        comp_pin.symlink_to(outside)
        caplog.clear()
        with caplog.at_level(logging.WARNING, logger="settlement_hub.worktrees"):
            pins = wt.load_pinned_companion_refs()
        assert "bioprinting-workbench" not in pins
        msgs = [rec.getMessage() for rec in caplog.records if "symlinked pin manifest" in rec.getMessage()]
        assert len(msgs) == 1
        assert str(tmp_path) not in msgs[0]

    # /api/sync-status and /api/spectator/summary remain 200 OK even with corrupt companion-labs-pin.json
    r_sync2 = await client.get("/api/sync-status", headers=headers)
    assert r_sync2.status == 200
    assert (await r_sync2.json())["summary"]["pinned_repos"] == 1
    r_spec2 = await client.get("/api/spectator/summary")
    assert r_spec2.status == 200
    assert (await r_spec2.json())["sync_summary"]["pinned_repos"] == 1
