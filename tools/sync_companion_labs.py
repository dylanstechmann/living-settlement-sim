#!/usr/bin/env python3
"""Read-only committed-ref sync & verification tool for companion research labs.

Reads committed domain artifacts strictly from Git object storage
(`git show <sha>:<path>`) across all configured companion research repositories -- either
from isolated temporary bare fetches (`--remote`, touching zero sibling
workspace directories) or local committed refs -- and emits compact canonical
ASCII summary extracts plus an exact SHA-256/byte-size pin manifest in
`project/data/companions/companion-labs-pin.json` with zero host path leaks.

Usage:
  python3 -B tools/sync_companion_labs.py --remote [--remote-base URL_OR_PATH] [--require-green-ci] [--keep-pin-on-skip]
  python3 -B tools/sync_companion_labs.py [--workspace PATH] [--repo ID] [--ref ID=REF]
  python3 -B tools/sync_companion_labs.py --check [--workspace PATH] [--repo ID] [--ref ID=REF]
  python3 -B tools/sync_companion_labs.py --check --offline
"""

from __future__ import annotations

import argparse
import re
import sys
import tempfile
from pathlib import Path
from typing import Any, Callable

REPO_ROOT = Path(__file__).resolve().parents[1]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from hub.companion_validators import (  # noqa: E402
    AWS_SAFETY_BOUNDARIES,
    BIOPRINT_GPU_SAFETY_BOUNDARIES,
    DCM_SAFETY_BOUNDARIES,
    DWPM_SAFETY_BOUNDARIES,
    FMD_SAFETY_BOUNDARIES,
    GCA_REQUIRED_STATUS as GCA_REQUIRED_STATUS,
    GCA_SAFETY_BOUNDARIES,
    IRIS_WAVE29_SAFETY_BOUNDARIES,
    UNISTEM_SAFETY_BOUNDARIES,
    ascii_safe as _ascii_safe,
    contains_forbidden_slug,
    is_printable_ascii as _is_printable_ascii,
    parse_aerial_workload_study_docs,
    parse_bioprinting_gpu_studies_manifest,
    parse_diaper_changing_machines_docs,
    parse_dog_walk_potty_machines_docs,
    parse_follow_me_drone_docs,
    parse_geroscience_compound_atlas_catalog,
    parse_iris_wave29_receipt,
    parse_unistem_curriculum_map,
    require_finite_float as _require_finite_float,
    require_nonneg_int as _require_nonneg_int,
)
from hub.json_guard import loads_bounded  # noqa: E402
from tools._sync_common import (  # noqa: E402
    check_github_commit_ci as check_github_commit_ci,
    commit_exists_in_repo as commit_exists_in_repo,
    fetch_remote_commit_into_bare as fetch_remote_commit_into_bare,
    git_blob_exists as git_blob_exists,
    is_git_repo as is_git_repo,
    is_hex as is_hex,
    normalize_remote_fetch_ref as normalize_remote_fetch_ref,
    read_git_blob as read_git_blob,
    render_json as render_json,
    resolve_source_commit_sha as resolve_source_commit_sha,
    sha256_bytes as sha256_bytes,
    validate_git_ref as validate_git_ref,
    validate_remote_target as validate_remote_target,
    write_bytes_atomic as write_bytes_atomic,
)

DEFAULT_WORKSPACE_DIR = REPO_ROOT.parent
DEFAULT_REMOTE_BASE = "https://github.com/dylanstechmann"

COMPANIONS_DIR_REL = "/".join(("project", "data", "companions"))
COMPANION_PIN_REL = f"{COMPANIONS_DIR_REL}/companion-labs-pin.json"
COMPANION_PIN_SCHEMA = "living-settlement-sim/companion-labs-pin/1"
COMPANION_SUMMARY_SCHEMA = "living-settlement-sim/companion-lab-summary/1"
ZERO_GIT_SHA = "0" * 40

FORBIDDEN_HOST_TOKENS: tuple[str, ...] = (
    "/" + "workspace/",
    "/" + "home/",
    "/" + "Users/",
    "C:" + "\\",
)
WINDOWS_HOST_DRIVE_RE = re.compile(r"(?:^|[^A-Za-z0-9_])[A-Za-z]:\\")
FORBIDDEN_ATLAS_SLUG = "-".join(("geroscience", "compound", "atlas"))
GITHUB_OWNER_BASE_RE = re.compile(
    r"^(?:https?://github\.com/|ssh://git@github\.com/|git@github\.com:)([A-Za-z0-9_.-]+)/?$"
)

CiCheckerFn = Callable[[str, str], tuple[bool, str]]


def _has_host_path(text: str) -> bool:
    if any(tok in text for tok in FORBIDDEN_HOST_TOKENS):
        return True
    return WINDOWS_HOST_DRIVE_RE.search(text) is not None


def _scan_no_host_paths(node: Any, label: str) -> None:
    stack: list[Any] = [node]
    while stack:
        cur = stack.pop()
        if isinstance(cur, dict):
            for k, v in cur.items():
                if isinstance(k, str) and _has_host_path(k):
                    raise ValueError(f"Forbidden host path token in key of {label}")
                if isinstance(v, (dict, list)):
                    stack.append(v)
                elif isinstance(v, str) and _has_host_path(v):
                    raise ValueError(f"Forbidden host path token in string of {label}")
        elif isinstance(cur, list):
            for item in cur:
                if isinstance(item, (dict, list)):
                    stack.append(item)
                elif isinstance(item, str) and _has_host_path(item):
                    raise ValueError(f"Forbidden host path token in array item of {label}")


def validate_ascii_json_bytes(rel_label: str, raw: bytes) -> dict[str, Any]:
    if len(raw) == 0:
        raise ValueError(f"Empty JSON artifact: {rel_label}")
    if any(b >= 128 for b in raw):
        raise ValueError(f"Non-ASCII bytes found in {rel_label}")
    text = raw.decode("ascii")
    if _has_host_path(text):
        raise ValueError(f"Forbidden host path token found in {rel_label}")
    parsed = loads_bounded(text)
    if not isinstance(parsed, dict):
        raise ValueError(f"Expected JSON object in {rel_label}")
    return parsed


def parse_upstream_json(rel_label: str, raw: bytes) -> dict[str, Any]:
    if len(raw) == 0:
        raise ValueError(f"Empty upstream artifact: {rel_label}")
    text = raw.decode("utf-8")
    parsed = loads_bounded(text)
    if not isinstance(parsed, dict):
        raise ValueError(f"Expected JSON object in upstream {rel_label}")
    _scan_no_host_paths(parsed, rel_label)
    return parsed


def resolve_repo_remote_url(remote_base: str, repo_id: str) -> str:
    base = validate_remote_target(remote_base)
    if base.startswith(("https://", "http://", "ssh://", "git://", "git@")):
        base_clean = base.rstrip("/")
        return f"{base_clean}/{repo_id}.git"
    if base.startswith("file://"):
        raw_dir = base[len("file://") :].rstrip("/")
        p_git = Path(raw_dir) / f"{repo_id}.git"
        p_plain = Path(raw_dir) / repo_id
        if p_git.exists():
            return f"file://{p_git.resolve().as_posix()}"
        if p_plain.exists():
            return f"file://{p_plain.resolve().as_posix()}"
        return f"file://{raw_dir}/{repo_id}.git"
    base_dir = Path(base)
    p_git = base_dir / f"{repo_id}.git"
    p_plain = base_dir / repo_id
    if p_git.exists():
        return str(p_git.resolve())
    if p_plain.exists():
        return str(p_plain.resolve())
    return str(p_git)


