"""Shared pytest helpers creating isolated temporary git repositories in tmp_path."""

from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path
from typing import Any

# Ensure repository root is importable under `uv run --no-project ... pytest hub/tests`
_REPO_ROOT = Path(__file__).resolve().parents[2]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))


def git_run(repo_dir: Path, *args: str, check: bool = True, unset_user: bool = False) -> subprocess.CompletedProcess[str]:
    """Run git against a temporary repository in tmp_path."""
    env = {
        "PATH": os.environ.get("PATH", ""),
        "HOME": str(repo_dir.parent / ".fake-home"),
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_TERMINAL_PROMPT": "0",
        "LC_ALL": "C",
    }
    Path(env["HOME"]).mkdir(parents=True, exist_ok=True)
    cmd = ["git", "-C", str(repo_dir)]
    if not unset_user:
        cmd.extend(["-c", "user.name=Test User", "-c", "user.email=test@example.invalid"])
    cmd.extend(args)
    return subprocess.run(cmd, env=env, capture_output=True, text=True, check=check)


def init_temp_repo(
    workspace: Path,
    name: str,
    files: dict[str, str] | None = None,
    *,
    branch: str = "main",
    configure_user: bool = True,
) -> Path:
    """Create a fresh temporary git repository under `workspace / name`."""
    repo = workspace / name
    repo.mkdir(parents=True, exist_ok=True)
    git_run(repo, "init", "-b", branch)
    if configure_user:
        git_run(repo, "config", "user.name", "Test User")
        git_run(repo, "config", "user.email", "test@example.invalid")

    initial = files if files is not None else {"README.md": f"# {name}\n"}
    for rel, content in initial.items():
        fp = repo / rel
        fp.parent.mkdir(parents=True, exist_ok=True)
        fp.write_text(content, encoding="utf-8")

    git_run(repo, "add", ".")
    git_run(repo, "commit", "-m", "initial commit")
    return repo


def commit_file(repo: Path, rel_path: str, content: str, message: str = "update file") -> str:
    """Write and commit a file inside a temporary git repo, returning new HEAD SHA."""
    fp = repo / rel_path
    fp.parent.mkdir(parents=True, exist_ok=True)
    fp.write_text(content, encoding="utf-8")
    git_run(repo, "add", rel_path)
    git_run(repo, "commit", "-m", message)
    return git_run(repo, "rev-parse", "HEAD").stdout.strip()


def write_registry_file(path: Path, repos: list[dict[str, Any]]) -> Path:
    payload = {
        "schema": "living-settlement-hub/registry/1",
        "repos": repos,
    }
    path.write_text(json.dumps(payload, indent=2, ensure_ascii=True) + "\n", encoding="ascii")
    return path


def make_repo_spec(
    repo_id: str,
    *,
    hub_port: int = 8701,
    zone_id: str = "robot_workshop",
    feed_adapter: str = "generic",
    ui: dict[str, Any] | None = None,
    actions: list[dict[str, Any]] | None = None,
    rel_path: str | None = None,
) -> dict[str, Any]:
    return {
        "id": repo_id,
        "title": f"Test {repo_id}",
        "rel_path": rel_path if rel_path is not None else repo_id,
        "zone_id": zone_id,
        "description": f"Temporary test repository {repo_id}",
        "feed_adapter": feed_adapter,
        "ui": ui if ui is not None else {"kind": "cli", "hub_port": hub_port},
        "actions": actions if actions is not None else [],
    }


def make_follow_me_drone_fixture_files(*, include_baseline_geometry: bool = False) -> dict[str, str]:
    """Return a valid fail-closed follow-me-drone-agent R3 SPC + operations-contribution fixture."""
    lip_table: dict[str, Any] = {
        "auto_applied": False,
        "cad_file_modified": False,
        "row_count": 15,
        "clearing_row_count": 10,
        "non_clearing_row_count": 5,
    }
    if include_baseline_geometry:
        lip_table["baseline_geometry"] = {"baseline_r2_slicer_pla_grams": 13.33}

    spc_doc = {
        "schema": "follow-me-drone-r3-spc-batch-and-lip-trade/1",
        "scenario_id": "settlement-007",
        "all_cad_parts_unprinted": True,
        "measured_hardware_mass_or_time": False,
        "nothing_has_flown": True,
        "owner_measurement_pending": True,
        "physical_flight_ready": False,
        "physical_operation_authorized": False,
        "r3_printed": False,
        "r4_tested": False,
        "r5_released": False,
        "resolves_human_gate": False,
        "synthetic": True,
        "hardware_readiness": "R0",
        "spc_batch_harness": {
            "mutates_repository_state": False,
            "adversarial_attack_classes": [
                "pii_injection",
                "r5_release_claim",
                "over_solid_stl_mass",
                "host_workspace_path_leak",
            ],
            "evaluated_parts": ["flex_test_bars", "fit_gauge", "thrust_stand", "tag_enclosure"],
            "batches": [{"id": f"b{i}"} for i in range(48)],
            "summary": {
                "adversarial_samples_accepted": 0,
                "all_samples_preserve_r3_false_r5_false_flight_false": True,
                "total_batches": 48,
            },
        },
        "tag_enclosure_lip_trade_table": lip_table,
    }
    ops_doc = {
        "schema": "operations-contribution/5",
        "scenario_id": "settlement-007",
        "zone_id": "drone-ops",
        "gates": [{"id": f"g{i}"} for i in range(7)],
        "capabilities": [{"id": f"cap{i}"} for i in range(4)],
        "tasks": [{"id": f"t{i}"} for i in range(4)],
    }
    return {
        "examples/settlement-007/r3-spc-batch-and-lip-trade.json": json.dumps(spc_doc, indent=2) + "\n",
        "examples/settlement-007/operations-contribution.json": json.dumps(ops_doc, indent=2) + "\n",
    }


