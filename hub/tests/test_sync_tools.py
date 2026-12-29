"""Unit tests for pinned upstream sync in tools/sync_humanoid_model.py and tools/sync_portfolio_data.py."""

from __future__ import annotations

import base64
import hashlib
import json
import struct
import subprocess
from pathlib import Path
from typing import Any

import pytest

from hub.registry import DEFAULT_REGISTRY_PATH, load_registry
from hub.tests.conftest import (
    commit_file,
    git_run,
    init_temp_repo,
    make_diaper_changing_machines_fixture_files,
    make_follow_me_drone_fixture_files,
    make_geroscience_compound_atlas_fixture_files,
)
from tools import (
    integration_pulse,
    sync_anthro_showcase,
    sync_companion_labs,
    sync_humanoid_model,
    sync_portfolio_data,
)


def _sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _make_humanoid_repo_files(stage: str = "digital_concept") -> dict[str, str]:
    profile = {
        "schema": "humanoid-robotics/robot-profile/1",
        "id": "anthro-01",
        "name": "Anthro-01",
        "stage": stage,
    }
    build_manifest = {"schema": "humanoid-robotics/build-manifest/1", "stage": stage}
    rig_manifest = {"schema": "humanoid-robotics/rig-manifest/1", "bodies": []}
    smoke_policy = {"schema": "humanoid-robotics/anthro-policy/1", "quality": "smoke_untrained"}
    parity_fixture = {"schema": "humanoid-robotics/parity-fixture/1", "steps": 1}
    physics_xml = f'<mujoco model="anthro01_{stage}"><worldbody/></mujoco>\n'
    return {
        "robots/anthro-01/profile.json": json.dumps(profile, indent=2, sort_keys=True) + "\n",
        "robots/anthro-01/model/build-manifest.json": json.dumps(build_manifest, indent=2, sort_keys=True) + "\n",
        "robots/anthro-01/model/rig-manifest.json": json.dumps(rig_manifest, indent=2, sort_keys=True) + "\n",
        "robots/anthro-01/policies/smoke_untrained.json": json.dumps(smoke_policy, indent=2, sort_keys=True) + "\n",
        "robots/anthro-01/policies/smoke_untrained_parity_fixture.json": (
            json.dumps(parity_fixture, indent=2, sort_keys=True) + "\n"
        ),
        "robots/anthro-01/model/anthro01_physics.xml": physics_xml,
    }