def parse_github_owner_from_base(remote_base: str) -> str | None:
    cleaned = remote_base.strip()
    m = GITHUB_OWNER_BASE_RE.fullmatch(cleaned)
    if m is None:
        return None
    return m.group(1)


# ==============================================================================
# Per-Repo Deterministic Summary Extractors (Pure ASCII Output)
# ==============================================================================

IRIS_STRESS_SUMMARY_REL = "/".join(
    ("analysis", "structural-regimen-stress-run-2026-12-07", "summary.json")
)
IRIS_MST_SUMMARY_REL = "/".join(
    ("analysis", "mst-cross-source-run-2026-12-11", "summary.json")
)
IRIS_WASHOUT_RECEIPT_REL = "/".join(
    ("analysis", "washout-identifiability-sweep-run-2026-12-15", "receipt.json")
)
IRIS_BACE_TRIAGE_RECEIPT_REL = "/".join(
    ("analysis", "bace-compound-triage-run-2026-12-22", "receipt.json")
)
IRIS_BACE_ASSAY_RECEIPT_REL = "/".join(
    ("analysis", "bace-assay-readiness-run-2026-12-22", "receipt.json")
)
IRIS_BACE_WAVE29_RECEIPT_REL = "/".join(
    ("analysis", "bace-wave29-native-recognition-audit-run-2026-12-25", "receipt.json")
)
BIOPRINT_GPU_STUDIES_MANIFEST_REL = "/".join(("assets", "gpu-studies", "manifest.json"))