def make_geroscience_compound_atlas_fixture_files() -> dict[str, str]:
    """Return a valid fail-closed geroscience-compound-atlas site/research-catalog.json fixture."""
    program_ids = [
        "biological_age",
        "caffeine_reversal",
        "epitalon_oral",
        "mots_oral",
        "other_stimulants",
        "rapamycin_reproduction",
        "slu915_oral",
        "ss31_cost",
        "ss31_duration",
        "ss31_oral",
    ]
    role_specs = [
        ("confirmed_transformation_product", 3, "slu915"),
        ("identity_reference_only", 1, "peptides"),
        ("published_biological_reference", 10, "ss31"),
        ("unvalidated_comparison", 14, "peptides"),
    ]
    records: list[dict[str, Any]] = []
    rec_idx = 0
    for role_name, count, default_ds in role_specs:
        for i in range(count):
            ds_id = default_ds if i > 0 or role_name != "unvalidated_comparison" else "slu915"
            records.append(
                {
                    "id": f"{ds_id}:rec_{rec_idx:02d}",
                    "dataset_id": ds_id,
                    "graph_role": role_name,
                }
            )
            rec_idx += 1

    catalog_doc = {
        "schema_version": 1,
        "status": "review_navigation_and_decision_branches_not_drug_or_evidence_ranking",
        "snapshot_date": "2026-10-09",
        "programs": [{"id": pid, "name": pid.replace("_", " ").title()} for pid in program_ids],
        "records": records,
        "role_counts": {role_name: count for role_name, count, _ds in role_specs},
        "role_definitions": {role_name: f"Definition for {role_name}" for role_name, _c, _ds in role_specs},
        "input_provenance": [
            {
                "path": f"studies/study-{i}/structural_comparators.json",
                "sha256": f"{i}" * 64,
                "archive_limits": ["Simulation and archive review only; no clinical claim."],
            }
            for i in range(1, 4)
        ],
        "limits": [
            "No new literature search, human validation or owner source review is implied.",
            "Roles are explicit reviewed mappings, not atlas evidence grades or efficacy rankings.",
            "Archive qualifications retain their original field names and scope.",
            "Descriptors, exact/monoisotopic masses and nominal charges are not pooled across conventions.",
            "No graph or program is selected for human administration.",
        ],
    }
    return {
        "site/research-catalog.json": json.dumps(catalog_doc, indent=2) + "\n",
    }


def make_diaper_changing_machines_fixture_files() -> dict[str, str]:
    """Return a valid fail-closed diaper-changing-machines 3-file fixture."""
    sb = {
        "simulation_only": True,
        "physical_operation_authorized": False,
        "manufacturing_release": False,
        "human_review_required": True,
        "ordinary_task_benchmarks_accepted_as_proof": False,
    }
    home_fit_doc = {
        "schema": "diaper-changing-machines/home-fit/1",
        "status_boundary": sb,
        "machines": [{"code": f"M{i:02d}"} for i in range(1, 15)],
        "track_summary": {
            "tier_a_automated_home": ["M01", "M02", "M03", "M04", "M05"],
            "tier_a_zero_electronics_home": ["M06", "M07"],
            "tier_b_conditional_home": ["M08", "M09", "M10"],
            "tier_c_not_home_class": ["M11", "M12", "M13", "M14"],
            "doorway_pass_count": 10,
            "single_person_carryable_count": 3,
            "home_stability_tested_count": 11,
        },
    }
    btp_rig_doc = {
        "schema": "diaper-changing-machines/btp-test-rig-summary/1",
        "status_boundary": sb,
        "hardware_status": "unmeasured",
        "simulation_rehearsal_only": True,
        "mujoco_version": "4.1.0",
        "mujoco_virtual_rehearsals": {
            "simulation_rehearsal_only": True,
            "hardware_status": "unmeasured",
            "passed_checks": 30,
            "total_checks": 30,
        },
        "rig_cad_summary": {
            "part_count": 76,
            "subassembly_count": 6,
            "floor_clip_count": 0,
            "interference_count": 0,
        },
    }
    closed_loop_doc = {
        "schema": "diaper-changing-machines/closed-loop-sim-summary/1",
        "status_boundary": sb,
        "hardware_status": "unmeasured",
        "software_safety_reliance": False,
        "bench_measurements": [],
        "mujoco_version": "4.1.0",
        "overall_status": "pass",
        "active_faults": {
            "fault_stuck_blower_on": {"passed": True},
            "fault_motor_stall": [{"id": f"m{i}"} for i in range(8)],
        },
    }
    return {
        "machines/home-fit-summary.json": json.dumps(home_fit_doc, indent=2) + "\n",
        "machines/btp-test-rig-summary.json": json.dumps(btp_rig_doc, indent=2) + "\n",
        "machines/closed-loop-sim-summary.json": json.dumps(closed_loop_doc, indent=2) + "\n",
    }