def _make_portfolio_artifacts() -> dict[str, bytes]:
    rural_fl = {
        "repo": "rural-florida-agriculture",
        "scenario_id": "settlement-007",
        "schema": "floridafarm-multiday-storm-and-30d-nutrient-ledger/1",
        "multiday_storm_sequence_analysis": {
            "governing_day2_c_min_summary": {
                "governing_day2_c_min_kwh": 135.421655,
                "pack_140kwh_survives_all_6_cases_day2_7h": True,
            },
            "sequence_days": [
                {
                    "day_index": 1,
                    "label": "storm-day-1",
                    "outage_intervals": [15, 16, 17, 18],
                    "makeup_outage_minutes": [1140, 1320],
                },
                {
                    "day_index": 2,
                    "label": "storm-day-2",
                    "outage_intervals": [12, 13, 14, 15, 16, 17, 18],
                    "makeup_outage_minutes": None,
                },
                {
                    "day_index": 3,
                    "label": "storm-day-3",
                    "outage_intervals": [15, 16, 17, 18],
                    "makeup_outage_minutes": None,
                },
            ],
        },
        "hybrid_generator_and_water_prefill_comparison": {
            "generator_rating_kw": 25.0,
            "declared_assumption_fuel_rate_l_per_kwh": 0.30,
            "water_prefill_3day_governing_targets": {
                "zero_shed_140kwh_or_hybrid_zero_shortfall_l": 54.0,
                "zero_shed_140kwh_or_hybrid_reserve_protected_l": 94.0,
            },
            "water_tank_parameters": {
                "reserve_floor_l": 40.0,
                "tank_capacity_l": 1200.0,
            },
            "hurricane_squall_day2_sensitivity": {
                "day2_outage_solar_multiplier": 0.25,
            },
        },
    }
    drone_r3 = {
        "repo": "follow-me-drone-agent",
        "scenario_id": "settlement-007",
        "schema": "follow-me-drone-r3-spc-batch-and-lip-trade/1",
        "tag_enclosure_lip_trade_table": {
            "baseline_geometry": {
                "baseline_r2_slicer_pla_grams": 13.33,
            }
        },
    }
    oce_workshop = {
        "repo": "open-construction-equipment",
        "scenario_id": "settlement-007",
        "schema": "open-construction-equipment/workshop-campaign-energy-and-bom-rollup/1",
        "honest_two_tier_bom": {
            "tier_1_quantified_r2_drone_filament_bom": {
                "parts": [
                    {
                        "part_id": "tag_enclosure",
                        "per_print_r2_slicer": {"nominal_grams": 13.33, "estimated_seconds": 4793},
                    },
                    {
                        "part_id": "thrust_stand",
                        "per_print_r2_slicer": {"nominal_grams": 36.16, "estimated_seconds": 10564},
                    },
                    {
                        "part_id": "flex_test_bars",
                        "per_print_r2_slicer": {"nominal_grams": 7.47, "estimated_seconds": 100},
                    },
                    {
                        "part_id": "fit_gauge",
                        "per_print_r2_slicer": {"nominal_grams": 4.68, "estimated_seconds": 100},
                    },
                ]
            }
        },
        "phase3_hub_reconciliation": {
            "phase3_recurring_fab_bay_study_totals": {
                "total_allocated_fab_bay_hours_per_week": 80.652354,
            }
        },
    }
    deep_space_o2 = {
        "repo": "habitat-resource-sandbox",
        "scenario_id": "settlement-007",
        "schema": "deep-space-o2-pyrolysis-bosch-trade/1",
        "regimes": [
            {
                "regime_id": "regime_c2_co2_stoich_ceiling_83p10pct",
                "o2_recovery_pct": 83.095825,
            }
        ],
        "baseline_inputs": {
            "pure_chemical_co2_stoichiometric_ceiling_pct": 83.095825,
            "molar_rq_8dp": 0.83095825,
            "passive_290k_fluxes_w_per_m2": {
                "50K": 340.595349,
                "200K": 263.779496,
                "240K": 180.986585,
            },
        },
        "declared_assumptions": {
            "carbon_cartridge_hardware_tare_kg_per_kg_c": 0.35,
        },
    }
    transient_bus = {
        "repo": "habitat-resource-sandbox",
        "scenario_id": "settlement-007",
        "schema": "transient-bus-storage-study/1",
        "sites": [
            {
                "site_id": "moon-subsurface",
                "cases": [
                    {
                        "case_id": "fission_43kwe_n_plus_1",
                        "base_fission_kwe": 43.0,
                        "horizon_hours": 708,
                        "storage_sizing": {"nameplate_capacity_kwh": 1422.586212},
                    },
                    {
                        "case_id": "fission_43kwe_scram_48h_24h_batt",
                        "dispatch_totals": {"shortfall_ratio": 0.033898},
                    },
                ],
            },
            {
                "site_id": "mars-subsurface",
                "cases": [
                    {
                        "case_id": "fission_43kwe_n_plus_1",
                        "base_fission_kwe": 43.0,
                        "horizon_hours": 720,
                        "storage_sizing": {"nameplate_capacity_kwh": 1422.326976},
                    },
                    {
                        "case_id": "fission_43kwe_scram_48h_24h_batt",
                        "dispatch_totals": {"shortfall_ratio": 0.033333},
                    },
                ],
            },
        ],
    }
    womb_audit = {
        "repo": "artificial-womb-models",
        "scenario_id": "settlement-007",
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
    bioprint_exchange = {
        "repo": "bioprinting-workbench",
        "scenario_id": "settlement-007",
        "schema": "bioprinting-workbench/research-exchange/1",
        "hypotheses": [{"id": "h1"}, {"id": "h2"}],
    }

    regen_entries: list[dict[str, Any]] = []
    for adapter in sync_portfolio_data.PINNED_REGEN_ADAPTERS:
        for model_id in adapter["foundation_models"]:
            regen_entries.append(
                {
                    "adapter_id": adapter["id"],
                    "foundation_model_id": model_id,
                    "request_schema": adapter["request_schema"],
                    "providers": list(adapter["providers"]),
                    "loopback_http_allowed": adapter["loopback_http_allowed"],
                    "evidence_tier_ceiling": adapter["evidence_tier_ceiling"],
                    "confirmatory_claim_allowed": adapter["confirmatory_claim_allowed"],
                    "clinical_or_cosmetic_intervention_authorized": adapter[
                        "clinical_or_cosmetic_intervention_authorized"
                    ],
                }
            )
    regen_adapters = {
        "repo": "regen-workbench",
        "scenario_id": "settlement-007",
        "schema": "regen-virtual-cell-adapters/1",
        "remote_execution_via_desk_allowed": False,
        "adapters": regen_entries,
    }

    payloads = {
        "rural_fl": rural_fl,
        "drone_r3": drone_r3,
        "oce_workshop": oce_workshop,
        "deep_space_o2": deep_space_o2,
        "transient_bus": transient_bus,
        "womb_audit": womb_audit,
        "bioprint_exchange": bioprint_exchange,
        "regen_adapters": regen_adapters,
    }
    return {
        sync_portfolio_data.ARTIFACT_FILES[k]: (json.dumps(v, indent=2, sort_keys=True) + "\n").encode("utf-8")
        for k, v in payloads.items()
    }


def _build_pinned_digests(raw_by_filename: dict[str, bytes]) -> dict[str, dict[str, str]]:
    digests: dict[str, dict[str, str]] = {}
    for key, filename in sync_portfolio_data.ARTIFACT_FILES.items():
        meta = dict(sync_portfolio_data.PINNED_SOURCE_DIGESTS[key])
        meta["sha256"] = _sha256(raw_by_filename[filename])
        digests[key] = meta
    return digests


def test_sync_humanoid_model_ignores_dirty_working_tree_and_respects_ref(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    src_repo = init_temp_repo(tmp_path, "humanoid-robotics", files=_make_humanoid_repo_files("main_v1"), branch="main")
    sha_main = git_run(src_repo, "rev-parse", "HEAD").stdout.strip()

    git_run(src_repo, "checkout", "-b", "feat/pinned-branch")
    branch_files = _make_humanoid_repo_files("branch_v2")
    sha_branch = commit_file(
        src_repo,
        "robots/anthro-01/profile.json",
        branch_files["robots/anthro-01/profile.json"],
        "update profile on branch",
    )
    sha_branch = commit_file(
        src_repo,
        "robots/anthro-01/model/anthro01_physics.xml",
        branch_files["robots/anthro-01/model/anthro01_physics.xml"],
        "update xml on branch",
    )
    git_run(src_repo, "checkout", "main")

    # Dirty uncommitted modifications on disk must NEVER be read by sync_humanoid_model.py.
    (src_repo / "robots/anthro-01/profile.json").write_text('{"stage": "dirty_uncommitted"}\n', encoding="utf-8")
    (src_repo / "robots/anthro-01/model/anthro01_physics.xml").write_text("<not-mujoco/>\n", encoding="utf-8")

    dest_root = tmp_path / "dest-sim"
    dest_root.mkdir()
    monkeypatch.setattr(sync_humanoid_model, "REPO_ROOT", dest_root)

    assert sync_humanoid_model.main(["--source", str(src_repo), "--ref", "feat/pinned-branch"]) == 0

    pin_path = dest_root / sync_humanoid_model.MODEL_MANIFEST_REL
    pin = json.loads(pin_path.read_text(encoding="ascii"))
    assert pin["source_commit_sha"] == sha_branch
    assert pin["source_ref"] == "feat/pinned-branch"
    assert sorted(pin["files"].keys()) == sorted(d for d, _s in sync_humanoid_model.SYNC_FILES)

    synced_profile = json.loads((dest_root / "project/data/anthro/profile.json").read_text(encoding="ascii"))
    assert synced_profile["stage"] == "branch_v2"
    assert (dest_root / "web/anthro/anthro01_physics.xml").read_text(encoding="ascii") == branch_files[
        "robots/anthro-01/model/anthro01_physics.xml"
    ]

    # Verification passes against --ref and against pin's commit even while working tree is dirty and HEAD=main.
    assert sync_humanoid_model.main(["--check", "--source", str(src_repo), "--ref", "feat/pinned-branch"]) == 0
    assert sync_humanoid_model.main(["--check", "--source", str(src_repo), "--ref", sha_branch]) == 0
    assert sync_humanoid_model.main(["--check", "--source", str(src_repo)]) == 0
    assert sync_humanoid_model.main(["--check", "--offline"]) == 0

    # Verification against a different ref (main) must fail because source_commit_sha != sha_main.
    assert sync_humanoid_model.main(["--check", "--source", str(src_repo), "--ref", "main"]) == 1
    assert sha_main != sha_branch


def test_sync_humanoid_model_catches_byte_and_sha_drift(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    src_repo = init_temp_repo(tmp_path, "humanoid-robotics", files=_make_humanoid_repo_files("main_v1"), branch="main")
    dest_root = tmp_path / "dest-sim"
    dest_root.mkdir()
    monkeypatch.setattr(sync_humanoid_model, "REPO_ROOT", dest_root)

    assert sync_humanoid_model.main(["--source", str(src_repo)]) == 0
    assert sync_humanoid_model.main(["--check", "--source", str(src_repo)]) == 0

    profile_dest = dest_root / "project/data/anthro/profile.json"
    original_profile = profile_dest.read_bytes()
    profile_dest.write_bytes(original_profile.replace(b"main_v1", b"tamperd"))

    assert sync_humanoid_model.main(["--check", "--offline"]) == 1
    assert sync_humanoid_model.main(["--check", "--source", str(src_repo)]) == 1

    # Restore vendored file, then tamper pin SHA-256 and commit SHA.
    profile_dest.write_bytes(original_profile)
    pin_path = dest_root / sync_humanoid_model.MODEL_MANIFEST_REL
    pin = json.loads(pin_path.read_text(encoding="ascii"))
    pin["files"]["project/data/anthro/profile.json"]["sha256"] = "0" * 64
    pin_path.write_text(sync_humanoid_model.render_json(pin), encoding="ascii")
    assert sync_humanoid_model.main(["--check", "--offline"]) == 1

    pin["files"]["project/data/anthro/profile.json"]["sha256"] = _sha256(original_profile)
    pin["source_commit_sha"] = "0" * 40
    pin_path.write_text(sync_humanoid_model.render_json(pin), encoding="ascii")
    assert sync_humanoid_model.main(["--check", "--offline"]) == 1


def test_sync_humanoid_model_fails_closed_on_missing_or_non_git_source(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    src_repo = init_temp_repo(tmp_path, "humanoid-robotics", files=_make_humanoid_repo_files("main_v1"), branch="main")
    dest_root = tmp_path / "dest-sim"
    dest_root.mkdir()
    monkeypatch.setattr(sync_humanoid_model, "REPO_ROOT", dest_root)
    assert sync_humanoid_model.main(["--source", str(src_repo)]) == 0

    # Non-git directory on disk must NEVER be used as fallback for sync or explicit --source check.
    non_git_dir = tmp_path / "plain-dir"
    for rel, text in _make_humanoid_repo_files("disk_only").items():
        fp = non_git_dir / rel
        fp.parent.mkdir(parents=True, exist_ok=True)
        fp.write_text(text, encoding="utf-8")

    assert sync_humanoid_model.main(["--source", str(non_git_dir)]) == 1
    assert sync_humanoid_model.main(["--check", "--source", str(non_git_dir)]) == 1
    assert sync_humanoid_model.main(["--check", "--source", str(tmp_path / "missing-repo")]) == 1

    # Missing ref in valid git repo fails closed.
    assert sync_humanoid_model.main(["--source", str(src_repo), "--ref", "refs/heads/no-such-branch"]) == 1
    assert sync_humanoid_model.main(["--check", "--source", str(src_repo), "--ref", "refs/heads/no-such-branch"]) == 1

    # Implicit DEFAULT_SOURCE_DIR absent or lacking pinned commit falls back cleanly to pinned-offline.
    monkeypatch.setattr(sync_humanoid_model, "DEFAULT_SOURCE_DIR", tmp_path / "absent-sibling")
    assert sync_humanoid_model.main(["--check"]) == 0

    # --offline with --ref is rejected by argparse.
    with pytest.raises(SystemExit):
        sync_humanoid_model.main(["--check", "--offline", "--ref", "main"])


def test_sync_portfolio_data_git_ref_ignores_dirty_working_tree(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    raw_artifacts = _make_portfolio_artifacts()
    pinned_digests = _build_pinned_digests(raw_artifacts)
    monkeypatch.setattr(sync_portfolio_data, "PINNED_SOURCE_DIGESTS", pinned_digests)
    monkeypatch.setattr(sync_portfolio_data, "CATALOG_OUT", tmp_path / "out" / "catalog.json")
    monkeypatch.setattr(sync_portfolio_data, "MANIFEST_OUT", tmp_path / "out" / "assets-manifest.json")

    repo_files = {f"bundles/s007/artifacts/{name}": data.decode("utf-8") for name, data in raw_artifacts.items()}
    bundle_repo = init_temp_repo(tmp_path, "portfolio-repo", files={"README.md": "# empty\n"}, branch="main")
    git_run(bundle_repo, "checkout", "-b", "pinned-v1")
    for rel, text in repo_files.items():
        fp = bundle_repo / rel
        fp.parent.mkdir(parents=True, exist_ok=True)
        fp.write_text(text, encoding="utf-8")
    git_run(bundle_repo, "add", ".")
    git_run(bundle_repo, "commit", "-m", "add pinned portfolio artifacts")
    pinned_sha = git_run(bundle_repo, "rev-parse", "HEAD").stdout.strip()

    # Switch back to main and write dirty corrupt files at bundles/s007/artifacts/.
    git_run(bundle_repo, "checkout", "main")
    dirty_dir = bundle_repo / "bundles/s007/artifacts"
    dirty_dir.mkdir(parents=True, exist_ok=True)
    for name in raw_artifacts:
        (dirty_dir / name).write_text("{corrupt-dirty-working-tree", encoding="utf-8")

    subdir_bundle = bundle_repo / "bundles/s007"
    assert sync_portfolio_data.main(["emit", "--bundle-dir", str(subdir_bundle), "--ref", "pinned-v1"]) == 0
    assert (
        sync_portfolio_data.main(["--check", "--bundle-dir", str(subdir_bundle), "--ref", "pinned-v1"]) == 0
    )
    assert sync_portfolio_data.main(["--check", "--bundle-dir", str(subdir_bundle), "--ref", pinned_sha]) == 0

    # When HEAD points to main (which lacks valid artifacts) and --ref is omitted, default HEAD fails closed.
    assert sync_portfolio_data.main(["--check", "--bundle-dir", str(subdir_bundle)]) == 1

    # When HEAD points to pinned-v1 and working tree is dirty, default HEAD reads committed git objects and passes.
    git_run(bundle_repo, "checkout", "-f", "pinned-v1")
    for name in raw_artifacts:
        (dirty_dir / name).write_text('{"corrupt": true}\n', encoding="utf-8")
    assert sync_portfolio_data.main(["--check", "--bundle-dir", str(subdir_bundle)]) == 0


def test_sync_portfolio_data_refuses_ref_on_static_dir_and_enforces_digests(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    raw_artifacts = _make_portfolio_artifacts()
    monkeypatch.setattr(sync_portfolio_data, "CATALOG_OUT", tmp_path / "out" / "catalog.json")
    monkeypatch.setattr(sync_portfolio_data, "MANIFEST_OUT", tmp_path / "out" / "assets-manifest.json")

    static_dir = tmp_path / "portfolio-settlement-007-2026-12-02"
    artifacts_dir = static_dir / "artifacts"
    artifacts_dir.mkdir(parents=True)
    for name, data in raw_artifacts.items():
        (artifacts_dir / name).write_bytes(data)

    # Without matching PINNED_SOURCE_DIGESTS, static bundle verification must fail closed.
    assert sync_portfolio_data.main(["--check", "--bundle-dir", str(static_dir)]) == 1

    # Even with valid SHA-256 digests, passing --ref against a non-git static dir must be refused.
    pinned_digests = _build_pinned_digests(raw_artifacts)
    monkeypatch.setattr(sync_portfolio_data, "PINNED_SOURCE_DIGESTS", pinned_digests)
    assert sync_portfolio_data.main(["--check", "--bundle-dir", str(static_dir), "--ref", "main"]) == 1

    # Valid static dir without --ref emits and passes check.
    assert sync_portfolio_data.main(["emit", "--bundle-dir", str(static_dir)]) == 0
    assert sync_portfolio_data.main(["--check", "--bundle-dir", str(static_dir)]) == 0

    # Mutating a single artifact in static dir breaks PINNED_SOURCE_DIGESTS check.
    (artifacts_dir / "bioprinting-virtual-cell-exchange-bundle.json").write_text(
        '{"repo": "bioprinting-workbench", "hypotheses": []}\n', encoding="utf-8"
    )
    assert sync_portfolio_data.main(["--check", "--bundle-dir", str(static_dir)]) == 1

    # --offline with --ref is rejected by argparse.
    with pytest.raises(SystemExit):
        sync_portfolio_data.main(["--check", "--offline", "--ref", "main"])


def _create_bare_companion_remotes(tmp_path: Path, *, include_iris_stress: bool = False) -> tuple[Path, dict[str, Path]]:
    """Create work repos + bare `<repo>.git` remotes matching COMPANION_SPECS default branches."""
    work_root = tmp_path / "work-origins"
    work_root.mkdir()
    remotes_dir = tmp_path / "bare-remotes"
    remotes_dir.mkdir()
    work_repos: dict[str, Path] = {}

    iris_files: dict[str, str] = {
        "analysis/coupled-pk-optics-run-2026-12-06/summary.json": json.dumps(
            {
                "schema": "reversible-iris-color-change/coupled-pk-optics/1",
                "generated_date": "2026-12-06",
                "scenario_count": 2,
                "scenarios": [
                    {
                        "scenario_id": "sc_low_dose",
                        "peak_delta_E00": 3.4,
                        "crosses_clear_shift_de00_ge_5": False,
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
                "schema": "reversible-iris-color-change/pk-optics-uncertainty/1",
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
                "schema_version": "1.1",
                "gates": {"G1_safety": {}, "G2_reversibility": {}},
            },
            indent=2,
        )
        + "\n",
    }
    if include_iris_stress:
        iris_files[sync_companion_labs.IRIS_STRESS_SUMMARY_REL] = (
            json.dumps(
                {
                    "schema": "reversible-iris-color-change/structural-regimen-stress/1",
                    "pulsed_dosing_row_count": 40,
                    "recycling_q_row_count": 40,
                    "optical_pathway_row_count": 36,
                },
                indent=2,
            )
            + "\n"
        )
    work_repos["reversible-iris-color-change"] = init_temp_repo(
        work_root, "reversible-iris-color-change", iris_files, branch="main"
    )

    work_repos["base-editing-hub"] = init_temp_repo(
        work_root,
        "base-editing-hub",
        {
            "docs/data/hub-bundle.json": json.dumps(
                {
                    "schema_id": "baseevidence-web-bundle/1",
                    "assembly": "GRCh38 + IRGSP-1.0",
                    "ensembl_release": 116,
                    "in_silico_and_literature_only": True,
                    "counts": {
                        "loci": 26,
                        "studies": 23,
                        "observations": 54,
                        "modality_supplement_studies": 13,
                        "recorded_denominators": 27,
                        "undocumented_denominators": 27,
                    },
                    "loci": [
                        {"gene": "PCSK9"},
                        {"gene": "OCA2"},
                        {"gene": "OCA2"},
                        {"gene": "OsALS"},
                        {"gene": "BCL11A"},
                    ],
                },
                indent=2,
            )
            + "\n",
            "examples/settlement-007/perturbation-pack/manifest.json": json.dumps(
                {
                    "schema": "baseevidence-perturbation-request-pack/1",
                    "evidence_tier": "in_silico_or_synthetic_only",
                    "fixtures": [{"id": "f1"}, {"id": "f2"}],
                },
                indent=2,
            )
            + "\n",
        },
        branch="main",
    )

    work_repos["bioprinting-workbench"] = init_temp_repo(
        work_root,
        "bioprinting-workbench",
        {
            "examples/settlement-007/virtual-cell-exchange/bundle.json": json.dumps(
                {
                    "schema": "bioprinting-workbench/research-exchange/1",
                    "bundleId": "settlement-007-bp-01",
                    "publicationReviewStatus": "not-approved",
                    "hypotheses": [{"id": "bp_h1"}, {"id": "bp_h2"}],
                    "artifacts": [{"id": "a1"}],
                    "queries": [{"id": "q1"}],
                },
                indent=2,
            )
            + "\n",
        },
        branch="main",
    )

    work_repos["anagen"] = init_temp_repo(
        work_root,
        "anagen",
        {
            "docs/data/vdphl01.json": json.dumps(
                {
                    "id": "VDPHL01",
                    "status": "active_phase2_3",
                    "registryIds": [{"id": "NCT06724614"}],
                    "review": {"date": "2026-11-12", "sources": [{"label": "Registry"}]},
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
                        "atlas_2026_11_12_entry_count": 18,
                        "earliest_days_remaining": 25,
                        "imminent_deadlines_within_30_days": 2,
                    },
                },
                indent=2,
            )
            + "\n",
        },
        branch="main",
    )

    work_repos["regen-workbench"] = init_temp_repo(
        work_root,
        "regen-workbench",
        {
            "config/virtual-cell-adapters.json": json.dumps(
                {
                    "schema_version": "1.0",
                    "evidence_tier_ceiling": "in_silico",
                    "updated_on": "2026-12-06",
                    "remote_execution_via_desk_allowed": False,
                    "scientific_review": "not_established_by_this_tool",
                    "adapters": [{"adapter_id": "cellgemma"}, {"adapter_id": "tahoe-x1"}],
                },
                indent=2,
            )
            + "\n",
        },
        branch="agy/settlement-007",
    )

    work_repos["artificial-womb-models"] = init_temp_repo(
        work_root,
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
        branch="main",
    )

    work_repos["dog-walk-potty-machines"] = init_temp_repo(
        work_root,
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
        branch="main",
    )

    work_repos["uniStemCourseSimulators"] = init_temp_repo(
        work_root,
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
        branch="main",
    )

    work_repos["aerial-workload-study"] = init_temp_repo(
        work_root,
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
        branch="main",
    )

    work_repos["follow-me-drone-agent"] = init_temp_repo(
        work_root,
        "follow-me-drone-agent",
        make_follow_me_drone_fixture_files(include_baseline_geometry=False),
        branch="main",
    )

    work_repos["geroscience-compound-atlas"] = init_temp_repo(
        work_root,
        "geroscience-compound-atlas",
        make_geroscience_compound_atlas_fixture_files(),
        branch="main",
    )

    work_repos["diaper-changing-machines"] = init_temp_repo(
        work_root,
        "diaper-changing-machines",
        make_diaper_changing_machines_fixture_files(),
        branch="main",
    )

    for rid, wpath in work_repos.items():
        bare_path = remotes_dir / f"{rid}.git"
        subprocess.run(["git", "clone", "--bare", str(wpath), str(bare_path)], check=True, capture_output=True)
        git_run(wpath, "remote", "add", "origin", str(bare_path))

    return remotes_dir, work_repos


def test_sync_companion_labs_remote_zero_touch_oca2_dedup_and_optional_iris_stress(tmp_path: Path) -> None:
    remotes_dir, work_repos = _create_bare_companion_remotes(tmp_path, include_iris_stress=False)
    absent_ws = tmp_path / "nonexistent-sibling-workspace"
    dest = tmp_path / "sim-dest"
    dest.mkdir()

    # Step 1: Remote sync when iris optional Wave 6 stress file is absent (3-file backwards compatibility).
    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
        )
        == 0
    )
    assert not absent_ws.exists(), "--remote must never create or access workspace_dir"
    assert sync_companion_labs.run_check(absent_ws, explicit_workspace=False, offline=True, dest_root=dest) == 0

    beh_sum = json.loads((dest / "project/data/companions/base-editing-hub.summary.json").read_text(encoding="ascii"))
    assert beh_sum["domain_summary"]["sample_loci"].count("OCA2") == 1
    assert beh_sum["domain_summary"]["sample_loci"] == ["BCL11A", "OCA2", "OsALS", "PCSK9"]

    iris_sum_v1 = json.loads(
        (dest / "project/data/companions/reversible-iris-color-change.summary.json").read_text(encoding="ascii")
    )
    assert len(iris_sum_v1["source_files"]) == 3
    assert "iris_stress_pulsed_rows" not in iris_sum_v1["verified_anchors"]
    assert "iris_stress_schema" not in iris_sum_v1["domain_summary"]

    # Step 2: Commit optional Wave 6 stress summary + annotated tag to iris work repo and push to bare remote.
    iris_work = work_repos["reversible-iris-color-change"]
    stress_sha = commit_file(
        iris_work,
        sync_companion_labs.IRIS_STRESS_SUMMARY_REL,
        json.dumps(
            {
                "schema": "reversible-iris-color-change/structural-regimen-stress/1",
                "pulsed_dosing_row_count": 40,
                "recycling_q_row_count": 40,
                "optical_pathway_row_count": 36,
            },
            indent=2,
        )
        + "\n",
        "add wave 6 stress summary",
    )
    git_run(iris_work, "tag", "-a", "checkpoint/wave6-test", "-m", "wave6 checkpoint")
    git_run(iris_work, "push", "origin", "main", "--tags")

    # Sync via tag ref override and verify 4-file extraction + offline check.
    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            repo_filter=["reversible-iris-color-change"],
            ref_overrides={"reversible-iris-color-change": "checkpoint/wave6-test"},
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
        )
        == 0
    )
    assert sync_companion_labs.run_check(absent_ws, explicit_workspace=False, offline=True, dest_root=dest) == 0

    iris_sum_v2 = json.loads(
        (dest / "project/data/companions/reversible-iris-color-change.summary.json").read_text(encoding="ascii")
    )
    assert iris_sum_v2["source_commit_sha"] == stress_sha
    assert len(iris_sum_v2["source_files"]) == 4
    assert sync_companion_labs.IRIS_STRESS_SUMMARY_REL in iris_sum_v2["source_files"]
    assert iris_sum_v2["verified_anchors"]["iris_stress_pulsed_rows"] == 40
    assert iris_sum_v2["verified_anchors"]["iris_stress_recycling_rows"] == 40
    assert iris_sum_v2["verified_anchors"]["iris_stress_optical_rows"] == 36
    assert (
        iris_sum_v2["domain_summary"]["iris_stress_schema"]
        == "reversible-iris-color-change/structural-regimen-stress/1"
    )

    # Also verify syncing directly by 40-hex commit SHA over --remote.
    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            repo_filter=["reversible-iris-color-change"],
            ref_overrides={"reversible-iris-color-change": stress_sha},
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
        )
        == 0
    )

    # Step 3: Corrupt optional stress file (empty schema) must fail closed rather than silently dropping optional file.
    commit_file(
        iris_work,
        sync_companion_labs.IRIS_STRESS_SUMMARY_REL,
        json.dumps({"schema": "", "pulsed_dosing_row_count": 1}) + "\n",
        "corrupt stress summary",
    )
    git_run(iris_work, "push", "origin", "main")
    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            repo_filter=["reversible-iris-color-change"],
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
        )
        == 1
    )


