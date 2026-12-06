"""Unit tests for pinned upstream sync in tools/sync_humanoid_model.py and tools/sync_portfolio_data.py."""

from __future__ import annotations

import hashlib
import json
from pathlib import Path
from typing import Any

import pytest

from hub.tests.conftest import commit_file, git_run, init_temp_repo
from tools import sync_humanoid_model, sync_portfolio_data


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