def _extract_iris(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    coupled = docs["analysis/coupled-pk-optics-run-2026-12-06/summary.json"]
    uncert = docs["analysis/pk-optics-uncertainty-run-2026-12-06/summary.json"]
    gates_doc = docs["analysis/gate_criteria.json"]

    scenarios = coupled.get("scenarios", [])
    if not isinstance(scenarios, list) or not scenarios:
        raise ValueError("Iris coupled summary requires non-empty scenarios list")

    scenario_ids: list[str] = []
    peak_deltas: list[float] = []
    clear_shift_count = 0
    for sc in scenarios:
        if not isinstance(sc, dict):
            continue
        sid = _ascii_safe(sc.get("scenario_id", ""), 80)
        if sid and sid not in scenario_ids:
            scenario_ids.append(sid)
        p_de = sc.get("peak_delta_E00")
        if isinstance(p_de, (int, float)) and not isinstance(p_de, bool):
            peak_deltas.append(float(p_de))
        if sc.get("crosses_clear_shift_de00_ge_5") is True:
            clear_shift_count += 1

    gates_obj = gates_doc.get("gates", {})
    gate_ids = sorted(_ascii_safe(k, 80) for k in gates_obj.keys()) if isinstance(gates_obj, dict) else []

    anchors: dict[str, Any] = {
        "iris_coupled_scenario_count": int(coupled.get("scenario_count", len(scenarios))),
        "iris_clear_shift_scenario_count": clear_shift_count,
        "iris_max_peak_delta_e00": round(max(peak_deltas), 4) if peak_deltas else 0.0,
        "iris_lhs_samples_per_regimen": int(uncert["sample_count_per_regimen"]),
        "iris_ode_integrations": int(uncert["ode_integration_count"]),
        "iris_uncertainty_eval_rows": int(uncert["evaluation_row_count"]),
        "iris_gate_count": len(gate_ids),
    }
    domain_summary: dict[str, Any] = {
        "coupled_schema": _ascii_safe(coupled.get("schema", "")),
        "uncertainty_schema": _ascii_safe(uncert.get("schema", "")),
        "gate_criteria_schema_version": _ascii_safe(gates_doc.get("schema_version", "")),
        "generated_date": _ascii_safe(coupled.get("generated_date", "")),
        "scenario_ids": sorted(scenario_ids),
        "parameter_order": [_ascii_safe(p, 80) for p in uncert.get("parameter_order", []) if isinstance(p, str)],
        "gate_ids": gate_ids,
        "safety_boundaries": {
            "confirmatory_claim_allowed": False,
            "human_intervention_authorized": False,
            "pooled_across_scenarios": False,
            "simulation_only": True,
        },
    }

    if IRIS_STRESS_SUMMARY_REL in docs:
        stress = docs[IRIS_STRESS_SUMMARY_REL]
        raw_stress_schema = stress.get("schema")
        if (
            not isinstance(raw_stress_schema, str)
            or not raw_stress_schema.strip()
            or not _is_printable_ascii(raw_stress_schema.strip())
        ):
            raise ValueError("Iris stress summary requires non-empty printable ASCII schema")
        anchors["iris_stress_pulsed_rows"] = _require_nonneg_int(
            stress.get("pulsed_dosing_row_count"), "iris stress pulsed_dosing_row_count"
        )
        anchors["iris_stress_recycling_rows"] = _require_nonneg_int(
            stress.get("recycling_q_row_count"), "iris stress recycling_q_row_count"
        )
        anchors["iris_stress_optical_rows"] = _require_nonneg_int(
            stress.get("optical_pathway_row_count"), "iris stress optical_pathway_row_count"
        )
        domain_summary["iris_stress_schema"] = raw_stress_schema.strip()[:120]

    if IRIS_MST_SUMMARY_REL in docs:
        mst = docs[IRIS_MST_SUMMARY_REL]
        mst_counts = mst.get("counts")
        if not isinstance(mst_counts, dict):
            raise ValueError("Iris MST cross-source summary requires counts dict")
        anchors["iris_mst_probe_count"] = _require_nonneg_int(mst_counts.get("probes"), "iris mst counts.probes")
        anchors["iris_mst_table2_rows"] = _require_nonneg_int(
            mst_counts.get("table_2_rows"), "iris mst counts.table_2_rows"
        )
        anchors["iris_mst_table3_rows"] = _require_nonneg_int(
            mst_counts.get("table_3_rows"), "iris mst counts.table_3_rows"
        )

    if IRIS_WASHOUT_RECEIPT_REL in docs:
        wash = docs[IRIS_WASHOUT_RECEIPT_REL]
        wash_schema = _ascii_safe(wash.get("schema", ""))
        if not wash_schema:
            raise ValueError("Iris washout identifiability receipt requires non-empty schema")
        for flag in ("wet_lab_work", "ocular_or_clinical_claims", "biological_or_clinical_validation"):
            if wash.get(flag) is not False:
                raise ValueError(f"Iris washout receipt requires {flag} == False")
        domain_summary["iris_washout_sweep_schema"] = wash_schema

    if IRIS_BACE_TRIAGE_RECEIPT_REL in docs:
        triage = docs[IRIS_BACE_TRIAGE_RECEIPT_REL]
        triage_schema = _ascii_safe(triage.get("schema", ""))
        if not triage_schema:
            raise ValueError("Iris BACE compound triage receipt requires non-empty schema")
        if triage.get("candidate_promotion_allowed") is not False:
            raise ValueError("Iris BACE triage receipt requires candidate_promotion_allowed == False")
        if triage.get("decision_grade") is not False:
            raise ValueError("Iris BACE triage receipt requires decision_grade == False")
        t_counts = triage.get("counts")
        if not isinstance(t_counts, dict):
            raise ValueError("Iris BACE triage receipt requires counts dict")
        anchors["iris_bace_triage_library_rows"] = _require_nonneg_int(
            t_counts.get("candidate_library_rows"), "iris triage counts.candidate_library_rows"
        )
        anchors["iris_bace_triage_docking_eligible"] = _require_nonneg_int(
            t_counts.get("docking_eligible_structures"), "iris triage counts.docking_eligible_structures"
        )
        anchors["iris_bace_triage_docking_excluded"] = _require_nonneg_int(
            t_counts.get("docking_excluded_structures"), "iris triage counts.docking_excluded_structures"
        )
        domain_summary["iris_bace_triage_schema"] = triage_schema
        domain_summary["safety_boundaries"]["candidate_promotion_allowed"] = False

    if IRIS_BACE_ASSAY_RECEIPT_REL in docs:
        assay = docs[IRIS_BACE_ASSAY_RECEIPT_REL]
        assay_schema = _ascii_safe(assay.get("schema", ""))
        if not assay_schema:
            raise ValueError("Iris BACE assay readiness receipt requires non-empty schema")
        for flag in ("assay_executed", "wet_lab_executed", "animal_ready", "candidate_promotion_allowed"):
            if assay.get(flag) is not False:
                raise ValueError(f"Iris BACE assay receipt requires {flag} == False")
        activity_status = _ascii_safe(assay.get("activity_status", ""), 80)
        if not activity_status:
            raise ValueError("Iris BACE assay receipt requires non-empty activity_status")
        a_counts = assay.get("counts")
        if not isinstance(a_counts, dict):
            raise ValueError("Iris BACE assay receipt requires counts dict")
        anchors["iris_bace_assay_sourcing_rows"] = _require_nonneg_int(
            a_counts.get("compound_sourcing_rows"), "iris assay counts.compound_sourcing_rows"
        )
        domain_summary["iris_bace_assay_schema"] = assay_schema
        domain_summary["iris_bace_assay_status"] = activity_status
        domain_summary["safety_boundaries"]["assay_executed"] = False
        domain_summary["safety_boundaries"]["animal_ready"] = False
        domain_summary["safety_boundaries"]["candidate_promotion_allowed"] = False

    if IRIS_BACE_WAVE29_RECEIPT_REL in docs:
        w29_anchors, w29_meta = parse_iris_wave29_receipt(docs[IRIS_BACE_WAVE29_RECEIPT_REL])
        anchors.update(w29_anchors)
        domain_summary.update(w29_meta)
        domain_summary["safety_boundaries"].update(IRIS_WAVE29_SAFETY_BOUNDARIES)

    return anchors, domain_summary


def _extract_base_editing_hub(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    bundle = docs["docs/data/hub-bundle.json"]
    manifest = docs["examples/settlement-007/perturbation-pack/manifest.json"]

    if bundle.get("schema_id") != "baseevidence-web-bundle/1":
        raise ValueError(f"Unexpected base-editing-hub bundle schema_id={bundle.get('schema_id')!r}")
    counts = bundle.get("counts", {})
    if not isinstance(counts, dict):
        raise ValueError("base-editing-hub bundle missing counts dict")

    fixtures = manifest.get("fixtures", [])
    fixture_count = len(fixtures) if isinstance(fixtures, list) else 0
    loci_list = bundle.get("loci", [])
    sample_loci = sorted(
        {
            _ascii_safe(item.get("gene") or item.get("id") or "", 48)
            for item in (loci_list if isinstance(loci_list, list) else [])
            if isinstance(item, dict) and (item.get("gene") or item.get("id"))
        }
        - {""}
    )[:24]

    anchors: dict[str, Any] = {
        "beh_loci_count": int(counts["loci"]),
        "beh_study_count": int(counts["studies"]),
        "beh_observation_count": int(counts["observations"]),
        "beh_modality_supplement_studies": int(counts["modality_supplement_studies"]),
        "beh_recorded_denominators": int(counts["recorded_denominators"]),
        "beh_undocumented_denominators": int(counts["undocumented_denominators"]),
        "beh_ensembl_release": int(bundle["ensembl_release"]),
        "beh_perturbation_fixture_count": fixture_count,
    }
    domain_summary: dict[str, Any] = {
        "bundle_schema_id": _ascii_safe(bundle.get("schema_id", "")),
        "manifest_schema": _ascii_safe(manifest.get("schema", "")),
        "assembly": _ascii_safe(bundle.get("assembly", "")),
        "ensembl_release": int(bundle["ensembl_release"]),
        "evidence_tier": _ascii_safe(manifest.get("evidence_tier", "")),
        "sample_loci": sample_loci,
        "safety_boundaries": {
            "clinical_or_therapeutic_authorized": False,
            "confirmatory_claim_allowed": False,
            "guide_design_or_protocol_provided": False,
            "in_silico_and_literature_only": bool(bundle.get("in_silico_and_literature_only", True)),
            "personal_genome_accepted": False,
        },
    }
    return anchors, domain_summary


def _extract_bioprinting(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    bundle = docs["examples/settlement-007/virtual-cell-exchange/bundle.json"]
    hyps = bundle.get("hypotheses", [])
    if not isinstance(hyps, list):
        raise ValueError("bioprinting bundle hypotheses must be a list")
    arts = bundle.get("artifacts", [])
    queries = bundle.get("queries", [])

    anchors: dict[str, Any] = {
        "bioprint_hypothesis_count": len(hyps),
        "bioprint_exchange_artifact_count": len(arts) if isinstance(arts, list) else 0,
        "bioprint_exchange_query_count": len(queries) if isinstance(queries, list) else 0,
    }
    domain_summary: dict[str, Any] = {
        "schema": _ascii_safe(bundle.get("schema", "")),
        "bundle_id": _ascii_safe(bundle.get("bundleId", "")),
        "publication_review_status": _ascii_safe(bundle.get("publicationReviewStatus", "not-approved")),
        "hypothesis_ids": sorted(
            _ascii_safe(h.get("id", ""), 80) for h in hyps if isinstance(h, dict) and h.get("id")
        ),
        "safety_boundaries": {
            "biologicalMaterialPresent": False,
            "claimsPrintability": False,
            "claimsTissueViability": False,
            "clinicalOrSurgicalRelease": False,
            "publicationReviewStatus": "not-approved",
        },
    }
    if BIOPRINT_GPU_STUDIES_MANIFEST_REL in docs:
        gpu_anchors, gpu_meta = parse_bioprinting_gpu_studies_manifest(docs[BIOPRINT_GPU_STUDIES_MANIFEST_REL])
        anchors.update(gpu_anchors)
        domain_summary.update(gpu_meta)
        domain_summary["safety_boundaries"].update(BIOPRINT_GPU_SAFETY_BOUNDARIES)
    return anchors, domain_summary


def _extract_anagen(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    vdphl = docs["docs/data/vdphl01.json"]
    checklist = docs["examples/settlement-007/owner-review-refresh-checklist.json"]

    # Guard against forbidden cross-repo coupling in extracted data (case-insensitive, keys & values).
    if contains_forbidden_slug(vdphl, FORBIDDEN_ATLAS_SLUG) or contains_forbidden_slug(
        checklist, FORBIDDEN_ATLAS_SLUG
    ):
        raise ValueError("anagen extract must not couple to forbidden atlas slug")

    reg_ids = vdphl.get("registryIds", [])
    review = vdphl.get("review", {})
    sources = review.get("sources", []) if isinstance(review, dict) else []
    summary = checklist.get("summary", {})
    if not isinstance(summary, dict):
        raise ValueError("anagen checklist missing summary object")

    c_0928 = _require_nonneg_int(summary.get("atlas_2026_09_28_entry_count"), "anagen atlas_2026_09_28_entry_count")
    c_1112 = _require_nonneg_int(summary.get("atlas_2026_11_12_entry_count"), "anagen atlas_2026_11_12_entry_count")
    raw_earliest = summary.get("earliest_days_remaining")
    if isinstance(raw_earliest, bool) or not isinstance(raw_earliest, int):
        raise ValueError("anagen earliest_days_remaining must be an integer")
    c_imm = _require_nonneg_int(
        summary.get("imminent_deadlines_within_30_days"), "anagen imminent_deadlines_within_30_days"
    )
    anchors: dict[str, Any] = {
        "anagen_vdphl01_registry_study_count": len(reg_ids) if isinstance(reg_ids, list) else 0,
        "anagen_vdphl01_source_count": len(sources) if isinstance(sources, list) else 0,
        "anagen_atlas_2026_09_28_entries": c_0928,
        "anagen_atlas_2026_11_12_entries": c_1112,
        "anagen_earliest_days_remaining": raw_earliest,
        "anagen_imminent_deadlines_30d": c_imm,
    }
    domain_summary: dict[str, Any] = {
        "checklist_schema": _ascii_safe(checklist.get("schema", "")),
        "as_of_date": _ascii_safe(checklist.get("as_of_date", "")),
        "vdphl01_id": _ascii_safe(vdphl.get("id", "")),
        "vdphl01_status": _ascii_safe(vdphl.get("status", "")),
        "vdphl01_review_date": _ascii_safe(review.get("date", "") if isinstance(review, dict) else ""),
        "registry_nct_ids": sorted(
            _ascii_safe(item.get("id", ""), 32)
            for item in (reg_ids if isinstance(reg_ids, list) else [])
            if isinstance(item, dict) and item.get("id")
        ),
        "safety_boundaries": {
            "authorizing": False,
            "human_owner_approval_required": True,
            "static_pages_untouched": bool(checklist.get("static_pages_untouched", True)),
        },
    }
    return anchors, domain_summary


def _extract_regen(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    adapters_doc = docs["config/virtual-cell-adapters.json"]
    raw_adapters = adapters_doc.get("adapters", [])
    if not isinstance(raw_adapters, list) or not raw_adapters:
        raise ValueError("regen virtual-cell-adapters.json missing adapters list")

    adapter_ids = sorted(
        {_ascii_safe(entry.get("adapter_id", ""), 64) for entry in raw_adapters if isinstance(entry, dict)}
        - {""}
    )
    anchors: dict[str, Any] = {
        "regen_virtual_cell_adapter_count": len(raw_adapters),
        "regen_unique_adapter_ids": len(adapter_ids),
    }
    if adapters_doc.get("remote_execution_via_desk_allowed", False) is not False:
        raise ValueError("regen virtual-cell-adapters.json must not allow remote_execution_via_desk_allowed")
    domain_summary: dict[str, Any] = {
        "schema_version": _ascii_safe(adapters_doc.get("schema_version", "")),
        "evidence_tier_ceiling": _ascii_safe(adapters_doc.get("evidence_tier_ceiling", "")),
        "updated_on": _ascii_safe(adapters_doc.get("updated_on", "")),
        "adapter_ids": adapter_ids,
        "safety_boundaries": {
            "clinical_or_cosmetic_intervention_authorized": False,
            "confirmatory_claim_allowed": False,
            "physical_or_clinical_authorization": False,
            "remote_execution_via_desk_allowed": False,
            "scientific_review": _ascii_safe(
                adapters_doc.get("scientific_review", "not_established_by_this_tool")
            ),
        },
    }
    return anchors, domain_summary


def _extract_artificial_womb(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    evidence = docs["config/evidence.json"]
    failover = docs["examples/settlement-007/transient-bus-failover-hysteresis-audit.json"]

    ev_schema_ver = _require_nonneg_int(evidence.get("schema_version"), "artificial-womb-models evidence.schema_version")
    if ev_schema_ver < 1:
        raise ValueError("artificial-womb-models evidence.schema_version must be >= 1")
    for list_key in ("stages", "transitions", "sources", "claims", "requirements"):
        val = evidence.get(list_key)
        if not isinstance(val, list) or not val:
            raise ValueError(f"artificial-womb-models config/evidence.json missing non-empty {list_key!r} list")

    evaluators = failover.get("evaluators")
    hab = evaluators.get("habitat_interface") if isinstance(evaluators, dict) else None
    agg = hab.get("aggregate") if isinstance(hab, dict) else None
    if not isinstance(agg, dict):
        raise ValueError("artificial-womb-models failover audit missing habitat_interface aggregate")

    failover_schema = _ascii_safe(
        failover.get("schema", "dimensionless-transient-bus-failover-hysteresis-audit/1")
    )
    if not failover_schema:
        raise ValueError("artificial-womb-models failover audit requires non-empty schema")

    max_shortfall = _require_finite_float(agg.get("max_shortfall_ratio"), "awm max_shortfall_ratio")
    mean_service = _require_finite_float(agg.get("mean_service_fraction"), "awm mean_service_fraction")
    min_service = _require_finite_float(agg.get("min_service_fraction"), "awm min_service_fraction")

    anchors: dict[str, Any] = {
        "awm_claim_count": len(evidence["claims"]),
        "awm_requirement_count": len(evidence["requirements"]),
        "awm_source_count": len(evidence["sources"]),
        "awm_stage_count": len(evidence["stages"]),
        "awm_transition_count": len(evidence["transitions"]),
        "womb_max_shortfall_ratio": max_shortfall,
        "womb_mean_service_fraction": round(mean_service, 6),
        "womb_min_service_fraction": min_service,
    }
    domain_summary: dict[str, Any] = {
        "evidence_schema_version": ev_schema_ver,
        "failover_schema": failover_schema,
        "review_tier": _ascii_safe(evidence.get("review_tier", "")),
        "reviewed_on": _ascii_safe(evidence.get("reviewed_on", "")),
        "safety_boundaries": {
            "clinical_or_therapeutic_authorized": False,
            "complete_human_ectogenesis_established": False,
            "simulation_only": True,
        },
    }
    return anchors, domain_summary


def _extract_dog_walk_potty_machines(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    home_fit = docs["machines/home-fit-summary.json"]
    hil = docs["machines/safety-hil-report.json"]
    ctp = docs["machines/ctp-test-rig-summary.json"]
    try:
        anchors, meta = parse_dog_walk_potty_machines_docs(home_fit, hil, ctp)
    except ValueError as exc:
        raise ValueError(f"dog-walk-potty-machines {exc}") from exc
    domain_summary: dict[str, Any] = {
        **meta,
        "safety_boundaries": dict(DWPM_SAFETY_BOUNDARIES),
    }
    return anchors, domain_summary


def _extract_unistem(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    cmap = docs["content/curriculum-map.json"]
    try:
        anchors, meta = parse_unistem_curriculum_map(cmap)
    except ValueError as exc:
        raise ValueError(f"uniStemCourseSimulators {exc}") from exc
    domain_summary: dict[str, Any] = {
        **meta,
        "safety_boundaries": dict(UNISTEM_SAFETY_BOUNDARIES),
    }
    return anchors, domain_summary


def _extract_aerial_workload_study(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    audit = docs["examples/settlement-007/multiday-recovery-and-16orbit-leo-audit.json"]
    preflight = docs["examples/settlement-preflight/settlement-007.json"]
    try:
        anchors, meta = parse_aerial_workload_study_docs(audit, preflight)
    except ValueError as exc:
        raise ValueError(f"aerial-workload-study {exc}") from exc
    domain_summary: dict[str, Any] = {
        **meta,
        "safety_boundaries": dict(AWS_SAFETY_BOUNDARIES),
    }
    return anchors, domain_summary


def _extract_follow_me_drone(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    spc = docs["examples/settlement-007/r3-spc-batch-and-lip-trade.json"]
    ops = docs.get("examples/settlement-007/operations-contribution.json")
    try:
        anchors, meta = parse_follow_me_drone_docs(spc, ops)
    except ValueError as exc:
        raise ValueError(f"follow-me-drone-agent {exc}") from exc
    domain_summary: dict[str, Any] = {
        "hardware_readiness": meta["hardware_readiness"],
        "safety_boundaries": dict(FMD_SAFETY_BOUNDARIES),
        "spc_schema": meta["spc_schema"],
    }
    if "ops_schema" in meta:
        domain_summary["ops_schema"] = meta["ops_schema"]
    return anchors, domain_summary


def _extract_geroscience_compound_atlas(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    cat = docs["site/research-catalog.json"]
    try:
        anchors, meta = parse_geroscience_compound_atlas_catalog(cat)
    except ValueError as exc:
        raise ValueError(f"geroscience-compound-atlas {exc}") from exc
    domain_summary: dict[str, Any] = {
        **meta,
        "safety_boundaries": dict(GCA_SAFETY_BOUNDARIES),
    }
    return anchors, domain_summary


def _extract_diaper_changing_machines(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    home_fit = docs["machines/home-fit-summary.json"]
    btp_rig = docs["machines/btp-test-rig-summary.json"]
    closed_loop = docs["machines/closed-loop-sim-summary.json"]
    try:
        anchors, meta = parse_diaper_changing_machines_docs(home_fit, btp_rig, closed_loop)
    except ValueError as exc:
        raise ValueError(f"diaper-changing-machines {exc}") from exc
    domain_summary: dict[str, Any] = {
        **meta,
        "safety_boundaries": dict(DCM_SAFETY_BOUNDARIES),
    }
    return anchors, domain_summary


ExtractorFn = Callable[[dict[str, dict[str, Any]]], tuple[dict[str, Any], dict[str, Any]]]

COMPANION_SPECS: dict[str, dict[str, Any]] = {
    "reversible-iris-color-change": {
        "default_ref": "origin/main",
        "zone_id": "bio_wing",
        "sources": (
            "analysis/coupled-pk-optics-run-2026-12-06/summary.json",
            "analysis/pk-optics-uncertainty-run-2026-12-06/summary.json",
            "analysis/gate_criteria.json",
        ),
        "optional_sources": (
            IRIS_STRESS_SUMMARY_REL,
            IRIS_MST_SUMMARY_REL,
            IRIS_WASHOUT_RECEIPT_REL,
            IRIS_BACE_TRIAGE_RECEIPT_REL,
            IRIS_BACE_ASSAY_RECEIPT_REL,
            IRIS_BACE_WAVE29_RECEIPT_REL,
        ),
        "extractor": _extract_iris,
    },
    "base-editing-hub": {
        "default_ref": "origin/main",
        "zone_id": "bio_wing",
        "sources": (
            "docs/data/hub-bundle.json",
            "examples/settlement-007/perturbation-pack/manifest.json",
        ),
        "extractor": _extract_base_editing_hub,
    },
    "bioprinting-workbench": {
        "default_ref": "origin/main",
        "zone_id": "bioprinting_lab",
        "sources": (
            "examples/settlement-007/virtual-cell-exchange/bundle.json",
        ),
        "optional_sources": (
            BIOPRINT_GPU_STUDIES_MANIFEST_REL,
        ),
        "extractor": _extract_bioprinting,
    },
    "anagen": {
        "default_ref": "origin/main",
        "zone_id": "regen_lab",
        "sources": (
            "docs/data/vdphl01.json",
            "examples/settlement-007/owner-review-refresh-checklist.json",
        ),
        "extractor": _extract_anagen,
    },
    "regen-workbench": {
        "default_ref": "origin/agy/settlement-007",
        "zone_id": "regen_lab",
        "sources": (
            "config/virtual-cell-adapters.json",
        ),
        "extractor": _extract_regen,
    },
    "artificial-womb-models": {
        "default_ref": "origin/main",
        "zone_id": "bio_wing",
        "sources": (
            "config/evidence.json",
            "examples/settlement-007/transient-bus-failover-hysteresis-audit.json",
        ),
        "extractor": _extract_artificial_womb,
    },
    "dog-walk-potty-machines": {
        "default_ref": "origin/main",
        "zone_id": "animal_pen",
        "sources": (
            "machines/home-fit-summary.json",
            "machines/safety-hil-report.json",
            "machines/ctp-test-rig-summary.json",
        ),
        "extractor": _extract_dog_walk_potty_machines,
    },
    "uniStemCourseSimulators": {
        "default_ref": "origin/main",
        "zone_id": "satellite_desk",
        "sources": (
            "content/curriculum-map.json",
        ),
        "extractor": _extract_unistem,
    },
    "aerial-workload-study": {
        "default_ref": "origin/main",
        "zone_id": "drone_lab",
        "sources": (
            "examples/settlement-007/multiday-recovery-and-16orbit-leo-audit.json",
            "examples/settlement-preflight/settlement-007.json",
        ),
        "extractor": _extract_aerial_workload_study,
    },
    "follow-me-drone-agent": {
        "default_ref": "origin/main",
        "zone_id": "drone_lab",
        "sources": (
            "examples/settlement-007/r3-spc-batch-and-lip-trade.json",
        ),
        "optional_sources": (
            "examples/settlement-007/operations-contribution.json",
        ),
        "extractor": _extract_follow_me_drone,
    },
    "geroscience-compound-atlas": {
        "default_ref": "origin/main",
        "zone_id": "bio_wing",
        "sources": (
            "site/research-catalog.json",
        ),
        "extractor": _extract_geroscience_compound_atlas,
    },
    "diaper-changing-machines": {
        "default_ref": "origin/main",
        "zone_id": "bio_wing",
        "sources": (
            "machines/home-fit-summary.json",
            "machines/btp-test-rig-summary.json",
            "machines/closed-loop-sim-summary.json",
        ),
        "extractor": _extract_diaper_changing_machines,
    },
}


def summary_relpath_for(repo_id: str) -> str:
    return f"{COMPANIONS_DIR_REL}/{repo_id}.summary.json"


def _source_files_keys_valid(repo_id: str, src_files: Any) -> bool:
    if not isinstance(src_files, dict):
        return False
    spec = COMPANION_SPECS[repo_id]
    required = set(spec["sources"])
    optional = set(spec.get("optional_sources", ()))
    keys = set(src_files.keys())
    return required.issubset(keys) and keys.issubset(required | optional)


def _validate_existing_repo_pin(dest: Path, repo_id: str, entry: Any) -> tuple[bool, str]:
    if not isinstance(entry, dict):
        return False, ""
    if entry.get("source_repo") != repo_id:
        return False, ""
    old_sha = entry.get("source_commit_sha")
    if not is_hex(old_sha, 40) or old_sha == ZERO_GIT_SHA:
        return False, ""
    source_ref = entry.get("source_ref")
    if not isinstance(source_ref, str) or not source_ref.strip():
        return False, ""
    expected_rel = summary_relpath_for(repo_id)
    if entry.get("summary_relpath") != expected_rel:
        return False, ""
    pinned_sbytes = entry.get("summary_bytes")
    pinned_ssha = entry.get("summary_sha256")
    if isinstance(pinned_sbytes, bool) or not isinstance(pinned_sbytes, int) or pinned_sbytes <= 0:
        return False, ""
    if not is_hex(pinned_ssha, 64):
        return False, ""
    src_files = entry.get("source_files")
    if not _source_files_keys_valid(repo_id, src_files):
        return False, ""
    for smeta in src_files.values():
        if not isinstance(smeta, dict):
            return False, ""
        sb = smeta.get("source_bytes")
        sh = smeta.get("source_sha256")
        if isinstance(sb, bool) or not isinstance(sb, int) or sb <= 0 or not is_hex(sh, 64):
            return False, ""
    summary_path = dest / expected_rel
    if not summary_path.is_file():
        return False, ""
    try:
        summary_raw = summary_path.read_bytes()
        summary_doc = validate_ascii_json_bytes(expected_rel, summary_raw)
    except Exception:
        return False, ""
    if summary_doc.get("schema") != COMPANION_SUMMARY_SCHEMA:
        return False, ""
    if summary_doc.get("source_commit_sha") != old_sha:
        return False, ""
    if summary_doc.get("source_files") != src_files:
        return False, ""
    if summary_raw != render_json(summary_doc).encode("ascii"):
        return False, ""
    if len(summary_raw) != pinned_sbytes or sha256_bytes(summary_raw) != pinned_ssha:
        return False, ""
    return True, str(old_sha)


def _build_repo_extract(
    repo_id: str,
    source_dir: Path,
    commit_sha: str,
    source_ref: str,
) -> tuple[dict[str, Any], bytes, dict[str, Any]]:
    spec = COMPANION_SPECS[repo_id]
    sources_meta: dict[str, dict[str, Any]] = {}
    parsed_docs: dict[str, dict[str, Any]] = {}

    for src_rel in sorted(spec["sources"]):
        raw = read_git_blob(source_dir, commit_sha, src_rel)
        parsed = parse_upstream_json(f"{repo_id}:{src_rel}", raw)
        parsed_docs[src_rel] = parsed
        sources_meta[src_rel] = {
            "source_bytes": len(raw),
            "source_sha256": sha256_bytes(raw),
        }

    for opt_rel in sorted(spec.get("optional_sources", ())):
        if git_blob_exists(source_dir, commit_sha, opt_rel):
            raw = read_git_blob(source_dir, commit_sha, opt_rel)
            parsed = parse_upstream_json(f"{repo_id}:{opt_rel}", raw)
            parsed_docs[opt_rel] = parsed
            sources_meta[opt_rel] = {
                "source_bytes": len(raw),
                "source_sha256": sha256_bytes(raw),
            }

    extractor: ExtractorFn = spec["extractor"]
    verified_anchors, domain_summary = extractor(parsed_docs)

    summary_payload: dict[str, Any] = {
        "domain_summary": domain_summary,
        "schema": COMPANION_SUMMARY_SCHEMA,
        "source_commit_sha": commit_sha,
        "source_files": sources_meta,
        "source_ref": source_ref,
        "source_repo": repo_id,
        "verified_anchors": verified_anchors,
        "zone_id": spec["zone_id"],
    }
    summary_bytes = render_json(summary_payload).encode("ascii")
    validate_ascii_json_bytes(summary_relpath_for(repo_id), summary_bytes)

    pin_entry: dict[str, Any] = {
        "source_commit_sha": commit_sha,
        "source_files": sources_meta,
        "source_ref": source_ref,
        "source_repo": repo_id,
        "summary_bytes": len(summary_bytes),
        "summary_relpath": summary_relpath_for(repo_id),
        "summary_sha256": sha256_bytes(summary_bytes),
        "verified_anchors": verified_anchors,
        "zone_id": spec["zone_id"],
    }
    return summary_payload, summary_bytes, pin_entry


def run_sync_detailed(
    workspace_dir: Path,
    *,
    repo_filter: list[str] | None = None,
    ref_overrides: dict[str, str] | None = None,
    dest_root: Path | None = None,
    remote: bool = False,
    remote_base: str = DEFAULT_REMOTE_BASE,
    require_green_ci: bool = False,
    keep_pin_on_skip: bool = False,
    ci_checker: CiCheckerFn | None = None,
) -> tuple[int, dict[str, dict[str, Any]]]:
    dest = REPO_ROOT if dest_root is None else dest_root
    pin_path = dest / COMPANION_PIN_REL
    selected = sorted(repo_filter) if repo_filter else sorted(COMPANION_SPECS.keys())
    overrides = ref_overrides or {}

    prior_repos: dict[str, Any] = {}
    if pin_path.is_file():
        try:
            existing_pin = validate_ascii_json_bytes(COMPANION_PIN_REL, pin_path.read_bytes())
            if isinstance(existing_pin.get("repos"), dict):
                prior_repos = {
                    k: v for k, v in existing_pin["repos"].items() if k in COMPANION_SPECS
                }
        except Exception as exc:
            if repo_filter or keep_pin_on_skip:
                print(f"ERROR: cannot load existing {COMPANION_PIN_REL}: {exc}", file=sys.stderr)
                return 1, {}

    staged_summaries: list[tuple[str, bytes]] = []
    repos_pin: dict[str, Any] = dict(prior_repos) if (repo_filter or keep_pin_on_skip) else {}
    outcomes: dict[str, dict[str, Any]] = {}
    gh_owner = parse_github_owner_from_base(remote_base)

    for repo_id in selected:
        spec = COMPANION_SPECS[repo_id]
        ref = overrides.get(repo_id, spec["default_ref"])
        old_entry = prior_repos.get(repo_id) if isinstance(prior_repos.get(repo_id), dict) else None
        old_sha = str(old_entry.get("source_commit_sha") or "") if old_entry else ""
        old_summary_sha = str(old_entry.get("summary_sha256") or "") if old_entry else ""

        try:
            if remote:
                remote_url = resolve_repo_remote_url(remote_base, repo_id)
                with tempfile.TemporaryDirectory(prefix=f"companion-sync-{repo_id}-") as tmp_bare:
                    bare_dir = Path(tmp_bare)
                    commit_sha = fetch_remote_commit_into_bare(bare_dir, remote_url, ref, repo_id)
                    if require_green_ci:
                        if ci_checker is not None:
                            ci_ok, ci_detail = ci_checker(repo_id, commit_sha)
                        elif gh_owner is not None:
                            ci_ok, ci_detail = check_github_commit_ci(gh_owner, repo_id, commit_sha)
                        else:
                            ci_ok, ci_detail = (
                                False,
                                "cannot resolve GitHub owner from --remote-base for --require-green-ci",
                            )
                        if not ci_ok:
                            raise RuntimeError(f"upstream CI check failed: {ci_detail}")
                    _summary_doc, summary_bytes, pin_entry = _build_repo_extract(repo_id, bare_dir, commit_sha, ref)
            else:
                source_dir = workspace_dir / repo_id
                commit_sha = resolve_source_commit_sha(source_dir, ref)
                if require_green_ci:
                    if ci_checker is not None:
                        ci_ok, ci_detail = ci_checker(repo_id, commit_sha)
                    elif gh_owner is not None:
                        ci_ok, ci_detail = check_github_commit_ci(gh_owner, repo_id, commit_sha)
                    else:
                        ci_ok, ci_detail = (
                            False,
                            "cannot resolve GitHub owner for --require-green-ci",
                        )
                    if not ci_ok:
                        raise RuntimeError(f"upstream CI check failed: {ci_detail}")
                _summary_doc, summary_bytes, pin_entry = _build_repo_extract(repo_id, source_dir, commit_sha, ref)
        except Exception as exc:
            reason = str(exc)
            if keep_pin_on_skip:
                valid_old, verified_old_sha = _validate_existing_repo_pin(dest, repo_id, old_entry)
                if valid_old and old_entry is not None:
                    repos_pin[repo_id] = old_entry
                    outcomes[repo_id] = {
                        "current_commit_sha": verified_old_sha,
                        "previous_commit_sha": verified_old_sha,
                        "reason": reason,
                        "ref": str(old_entry.get("source_ref") or ref),
                        "status": "skipped",
                    }
                    print(f"SKIPPED ({repo_id}): {reason} (kept existing pin {verified_old_sha[:12]})")
                    continue
            outcomes[repo_id] = {
                "current_commit_sha": None,
                "previous_commit_sha": old_sha or None,
                "reason": reason,
                "ref": ref,
                "status": "failed",
            }
            print(f"ERROR ({repo_id}): {reason}", file=sys.stderr)
            return 1, outcomes

        staged_summaries.append((summary_relpath_for(repo_id), summary_bytes))
        repos_pin[repo_id] = pin_entry
        new_summary_sha = pin_entry["summary_sha256"]
        status = (
            "unchanged"
            if (old_sha == commit_sha and old_summary_sha == new_summary_sha)
            else "advanced"
        )
        outcomes[repo_id] = {
            "current_commit_sha": commit_sha,
            "previous_commit_sha": old_sha or None,
            "ref": ref,
            "status": status,
            "summary_updated": old_summary_sha != new_summary_sha,
        }

    expected_all = sorted(COMPANION_SPECS.keys())
    if sorted(repos_pin.keys()) != expected_all:
        print(
            f"ERROR: incomplete companion pin set {sorted(repos_pin.keys())} (expected all {expected_all})",
            file=sys.stderr,
        )
        return 1, outcomes

    selected_set = set(selected)
    for rid in expected_all:
        if rid not in selected_set:
            valid_retained, _ = _validate_existing_repo_pin(dest, rid, repos_pin.get(rid))
            if not valid_retained:
                print(
                    f"ERROR: unselected companion pin/summary for {rid!r} is missing or invalid in {dest}",
                    file=sys.stderr,
                )
                return 1, outcomes

    pin_payload: dict[str, Any] = {
        "repos": {rid: repos_pin[rid] for rid in sorted(repos_pin.keys())},
        "schema": COMPANION_PIN_SCHEMA,
    }
    pin_bytes = render_json(pin_payload).encode("ascii")
    try:
        validate_ascii_json_bytes(COMPANION_PIN_REL, pin_bytes)
    except Exception as exc:
        print(f"ERROR: invalid generated pin: {exc}", file=sys.stderr)
        return 1, outcomes

    for rel, raw in staged_summaries:
        write_bytes_atomic(dest / rel, raw)
    write_bytes_atomic(pin_path, pin_bytes)

    total_bytes = sum(len(raw) for _rel, raw in staged_summaries)
    skipped_count = sum(1 for o in outcomes.values() if o.get("status") == "skipped")
    skip_suffix = f", {skipped_count} skipped (kept existing pins)" if skipped_count else ""
    print(
        f"SYNCED ({len(selected)} companion labs): {len(staged_summaries)} ASCII summary extracts "
        f"({total_bytes} bytes){skip_suffix} + {COMPANION_PIN_REL}"
    )
    return 0, outcomes


def run_sync(
    workspace_dir: Path,
    *,
    repo_filter: list[str] | None = None,
    ref_overrides: dict[str, str] | None = None,
    dest_root: Path | None = None,
    remote: bool = False,
    remote_base: str = DEFAULT_REMOTE_BASE,
    require_green_ci: bool = False,
    keep_pin_on_skip: bool = False,
    ci_checker: CiCheckerFn | None = None,
) -> int:
    rc, _outcomes = run_sync_detailed(
        workspace_dir,
        repo_filter=repo_filter,
        ref_overrides=ref_overrides,
        dest_root=dest_root,
        remote=remote,
        remote_base=remote_base,
        require_green_ci=require_green_ci,
        keep_pin_on_skip=keep_pin_on_skip,
        ci_checker=ci_checker,
    )
    return rc


def run_check(
    workspace_dir: Path,
    *,
    explicit_workspace: bool,
    offline: bool,
    repo_filter: list[str] | None = None,
    ref_overrides: dict[str, str] | None = None,
    dest_root: Path | None = None,
) -> int:
    dest = REPO_ROOT if dest_root is None else dest_root
    pin_path = dest / COMPANION_PIN_REL
    overrides = ref_overrides or {}

    if not pin_path.is_file():
        print(f"FAIL: missing pin file: {COMPANION_PIN_REL}", file=sys.stderr)
        return 1

    pin_raw = pin_path.read_bytes()
    try:
        pin = validate_ascii_json_bytes(COMPANION_PIN_REL, pin_raw)
    except Exception as exc:
        print(f"FAIL: invalid {COMPANION_PIN_REL}: {exc}", file=sys.stderr)
        return 1

    errors: list[str] = []
    if pin.get("schema") != COMPANION_PIN_SCHEMA:
        errors.append(f"{COMPANION_PIN_REL}: schema={pin.get('schema')!r} != {COMPANION_PIN_SCHEMA!r}")

    expected_pin_bytes = render_json(pin).encode("ascii")
    if pin_raw != expected_pin_bytes:
        errors.append(f"{COMPANION_PIN_REL}: formatting differs from canonical sorted ASCII JSON")

    repos_map = pin.get("repos")
    expected_repo_ids = sorted(COMPANION_SPECS.keys())
    if not isinstance(repos_map, dict):
        errors.append(f"{COMPANION_PIN_REL}: 'repos' must be a JSON object")
        repos_map = {}
    elif sorted(repos_map.keys()) != expected_repo_ids:
        errors.append(
            f"{COMPANION_PIN_REL}: 'repos' keys mismatch (expected {expected_repo_ids}, got {sorted(repos_map.keys())})"
        )

    selected = sorted(repo_filter) if repo_filter else expected_repo_ids
    live_checked = 0
    offline_checked = 0

    for repo_id in selected:
        spec = COMPANION_SPECS[repo_id]
        entry = repos_map.get(repo_id)
        if not isinstance(entry, dict):
            errors.append(f"{COMPANION_PIN_REL}: missing entry for {repo_id}")
            continue

        if entry.get("source_repo") != repo_id:
            errors.append(f"{repo_id}: source_repo={entry.get('source_repo')!r} != {repo_id!r}")
        commit_sha = entry.get("source_commit_sha")
        if not is_hex(commit_sha, 40) or commit_sha == ZERO_GIT_SHA:
            errors.append(f"{repo_id}: invalid lowercase 40-hex source_commit_sha={commit_sha!r}")
        source_ref = entry.get("source_ref")
        if not isinstance(source_ref, str) or not source_ref.strip():
            errors.append(f"{repo_id}: missing source_ref")

        expected_rel = summary_relpath_for(repo_id)
        if entry.get("summary_relpath") != expected_rel:
            errors.append(f"{repo_id}: summary_relpath={entry.get('summary_relpath')!r} != {expected_rel!r}")
        pinned_sbytes = entry.get("summary_bytes")
        pinned_ssha = entry.get("summary_sha256")
        if isinstance(pinned_sbytes, bool) or not isinstance(pinned_sbytes, int) or pinned_sbytes <= 0:
            errors.append(f"{repo_id}: invalid summary_bytes={pinned_sbytes!r}")
        if not is_hex(pinned_ssha, 64):
            errors.append(f"{repo_id}: invalid summary_sha256={pinned_ssha!r}")

        src_files = entry.get("source_files")
        expected_src_keys = sorted(spec["sources"])
        optional_src_keys = sorted(spec.get("optional_sources", ()))
        if not _source_files_keys_valid(repo_id, src_files):
            errors.append(
                f"{repo_id}: source_files mismatch (required {expected_src_keys}, optional {optional_src_keys})"
            )
        else:
            assert isinstance(src_files, dict)
            for srel, smeta in src_files.items():
                if not isinstance(smeta, dict):
                    errors.append(f"{repo_id}:{srel}: source metadata must be a dict")
                    continue
                sb = smeta.get("source_bytes")
                sh = smeta.get("source_sha256")
                if isinstance(sb, bool) or not isinstance(sb, int) or sb <= 0:
                    errors.append(f"{repo_id}:{srel}: invalid source_bytes={sb!r}")
                if not is_hex(sh, 64):
                    errors.append(f"{repo_id}:{srel}: invalid source_sha256={sh!r}")

        summary_path = dest / expected_rel
        if not summary_path.is_file():
            errors.append(f"missing summary file: {expected_rel}")
            continue
        summary_raw = summary_path.read_bytes()
        try:
            summary_doc = validate_ascii_json_bytes(expected_rel, summary_raw)
        except Exception as exc:
            errors.append(str(exc))
            continue

        if summary_doc.get("schema") != COMPANION_SUMMARY_SCHEMA:
            errors.append(f"{expected_rel}: invalid schema={summary_doc.get('schema')!r}")
        if summary_doc.get("source_commit_sha") != commit_sha:
            errors.append(f"{expected_rel}: source_commit_sha differs from pin")
        if isinstance(src_files, dict) and summary_doc.get("source_files") != src_files:
            errors.append(f"{expected_rel}: source_files differs from pin")
        if summary_raw != render_json(summary_doc).encode("ascii"):
            errors.append(f"{expected_rel}: formatting differs from canonical sorted ASCII JSON")
        if len(summary_raw) != pinned_sbytes:
            errors.append(f"{expected_rel}: byte size {len(summary_raw)} != pinned {pinned_sbytes}")
        if sha256_bytes(summary_raw) != pinned_ssha:
            errors.append(f"{expected_rel}: sha256 {sha256_bytes(summary_raw)} != pinned {pinned_ssha}")

        # Optional live committed-object verification (never reads dirty working trees)
        use_live = False
        verify_sha: str | None = None
        source_dir = workspace_dir / repo_id
        if not offline:
            if repo_id in overrides:
                try:
                    target_sha = resolve_source_commit_sha(source_dir, overrides[repo_id])
                except (RuntimeError, ValueError) as exc:
                    errors.append(f"{repo_id}: {exc}")
                    continue
                if commit_sha != target_sha:
                    errors.append(
                        f"{repo_id}: pinned source_commit_sha={commit_sha!r} != --ref {overrides[repo_id]!r} ({target_sha})"
                    )
                verify_sha = target_sha
                use_live = True
            elif explicit_workspace:
                if not is_git_repo(source_dir):
                    errors.append(f"{repo_id}: explicit workspace source is not a valid git repo")
                    continue
                if not isinstance(commit_sha, str) or not commit_exists_in_repo(source_dir, commit_sha):
                    errors.append(f"{repo_id}: pinned commit {commit_sha!r} not found in explicit source repo")
                    continue
                verify_sha = commit_sha
                use_live = True
            else:
                if (
                    source_dir.is_dir()
                    and is_git_repo(source_dir)
                    and isinstance(commit_sha, str)
                    and commit_exists_in_repo(source_dir, commit_sha)
                ):
                    verify_sha = commit_sha
                    use_live = True

        if use_live and verify_sha is not None and isinstance(source_ref, str):
            live_checked += 1
            try:
                _live_doc, live_summary_bytes, live_pin = _build_repo_extract(
                    repo_id, source_dir, verify_sha, source_ref
                )
            except Exception as exc:
                errors.append(f"{repo_id} live check failed: {exc}")
            else:
                if live_summary_bytes != summary_raw:
                    errors.append(
                        f"{expected_rel}: summary drift vs committed git object {repo_id}@{verify_sha[:12]}"
                    )
                if live_pin["source_files"] != src_files:
                    errors.append(
                        f"{repo_id}: raw upstream source_files SHA-256/byte drift vs {verify_sha[:12]}"
                    )
        else:
            offline_checked += 1

    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1

    mode_label = (
        f"source-repo={live_checked}, pinned-offline={offline_checked}"
        if live_checked > 0
        else "pinned-offline"
    )
    print(f"OK ({mode_label}): verified {len(selected)} companion lab pins against {COMPANION_PIN_REL}")
    return 0


def _parse_ref_overrides(raw_refs: list[str]) -> dict[str, str]:
    overrides: dict[str, str] = {}
    for item in raw_refs:
        if "=" not in item:
            raise ValueError(f"--ref must use REPO_ID=REF syntax, got {item!r}")
        rid, ref = item.split("=", 1)
        rid = rid.strip()
        if rid not in COMPANION_SPECS:
            raise ValueError(f"Unknown companion repo id in --ref: {rid!r} (expected one of {sorted(COMPANION_SPECS)})")
        overrides[rid] = validate_git_ref(ref)
    return overrides


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Sync or verify pinned committed-ref summaries from all configured companion research labs."
    )
    parser.add_argument(
        "--workspace",
        type=Path,
        default=None,
        help="Optional parent workspace directory containing sibling companion repos (default: ..; ignored with --remote).",
    )
    parser.add_argument(
        "--remote",
        action="store_true",
        help="Zero-touch remote mode: fetch committed objects into an isolated temporary bare repo without accessing sibling workspace directories.",
    )
    parser.add_argument(
        "--remote-base",
        type=str,
        default=DEFAULT_REMOTE_BASE,
        help=f"Remote base URL or bare-repo parent directory for --remote (default: {DEFAULT_REMOTE_BASE}).",
    )
    parser.add_argument(
        "--require-green-ci",
        action="store_true",
        help="Require upstream GitHub commit check-runs to be completed and green before updating a repo pin.",
    )
    parser.add_argument(
        "--keep-pin-on-skip",
        action="store_true",
        help="Preserve an existing valid pin entry and summary file when a repo fails CI or ref/schema validation.",
    )
    parser.add_argument(
        "--repo",
        action="append",
        choices=sorted(COMPANION_SPECS.keys()),
        default=None,
        help="Optional companion repo ID to sync/check (repeatable; defaults to all configured companions).",
    )
    parser.add_argument(
        "--ref",
        action="append",
        default=[],
        help="Override git ref for a repo as REPO_ID=REF (repeatable).",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Verify companion pins and ASCII extracts (and live git objects when sibling repos exist).",
    )
    parser.add_argument(
        "--offline",
        action="store_true",
        help="Force pinned-offline verification mode (requires --check; ignores sibling repos).",
    )
    args = parser.parse_args(argv)
    if args.offline and not args.check:
        parser.error("--offline can only be used together with --check")
    if args.offline and args.ref:
        parser.error("--offline cannot be used together with --ref")
    if args.check and (args.remote or args.require_green_ci or args.keep_pin_on_skip):
        parser.error("--remote, --require-green-ci, and --keep-pin-on-skip cannot be used with --check")
    try:
        validate_remote_target(args.remote_base)
        args.ref_overrides = _parse_ref_overrides(args.ref)
    except ValueError as exc:
        parser.error(str(exc))
    return args


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    explicit_workspace = args.workspace is not None
    workspace_dir = (
        DEFAULT_WORKSPACE_DIR
        if args.remote
        else (args.workspace.resolve() if explicit_workspace else DEFAULT_WORKSPACE_DIR)
    )
    if args.check:
        return run_check(
            workspace_dir,
            explicit_workspace=explicit_workspace,
            offline=args.offline,
            repo_filter=args.repo,
            ref_overrides=args.ref_overrides,
        )
    return run_sync(
        workspace_dir,
        repo_filter=args.repo,
        ref_overrides=args.ref_overrides,
        remote=args.remote,
        remote_base=args.remote_base,
        require_green_ci=args.require_green_ci,
        keep_pin_on_skip=args.keep_pin_on_skip,
    )


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