def test_sync_companion_labs_ci_gate_keep_pin_on_skip_and_integration_pulse(
    tmp_path: Path, capsys: pytest.CaptureFixture[str], monkeypatch: pytest.MonkeyPatch
) -> None:
    remotes_dir, work_repos = _create_bare_companion_remotes(tmp_path, include_iris_stress=True)
    absent_ws = tmp_path / "empty-ws"
    dest = tmp_path / "sim-dest"
    dest.mkdir()

    # On an uninitialized dest with no existing pins, --keep-pin-on-skip MUST fail closed when CI is red.
    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
            require_green_ci=True,
            keep_pin_on_skip=True,
            ci_checker=lambda repo, _sha: (repo != "regen-workbench", "simulated red CI"),
        )
        == 1
    )
    assert not (dest / sync_companion_labs.COMPANION_PIN_REL).exists()

    # Initial sync with all-green CI succeeds.
    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
            require_green_ci=True,
            ci_checker=lambda _repo, _sha: (True, "all green"),
        )
        == 0
    )
    capsys.readouterr()

    pin_v1 = json.loads((dest / sync_companion_labs.COMPANION_PIN_REL).read_text(encoding="ascii"))
    old_regen_sha = pin_v1["repos"]["regen-workbench"]["source_commit_sha"]
    old_regen_summary_bytes = (dest / "project/data/companions/regen-workbench.summary.json").read_bytes()
    old_beh_sha = pin_v1["repos"]["base-editing-hub"]["source_commit_sha"]

    # Advance both base-editing-hub and regen-workbench on their bare remotes.
    beh_work = work_repos["base-editing-hub"]
    new_beh_sha = commit_file(
        beh_work,
        "examples/settlement-007/perturbation-pack/manifest.json",
        json.dumps(
            {
                "schema": "baseevidence-perturbation-request-pack/1",
                "evidence_tier": "in_silico_or_synthetic_only",
                "fixtures": [{"id": "f1"}, {"id": "f2"}, {"id": "f3"}],
            },
            indent=2,
        )
        + "\n",
        "add third perturbation fixture",
    )
    git_run(beh_work, "push", "origin", "main")

    regen_work = work_repos["regen-workbench"]
    new_regen_sha = commit_file(
        regen_work,
        "config/virtual-cell-adapters.json",
        json.dumps(
            {
                "schema_version": "1.1",
                "evidence_tier_ceiling": "in_silico",
                "updated_on": "2026-12-08",
                "remote_execution_via_desk_allowed": False,
                "scientific_review": "not_established_by_this_tool",
                "adapters": [{"adapter_id": "cellgemma"}, {"adapter_id": "tahoe-x1"}, {"adapter_id": "arc-state"}],
            },
            indent=2,
        )
        + "\n",
        "mid-refactor adapter bump",
    )
    git_run(regen_work, "push", "origin", "agy/settlement-007")
    assert new_beh_sha != old_beh_sha and new_regen_sha != old_regen_sha

    # Without --keep-pin-on-skip, red CI on regen-workbench fails closed without mutating base-editing-hub.
    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
            require_green_ci=True,
            keep_pin_on_skip=False,
            ci_checker=lambda repo, _sha: (repo != "regen-workbench", "pending/failed CI"),
        )
        == 1
    )
    pin_still_v1 = json.loads((dest / sync_companion_labs.COMPANION_PIN_REL).read_text(encoding="ascii"))
    assert pin_still_v1["repos"]["base-editing-hub"]["source_commit_sha"] == old_beh_sha
    capsys.readouterr()

    # Run integration_pulse with regen-workbench red CI: base-editing-hub advances, regen-workbench keeps old pin, 3 unchanged.
    rc, report = integration_pulse.run_pulse(
        remote_base=str(remotes_dir),
        dest_root=dest,
        ci_checker=lambda repo, _sha: (repo != "regen-workbench", "check-run failure on mid-refactor branch"),
    )
    out = capsys.readouterr().out
    assert rc == 0
    assert "SKIPPED (regen-workbench):" in out
    assert f"(kept existing pin {old_regen_sha[:12]})" in out
    assert report["ok"] is True
    assert report["offline_check_verified"] is True
    assert report["include_humanoid"] is False
    assert report["groups"]["advanced"] == ["base-editing-hub"]
    assert report["groups"]["skipped"] == ["regen-workbench"]
    assert sorted(report["groups"]["unchanged"]) == [
        "aerial-workload-study",
        "anagen",
        "artificial-womb-models",
        "bioprinting-workbench",
        "diaper-changing-machines",
        "dog-walk-potty-machines",
        "follow-me-drone-agent",
        "geroscience-compound-atlas",
        "reversible-iris-color-change",
        "uniStemCourseSimulators",
    ]

    pin_v2 = json.loads((dest / sync_companion_labs.COMPANION_PIN_REL).read_text(encoding="ascii"))
    assert pin_v2["repos"]["base-editing-hub"]["source_commit_sha"] == new_beh_sha
    assert pin_v2["repos"]["regen-workbench"]["source_commit_sha"] == old_regen_sha
    assert (dest / "project/data/companions/regen-workbench.summary.json").read_bytes() == old_regen_summary_bytes

    # Once regen-workbench CI turns green, integration_pulse advances it cleanly; --json CLI outputs pure JSON.
    monkeypatch.setattr(integration_pulse, "REPO_ROOT", dest)
    monkeypatch.setattr(sync_companion_labs, "REPO_ROOT", dest)
    capsys.readouterr()
    assert integration_pulse.main(["--remote-base", str(remotes_dir), "--no-require-green-ci", "--json"]) == 0
    cli_stdout = capsys.readouterr().out
    cli_report = json.loads(cli_stdout)
    assert cli_report["schema"] == integration_pulse.PULSE_REPORT_SCHEMA
    assert cli_report["groups"]["advanced"] == ["regen-workbench"]
    assert cli_report["repos"]["regen-workbench"]["current_commit_sha"] == new_regen_sha


def test_sync_humanoid_model_remote_ci_gate_and_keep_pin_on_skip(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    work_repo = init_temp_repo(tmp_path, "humanoid-work", files=_make_humanoid_repo_files("v1"), branch="main")
    sha_v1 = git_run(work_repo, "rev-parse", "HEAD").stdout.strip()
    bare_repo = tmp_path / "humanoid-robotics.git"
    subprocess.run(["git", "clone", "--bare", str(work_repo), str(bare_repo)], check=True, capture_output=True)
    git_run(work_repo, "remote", "add", "origin", str(bare_repo))

    dest_root = tmp_path / "dest-sim"
    dest_root.mkdir()
    absent_default_source = tmp_path / "do-not-touch-humanoid-robotics"
    monkeypatch.setattr(sync_humanoid_model, "REPO_ROOT", dest_root)
    monkeypatch.setattr(sync_humanoid_model, "DEFAULT_SOURCE_DIR", absent_default_source)

    # Empty dest + red CI with --keep-pin-on-skip must fail closed.
    assert (
        sync_humanoid_model.run_sync(
            absent_default_source,
            ref="origin/main",
            dest_root=dest_root,
            remote=True,
            remote_url=str(bare_repo),
            require_green_ci=True,
            keep_pin_on_skip=True,
            ci_checker=lambda _repo, _sha: (False, "queued"),
        )
        == 1
    )
    assert not absent_default_source.exists()

    # Green CI populates all 6 vendored Anthro-01 files from the isolated bare repo.
    assert (
        sync_humanoid_model.run_sync(
            absent_default_source,
            ref="origin/main",
            dest_root=dest_root,
            remote=True,
            remote_url=str(bare_repo),
            require_green_ci=True,
            ci_checker=lambda _repo, _sha: (True, "green"),
        )
        == 0
    )
    assert not absent_default_source.exists()
    assert sync_humanoid_model.main(["--check", "--offline"]) == 0

    # Push v2 to bare remote; red CI with --keep-pin-on-skip preserves v1 pin & files.
    v2_files = _make_humanoid_repo_files("v2")
    sha_v2 = commit_file(work_repo, "robots/anthro-01/profile.json", v2_files["robots/anthro-01/profile.json"], "v2")
    sha_v2 = commit_file(
        work_repo,
        "robots/anthro-01/model/anthro01_physics.xml",
        v2_files["robots/anthro-01/model/anthro01_physics.xml"],
        "v2 xml",
    )
    git_run(work_repo, "push", "origin", "main")
    capsys.readouterr()

    assert (
        sync_humanoid_model.run_sync(
            absent_default_source,
            ref="origin/main",
            dest_root=dest_root,
            remote=True,
            remote_url=str(bare_repo),
            require_green_ci=True,
            keep_pin_on_skip=True,
            ci_checker=lambda _repo, _sha: (False, "in_progress"),
        )
        == 0
    )
    skip_out = capsys.readouterr().out
    assert "SKIPPED (humanoid-robotics):" in skip_out
    assert f"(kept existing pin {sha_v1[:12]})" in skip_out
    pin_after_skip = json.loads((dest_root / sync_humanoid_model.MODEL_MANIFEST_REL).read_text(encoding="ascii"))
    assert pin_after_skip["source_commit_sha"] == sha_v1

    # Flipping CI to green advances to sha_v2.
    assert (
        sync_humanoid_model.run_sync(
            absent_default_source,
            ref="origin/main",
            dest_root=dest_root,
            remote=True,
            remote_url=str(bare_repo),
            require_green_ci=True,
            keep_pin_on_skip=True,
            ci_checker=lambda _repo, _sha: (True, "green"),
        )
        == 0
    )
    pin_after_green = json.loads((dest_root / sync_humanoid_model.MODEL_MANIFEST_REL).read_text(encoding="ascii"))
    assert pin_after_green["source_commit_sha"] == sha_v2
    assert not absent_default_source.exists()


def test_check_github_commit_ci_evaluates_check_run_states(monkeypatch: pytest.MonkeyPatch) -> None:
    sha = "a" * 40

    def _mock_gh(runs: list[dict[str, Any]], returncode: int = 0) -> None:
        payload = json.dumps({"total_count": len(runs), "check_runs": runs})

        def _fake_run(*_args: Any, **_kwargs: Any) -> subprocess.CompletedProcess[str]:
            return subprocess.CompletedProcess(
                args=["gh", "api"], returncode=returncode, stdout=payload, stderr="api err" if returncode else ""
            )

        monkeypatch.setattr(subprocess, "run", _fake_run)

    _mock_gh([])
    assert sync_companion_labs.check_github_commit_ci("dylanstechmann", "anagen", sha)[0] is True

    _mock_gh(
        [
            {"name": "test", "status": "completed", "conclusion": "success"},
            {"name": "deploy", "status": "completed", "conclusion": "skipped"},
            {"name": "lint", "status": "completed", "conclusion": "neutral"},
        ]
    )
    assert sync_companion_labs.check_github_commit_ci("dylanstechmann", "reversible-iris-color-change", sha)[0] is True

    for pending_state in ("queued", "in_progress"):
        _mock_gh([{"name": "verify", "status": pending_state, "conclusion": None}])
        ok, msg = sync_companion_labs.check_github_commit_ci("dylanstechmann", "base-editing-hub", sha)
        assert ok is False and "pending" in msg

    for bad_conc in ("failure", "cancelled", "timed_out", "action_required"):
        _mock_gh([{"name": "verify", "status": "completed", "conclusion": bad_conc}])
        ok, msg = sync_companion_labs.check_github_commit_ci("dylanstechmann", "regen-workbench", sha)
        assert ok is False and "not green" in msg

    _mock_gh([], returncode=1)
    assert sync_companion_labs.check_github_commit_ci("dylanstechmann", "regen-workbench", sha)[0] is False

    # Cross-workflow same job name must NOT mask a failing workflow suite.
    _mock_gh(
        [
            {"id": 101, "name": "test", "status": "completed", "conclusion": "failure", "check_suite": {"id": 1}},
            {"id": 202, "name": "test", "status": "completed", "conclusion": "success", "check_suite": {"id": 2}},
        ]
    )
    ok, msg = sync_companion_labs.check_github_commit_ci("dylanstechmann", "regen-workbench", sha)
    assert ok is False and "not green" in msg
    ok_hr, _ = sync_humanoid_model.check_github_commit_ci("dylanstechmann", "humanoid-robotics", sha)
    assert ok_hr is False

    # Within the same check_suite, an in-progress rerun supersedes a prior failure and blocks as pending;
    # once the higher-id rerun completes with success, the suite passes.
    _mock_gh(
        [
            {"id": 101, "name": "portable", "status": "completed", "conclusion": "failure", "check_suite": {"id": 9}},
            {"id": 150, "name": "portable", "status": "in_progress", "conclusion": None, "check_suite": {"id": 9}},
        ]
    )
    ok, msg = sync_companion_labs.check_github_commit_ci("dylanstechmann", "regen-workbench", sha)
    assert ok is False and "pending" in msg

    _mock_gh(
        [
            {"id": 101, "name": "portable", "status": "completed", "conclusion": "failure", "check_suite": {"id": 9}},
            {"id": 150, "name": "portable", "status": "completed", "conclusion": "success", "check_suite": {"id": 9}},
        ]
    )
    assert sync_companion_labs.check_github_commit_ci("dylanstechmann", "regen-workbench", sha)[0] is True
    assert sync_humanoid_model.check_github_commit_ci("dylanstechmann", "humanoid-robotics", sha)[0] is True

    # Fail-closed pagination guard: if total_count exceeds the max_pages window, never fail open.
    def _truncated_gh(*_args: Any, **_kwargs: Any) -> subprocess.CompletedProcess[str]:
        runs = [{"id": i, "name": f"j{i}", "status": "completed", "conclusion": "success"} for i in range(100)]
        return subprocess.CompletedProcess(
            args=["gh", "api"], returncode=0, stdout=json.dumps({"total_count": 1005, "check_runs": runs}), stderr=""
        )

    monkeypatch.setattr(subprocess, "run", _truncated_gh)
    ok_trunc, msg_trunc = sync_companion_labs.check_github_commit_ci("dylanstechmann", "regen-workbench", sha)
    assert ok_trunc is False and "truncated" in msg_trunc
    ok_hr_trunc, _ = sync_humanoid_model.check_github_commit_ci("dylanstechmann", "humanoid-robotics", sha)
    assert ok_hr_trunc is False


def test_partial_repo_sync_completeness_stale_key_pruning_and_include_humanoid_pulse(tmp_path: Path) -> None:
    remotes_dir, _work_repos = _create_bare_companion_remotes(tmp_path, include_iris_stress=True)
    hr_work = init_temp_repo(tmp_path, "hr-work", files=_make_humanoid_repo_files("pulse_v1"), branch="main")
    hr_bare = remotes_dir / "humanoid-robotics.git"
    subprocess.run(["git", "clone", "--bare", str(hr_work), str(hr_bare)], check=True, capture_output=True)

    # 1. Partial --repo sync into an empty dest must fail closed without writing an invalid 1-repo manifest.
    empty_dest = tmp_path / "empty-dest"
    empty_dest.mkdir()
    assert (
        sync_companion_labs.run_sync(
            tmp_path / "absent-ws",
            repo_filter=["reversible-iris-color-change"],
            dest_root=empty_dest,
            remote=True,
            remote_base=str(remotes_dir),
        )
        == 1
    )
    assert not (empty_dest / sync_companion_labs.COMPANION_PIN_REL).exists()

    # 2. Full pulse with --include-humanoid against local bare remotes populates all configured companions + Anthro-01.
    dest = tmp_path / "full-dest"
    dest.mkdir()
    rc, report = integration_pulse.run_pulse(
        remote_base=str(remotes_dir),
        include_humanoid=True,
        dest_root=dest,
        ci_checker=lambda _repo, _sha: (True, "green"),
    )
    assert rc == 0 and report["ok"] is True
    assert report["include_humanoid"] is True
    assert report["counts"]["total"] == 13
    assert "humanoid-robotics" in report["groups"]["advanced"]

    # 3. Stale/retired repo keys in companion-labs-pin.json are pruned during pulse rather than breaking --check.
    pin_path = dest / sync_companion_labs.COMPANION_PIN_REL
    pin_doc = json.loads(pin_path.read_text(encoding="ascii"))
    pin_doc["repos"]["retired-legacy-lab"] = {"source_repo": "retired-legacy-lab"}
    pin_path.write_text(sync_companion_labs.render_json(pin_doc), encoding="ascii")

    rc2, report2 = integration_pulse.run_pulse(
        remote_base=str(remotes_dir),
        dest_root=dest,
        ci_checker=lambda _repo, _sha: (True, "green"),
    )
    assert rc2 == 0 and report2["offline_check_verified"] is True
    cleaned_pin = json.loads(pin_path.read_text(encoding="ascii"))
    assert "retired-legacy-lab" not in cleaned_pin["repos"]

    # 4. Partial --repo sync fails closed if an unselected repo's summary file on disk is missing/corrupt.
    (dest / "project/data/companions/anagen.summary.json").write_text("{corrupt\n", encoding="ascii")
    assert (
        sync_companion_labs.run_sync(
            tmp_path / "absent-ws",
            repo_filter=["reversible-iris-color-change"],
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
        )
        == 1
    )


def test_registry_artificial_womb_models_stdlib_unittest_and_audit_inventory(tmp_path: Path) -> None:
    reg = load_registry(DEFAULT_REGISTRY_PATH)
    awm = reg.by_id["artificial-womb-models"]
    assert (
        awm.description
        == "Evidence mapping, D29 54-source Gestation Coverage Atlas, primary-source forensic audits, ovine partial-support twins, Benchmark 2A placental transport, Module 1B niche mechanics, and pure-stdlib verification fixtures."
    )
    assert set(awm.actions.keys()) == {"run_tests", "audit_inventory"}
    run_tests = awm.actions["run_tests"]
    assert run_tests.label == "Run Unittest Suite"
    assert run_tests.timeout_sec == 600
    assert run_tests.argv[:3] == ("python3", "-B", "-c")
    assert "unittest" in run_tests.argv[3]

    audit_inv = awm.actions["audit_inventory"]
    assert audit_inv.label == "Audit Evidence Inventory"
    assert audit_inv.timeout_sec == 60
    assert audit_inv.argv[:3] == ("python3", "-B", "-c")
    assert "--out" in audit_inv.argv[3]

    # Execute audit_inventory and run_tests argv subprocesses against a synthetic wombmodels tree
    # matching wombmodels.cli's required `--out` signature, verifying exit 0 and zero leftover files.
    fake_awm = tmp_path / "fake-awm"
    (fake_awm / "src" / "wombmodels").mkdir(parents=True)
    (fake_awm / "tests").mkdir(parents=True)
    (fake_awm / "src" / "wombmodels" / "__init__.py").write_text("", encoding="ascii")
    (fake_awm / "src" / "wombmodels" / "cli.py").write_text(
        "import argparse, json\n"
        "from pathlib import Path\n"
        "def main(argv=None):\n"
        "    p = argparse.ArgumentParser()\n"
        "    sub = p.add_subparsers(dest='command', required=True)\n"
        "    inv = sub.add_parser('audit-inventory')\n"
        "    inv.add_argument('--root', type=Path, default=Path('.'))\n"
        "    inv.add_argument('--out', type=Path, required=True)\n"
        "    args = p.parse_args(argv)\n"
        "    args.out.mkdir(parents=True, exist_ok=False)\n"
        "    (args.out / 'receipt.json').write_text('{}', encoding='utf-8')\n"
        "    print(json.dumps({'output': str(args.out), 'bundle_kind': 'evidence_inventory_audit'}))\n"
        "    return 0\n",
        encoding="ascii",
    )
    (fake_awm / "tests" / "test_smoke.py").write_text(
        "import unittest\n"
        "from wombmodels.cli import main\n"
        "class Smoke(unittest.TestCase):\n"
        "    def test_import(self):\n"
        "        self.assertTrue(callable(main))\n",
        encoding="ascii",
    )
    before_entries = sorted(p.relative_to(fake_awm).as_posix() for p in fake_awm.rglob("*"))

    proc_audit = subprocess.run(list(audit_inv.argv), cwd=fake_awm, capture_output=True, text=True, check=False)
    assert proc_audit.returncode == 0, proc_audit.stderr
    assert json.loads(proc_audit.stdout)["bundle_kind"] == "evidence_inventory_audit"

    proc_tests = subprocess.run(list(run_tests.argv), cwd=fake_awm, capture_output=True, text=True, check=False)
    assert proc_tests.returncode == 0, proc_tests.stderr

    after_entries = sorted(p.relative_to(fake_awm).as_posix() for p in fake_awm.rglob("*"))
    assert after_entries == before_entries


def _make_showcase_bundle_json(
    *,
    simulation_only: bool = True,
    wood_used: bool = False,
    clip_id: str = "bipedal_step_gru",
    pad_bytes: int = 0,
) -> str:
    n_frames = 3
    nq = 129
    q_vals = [0] * (n_frames * nq)
    for f in range(n_frames):
        q_vals[f * nq + 3] = 32760  # unit pelvis quat w=1
    q_b64 = base64.b64encode(struct.pack(f"<{len(q_vals)}h", *q_vals)).decode("ascii")
    p_vals = [0, 0, 1000] * n_frames
    qt_vals = [32760, 0, 0, 0] * n_frames
    p_b64 = base64.b64encode(struct.pack(f"<{len(p_vals)}h", *p_vals)).decode("ascii")
    qt_b64 = base64.b64encode(struct.pack(f"<{len(qt_vals)}h", *qt_vals)).decode("ascii")
    payload: dict[str, Any] = {
        "schema": "humanoid-robotics/anthro-showcase-clips/1",
        "simulation_only": simulation_only,
        "physical_operation_authorized": False,
        "manufacturing_release": False,
        "protective_functions_qualified": False,
        "wood_used": wood_used,
        "bioprinted_skin_used": False,
        "qpos_dim": 129,
        "clips": [
            {
                "clip_id": clip_id,
                "title": "Test Showcase Clip",
                "milestone": "M28",
                "task_family": "sports",
                "venue_tag": "sports_court",
                "controller_type": "neural_gru_zero_qp",
                "policy_relpath": None,
                "covering": "elastomer_rubber",
                "gravity_g": 1.0,
                "pelvis_weld_stand": False,
                "num_frames": n_frames,
                "duration_s": 1.5,
                "fps": 2.0,
                "qpos_dim": 129,
                "qpos_scale": 1.0 / 32760.0,
                "max_qpos_quant_err": 1.0e-5,
                "qpos_i16_b64": q_b64,
                "prop_names": ["tennis_ball"],
                "prop_pos_scale": 1.0 / 1000.0,
                "prop_quat_scale": 1.0 / 32760.0,
                "prop_pos_i16_b64": p_b64,
                "prop_quat_i16_b64": qt_b64,
                "metrics": {"passed": True},
            }
        ],
    }
    if pad_bytes > 0:
        payload["padding"] = "x" * pad_bytes
    return json.dumps(payload, indent=2, sort_keys=True, ensure_ascii=True) + "\n"


def test_sync_anthro_showcase_remote_pin_and_fail_closed_gates(tmp_path: Path) -> None:
    work_repo = init_temp_repo(
        tmp_path,
        "hr-showcase-work",
        files={sync_anthro_showcase.SHOWCASE_SRC_REL: _make_showcase_bundle_json()},
        branch="main",
    )
    bare_remote = tmp_path / "humanoid-robotics.git"
    subprocess.run(["git", "clone", "--bare", "--quiet", str(work_repo), str(bare_remote)], check=True)
    commit_sha = git_run(work_repo, "rev-parse", "HEAD").stdout.strip()

    dest = tmp_path / "dest-repo"
    rc, outcome = sync_anthro_showcase.run_sync_detailed(
        tmp_path / "missing-sibling",
        ref="main",
        dest_root=dest,
        remote=True,
        remote_url=str(bare_remote),
        require_green_ci=True,
        keep_pin_on_skip=True,
        ci_checker=lambda _repo, _sha: (True, "green"),
    )
    assert rc == 0
    assert outcome["status"] == "advanced"
    assert outcome["current_commit_sha"] == commit_sha
    assert (dest / sync_anthro_showcase.SHOWCASE_DEST_REL).is_file()
    assert (dest / sync_anthro_showcase.SHOWCASE_PIN_REL).is_file()
    assert sync_anthro_showcase.run_check(tmp_path / "missing-sibling", False, offline=True, dest_root=dest) == 0

    # 2. Failed upstream CI with keep_pin_on_skip retains existing verified pin cleanly.
    commit_file(
        work_repo,
        sync_anthro_showcase.SHOWCASE_SRC_REL,
        _make_showcase_bundle_json(clip_id="tennis_rally_gru"),
        "update clip",
    )
    git_run(work_repo, "push", "--quiet", str(bare_remote), "main")
    rc_skip, skip_out = sync_anthro_showcase.run_sync_detailed(
        tmp_path / "missing-sibling",
        ref="main",
        dest_root=dest,
        remote=True,
        remote_url=str(bare_remote),
        require_green_ci=True,
        keep_pin_on_skip=True,
        ci_checker=lambda _repo, _sha: (False, "ci failing"),
    )
    assert rc_skip == 0
    assert skip_out["status"] == "skipped"
    assert skip_out["current_commit_sha"] == commit_sha

    # 3. Fail-closed on simulation_only=false, wood_used=true, or >256,000 byte budget.
    for bad_payload in (
        _make_showcase_bundle_json(simulation_only=False),
        _make_showcase_bundle_json(wood_used=True),
        _make_showcase_bundle_json(pad_bytes=260_000),
    ):
        with pytest.raises(ValueError):
            sync_anthro_showcase.validate_showcase_bundle_bytes(bad_payload.encode("ascii"))

    # 4. Tampering with vendored bundle causes offline check to fail closed.
    (dest / sync_anthro_showcase.SHOWCASE_DEST_REL).write_text("{}\n", encoding="ascii")
    assert sync_anthro_showcase.run_check(tmp_path / "missing-sibling", False, offline=True, dest_root=dest) == 1


def test_integration_pulse_include_humanoid_showcase_opt_in(tmp_path: Path) -> None:
    remotes_dir, _work_repos = _create_bare_companion_remotes(tmp_path)
    hr_work = init_temp_repo(
        tmp_path,
        "hr-pulse-work",
        files={sync_anthro_showcase.SHOWCASE_SRC_REL: _make_showcase_bundle_json()},
        branch="main",
    )
    hr_bare = remotes_dir / "humanoid-robotics.git"
    subprocess.run(["git", "clone", "--bare", "--quiet", str(hr_work), str(hr_bare)], check=True)

    dest = tmp_path / "pulse-dest"
    rc, report = integration_pulse.run_pulse(
        remote_base=str(remotes_dir),
        require_green_ci=True,
        keep_pin_on_skip=True,
        include_humanoid_showcase=True,
        humanoid_showcase_remote_url=str(hr_bare),
        humanoid_showcase_ref="main",
        dest_root=dest,
        ci_checker=lambda _repo, _sha: (True, "green"),
    )
    assert rc == 0
    assert report["include_humanoid_showcase"] is True
    assert report["offline_check_verified"] is True
    assert "humanoid-robotics-showcase" in report["repos"]
    assert report["repos"]["humanoid-robotics-showcase"]["status"] == "advanced"
    assert (dest / sync_anthro_showcase.SHOWCASE_DEST_REL).is_file()
    assert (dest / sync_anthro_showcase.SHOWCASE_PIN_REL).is_file()


def test_checked_in_16clip_anthro_showcase_pin_and_hierarchical_controller(tmp_path: Path) -> None:
    """Verify vendored 17-clip showcase pin offline (M37 Mars addition) and hierarchical/Mars GRU schema acceptance."""
    assert sync_anthro_showcase.run_check(tmp_path / "missing-sibling", False, offline=True) == 0
    pin = json.loads(
        (sync_anthro_showcase.REPO_ROOT / sync_anthro_showcase.SHOWCASE_PIN_REL).read_text(encoding="ascii")
    )
    assert pin["clip_count"] == 17
    assert "pancake_cooking_gru" in pin["clip_ids"]
    assert "fruit_juicing_gru" in pin["clip_ids"]
    assert "modular_plastic_assembly_mars_gru" in pin["clip_ids"]
    assert "sapling_planting_tamp" in pin["clip_ids"]
    assert "sapling_planting_gru" in pin["clip_ids"]
    bundle = json.loads(
        (sync_anthro_showcase.REPO_ROOT / sync_anthro_showcase.SHOWCASE_DEST_REL).read_text(encoding="ascii")
    )
    by_id = {c["clip_id"]: c for c in bundle["clips"]}
    assert by_id["fruit_juicing_gru"]["controller_type"] == "neural_hierarchical_gru"
    assert by_id["pancake_cooking_gru"]["controller_type"] == "neural_decoupled_gru"
    assert by_id["modular_plastic_assembly_mars_gru"]["controller_type"] == "neural_decoupled_gru"
    assert by_id["modular_plastic_assembly_mars_gru"]["venue_tag"] == "martian_fab_bay"
    assert by_id["modular_plastic_assembly_mars_gru"]["gravity_g"] == 0.378
    assert by_id["modular_plastic_assembly_mars_gru"]["metrics"]["passed"] is True
    assert by_id["sapling_planting_tamp"]["controller_type"] == "qp_reference"
    assert by_id["sapling_planting_gru"]["controller_type"] == "neural_hierarchical_gru"
    assert by_id["sapling_planting_gru"]["venue_tag"] == "habitat_greenhouse"
    assert by_id["sapling_planting_gru"]["metrics"]["passed"] is True
    assert by_id["sapling_planting_gru"]["metrics"]["peak_rootball_n"] == 58.2
    assert by_id["sapling_planting_gru"]["metrics"]["tamp_l"] == 1350
    assert by_id["sapling_planting_gru"]["metrics"]["tamp_r"] == 888


def test_companion_specs_default_refs_track_main_for_merged_labs() -> None:
    assert sync_companion_labs.COMPANION_SPECS["reversible-iris-color-change"]["default_ref"] == "origin/main"
    assert sync_companion_labs.COMPANION_SPECS["base-editing-hub"]["default_ref"] == "origin/main"
    assert sync_companion_labs.COMPANION_SPECS["bioprinting-workbench"]["default_ref"] == "origin/main"
    assert sync_companion_labs.COMPANION_SPECS["artificial-womb-models"]["default_ref"] == "origin/main"
    assert sync_companion_labs.COMPANION_SPECS["dog-walk-potty-machines"]["default_ref"] == "origin/main"
    assert sync_companion_labs.COMPANION_SPECS["uniStemCourseSimulators"]["default_ref"] == "origin/main"
    assert sync_companion_labs.COMPANION_SPECS["aerial-workload-study"]["default_ref"] == "origin/main"
    assert sync_companion_labs.COMPANION_SPECS["follow-me-drone-agent"]["default_ref"] == "origin/main"
    assert sync_companion_labs.COMPANION_SPECS["geroscience-compound-atlas"]["default_ref"] == "origin/main"
    assert sync_companion_labs.COMPANION_SPECS["diaper-changing-machines"]["default_ref"] == "origin/main"
    assert sync_companion_labs.COMPANION_SPECS["anagen"]["default_ref"] == "origin/main"
    assert sync_companion_labs.COMPANION_SPECS["regen-workbench"]["default_ref"] == "origin/agy/settlement-007"


def test_sync_companion_labs_artificial_womb_d29_and_dog_walk_potty_machines_fail_closed(tmp_path: Path) -> None:
    remotes_dir, work_repos = _create_bare_companion_remotes(tmp_path, include_iris_stress=True)
    absent_ws = tmp_path / "absent-ws"
    dest = tmp_path / "sim-dest"
    dest.mkdir()

    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
        )
        == 0
    )
    assert sync_companion_labs.run_check(absent_ws, explicit_workspace=False, offline=True, dest_root=dest) == 0

    awm_sum = json.loads(
        (dest / "project/data/companions/artificial-womb-models.summary.json").read_text(encoding="ascii")
    )
    assert awm_sum["zone_id"] == "bio_wing"
    assert awm_sum["verified_anchors"]["awm_source_count"] == 54
    assert awm_sum["verified_anchors"]["awm_stage_count"] == 7
    assert awm_sum["verified_anchors"]["awm_transition_count"] == 5
    assert awm_sum["verified_anchors"]["awm_claim_count"] == 13
    assert awm_sum["verified_anchors"]["awm_requirement_count"] == 4
    assert awm_sum["verified_anchors"]["womb_mean_service_fraction"] == 0.973843
    assert awm_sum["domain_summary"]["safety_boundaries"]["clinical_or_therapeutic_authorized"] is False
    assert awm_sum["domain_summary"]["safety_boundaries"]["complete_human_ectogenesis_established"] is False
    assert awm_sum["domain_summary"]["safety_boundaries"]["simulation_only"] is True

    dwpm_sum = json.loads(
        (dest / "project/data/companions/dog-walk-potty-machines.summary.json").read_text(encoding="ascii")
    )
    assert dwpm_sum["zone_id"] == "animal_pen"
    assert dwpm_sum["verified_anchors"]["dwpm_machine_count"] == 6
    assert dwpm_sum["verified_anchors"]["dwpm_tier_a_count"] == 4
    assert dwpm_sum["verified_anchors"]["dwpm_tier_b_count"] == 1
    assert dwpm_sum["verified_anchors"]["dwpm_tier_c_count"] == 1
    assert dwpm_sum["verified_anchors"]["dwpm_hil_scenario_count"] == 17
    assert dwpm_sum["verified_anchors"]["dwpm_hil_passed_count"] == 17
    assert dwpm_sum["verified_anchors"]["dwpm_hil_tick_resolution_ms"] == 1
    assert dwpm_sum["verified_anchors"]["dwpm_ctp_fixture_count"] == 6
    assert dwpm_sum["verified_anchors"]["dwpm_ctp_protocol_count"] == 6
    assert dwpm_sum["verified_anchors"]["dwpm_bench_measurement_count"] == 0
    sb = dwpm_sum["domain_summary"]["safety_boundaries"]
    assert sb["simulation_only"] is True
    assert sb["physical_operation_authorized"] is False
    assert sb["manufacturing_release"] is False
    assert sb["human_review_required"] is True
    assert sb["veterinary_or_animal_tested"] is False
    assert sb["hardware_status"] == "unmeasured"
    assert sb["simulation_rehearsal_only"] is True

    # Fail closed on every DWPM safety/type invariant and AWM malformed/non-finite inputs.
    dwpm_work = work_repos["dog-walk-potty-machines"]
    orig_hil = (dwpm_work / "machines/safety-hil-report.json").read_text(encoding="utf-8")
    orig_ctp = (dwpm_work / "machines/ctp-test-rig-summary.json").read_text(encoding="utf-8")

    dwpm_bad_cases: list[tuple[str, dict[str, Any]]] = []
    c1 = json.loads(orig_hil)
    c1["status_boundary"]["veterinary_or_animal_tested"] = True
    dwpm_bad_cases.append(("machines/safety-hil-report.json", c1))

    c2 = json.loads(orig_hil)
    c2["hardware_status"] = "measured"
    dwpm_bad_cases.append(("machines/safety-hil-report.json", c2))

    c3 = json.loads(orig_hil)
    c3["bench_measurements"] = [{"id": "bench-1"}]
    dwpm_bad_cases.append(("machines/safety-hil-report.json", c3))

    c4 = json.loads(orig_hil)
    c4["passed_count"] = True
    dwpm_bad_cases.append(("machines/safety-hil-report.json", c4))

    c5 = json.loads(orig_hil)
    c5["passed_count"] = 18
    dwpm_bad_cases.append(("machines/safety-hil-report.json", c5))

    c6 = json.loads(orig_ctp)
    c6["simulation_rehearsal_only"] = False
    dwpm_bad_cases.append(("machines/ctp-test-rig-summary.json", c6))

    for idx, (rel, bad_obj) in enumerate(dwpm_bad_cases):
        (dwpm_work / "machines/safety-hil-report.json").write_text(orig_hil, encoding="utf-8")
        (dwpm_work / "machines/ctp-test-rig-summary.json").write_text(orig_ctp, encoding="utf-8")
        (dwpm_work / rel).write_text(json.dumps(bad_obj, indent=2) + "\n", encoding="utf-8")
        git_run(dwpm_work, "add", "machines/safety-hil-report.json", "machines/ctp-test-rig-summary.json")
        git_run(dwpm_work, "commit", "-m", f"bad dwpm case {idx}")
        git_run(dwpm_work, "push", "origin", "main")
        assert (
            sync_companion_labs.run_sync(
                absent_ws,
                repo_filter=["dog-walk-potty-machines"],
                dest_root=dest,
                remote=True,
                remote_base=str(remotes_dir),
            )
            == 1
        ), f"Expected fail-closed exit 1 for DWPM mutation on {rel}: {bad_obj}"

    awm_work = work_repos["artificial-womb-models"]
    awm_rel = "examples/settlement-007/transient-bus-failover-hysteresis-audit.json"
    orig_awm = (awm_work / awm_rel).read_text(encoding="utf-8")
    awm_bad_cases = [
        {"schema": "dimensionless-transient-bus-failover-hysteresis-audit/1", "evaluators": None},
        {
            "schema": "dimensionless-transient-bus-failover-hysteresis-audit/1",
            "evaluators": {
                "habitat_interface": {
                    "aggregate": {
                        "mean_service_fraction": "nan",
                        "min_service_fraction": 0.75,
                        "max_shortfall_ratio": 0.25,
                    }
                }
            },
        },
        {
            "schema": "dimensionless-transient-bus-failover-hysteresis-audit/1",
            "evaluators": {
                "habitat_interface": {
                    "aggregate": {
                        "mean_service_fraction": True,
                        "min_service_fraction": 0.75,
                        "max_shortfall_ratio": 0.25,
                    }
                }
            },
        },
    ]
    for bad_awm in awm_bad_cases:
        commit_file(awm_work, awm_rel, json.dumps(bad_awm, indent=2) + "\n", "bad awm")
        git_run(awm_work, "push", "origin", "main")
        assert (
            sync_companion_labs.run_sync(
                absent_ws,
                repo_filter=["artificial-womb-models"],
                dest_root=dest,
                remote=True,
                remote_base=str(remotes_dir),
            )
            == 1
        ), f"Expected fail-closed exit 1 for AWM mutation: {bad_awm}"
    commit_file(awm_work, awm_rel, orig_awm, "restore awm")
    git_run(awm_work, "push", "origin", "main")


def test_sync_companion_labs_iris_optional_wave7_24_receipts_and_fail_closed(tmp_path: Path) -> None:
    remotes_dir, work_repos = _create_bare_companion_remotes(tmp_path, include_iris_stress=True)
    absent_ws = tmp_path / "absent-ws"
    dest = tmp_path / "sim-dest"
    dest.mkdir()

    iris_work = work_repos["reversible-iris-color-change"]
    commit_file(
        iris_work,
        sync_companion_labs.IRIS_MST_SUMMARY_REL,
        json.dumps(
            {
                "status": "Cross-source transcription benchmark",
                "counts": {"probes": 9, "table_2_rows": 10, "table_3_rows": 9, "shared_pairs": 5},
            },
            indent=2,
        )
        + "\n",
        "add wave mst summary",
    )
    commit_file(
        iris_work,
        sync_companion_labs.IRIS_WASHOUT_RECEIPT_REL,
        json.dumps(
            {
                "schema": "reversible-iris-color-change/washout-identifiability-sweep-receipt/1",
                "date": "2026-12-15",
                "wet_lab_work": False,
                "ocular_or_clinical_claims": False,
                "biological_or_clinical_validation": False,
            },
            indent=2,
        )
        + "\n",
        "add washout identifiability receipt",
    )
    commit_file(
        iris_work,
        sync_companion_labs.IRIS_BACE_TRIAGE_RECEIPT_REL,
        json.dumps(
            {
                "schema": "reversible-iris-color-change/bace-compound-triage-receipt/1",
                "wave": 22,
                "status": "BACE_COMPOUND_TRIAGE_DIAGNOSTIC_AFTER_FAILED_PROXY_CONTROL",
                "candidate_promotion_allowed": False,
                "decision_grade": False,
                "counts": {
                    "candidate_library_rows": 93,
                    "docking_eligible_structures": 72,
                    "docking_excluded_structures": 21,
                },
            },
            indent=2,
        )
        + "\n",
        "add wave 22 triage receipt",
    )
    commit_file(
        iris_work,
        sync_companion_labs.IRIS_BACE_ASSAY_RECEIPT_REL,
        json.dumps(
            {
                "schema": "reversible-iris-color-change/bace-assay-readiness-receipt/1",
                "wave": 23,
                "activity_status": "designed_not_executed",
                "assay_executed": False,
                "wet_lab_executed": False,
                "animal_ready": False,
                "candidate_promotion_allowed": False,
                "measured_ic50_count": 0,
                "counts": {"compound_sourcing_rows": 11},
            },
            indent=2,
        )
        + "\n",
        "add wave 23 assay readiness receipt",
    )
    git_run(iris_work, "push", "origin", "main")

    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
        )
        == 0
    )
    assert sync_companion_labs.run_check(absent_ws, explicit_workspace=False, offline=True, dest_root=dest) == 0

    iris_sum = json.loads(
        (dest / "project/data/companions/reversible-iris-color-change.summary.json").read_text(encoding="ascii")
    )
    assert len(iris_sum["source_files"]) == 8
    va = iris_sum["verified_anchors"]
    assert va["iris_mst_probe_count"] == 9
    assert va["iris_mst_table2_rows"] == 10
    assert va["iris_mst_table3_rows"] == 9
    assert va["iris_bace_triage_library_rows"] == 93
    assert va["iris_bace_triage_docking_eligible"] == 72
    assert va["iris_bace_triage_docking_excluded"] == 21
    assert va["iris_bace_assay_sourcing_rows"] == 11
    ds = iris_sum["domain_summary"]
    assert ds["iris_washout_sweep_schema"] == "reversible-iris-color-change/washout-identifiability-sweep-receipt/1"
    assert ds["iris_bace_triage_schema"] == "reversible-iris-color-change/bace-compound-triage-receipt/1"
    assert ds["iris_bace_assay_schema"] == "reversible-iris-color-change/bace-assay-readiness-receipt/1"
    assert ds["iris_bace_assay_status"] == "designed_not_executed"
    assert ds["safety_boundaries"]["candidate_promotion_allowed"] is False
    assert ds["safety_boundaries"]["assay_executed"] is False
    assert ds["safety_boundaries"]["animal_ready"] is False

    # Fail closed on every Wave 7-24 safety boundary and strict-int invariant.
    orig_mst = (iris_work / sync_companion_labs.IRIS_MST_SUMMARY_REL).read_text(encoding="utf-8")
    orig_wash = (iris_work / sync_companion_labs.IRIS_WASHOUT_RECEIPT_REL).read_text(encoding="utf-8")
    orig_triage = (iris_work / sync_companion_labs.IRIS_BACE_TRIAGE_RECEIPT_REL).read_text(encoding="utf-8")
    orig_assay = (iris_work / sync_companion_labs.IRIS_BACE_ASSAY_RECEIPT_REL).read_text(encoding="utf-8")

    iris_bad_cases: list[tuple[str, dict[str, Any]]] = []
    b1 = json.loads(orig_triage)
    b1["candidate_promotion_allowed"] = True
    iris_bad_cases.append((sync_companion_labs.IRIS_BACE_TRIAGE_RECEIPT_REL, b1))

    b2 = json.loads(orig_assay)
    b2["assay_executed"] = True
    iris_bad_cases.append((sync_companion_labs.IRIS_BACE_ASSAY_RECEIPT_REL, b2))

    b3 = json.loads(orig_assay)
    b3["animal_ready"] = True
    iris_bad_cases.append((sync_companion_labs.IRIS_BACE_ASSAY_RECEIPT_REL, b3))

    b4 = json.loads(orig_wash)
    b4["wet_lab_work"] = True
    iris_bad_cases.append((sync_companion_labs.IRIS_WASHOUT_RECEIPT_REL, b4))

    b5 = json.loads(orig_mst)
    b5["counts"]["probes"] = True
    iris_bad_cases.append((sync_companion_labs.IRIS_MST_SUMMARY_REL, b5))

    for idx, (rel, bad_obj) in enumerate(iris_bad_cases):
        (iris_work / sync_companion_labs.IRIS_MST_SUMMARY_REL).write_text(orig_mst, encoding="utf-8")
        (iris_work / sync_companion_labs.IRIS_WASHOUT_RECEIPT_REL).write_text(orig_wash, encoding="utf-8")
        (iris_work / sync_companion_labs.IRIS_BACE_TRIAGE_RECEIPT_REL).write_text(orig_triage, encoding="utf-8")
        (iris_work / sync_companion_labs.IRIS_BACE_ASSAY_RECEIPT_REL).write_text(orig_assay, encoding="utf-8")
        (iris_work / rel).write_text(json.dumps(bad_obj, indent=2) + "\n", encoding="utf-8")
        git_run(
            iris_work,
            "add",
            sync_companion_labs.IRIS_MST_SUMMARY_REL,
            sync_companion_labs.IRIS_WASHOUT_RECEIPT_REL,
            sync_companion_labs.IRIS_BACE_TRIAGE_RECEIPT_REL,
            sync_companion_labs.IRIS_BACE_ASSAY_RECEIPT_REL,
        )
        git_run(iris_work, "commit", "-m", f"bad iris case {idx}")
        git_run(iris_work, "push", "origin", "main")
        assert (
            sync_companion_labs.run_sync(
                absent_ws,
                repo_filter=["reversible-iris-color-change"],
                dest_root=dest,
                remote=True,
                remote_base=str(remotes_dir),
            )
            == 1
        ), f"Expected fail-closed exit 1 for Iris mutation on {rel}: {bad_obj}"


def test_soft_contact_scripts_pin_mujoco_version_matching_tools_lock() -> None:
    repo_root = sync_companion_labs.REPO_ROOT
    tools_lock = json.loads((repo_root / "project/tools.lock.json").read_text(encoding="ascii"))
    locked_ver = tools_lock["artifacts"]["mujoco_wasm"]["version"]
    assert locked_ver == "4.1.0"

    benches = json.loads((repo_root / "project/data/soft-contact-benches.json").read_text(encoding="ascii"))
    assert benches["mujoco_version"] == locked_ver

    expected_pin = f'"mujoco=={locked_ver}"'
    for rel in (
        "soft_contact/verify_mjcf.py",
        "soft_contact/mujoco_sidecar.py",
        "soft_contact/verify_policies.py",
        "soft_contact/test_sidecar.py",
        "soft_contact/train_soft_contact_policies.py",
    ):
        header = (repo_root / rel).read_text(encoding="ascii")[:400]
        assert expected_pin in header, f"{rel} must pin {expected_pin} in PEP 723 dependencies"
        assert '"mujoco>=' not in header, f"{rel} must not leave mujoco minor version unpinned"


def test_sync_companion_labs_unistem_wave14_and_aerial_workload_study_fail_closed(tmp_path: Path) -> None:
    remotes_dir, work_repos = _create_bare_companion_remotes(tmp_path, include_iris_stress=True)
    absent_ws = tmp_path / "absent-ws"
    dest = tmp_path / "sim-dest"
    dest.mkdir()

    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
        )
        == 0
    )
    assert sync_companion_labs.run_check(absent_ws, explicit_workspace=False, offline=True, dest_root=dest) == 0

    uni_sum = json.loads(
        (dest / "project/data/companions/uniStemCourseSimulators.summary.json").read_text(encoding="ascii")
    )
    assert uni_sum["zone_id"] == "satellite_desk"
    assert uni_sum["verified_anchors"]["unistem_degree_track_count"] == 10
    assert uni_sum["verified_anchors"]["unistem_pathway_count"] == 10
    assert uni_sum["verified_anchors"]["unistem_alignment_map_count"] == 1
    assert uni_sum["verified_anchors"]["unistem_mapped_course_count"] == 86
    assert uni_sum["domain_summary"]["safety_boundaries"]["non_credential_planning_only"] is True
    assert uni_sum["domain_summary"]["safety_boundaries"]["academic_credit_or_equivalency_claimed"] is False

    aws_sum = json.loads(
        (dest / "project/data/companions/aerial-workload-study.summary.json").read_text(encoding="ascii")
    )
    assert aws_sum["zone_id"] == "drone_lab"
    assert aws_sum["verified_anchors"]["aws_leo_16orbit_eclipse_collisions"] == 0
    assert aws_sum["verified_anchors"]["aws_leo_16orbit_downlinks_per_day"] == 18
    assert aws_sum["verified_anchors"]["aws_day2_backlog_drain_minutes"] == 800
    assert aws_sum["verified_anchors"]["aws_peak_crew_review_minutes_per_day"] == 50
    assert aws_sum["verified_anchors"]["aws_total_unmitigated_collisions"] == 0
    assert aws_sum["verified_anchors"]["aws_preflight_check_count"] == 12
    assert aws_sum["verified_anchors"]["aws_preflight_pin_count"] == 11
    assert aws_sum["verified_anchors"]["aws_preflight_error_count"] == 0
    aws_sb = aws_sum["domain_summary"]["safety_boundaries"]
    assert aws_sb["construction_authorized"] is False
    assert aws_sb["controls_flight"] is False
    assert aws_sb["controls_robot"] is False
    assert aws_sb["physical_flight_ready"] is False
    assert aws_sb["physical_operation_authorized"] is False
    assert aws_sb["human_review_still_required"] is True

    # Fail-closed uniStem mutations: empty disclaimer, empty degree_tracks, wrong schema_version
    uni_work = work_repos["uniStemCourseSimulators"]
    uni_rel = "content/curriculum-map.json"
    orig_uni = (uni_work / uni_rel).read_text(encoding="utf-8")
    uni_bad_cases = []
    u1 = json.loads(orig_uni)
    u1["degree_tracks"][0]["non_credential_disclaimer"] = ""
    uni_bad_cases.append(u1)
    u2 = json.loads(orig_uni)
    u2["degree_tracks"] = []
    uni_bad_cases.append(u2)
    u3 = json.loads(orig_uni)
    u3["schema_version"] = "2.0"
    uni_bad_cases.append(u3)
    u4 = json.loads(orig_uni)
    u4["degree_tracks"][0]["non_credential_disclaimer"] = True
    uni_bad_cases.append(u4)
    u5 = json.loads(orig_uni)
    u5["degree_tracks"][0]["id"] = 123
    uni_bad_cases.append(u5)
    u6 = json.loads(orig_uni)
    u6["pathways"][0]["id"] = True
    uni_bad_cases.append(u6)
    for idx, bad_uni in enumerate(uni_bad_cases):
        (uni_work / uni_rel).write_text(json.dumps(bad_uni, indent=2) + "\n", encoding="utf-8")
        git_run(uni_work, "add", uni_rel)
        git_run(uni_work, "commit", "-m", f"bad unistem {idx}")
        git_run(uni_work, "push", "origin", "main")
        assert (
            sync_companion_labs.run_sync(
                absent_ws,
                repo_filter=["uniStemCourseSimulators"],
                dest_root=dest,
                remote=True,
                remote_base=str(remotes_dir),
            )
            == 1
        )

    # Fail-closed aerial-workload-study mutations
    aws_work = work_repos["aerial-workload-study"]
    audit_rel = "examples/settlement-007/multiday-recovery-and-16orbit-leo-audit.json"
    pre_rel = "examples/settlement-preflight/settlement-007.json"
    orig_audit = (aws_work / audit_rel).read_text(encoding="utf-8")
    orig_pre = (aws_work / pre_rel).read_text(encoding="utf-8")
    aws_bad_cases: list[tuple[str, dict[str, Any]]] = []
    a1 = json.loads(orig_audit)
    a1["controls_flight"] = True
    aws_bad_cases.append((audit_rel, a1))
    a2 = json.loads(orig_audit)
    a2["physical_operation_authorized"] = True
    aws_bad_cases.append((audit_rel, a2))
    a3 = json.loads(orig_audit)
    a3["summary"]["leo_16orbit_s0_downlink_count_per_day"] = True
    aws_bad_cases.append((audit_rel, a3))
    a4 = json.loads(orig_pre)
    a4["valid"] = False
    aws_bad_cases.append((pre_rel, a4))
    a5 = json.loads(orig_pre)
    a5["error_count"] = 1
    aws_bad_cases.append((pre_rel, a5))
    a6 = json.loads(orig_pre)
    a6["pin_failures"] = 1
    aws_bad_cases.append((pre_rel, a6))
    a7 = json.loads(orig_pre)
    a7["checks"]["chk_0"] = "fail"
    aws_bad_cases.append((pre_rel, a7))
    for idx, (rel, bad_obj) in enumerate(aws_bad_cases):
        (aws_work / audit_rel).write_text(orig_audit, encoding="utf-8")
        (aws_work / pre_rel).write_text(orig_pre, encoding="utf-8")
        (aws_work / rel).write_text(json.dumps(bad_obj, indent=2) + "\n", encoding="utf-8")
        git_run(aws_work, "add", audit_rel, pre_rel)
        git_run(aws_work, "commit", "-m", f"bad aws {idx}")
        git_run(aws_work, "push", "origin", "main")
        assert (
            sync_companion_labs.run_sync(
                absent_ws,
                repo_filter=["aerial-workload-study"],
                dest_root=dest,
                remote=True,
                remote_base=str(remotes_dir),
            )
            == 1
        )


def test_sync_companion_labs_follow_me_drone_agent_r3_spc_fail_closed(tmp_path: Path) -> None:
    remotes_dir, work_repos = _create_bare_companion_remotes(tmp_path, include_iris_stress=True)
    absent_ws = tmp_path / "absent-ws"
    dest = tmp_path / "sim-dest"
    dest.mkdir()

    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
        )
        == 0
    )
    assert sync_companion_labs.run_check(absent_ws, explicit_workspace=False, offline=True, dest_root=dest) == 0

    fmd_sum = json.loads(
        (dest / "project/data/companions/follow-me-drone-agent.summary.json").read_text(encoding="ascii")
    )
    assert fmd_sum["zone_id"] == "drone_lab"
    va = fmd_sum["verified_anchors"]
    assert va["fmd_spc_total_batches"] == 48
    assert va["fmd_spc_evaluated_parts"] == 4
    assert va["fmd_spc_adversarial_classes"] == 4
    assert va["fmd_spc_adversarial_accepted"] == 0
    assert va["fmd_lip_trade_rows"] == 15
    assert va["fmd_lip_clearing_rows"] == 10
    assert va["fmd_ops_gate_count"] == 7
    assert va["fmd_ops_task_count"] == 4
    assert va["fmd_ops_capability_count"] == 4
    ds = fmd_sum["domain_summary"]
    assert ds["hardware_readiness"] == "R0"
    sb = ds["safety_boundaries"]
    assert sb["all_cad_parts_unprinted"] is True
    assert sb["nothing_has_flown"] is True
    assert sb["physical_flight_ready"] is False
    assert sb["physical_operation_authorized"] is False
    assert sb["r3_printed"] is False
    assert sb["r5_released"] is False
    assert sb["simulation_only"] is True

    # Fail closed on every top-level & nested safety boundary, strict-int invariant, and ops-contribution schema
    fmd_work = work_repos["follow-me-drone-agent"]
    spc_rel = "examples/settlement-007/r3-spc-batch-and-lip-trade.json"
    ops_rel = "examples/settlement-007/operations-contribution.json"
    orig_spc = (fmd_work / spc_rel).read_text(encoding="utf-8")
    orig_ops = (fmd_work / ops_rel).read_text(encoding="utf-8")
    spc_mutators = [
        lambda d: d.__setitem__("nothing_has_flown", False),
        lambda d: d.__setitem__("all_cad_parts_unprinted", False),
        lambda d: d.__setitem__("physical_flight_ready", True),
        lambda d: d.__setitem__("physical_operation_authorized", True),
        lambda d: d.__setitem__("r3_printed", True),
        lambda d: d.__setitem__("r5_released", True),
        lambda d: d["spc_batch_harness"].__setitem__("mutates_repository_state", True),
        lambda d: d["spc_batch_harness"]["summary"].__setitem__(
            "all_samples_preserve_r3_false_r5_false_flight_false", False
        ),
        lambda d: d["spc_batch_harness"]["summary"].__setitem__("adversarial_samples_accepted", 1),
        lambda d: d["spc_batch_harness"].__setitem__("evaluated_parts", []),
        lambda d: d["spc_batch_harness"].__setitem__("adversarial_attack_classes", []),
        lambda d: d["tag_enclosure_lip_trade_table"].__setitem__("auto_applied", True),
        lambda d: d["tag_enclosure_lip_trade_table"].__setitem__("cad_file_modified", True),
        lambda d: d["tag_enclosure_lip_trade_table"].__setitem__("row_count", True),
        lambda d: d["tag_enclosure_lip_trade_table"].__setitem__("clearing_row_count", 20),
        lambda d: d.__setitem__("hardware_readiness", 123),
    ]

    for idx, mutate in enumerate(spc_mutators):
        bad_obj = json.loads(orig_spc)
        mutate(bad_obj)
        (fmd_work / spc_rel).write_text(json.dumps(bad_obj, indent=2) + "\n", encoding="utf-8")
        git_run(fmd_work, "add", spc_rel)
        git_run(fmd_work, "commit", "-m", f"bad fmd spc {idx}")
        git_run(fmd_work, "push", "origin", "main")
        assert (
            sync_companion_labs.run_sync(
                absent_ws,
                repo_filter=["follow-me-drone-agent"],
                dest_root=dest,
                remote=True,
                remote_base=str(remotes_dir),
            )
            == 1
        )

    # Restore valid SPC so operations-contribution.json mutations are tested in isolation
    (fmd_work / spc_rel).write_text(orig_spc, encoding="utf-8")
    git_run(fmd_work, "add", spc_rel)
    git_run(fmd_work, "commit", "-m", "restore valid fmd spc")
    git_run(fmd_work, "push", "origin", "main")

    ops_mutators = [
        lambda d: d.__setitem__("schema", "operations-contribution/4"),
        lambda d: d.__setitem__("gates", {}),
        lambda d: d.__setitem__("tasks", "not-a-list"),
        lambda d: d.__setitem__("capabilities", None),
    ]
    for idx, mutate in enumerate(ops_mutators):
        bad_ops = json.loads(orig_ops)
        mutate(bad_ops)
        (fmd_work / ops_rel).write_text(json.dumps(bad_ops, indent=2) + "\n", encoding="utf-8")
        git_run(fmd_work, "add", ops_rel)
        git_run(fmd_work, "commit", "-m", f"bad fmd ops {idx}")
        git_run(fmd_work, "push", "origin", "main")
        assert (
            sync_companion_labs.run_sync(
                absent_ws,
                repo_filter=["follow-me-drone-agent"],
                dest_root=dest,
                remote=True,
                remote_base=str(remotes_dir),
            )
            == 1
        )

    # Restore valid ops, verify baseline_geometry decimal string ('13.33') emits drone_tag_enclosure_pla_g,
    # non-positive PLA grams / non-printable-ASCII hardware_readiness / depth-65 / float overflow fail closed,
    # and missing optional operations-contribution.json succeeds cleanly.
    (fmd_work / ops_rel).write_text(orig_ops, encoding="utf-8")
    spc_bg = json.loads(orig_spc)
    spc_bg["tag_enclosure_lip_trade_table"]["baseline_geometry"] = {"baseline_r2_slicer_pla_grams": "13.33"}
    (fmd_work / spc_rel).write_text(json.dumps(spc_bg, indent=2) + "\n", encoding="utf-8")
    git_run(fmd_work, "add", spc_rel, ops_rel)
    git_run(fmd_work, "commit", "-m", "fmd baseline_geometry decimal string")
    git_run(fmd_work, "push", "origin", "main")
    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            repo_filter=["follow-me-drone-agent"],
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
        )
        == 0
    )
    fmd_sum_bg = json.loads(
        (dest / "project/data/companions/follow-me-drone-agent.summary.json").read_text(encoding="ascii")
    )
    assert fmd_sum_bg["verified_anchors"]["drone_tag_enclosure_pla_g"] == 13.33
    assert len(fmd_sum_bg["verified_anchors"]) == 10

    # Missing optional operations-contribution.json succeeds with the 7 SPC/lip/PLA anchors
    git_run(fmd_work, "rm", ops_rel)
    git_run(fmd_work, "commit", "-m", "remove optional ops-contribution")
    git_run(fmd_work, "push", "origin", "main")
    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            repo_filter=["follow-me-drone-agent"],
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
        )
        == 0
    )
    fmd_sum_no_ops = json.loads(
        (dest / "project/data/companions/follow-me-drone-agent.summary.json").read_text(encoding="ascii")
    )
    assert len(fmd_sum_no_ops["verified_anchors"]) == 7
    assert "fmd_ops_gate_count" not in fmd_sum_no_ops["verified_anchors"]
    assert "ops_schema" not in fmd_sum_no_ops["domain_summary"]

    # Non-printable-ASCII hardware_readiness/scenario_id, non-positive PLA grams, depth-65, and float overflow fail closed
    extra_bad_raws = [
        json.dumps({**json.loads(orig_spc), "hardware_readiness": "R0\x07"}),
        json.dumps({**json.loads(orig_spc), "scenario_id": "bad\x00scene"}),
        json.dumps({**json.loads(orig_spc), "scenario_id": 12345}),
        json.dumps(
            {
                **json.loads(orig_spc),
                "tag_enclosure_lip_trade_table": {
                    **json.loads(orig_spc)["tag_enclosure_lip_trade_table"],
                    "baseline_geometry": {"baseline_r2_slicer_pla_grams": 0},
                },
            }
        ),
        ('{"a":' * 65) + "1" + ("}" * 65),
        '{"schema":"follow-me-drone-r3-spc-batch-and-lip-trade/1","x":1e309}',
    ]
    for idx, raw_bad in enumerate(extra_bad_raws):
        (fmd_work / spc_rel).write_text(raw_bad + "\n", encoding="utf-8")
        git_run(fmd_work, "add", spc_rel)
        git_run(fmd_work, "commit", "-m", f"bad fmd extra {idx}")
        git_run(fmd_work, "push", "origin", "main")
        assert (
            sync_companion_labs.run_sync(
                absent_ws,
                repo_filter=["follow-me-drone-agent"],
                dest_root=dest,
                remote=True,
                remote_base=str(remotes_dir),
            )
            == 1
        )


def test_sync_companion_labs_geroscience_compound_atlas_and_anagen_isolation(tmp_path: Path) -> None:
    remotes_dir, work_repos = _create_bare_companion_remotes(tmp_path, include_iris_stress=True)
    absent_ws = tmp_path / "absent-ws"
    dest = tmp_path / "sim-dest"
    dest.mkdir()

    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
        )
        == 0
    )
    assert sync_companion_labs.run_check(absent_ws, explicit_workspace=False, offline=True, dest_root=dest) == 0

    gca_sum = json.loads(
        (dest / "project/data/companions/geroscience-compound-atlas.summary.json").read_text(encoding="ascii")
    )
    assert gca_sum["zone_id"] == "bio_wing"
    assert gca_sum["verified_anchors"] == {
        "gca_dataset_count": 3,
        "gca_input_provenance_count": 3,
        "gca_limit_count": 5,
        "gca_program_count": 10,
        "gca_record_count": 28,
        "gca_role_category_count": 4,
    }
    ds = gca_sum["domain_summary"]
    assert ds["catalog_schema_version"] == 1
    assert ds["snapshot_date"] == "2026-10-09"
    assert ds["status"] == "review_navigation_and_decision_branches_not_drug_or_evidence_ranking"
    assert ds["dataset_ids"] == ["peptides", "slu915", "ss31"]
    assert len(ds["program_ids"]) == 10
    sb = ds["safety_boundaries"]
    assert sb["human_administration_selected"] is False
    assert sb["drug_or_evidence_ranking"] is False
    assert sb["clinical_or_therapeutic_authorized"] is False
    assert sb["simulation_only"] is True

    # Fail-closed mutations on site/research-catalog.json
    gca_work = work_repos["geroscience-compound-atlas"]
    cat_rel = "site/research-catalog.json"
    orig_cat = (gca_work / cat_rel).read_text(encoding="utf-8")

    # Representative end-to-end remote sync negative check (avoids ~250 redundant git subprocesses)
    e2e_bad = json.loads(orig_cat)
    e2e_bad["status"] = "drug_ranking"
    (gca_work / cat_rel).write_text(json.dumps(e2e_bad, indent=2) + "\n", encoding="utf-8")
    git_run(gca_work, "add", cat_rel)
    git_run(gca_work, "commit", "-m", "bad gca e2e status")
    git_run(gca_work, "push", "origin", "main")
    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            repo_filter=["geroscience-compound-atlas"],
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
        )
        == 1
    )

    # Full semantic + bypass matrix validated directly in-process via shared GCA validator
    direct_mutators = [
        lambda d: d.__setitem__("schema_version", 2),
        lambda d: d.__setitem__("schema_version", True),
        lambda d: d.__setitem__("schema_version", 1.0),
        lambda d: d.__setitem__("status", "drug_ranking"),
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
        lambda d: d["input_provenance"][0].__setitem__("sha256", "badsha"),
        lambda d: d["input_provenance"][0].__setitem__("sha256", "A" * 64),
        lambda d: d["input_provenance"].append(dict(d["input_provenance"][0])),
        lambda d: d["input_provenance"][0].__setitem__("path", "../../etc/passwd"),
        lambda d: d["input_provenance"][0].__setitem__("archive_limits", []),
        lambda d: d.__setitem__("limits", ["Generic limit without administration boundary."]),
        lambda d: d.__setitem__("limits", ["Program selected for human administration."]),
        lambda d: d.__setitem__("limits", ["Not tested in rodents; selected for human administration."]),
        lambda d: d.__setitem__("limits", ["Not tested in rodents, selected for human administration."]),
        lambda d: d.__setitem__("limits", ["No delay before human administration."]),
        lambda d: d["limits"].append("Program X is approved for human administration."),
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
    for direct_mutate in direct_mutators:
        bad_obj = json.loads(orig_cat)
        direct_mutate(bad_obj)
        with pytest.raises(ValueError):
            sync_companion_labs._extract_geroscience_compound_atlas({cat_rel: bad_obj})

    # Oversized status error message stays bounded
    huge_obj = json.loads(orig_cat)
    huge_obj["status"] = "Z" * 20000
    with pytest.raises(ValueError) as exc_info:
        sync_companion_labs._extract_geroscience_compound_atlas({cat_rel: huge_obj})
    assert len(str(exc_info.value)) < 400

    for alt_limit in (
        "Human administration is prohibited.",
        "Prohibits human administration.",
        "None of these programs are selected for human administration.",
        "No graph, dataset, or program is selected for human administration.",
    ):
        ok_obj = json.loads(orig_cat)
        ok_obj["limits"] = [alt_limit]
        a_alt, _ds_alt = sync_companion_labs._extract_geroscience_compound_atlas({cat_rel: ok_obj})
        assert a_alt["gca_program_count"] == 10

    # Depth-65 and float overflow inside an otherwise valid GCA catalog fail closed via loads_bounded
    valid_prefix = orig_cat.rstrip()
    assert valid_prefix.endswith("}")
    valid_prefix = valid_prefix[:-1]
    deep_val = ('{"a":' * 65) + "1" + ("}" * 65)
    for idx, (raw_bad, expected_err) in enumerate(
        (
            (f'{valid_prefix},"_extra":{deep_val}}}', "nesting depth"),
            (f'{valid_prefix},"_extra":1e309}}', "non-finite"),
        )
    ):
        (gca_work / cat_rel).write_text(raw_bad + "\n", encoding="utf-8")
        git_run(gca_work, "add", cat_rel)
        git_run(gca_work, "commit", "-m", f"bad gca raw {idx}")
        git_run(gca_work, "push", "origin", "main")
        import io
        from contextlib import redirect_stderr

        err_buf = io.StringIO()
        with redirect_stderr(err_buf):
            rc = sync_companion_labs.run_sync(
                absent_ws,
                repo_filter=["geroscience-compound-atlas"],
                dest_root=dest,
                remote=True,
                remote_base=str(remotes_dir),
            )
        assert rc == 1
        assert expected_err in err_buf.getvalue().lower(), err_buf.getvalue()

    # Restore valid GCA and verify anagen's cross-atlas isolation guard stays strictly enforced (case-insensitive, both files)
    (gca_work / cat_rel).write_text(orig_cat, encoding="utf-8")
    git_run(gca_work, "add", cat_rel)
    git_run(gca_work, "commit", "-m", "restore valid gca")
    git_run(gca_work, "push", "origin", "main")
    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            repo_filter=["geroscience-compound-atlas"],
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
        )
        == 0
    )

    anagen_work = work_repos["anagen"]
    vdphl_rel = "docs/data/vdphl01.json"
    chk_rel = "examples/settlement-007/owner-review-refresh-checklist.json"
    vdphl_clean = json.loads((anagen_work / vdphl_rel).read_text(encoding="utf-8"))
    chk_clean = json.loads((anagen_work / chk_rel).read_text(encoding="utf-8"))

    # Case-insensitive + key-level + checklist-side direct extractor checks
    for bad_vdphl, bad_chk in (
        ({**vdphl_clean, "note": sync_companion_labs.FORBIDDEN_ATLAS_SLUG.upper()}, chk_clean),
        (vdphl_clean, {**chk_clean, "notes": [sync_companion_labs.FORBIDDEN_ATLAS_SLUG.title()]}),
        (vdphl_clean, {**chk_clean, sync_companion_labs.FORBIDDEN_ATLAS_SLUG.upper(): True}),
    ):
        with pytest.raises(ValueError, match=r"forbidden atlas"):
            sync_companion_labs._extract_anagen({vdphl_rel: bad_vdphl, chk_rel: bad_chk})

    # Anagen extractor rejects boolean/negative summary counts
    for bad_sum_patch in (
        {"atlas_2026_09_28_entry_count": True},
        {"earliest_days_remaining": True},
        {"imminent_deadlines_within_30_days": -1},
    ):
        bad_chk_counts = {**chk_clean, "summary": {**chk_clean["summary"], **bad_sum_patch}}
        with pytest.raises(ValueError):
            sync_companion_labs._extract_anagen({vdphl_rel: vdphl_clean, chk_rel: bad_chk_counts})

    # Regen extractor fails closed if remote_execution_via_desk_allowed is flipped to True
    regen_work = work_repos["regen-workbench"]
    regen_rel = "config/virtual-cell-adapters.json"
    regen_bad = json.loads((regen_work / regen_rel).read_text(encoding="utf-8"))
    regen_bad["remote_execution_via_desk_allowed"] = True
    with pytest.raises(ValueError, match=r"remote_execution_via_desk_allowed"):
        sync_companion_labs._extract_regen({regen_rel: regen_bad})

    vdphl_doc = {**vdphl_clean, "note": "forbidden link to " + sync_companion_labs.FORBIDDEN_ATLAS_SLUG.upper()}
    (anagen_work / vdphl_rel).write_text(json.dumps(vdphl_doc, indent=2) + "\n", encoding="utf-8")
    git_run(anagen_work, "add", vdphl_rel)
    git_run(anagen_work, "commit", "-m", "forbidden anagen cross-atlas ref")
    git_run(anagen_work, "push", "origin", "main")
    assert (
        sync_companion_labs.run_sync(
            absent_ws,
            repo_filter=["anagen"],
            dest_root=dest,
            remote=True,
            remote_base=str(remotes_dir),
        )
        == 1
    )


def test_sync_tools_share_ci_checker_and_enforce_loads_bounded(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from hub.json_guard import MAX_HUB_JSON_DEPTH
    from tools import _sync_common

    # 1. check_github_commit_ci is shared from tools._sync_common without lateral private re-export
    assert sync_companion_labs.check_github_commit_ci is _sync_common.check_github_commit_ci
    assert sync_humanoid_model.check_github_commit_ci is _sync_common.check_github_commit_ci
    assert not hasattr(sync_companion_labs, "_resolve_latest_suite_check_runs")

    # 2. sync_humanoid_model & sync_anthro_showcase reject depth-65, NaN, and float overflow on otherwise schema-valid JSON
    deep_val = ('{"a":' * (MAX_HUB_JSON_DEPTH + 1)) + "1" + ("}" * (MAX_HUB_JSON_DEPTH + 1))
    showcase_path = Path(__file__).resolve().parents[2] / sync_anthro_showcase.SHOWCASE_DEST_REL
    showcase_prefix = showcase_path.read_text(encoding="utf-8").rstrip()
    assert showcase_prefix.endswith("}")
    showcase_prefix = showcase_prefix[:-1]

    for suffix, pattern in (
        (f',"_extra":{deep_val}}}', r"nesting depth"),
        (',"_extra":NaN}', r"non-standard JSON constant"),
        (',"_extra":1e309}', r"non-finite JSON float"),
    ):
        hm_bytes = ('{"ok":true' + suffix).encode("ascii")
        with pytest.raises(ValueError, match=pattern):
            sync_humanoid_model.validate_payload_hygiene("bad.json", hm_bytes)
        sc_bytes = (showcase_prefix + suffix).encode("ascii")
        with pytest.raises(ValueError, match=pattern):
            sync_anthro_showcase.validate_showcase_bundle_bytes(sc_bytes, "bad.json")

    # 3. sync_portfolio_data.load_tier1_build_report rejects depth-65, overflow, and non-dict [] cleanly
    tier1_orig = sync_portfolio_data.TIER1_REPORT_PATH.read_text(encoding="utf-8").rstrip()
    assert tier1_orig.endswith("}")
    tier1_prefix = tier1_orig[:-1]
    for idx, (raw, pattern) in enumerate(
        (
            (f'{tier1_prefix},"_extra":{deep_val}}}', r"nesting depth"),
            (f'{tier1_prefix},"_extra":1e309}}', r"non-finite JSON float"),
            ("[]", r"Expected JSON object"),
        )
    ):
        bad_rep = tmp_path / f"bad_tier1_{idx}.json"
        bad_rep.write_text(raw, encoding="utf-8")
        monkeypatch.setattr(sync_portfolio_data, "TIER1_REPORT_PATH", bad_rep)
        with pytest.raises(ValueError, match=pattern):
            sync_portfolio_data.load_tier1_build_report()

    # 4. sync_portfolio_data.render_json enforces allow_nan=False
    with pytest.raises(ValueError):
        sync_portfolio_data.render_json({"bad": float("nan")})

    # 5. check_github_commit_ci rejects depth-65 and NaN payloads from gh api via loads_bounded
    sha = "b" * 40
    for bad_stdout, substr in (
        (f'{{"total_count":0,"check_runs":[],"_extra":{deep_val}}}', "nesting depth"),
        ('{"total_count":0,"check_runs":[],"_extra":NaN}', "non-standard"),
    ):
        def _bad_gh(*_args: Any, _out: str = bad_stdout, **_kwargs: Any) -> subprocess.CompletedProcess[str]:
            return subprocess.CompletedProcess(args=["gh", "api"], returncode=0, stdout=_out, stderr="")

        monkeypatch.setattr(subprocess, "run", _bad_gh)
        ok_ci, msg_ci = _sync_common.check_github_commit_ci("dylanstechmann", "anagen", sha)
        assert ok_ci is False and substr in msg_ci.lower(), msg_ci

    # 4. Iris stress summary extractor rejects bool/negative row counts and non-ASCII schema
    iris_docs_base = {
        "analysis/coupled-pk-optics-run-2026-12-06/summary.json": {
            "schema": "reversible-iris-color-change/coupled-pk-optics/1",
            "scenario_count": 1,
            "scenarios": [{"scenario_id": "s1", "peak_delta_E00": 6.0, "crosses_clear_shift_de00_ge_5": True}],
        },
        "analysis/pk-optics-uncertainty-run-2026-12-06/summary.json": {
            "schema": "reversible-iris-color-change/pk-optics-uncertainty/1",
            "sample_count_per_regimen": 10,
            "ode_integration_count": 20,
            "evaluation_row_count": 30,
            "parameter_order": ["k1"],
        },
        "analysis/gate_criteria.json": {"schema_version": "1.1", "gates": {"G1": {}}},
    }
    valid_stress = {
        "schema": "reversible-iris-color-change/structural-regimen-stress/1",
        "pulsed_dosing_row_count": 40,
        "recycling_q_row_count": 40,
        "optical_pathway_row_count": 36,
    }
    for bad_stress in (
        {**valid_stress, "schema": "bad\x07"},
        {**valid_stress, "pulsed_dosing_row_count": True},
        {**valid_stress, "recycling_q_row_count": -1},
        {**valid_stress, "optical_pathway_row_count": "36"},
    ):
        with pytest.raises(ValueError):
            sync_companion_labs._extract_iris(
                {**iris_docs_base, sync_companion_labs.IRIS_STRESS_SUMMARY_REL: bad_stress}
            )


def test_sync_tools_share_common_git_file_primitives_and_unistem_wave18_pin(tmp_path: Path) -> None:
    from tools import _sync_common

    shared_names = (
        "sha256_bytes",
        "is_hex",
        "render_json",
        "write_bytes_atomic",
        "validate_git_ref",
        "normalize_remote_fetch_ref",
        "fetch_remote_commit_into_bare",
        "is_git_repo",
        "resolve_source_commit_sha",
        "commit_exists_in_repo",
        "read_git_blob",
    )
    for name in shared_names:
        common_fn = getattr(_sync_common, name)
        assert getattr(sync_humanoid_model, name) is common_fn, f"sync_humanoid_model.{name} drifted from _sync_common"
        assert getattr(sync_companion_labs, name) is common_fn, f"sync_companion_labs.{name} drifted from _sync_common"
    assert sync_companion_labs.git_blob_exists is _sync_common.git_blob_exists

    # Verify fetch_remote_commit_into_bare supports both 3-arg (neutral label) and 4-arg callers
    src_repo = init_temp_repo(tmp_path, "sample-src", {"hello.txt": "ok\n"}, branch="main")
    expected_sha = git_run(src_repo, "rev-parse", "HEAD").stdout.strip()
    bare_3 = tmp_path / "bare-3.git"
    bare_4 = tmp_path / "bare-4.git"
    bare_3.mkdir()
    bare_4.mkdir()
    assert sync_humanoid_model.fetch_remote_commit_into_bare(bare_3, str(src_repo), "origin/main") == expected_sha
    assert (
        sync_companion_labs.fetch_remote_commit_into_bare(bare_4, str(src_repo), "origin/main", "sample-src")
        == expected_sha
    )
    assert _sync_common.read_git_blob(bare_3, expected_sha, "hello.txt") == b"ok\n"

    # Verify checked-in uniStemCourseSimulators Wave 20 summary pin
    uni_sum_path = _sync_common.REPO_ROOT / "project" / "data" / "companions" / "uniStemCourseSimulators.summary.json"
    uni_sum = json.loads(uni_sum_path.read_text(encoding="ascii"))
    va = uni_sum["verified_anchors"]
    ds = uni_sum["domain_summary"]
    assert va["unistem_degree_track_count"] == 26
    assert va["unistem_pathway_count"] == 11
    assert va["unistem_alignment_map_count"] == 1
    assert va["unistem_mapped_course_count"] == 106
    assert ds["track_group_counts"] == {"discipline": 22, "mission": 4}
    assert "track-semiconductors-photonics-microsystems" in ds["degree_track_ids"]
    assert "track-water-environmental-regenerative-infrastructure" in ds["degree_track_ids"]
    assert "track-biomedical-imaging-quantitative-diagnostics" in ds["degree_track_ids"]
    assert "track-geroscience-epigenetics-longevity-systems" in ds["degree_track_ids"]
    assert "track-bioanalytical-proteomics-cryopreservation" in ds["degree_track_ids"]
    assert "track-plasma-fusion-vacuum-cryogenic-engineering" in ds["degree_track_ids"]
    assert ds["safety_boundaries"] == {
        "academic_credit_or_equivalency_claimed": False,
        "non_credential_planning_only": True,
    }


def test_sync_common_security_timeout_redaction_and_unistem_wave18_run_sync(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    import os
    import shutil
    import subprocess
    import traceback
    from tools import _sync_common

    # 1. Hex validation is strictly lowercase across _sync_common and both sync tools
    assert _sync_common.is_hex("a" * 40, 40) is True
    assert _sync_common.is_hex("A" * 40, 40) is False
    assert sync_humanoid_model.is_hex("A" * 40, 40) is False
    assert sync_companion_labs.is_hex("A" * 40, 40) is False

    # 2. Git ref & remote target option-injection and control-char rejections + URL credential redaction
    for bad_ref in ("", "  main", "--upload-pack=evil", "refs/heads/a b", "main\x00x"):
        with pytest.raises(ValueError):
            _sync_common.validate_git_ref(bad_ref)
    for bad_norm in ("origin/", "refs/remotes/origin/", "origin/--upload-pack=evil"):
        with pytest.raises(ValueError):
            _sync_common.normalize_remote_fetch_ref(bad_norm)
    for bad_target in (
        "",
        "-oProxyCommand=x",
        "https://example.com/a\nb",
        "https://example.com/\x00",
        "https://user:my secret@github.com/o/r.git",
    ):
        with pytest.raises(ValueError):
            _sync_common.validate_remote_target(bad_target)
    with pytest.raises(ValueError):
        _sync_common.validate_remote_target(123)  # type: ignore[arg-type]

    # URL userinfo credentials must be redacted even with trailing CR/LF, internal spaces, or '@' in password/email
    for secret_tok, bad_url in (
        ("tok_SUPERSECRET99", "https://x-access-token:tok_SUPERSECRET99@github.com/o/r.git\n"),
        ("tok_CRSECRET", "https://x-access-token:tok_CRSECRET\r@github.com/o/r.git"),
        ("tok_SPACESECRET", "https://user:tok_SPACESECRET extra@github.com/o/r.git"),
        ("ssSECRET3", "https://user:p@ssSECRET3@github.com/o/r.git\n"),
    ):
        with pytest.raises(ValueError) as exc_target:
            _sync_common.validate_remote_target(bad_url)
        assert secret_tok not in str(exc_target.value)
        assert "[REDACTED]@" in str(exc_target.value)

    assert "ssSECRET3" not in _sync_common.redact_url_userinfo(
        "fatal: unable to access 'https://alice@corp.com:p@ssSECRET3@github.com/o/r.git/': 403"
    )

    # 3. is_git_repo rejects subdirectories inside a git repo; commit_exists_in_repo rejects ZERO/uppercase SHAs
    repo = init_temp_repo(tmp_path, "sub-check", {"nested/a.txt": "hi\n"}, branch="main")
    sha = git_run(repo, "rev-parse", "HEAD").stdout.strip()
    assert _sync_common.is_git_repo(repo) is True
    assert _sync_common.is_git_repo(repo / "nested") is False
    assert _sync_common.commit_exists_in_repo(repo, sha) is True
    assert _sync_common.commit_exists_in_repo(repo, _sync_common.ZERO_GIT_SHA) is False
    assert _sync_common.commit_exists_in_repo(repo, sha.upper()) is False
    assert _sync_common.git_blob_exists(repo, sha, "nested/a.txt") is True
    assert _sync_common.git_blob_exists(repo, sha, "nested/missing.txt") is False

    # 4. write_bytes_atomic cleans up temporary file on failure
    target_file = tmp_path / "atomic-out.json"
    real_replace = os.replace

    def fail_replace(src: Any, dst: Any) -> None:
        raise OSError("simulated replace error")

    monkeypatch.setattr(os, "replace", fail_replace)
    with pytest.raises(OSError, match="simulated replace error"):
        _sync_common.write_bytes_atomic(target_file, b'{"ok":true}\n')
    monkeypatch.setattr(os, "replace", real_replace)
    assert not target_file.exists()
    assert not list(tmp_path.glob(".*.tmp.*"))

    # 5. fetch_remote_commit_into_bare enforces timeouts + low-speed env, breaks __cause__ chain, and redacts URL credentials
    bare_dir = tmp_path / "bare-err.git"
    bare_dir.mkdir()
    real_run = subprocess.run

    def fake_timeout_run(cmd: list[str], *args: Any, **kwargs: Any) -> Any:
        if "init" in cmd:
            assert kwargs.get("timeout") == _sync_common.LOCAL_GIT_TIMEOUT_SEC
        if "fetch" in cmd:
            assert kwargs.get("timeout") == _sync_common.REMOTE_GIT_FETCH_TIMEOUT_SEC
            env = kwargs.get("env") or {}
            assert env.get("GIT_TERMINAL_PROMPT") == "0"
            assert env.get("GIT_HTTP_LOW_SPEED_LIMIT") == "1000"
            assert env.get("GIT_HTTP_LOW_SPEED_TIME") == "30"
            raise subprocess.TimeoutExpired(cmd=cmd, timeout=60)
        return real_run(cmd, *args, **kwargs)

    monkeypatch.setattr(subprocess, "run", fake_timeout_run)
    timeout_secret = "tok_" + "SECRET_TIMEOUT"
    timeout_url = f"https://user:{timeout_secret}@github.com/o/r.git"
    with pytest.raises(RuntimeError, match="Failed to fetch remote ref") as exc_to:
        _sync_common.fetch_remote_commit_into_bare(bare_dir, timeout_url, "main", "demo-repo")
    assert exc_to.value.__cause__ is None
    formatted_tb = "".join(traceback.format_exception(exc_to.value))
    assert timeout_secret not in formatted_tb
    assert "timed out after 60s" in str(exc_to.value)

    def fake_stderr_run(cmd: list[str], *args: Any, **kwargs: Any) -> Any:
        if "fetch" in cmd:
            return subprocess.CompletedProcess(
                cmd,
                128,
                stdout="",
                stderr="fatal: unable to access 'https://x-access-token:tok_LEAKME42@github.com/o/r.git/': 403",
            )
        return real_run(cmd, *args, **kwargs)

    monkeypatch.setattr(subprocess, "run", fake_stderr_run)
    with pytest.raises(RuntimeError, match="Failed to fetch remote ref") as exc_err:
        _sync_common.fetch_remote_commit_into_bare(
            bare_dir, "https://x-access-token:tok_LEAKME42@github.com/o/r.git", "main", "demo-repo"
        )
    assert "tok_LEAKME42" not in str(exc_err.value)
    assert "[REDACTED]@" in str(exc_err.value)

    # Local git helpers enforce LOCAL_GIT_TIMEOUT_SEC and handle TimeoutExpired / OSError safely
    for exc_factory in (
        lambda cmd: subprocess.TimeoutExpired(cmd=cmd, timeout=30),
        lambda cmd: OSError("git unavailable"),
    ):
        def fake_local_err(cmd: list[str], *args: Any, _f: Any = exc_factory, **kwargs: Any) -> Any:
            assert kwargs.get("timeout") == _sync_common.LOCAL_GIT_TIMEOUT_SEC
            raise _f(cmd)

        monkeypatch.setattr(subprocess, "run", fake_local_err)
        assert _sync_common.is_git_repo(repo) is False
        assert _sync_common.commit_exists_in_repo(repo, sha) is False
        with pytest.raises(RuntimeError):
            _sync_common.read_git_blob(repo, sha, "nested/a.txt")
        with pytest.raises(RuntimeError):
            _sync_common.git_blob_exists(repo, sha, "nested/a.txt")

        # Also test resolve_source_commit_sha when rev-parse itself fails (after is_git_repo succeeds)
        def fake_rev_parse_err(cmd: list[str], *args: Any, _f: Any = exc_factory, **kwargs: Any) -> Any:
            if "--verify" in cmd:
                assert kwargs.get("timeout") == _sync_common.LOCAL_GIT_TIMEOUT_SEC
                raise _f(cmd)
            return real_run(cmd, *args, **kwargs)

        monkeypatch.setattr(subprocess, "run", fake_rev_parse_err)
        with pytest.raises(RuntimeError):
            _sync_common.resolve_source_commit_sha(repo, "HEAD")

    monkeypatch.setattr(subprocess, "run", real_run)

    # 6. sync_companion_labs.run_sync + offline check on Wave 18 uniStemCourseSimulators fixture with track_group
    ws = tmp_path / "wave18-ws"
    ws.mkdir()
    init_temp_repo(
        ws,
        "uniStemCourseSimulators",
        {
            "content/curriculum-map.json": json.dumps(
                {
                    "schema_version": "1.0",
                    "pathways": [{"id": "pw-01", "course_ids": ["c-01", "c-02"]}],
                    "alignment_maps": [{"id": "map-01"}],
                    "degree_tracks": [
                        {
                            "id": "track-mission-01",
                            "track_group": "mission",
                            "non_credential_disclaimer": "Self-study planning only; no credit.",
                            "foundation_course_ids": ["c-01"],
                            "core_course_ids": [],
                            "advanced_or_queued_course_ids": [],
                        },
                        {
                            "id": "track-disc-01",
                            "track_group": "discipline",
                            "non_credential_disclaimer": "Self-study planning only; no credit.",
                            "foundation_course_ids": ["c-02"],
                            "core_course_ids": ["c-03"],
                            "advanced_or_queued_course_ids": [],
                        },
                        {
                            "id": "track-disc-02",
                            "track_group": "discipline",
                            "non_credential_disclaimer": "Self-study planning only; no credit.",
                            "foundation_course_ids": ["c-01"],
                            "core_course_ids": [],
                            "advanced_or_queued_course_ids": ["c-04"],
                        },
                    ],
                },
                indent=2,
            )
            + "\n",
        },
        branch="main",
    )
    dest = tmp_path / "dest-wave18"
    shutil.copytree(
        _sync_common.REPO_ROOT / "project" / "data" / "companions",
        dest / "project" / "data" / "companions",
    )
    rc = sync_companion_labs.run_sync(
        workspace_dir=ws,
        dest_root=dest,
        repo_filter=["uniStemCourseSimulators"],
        ref_overrides={"uniStemCourseSimulators": "HEAD"},
        remote=False,
    )
    assert rc == 0, "wave18 run_sync failed"
    emitted_path = dest / "project" / "data" / "companions" / "uniStemCourseSimulators.summary.json"
    emitted = json.loads(emitted_path.read_text(encoding="ascii"))
    assert emitted["verified_anchors"] == {
        "unistem_alignment_map_count": 1,
        "unistem_degree_track_count": 3,
        "unistem_mapped_course_count": 4,
        "unistem_pathway_count": 1,
    }
    assert emitted["domain_summary"]["track_group_counts"] == {"discipline": 2, "mission": 1}
    assert (
        sync_companion_labs.run_check(
            workspace_dir=ws,
            explicit_workspace=False,
            dest_root=dest,
            offline=True,
            repo_filter=["uniStemCourseSimulators"],
        )
        == 0
    )


def test_sync_companion_labs_diaper_changing_machines_pin_and_fail_closed(tmp_path: Path) -> None:
    remotes_dir, work_repos = _create_bare_companion_remotes(tmp_path, include_iris_stress=True)
    absent_ws = tmp_path / "absent-ws"
    dest = tmp_path / "sim-dest"
    dest.mkdir()

    assert sync_companion_labs.run_sync(absent_ws, dest_root=dest, remote=True, remote_base=str(remotes_dir)) == 0
    assert sync_companion_labs.run_check(absent_ws, explicit_workspace=False, offline=True, dest_root=dest) == 0

    dcm_sum = json.loads(
        (dest / "project/data/companions/diaper-changing-machines.summary.json").read_text(encoding="ascii")
    )
    assert dcm_sum["zone_id"] == "bio_wing"
    assert dcm_sum["verified_anchors"]["dcm_machine_count"] == 14
    assert dcm_sum["verified_anchors"]["dcm_tier_a_automated_count"] == 5
    assert dcm_sum["verified_anchors"]["dcm_tier_a_zero_elec_count"] == 2
    assert dcm_sum["verified_anchors"]["dcm_btp_rehearsal_passed"] == 30
    assert dcm_sum["verified_anchors"]["dcm_btp_rehearsal_total"] == 30
    assert dcm_sum["verified_anchors"]["dcm_closed_loop_fault_scenario_count"] == 9
    assert dcm_sum["domain_summary"]["mujoco_version"] == "4.1.0"
    assert dcm_sum["domain_summary"]["safety_boundaries"]["hardware_status"] == "unmeasured"
    assert dcm_sum["domain_summary"]["safety_boundaries"]["simulation_only"] is True
    assert dcm_sum["domain_summary"]["safety_boundaries"]["physical_operation_authorized"] is False

    # Mutated safety boundaries on diaper-changing-machines must fail closed during remote sync
    dcm_work = work_repos["diaper-changing-machines"]
    base_files = make_diaper_changing_machines_fixture_files()
    bad_mutations = [
        ("machines/home-fit-summary.json", '"ordinary_task_benchmarks_accepted_as_proof": false', '"ordinary_task_benchmarks_accepted_as_proof": true'),
        ("machines/btp-test-rig-summary.json", '"hardware_status": "unmeasured"', '"hardware_status": "measured"'),
        ("machines/btp-test-rig-summary.json", '"simulation_rehearsal_only": true', '"simulation_rehearsal_only": false'),
        ("machines/btp-test-rig-summary.json", '"passed_checks": 30', '"passed_checks": 31'),
        ("machines/closed-loop-sim-summary.json", '"software_safety_reliance": false', '"software_safety_reliance": true'),
    ]
    for rel_path, old_s, new_s in bad_mutations:
        orig_text = base_files[rel_path]
        assert old_s in orig_text
        commit_file(dcm_work, rel_path, orig_text.replace(old_s, new_s, 1), f"bad mutation {rel_path}")
        git_run(dcm_work, "push", "origin", "main")
        assert (
            sync_companion_labs.run_sync(
                absent_ws,
                repo_filter=["diaper-changing-machines"],
                dest_root=dest,
                remote=True,
                remote_base=str(remotes_dir),
            )
            == 1
        )
        # Restore valid content before testing next mutation
        commit_file(dcm_work, rel_path, orig_text, f"restore {rel_path}")
        git_run(dcm_work, "push", "origin", "main")

    # Checked-in offline diaper-changing-machines pin matches Milestone 19 expectations
    checked_in_dcm = json.loads(
        (sync_companion_labs.REPO_ROOT / "project/data/companions/diaper-changing-machines.summary.json").read_text(
            encoding="ascii"
        )
    )
    assert checked_in_dcm["verified_anchors"]["dcm_machine_count"] == 14
    assert checked_in_dcm["verified_anchors"]["dcm_btp_rehearsal_passed"] == 30
    assert checked_in_dcm["verified_anchors"]["dcm_btp_rehearsal_total"] == 30
    assert checked_in_dcm["verified_anchors"]["dcm_closed_loop_fault_scenario_count"] == 9
    assert checked_in_dcm["domain_summary"]["safety_boundaries"]["hardware_status"] == "unmeasured"


def test_sync_companion_labs_bioprint_gpu_studies_and_iris_wave29_optional_sync_and_fail_closed(
    tmp_path: Path,
) -> None:
    remotes_dir, work_repos = _create_bare_companion_remotes(tmp_path, include_iris_stress=True)
    absent_ws = tmp_path / "absent-ws"
    dest = tmp_path / "sim-dest"
    dest.mkdir()

    valid_gpu = {
        "schema": "bioprinting-workbench/gpu-studies-manifest/1",
        "generatedAt": "2026-12-28T00:00:00Z",
        "synthetic_in_silico_gpu_study": True,
        "not_wet_lab_validated": True,
        "not_independently_scientifically_reviewed": True,
        "totalBytes": 30000,
        "maxTotalBytes": 262144,
        "artifacts": [
            {
                "id": "study-a",
                "schema": "bioprinting-workbench/gpu-study/1",
                "bytes": 30000,
                "maxBytes": 65536,
                "sha256": "a" * 64,
            }
        ],
    }
    valid_w29 = {
        "schema": "reversible-iris-color-change/bace-wave29-receipt/1",
        "wave": 29,
        "output_count": 8,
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
    bp_work = work_repos["bioprinting-workbench"]
    iris_work = work_repos["reversible-iris-color-change"]
    commit_file(bp_work, sync_companion_labs.BIOPRINT_GPU_STUDIES_MANIFEST_REL, json.dumps(valid_gpu) + "\n", "add gpu")
    git_run(bp_work, "push", "origin", "main")
    commit_file(iris_work, sync_companion_labs.IRIS_BACE_WAVE29_RECEIPT_REL, json.dumps(valid_w29) + "\n", "add w29")
    git_run(iris_work, "push", "origin", "main")

    assert sync_companion_labs.run_sync(absent_ws, dest_root=dest, remote=True, remote_base=str(remotes_dir)) == 0
    assert sync_companion_labs.run_check(absent_ws, explicit_workspace=False, offline=True, dest_root=dest) == 0

    bp_sum = json.loads((dest / "project/data/companions/bioprinting-workbench.summary.json").read_text(encoding="ascii"))
    assert bp_sum["verified_anchors"]["bioprint_gpu_study_count"] == 1
    assert bp_sum["domain_summary"]["safety_boundaries"]["not_wet_lab_validated"] is True
    assert sync_companion_labs.BIOPRINT_GPU_STUDIES_MANIFEST_REL in bp_sum["source_files"]

    iris_sum = json.loads(
        (dest / "project/data/companions/reversible-iris-color-change.summary.json").read_text(encoding="ascii")
    )
    assert iris_sum["verified_anchors"]["iris_bace_wave29_output_count"] == 8
    assert iris_sum["domain_summary"]["safety_boundaries"]["native_gate_cleared"] is False
    assert sync_companion_labs.IRIS_BACE_WAVE29_RECEIPT_REL in iris_sum["source_files"]

    # Mutated safety boundaries on optional GPU studies & Wave 29 receipt must fail closed
    for bad_gpu in (
        {**valid_gpu, "not_wet_lab_validated": False},
        {**valid_gpu, "totalBytes": 300000},
    ):
        commit_file(bp_work, sync_companion_labs.BIOPRINT_GPU_STUDIES_MANIFEST_REL, json.dumps(bad_gpu) + "\n", "bad gpu")
        git_run(bp_work, "push", "origin", "main")
        assert (
            sync_companion_labs.run_sync(
                absent_ws,
                repo_filter=["bioprinting-workbench"],
                dest_root=dest,
                remote=True,
                remote_base=str(remotes_dir),
            )
            == 1
        )

    for bad_w29 in (
        {**valid_w29, "claims": {**valid_w29["claims"], "native_gate_cleared": True}},
        {**valid_w29, "flags": {**valid_w29["flags"], "candidate_promotion_allowed": True}},
    ):
        commit_file(iris_work, sync_companion_labs.IRIS_BACE_WAVE29_RECEIPT_REL, json.dumps(bad_w29) + "\n", "bad w29")
        git_run(iris_work, "push", "origin", "main")
        assert (
            sync_companion_labs.run_sync(
                absent_ws,
                repo_filter=["reversible-iris-color-change"],
                dest_root=dest,
                remote=True,
                remote_base=str(remotes_dir),
            )
            == 1
        )

