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
import hashlib
import json
import math
import os
import re
import subprocess
import sys
import tempfile
from datetime import date
from pathlib import Path
from typing import Any, Callable

REPO_ROOT = Path(__file__).resolve().parents[1]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from hub.json_guard import loads_bounded  # noqa: E402
from tools.sync_humanoid_model import (  # noqa: E402
    _resolve_latest_suite_check_runs as _resolve_latest_suite_check_runs,
    check_github_commit_ci as check_github_commit_ci,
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


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def is_hex(value: Any, length: int) -> bool:
    return isinstance(value, str) and bool(re.fullmatch(rf"[0-9a-f]{{{length}}}", value))


def render_json(payload: dict[str, Any]) -> str:
    return json.dumps(payload, indent=2, sort_keys=True, ensure_ascii=True, allow_nan=False) + "\n"


def write_bytes_atomic(path: Path, payload: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = path.with_name(f".{path.name}.tmp.{os.getpid()}")
    try:
        tmp_path.write_bytes(payload)
        os.replace(tmp_path, path)
    except BaseException:
        tmp_path.unlink(missing_ok=True)
        raise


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


def validate_git_ref(ref: str) -> str:
    cleaned = ref.strip()
    if not cleaned or cleaned != ref:
        raise ValueError(f"Invalid git ref: {ref!r}")
    if cleaned.startswith("-") or "\x00" in cleaned or any(ch.isspace() for ch in cleaned):
        raise ValueError(f"Invalid git ref: {ref!r}")
    return cleaned


def normalize_remote_fetch_ref(ref: str) -> str:
    validated = validate_git_ref(ref)
    if validated.startswith("refs/remotes/origin/"):
        normalized = validated[len("refs/remotes/origin/") :]
    elif validated.startswith("origin/"):
        normalized = validated[len("origin/") :]
    else:
        normalized = validated
    return validate_git_ref(normalized)


def validate_remote_target(target: str) -> str:
    if not isinstance(target, str):
        raise ValueError("Invalid remote target")
    cleaned = target.strip()
    if not cleaned or cleaned != target:
        raise ValueError(f"Invalid remote target: {target!r}")
    if cleaned.startswith("-") or "\x00" in cleaned or "\r" in cleaned or "\n" in cleaned:
        raise ValueError(f"Invalid remote target: {target!r}")
    return cleaned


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


def fetch_remote_commit_into_bare(bare_dir: Path, remote_url: str, ref: str, label: str) -> str:
    validated_url = validate_remote_target(remote_url)
    normalized_ref = normalize_remote_fetch_ref(ref)
    git_env = {**os.environ, "GIT_TERMINAL_PROMPT": "0"}

    init_proc = subprocess.run(
        ["git", "-C", str(bare_dir), "init", "--bare", "--quiet"],
        capture_output=True,
        text=True,
        check=False,
        env=git_env,
    )
    if init_proc.returncode != 0:
        raise RuntimeError(f"Failed to initialize temporary bare git cache for {label}: {init_proc.stderr.strip()}")

    fetch_proc = subprocess.run(
        [
            "git",
            "-C",
            str(bare_dir),
            "-c",
            "protocol.version=2",
            "fetch",
            "--depth=1",
            "--no-tags",
            validated_url,
            normalized_ref,
        ],
        capture_output=True,
        text=True,
        check=False,
        env=git_env,
    )
    if fetch_proc.returncode != 0:
        raise RuntimeError(
            f"Failed to fetch remote ref {normalized_ref!r} for {label}: {fetch_proc.stderr.strip()}"
        )

    rev_proc = subprocess.run(
        ["git", "-C", str(bare_dir), "rev-parse", "--verify", "FETCH_HEAD^{commit}"],
        capture_output=True,
        text=True,
        check=False,
        env=git_env,
    )
    if rev_proc.returncode != 0:
        raise RuntimeError(f"Failed to resolve FETCH_HEAD commit for {label}: {rev_proc.stderr.strip()}")
    sha = rev_proc.stdout.strip().lower()
    if not is_hex(sha, 40) or sha == ZERO_GIT_SHA:
        raise RuntimeError(f"Unexpected fetched commit SHA for {label}: {sha!r}")
    return sha


def is_git_repo(source_dir: Path) -> bool:
    if not source_dir.is_dir():
        return False
    inside = subprocess.run(
        ["git", "-C", str(source_dir), "rev-parse", "--is-inside-work-tree"],
        capture_output=True,
        text=True,
        check=False,
    )
    if inside.returncode != 0 or inside.stdout.strip() != "true":
        return False
    toplevel = subprocess.run(
        ["git", "-C", str(source_dir), "rev-parse", "--show-toplevel"],
        capture_output=True,
        text=True,
        check=False,
    )
    if toplevel.returncode != 0:
        return False
    try:
        return Path(toplevel.stdout.strip()).resolve() == source_dir.resolve()
    except OSError:
        return False


def resolve_source_commit_sha(source_dir: Path, ref: str) -> str:
    validated_ref = validate_git_ref(ref)
    if not is_git_repo(source_dir):
        raise RuntimeError(f"Source path is not a valid git repository root: {source_dir.name}")
    proc = subprocess.run(
        ["git", "-C", str(source_dir), "rev-parse", "--verify", f"{validated_ref}^{{commit}}"],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"Failed to resolve git ref {validated_ref!r} in {source_dir.name}: {proc.stderr.strip()}"
        )
    sha = proc.stdout.strip().lower()
    if not is_hex(sha, 40) or sha == ZERO_GIT_SHA:
        raise RuntimeError(f"Unexpected git commit SHA from {source_dir.name}: {sha!r}")
    return sha


def commit_exists_in_repo(source_dir: Path, commit_sha: str) -> bool:
    if not is_hex(commit_sha, 40) or commit_sha == ZERO_GIT_SHA:
        return False
    proc = subprocess.run(
        ["git", "-C", str(source_dir), "cat-file", "-e", f"{commit_sha}^{{commit}}"],
        capture_output=True,
        text=True,
        check=False,
    )
    return proc.returncode == 0


def git_blob_exists(source_dir: Path, commit_sha: str, repo_rel: str) -> bool:
    proc = subprocess.run(
        ["git", "-C", str(source_dir), "ls-tree", "--name-only", commit_sha, "--", repo_rel],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"Failed to inspect git tree {commit_sha[:12]}:{repo_rel} in {source_dir.name}: {proc.stderr.strip()}"
        )
    return repo_rel in proc.stdout.splitlines()


def read_git_blob(source_dir: Path, commit_sha: str, repo_rel: str) -> bytes:
    proc = subprocess.run(
        ["git", "-C", str(source_dir), "show", f"{commit_sha}:{repo_rel}"],
        capture_output=True,
        check=False,
    )
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"Missing git object {commit_sha[:12]}:{repo_rel} in {source_dir.name}: {err}")
    return proc.stdout


def _require_nonneg_int(val: Any, label: str) -> int:
    if isinstance(val, bool) or not isinstance(val, int) or val < 0:
        raise ValueError(f"{label} must be a non-negative integer, got {val!r}")
    return val


def _require_finite_float(val: Any, label: str) -> float:
    if isinstance(val, bool) or not isinstance(val, (int, float)):
        raise ValueError(f"{label} must be a finite number, got {val!r}")
    fval = float(val)
    if not math.isfinite(fval):
        raise ValueError(f"{label} must be finite, got {val!r}")
    return fval


_FINITE_DECIMAL_STR_RE = re.compile(r"^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$", re.ASCII)


def _require_finite_decimal_float(val: Any, label: str) -> float:
    if isinstance(val, str):
        cleaned = val.strip()
        if not cleaned or len(cleaned) > 64 or _FINITE_DECIMAL_STR_RE.fullmatch(cleaned) is None:
            raise ValueError(f"{label} must be a finite number, got {val!r}")
        fval = float(cleaned)
        if not math.isfinite(fval):
            raise ValueError(f"{label} must be finite, got {val!r}")
        return fval
    return _require_finite_float(val, label)


def _ascii_safe(text: Any, max_len: int = 240) -> str:
    raw = str(text or "")
    cleaned = raw.encode("ascii", "replace").decode("ascii").replace("\r", " ").replace("\n", " ").strip()
    return cleaned[:max_len]


def _is_printable_ascii(text: str) -> bool:
    return all(32 <= ord(ch) <= 126 for ch in text)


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
    return anchors, domain_summary


def _extract_anagen(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    vdphl = docs["docs/data/vdphl01.json"]
    checklist = docs["examples/settlement-007/owner-review-refresh-checklist.json"]

    # Guard against forbidden cross-repo coupling in extracted data.
    if FORBIDDEN_ATLAS_SLUG in json.dumps(vdphl) or FORBIDDEN_ATLAS_SLUG in json.dumps(checklist):
        raise ValueError("anagen extract must not couple to forbidden atlas slug")

    reg_ids = vdphl.get("registryIds", [])
    review = vdphl.get("review", {})
    sources = review.get("sources", []) if isinstance(review, dict) else []
    summary = checklist.get("summary", {})
    if not isinstance(summary, dict):
        raise ValueError("anagen checklist missing summary object")

    anchors: dict[str, Any] = {
        "anagen_vdphl01_registry_study_count": len(reg_ids) if isinstance(reg_ids, list) else 0,
        "anagen_vdphl01_source_count": len(sources) if isinstance(sources, list) else 0,
        "anagen_atlas_2026_09_28_entries": int(summary["atlas_2026_09_28_entry_count"]),
        "anagen_atlas_2026_11_12_entries": int(summary["atlas_2026_11_12_entry_count"]),
        "anagen_earliest_days_remaining": int(summary["earliest_days_remaining"]),
        "anagen_imminent_deadlines_30d": int(summary["imminent_deadlines_within_30_days"]),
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
    domain_summary: dict[str, Any] = {
        "schema_version": _ascii_safe(adapters_doc.get("schema_version", "")),
        "evidence_tier_ceiling": _ascii_safe(adapters_doc.get("evidence_tier_ceiling", "")),
        "updated_on": _ascii_safe(adapters_doc.get("updated_on", "")),
        "adapter_ids": adapter_ids,
        "safety_boundaries": {
            "clinical_or_cosmetic_intervention_authorized": False,
            "confirmatory_claim_allowed": False,
            "physical_or_clinical_authorization": False,
            "remote_execution_via_desk_allowed": bool(adapters_doc.get("remote_execution_via_desk_allowed", False)),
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


def _check_dwpm_status_boundary(doc: dict[str, Any], label: str) -> None:
    sb = doc.get("status_boundary")
    if not isinstance(sb, dict):
        raise ValueError(f"dog-walk-potty-machines {label} missing status_boundary")
    if sb.get("simulation_only") is not True:
        raise ValueError(f"dog-walk-potty-machines {label} requires simulation_only == True")
    if sb.get("human_review_required") is not True:
        raise ValueError(f"dog-walk-potty-machines {label} requires human_review_required == True")
    for flag in ("physical_operation_authorized", "manufacturing_release", "veterinary_or_animal_tested"):
        if sb.get(flag) is not False:
            raise ValueError(f"dog-walk-potty-machines {label} requires {flag} == False")


def _extract_dog_walk_potty_machines(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    home_fit = docs["machines/home-fit-summary.json"]
    hil = docs["machines/safety-hil-report.json"]
    ctp = docs["machines/ctp-test-rig-summary.json"]

    if home_fit.get("schema") != "dog-walk-potty-machines/home-fit/1":
        raise ValueError(f"Unexpected home-fit schema={home_fit.get('schema')!r}")
    if hil.get("schema") != "dog-walk-potty-machines/safety-hil/1":
        raise ValueError(f"Unexpected safety-hil schema={hil.get('schema')!r}")
    if ctp.get("schema") != "dog-walk-potty-machines/ctp-test-rig/1":
        raise ValueError(f"Unexpected ctp-test-rig schema={ctp.get('schema')!r}")

    _check_dwpm_status_boundary(home_fit, "home-fit-summary.json")
    _check_dwpm_status_boundary(hil, "safety-hil-report.json")
    _check_dwpm_status_boundary(ctp, "ctp-test-rig-summary.json")

    if hil.get("hardware_status") != "unmeasured" or ctp.get("hardware_status") != "unmeasured":
        raise ValueError("dog-walk-potty-machines requires hardware_status == 'unmeasured'")
    if ctp.get("simulation_rehearsal_only") is not True:
        raise ValueError("dog-walk-potty-machines ctp-test-rig requires simulation_rehearsal_only == True")
    hil_meas = hil.get("bench_measurements")
    if not isinstance(hil_meas, list) or len(hil_meas) != 0:
        raise ValueError("dog-walk-potty-machines safety-hil requires empty bench_measurements while unmeasured")
    if "bench_measurements" in ctp:
        ctp_meas = ctp.get("bench_measurements")
        if not isinstance(ctp_meas, list) or len(ctp_meas) != 0:
            raise ValueError("dog-walk-potty-machines ctp-test-rig requires empty bench_measurements while unmeasured")

    machines = home_fit.get("machines")
    if not isinstance(machines, list) or not machines:
        raise ValueError("dog-walk-potty-machines home-fit requires non-empty machines list")
    tier_summary = home_fit.get("tier_summary")
    if not isinstance(tier_summary, dict):
        raise ValueError("dog-walk-potty-machines home-fit requires tier_summary dict")
    tier_a = tier_summary.get("Tier A", [])
    tier_b = tier_summary.get("Tier B", [])
    tier_c = tier_summary.get("Tier C", [])
    if not (isinstance(tier_a, list) and isinstance(tier_b, list) and isinstance(tier_c, list)):
        raise ValueError("dog-walk-potty-machines home-fit tier_summary entries must be lists")
    fixtures = ctp.get("fixtures", [])
    protocols = ctp.get("ctp_protocol_matrix", [])
    if not isinstance(fixtures, list) or not isinstance(protocols, list):
        raise ValueError("dog-walk-potty-machines ctp fixtures and ctp_protocol_matrix must be lists")

    hil_scenarios = _require_nonneg_int(hil.get("scenario_count"), "dwpm hil.scenario_count")
    hil_passed = _require_nonneg_int(hil.get("passed_count"), "dwpm hil.passed_count")
    hil_tick_ms = _require_nonneg_int(hil.get("tick_resolution_ms"), "dwpm hil.tick_resolution_ms")
    if hil_passed > hil_scenarios:
        raise ValueError("dog-walk-potty-machines safety-hil passed_count cannot exceed scenario_count")
    if hil_tick_ms <= 0:
        raise ValueError("dog-walk-potty-machines safety-hil tick_resolution_ms must be > 0")

    machine_ids = sorted(
        _ascii_safe(m.get("id") or m.get("machine_id") or "", 32)
        for m in machines
        if isinstance(m, dict) and (m.get("id") or m.get("machine_id"))
    )
    anchors: dict[str, Any] = {
        "dwpm_bench_measurement_count": len(hil_meas),
        "dwpm_ctp_fixture_count": len(fixtures),
        "dwpm_ctp_protocol_count": len(protocols),
        "dwpm_hil_passed_count": hil_passed,
        "dwpm_hil_scenario_count": hil_scenarios,
        "dwpm_hil_tick_resolution_ms": hil_tick_ms,
        "dwpm_machine_count": len(machines),
        "dwpm_tier_a_count": len(tier_a),
        "dwpm_tier_b_count": len(tier_b),
        "dwpm_tier_c_count": len(tier_c),
    }
    domain_summary: dict[str, Any] = {
        "ctp_rig_schema": _ascii_safe(ctp["schema"]),
        "home_fit_schema": _ascii_safe(home_fit["schema"]),
        "machine_ids": machine_ids,
        "overall_simulation_verdict": _ascii_safe(hil.get("overall_simulation_verdict", ""), 80),
        "safety_boundaries": {
            "hardware_status": "unmeasured",
            "human_review_required": True,
            "manufacturing_release": False,
            "physical_operation_authorized": False,
            "simulation_only": True,
            "simulation_rehearsal_only": True,
            "veterinary_or_animal_tested": False,
        },
        "safety_hil_schema": _ascii_safe(hil["schema"]),
        "tier_summary": {
            _ascii_safe(k, 32): [_ascii_safe(item, 32) for item in v if isinstance(item, str)]
            for k, v in sorted(tier_summary.items())
            if isinstance(v, list)
        },
    }
    return anchors, domain_summary


def _extract_unistem(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    cmap = docs["content/curriculum-map.json"]
    if cmap.get("schema_version") != "1.0":
        raise ValueError(f"Unexpected uniStemCourseSimulators schema_version={cmap.get('schema_version')!r}")

    pathways = cmap.get("pathways")
    degree_tracks = cmap.get("degree_tracks")
    alignment_maps = cmap.get("alignment_maps")
    if not isinstance(pathways, list) or not pathways:
        raise ValueError("uniStemCourseSimulators curriculum-map requires non-empty pathways list")
    if not isinstance(degree_tracks, list) or not degree_tracks:
        raise ValueError("uniStemCourseSimulators curriculum-map requires non-empty degree_tracks list")
    if not isinstance(alignment_maps, list):
        raise ValueError("uniStemCourseSimulators curriculum-map requires alignment_maps list")

    pathway_ids: list[str] = []
    mapped_courses: set[str] = set()
    for pw in pathways:
        if not isinstance(pw, dict):
            raise ValueError("uniStemCourseSimulators pathway entry must be a dict")
        raw_pid = pw.get("id")
        if not isinstance(raw_pid, str) or not raw_pid.strip():
            raise ValueError("uniStemCourseSimulators pathway missing string id")
        pid = _ascii_safe(raw_pid, 80)
        if not pid:
            raise ValueError("uniStemCourseSimulators pathway missing id")
        pathway_ids.append(pid)
        cids = pw.get("course_ids", [])
        if not isinstance(cids, list):
            raise ValueError(f"uniStemCourseSimulators pathway {pid} course_ids must be a list")
        for cid in cids:
            if isinstance(cid, str) and cid.strip():
                mapped_courses.add(_ascii_safe(cid.strip(), 80))

    degree_track_ids: list[str] = []
    for dt in degree_tracks:
        if not isinstance(dt, dict):
            raise ValueError("uniStemCourseSimulators degree_track entry must be a dict")
        raw_dtid = dt.get("id")
        if not isinstance(raw_dtid, str) or not raw_dtid.strip():
            raise ValueError("uniStemCourseSimulators degree_track missing string id")
        dtid = _ascii_safe(raw_dtid, 80)
        if not dtid:
            raise ValueError("uniStemCourseSimulators degree_track missing id")
        raw_disc = dt.get("non_credential_disclaimer")
        if not isinstance(raw_disc, str) or not raw_disc.strip():
            raise ValueError(
                f"uniStemCourseSimulators degree_track {dtid} requires non-empty string non_credential_disclaimer"
            )
        disclaimer = _ascii_safe(raw_disc, 240)
        if not disclaimer:
            raise ValueError(f"uniStemCourseSimulators degree_track {dtid} requires non-empty non_credential_disclaimer")
        degree_track_ids.append(dtid)
        for key in ("foundation_course_ids", "core_course_ids", "advanced_or_queued_course_ids"):
            cids = dt.get(key, [])
            if not isinstance(cids, list):
                raise ValueError(f"uniStemCourseSimulators degree_track {dtid} {key} must be a list")
            for cid in cids:
                if isinstance(cid, str) and cid.strip():
                    mapped_courses.add(_ascii_safe(cid.strip(), 80))

    anchors: dict[str, Any] = {
        "unistem_alignment_map_count": len(alignment_maps),
        "unistem_degree_track_count": len(degree_tracks),
        "unistem_mapped_course_count": len(mapped_courses),
        "unistem_pathway_count": len(pathways),
    }
    domain_summary: dict[str, Any] = {
        "curriculum_schema_version": "1.0",
        "degree_track_ids": sorted(degree_track_ids),
        "pathway_ids": sorted(pathway_ids),
        "safety_boundaries": {
            "academic_credit_or_equivalency_claimed": False,
            "non_credential_planning_only": True,
        },
    }
    return anchors, domain_summary


def _extract_aerial_workload_study(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    audit = docs["examples/settlement-007/multiday-recovery-and-16orbit-leo-audit.json"]
    preflight = docs["examples/settlement-preflight/settlement-007.json"]

    if audit.get("schema") != "aerial-multiday-recovery-and-16orbit-leo-audit/1":
        raise ValueError(f"Unexpected aerial-workload-study audit schema={audit.get('schema')!r}")
    if preflight.get("schema") != "synthetic-aerial-settlement-preflight/2":
        raise ValueError(f"Unexpected aerial-workload-study preflight schema={preflight.get('schema')!r}")

    for flag in (
        "construction_authorized",
        "controls_flight",
        "controls_robot",
        "habitability_assessed",
        "physical_flight_ready",
        "physical_operation_authorized",
    ):
        if audit.get(flag) is not False:
            raise ValueError(f"aerial-workload-study audit requires {flag} == False")
    if audit.get("human_review_still_required") is not True:
        raise ValueError("aerial-workload-study audit requires human_review_still_required == True")

    for flag in (
        "construction_authorized",
        "controls_flight",
        "controls_robot",
        "physical_operation_authorized",
        "resolves_human_gate",
        "site_approved",
        "software_auto_clears_unconfirmed_or_overdue",
        "unsafe_io",
    ):
        if preflight.get(flag) is not False:
            raise ValueError(f"aerial-workload-study preflight requires {flag} == False")
    for flag in ("valid", "synthetic", "human_review_still_required"):
        if preflight.get(flag) is not True:
            raise ValueError(f"aerial-workload-study preflight requires {flag} == True")

    err_count = _require_nonneg_int(preflight.get("error_count"), "aws preflight.error_count")
    pin_count = _require_nonneg_int(preflight.get("pin_count"), "aws preflight.pin_count")
    pin_failures = _require_nonneg_int(preflight.get("pin_failures"), "aws preflight.pin_failures")
    if err_count != 0 or pin_failures != 0:
        raise ValueError("aerial-workload-study preflight requires error_count == 0 and pin_failures == 0")
    checks = preflight.get("checks")
    if not isinstance(checks, dict) or not checks:
        raise ValueError("aerial-workload-study preflight requires non-empty checks dict")
    if not all(isinstance(k, str) and v == "pass" for k, v in checks.items()):
        raise ValueError("aerial-workload-study preflight requires all checks == 'pass'")

    summary = audit.get("summary")
    if not isinstance(summary, dict):
        raise ValueError("aerial-workload-study audit requires summary dict")
    if summary.get("software_auto_clears_unconfirmed_or_overdue") is not False:
        raise ValueError("aerial-workload-study summary requires software_auto_clears_unconfirmed_or_overdue == False")

    leo_collisions = _require_nonneg_int(
        summary.get("leo_16orbit_eclipse_collisions"), "aws summary.leo_16orbit_eclipse_collisions"
    )
    leo_downlinks = _require_nonneg_int(
        summary.get("leo_16orbit_s0_downlink_count_per_day"), "aws summary.leo_16orbit_s0_downlink_count_per_day"
    )
    day2_drain_min = _require_nonneg_int(
        summary.get("day2_full_backlog_drain_minutes"), "aws summary.day2_full_backlog_drain_minutes"
    )
    peak_review_min = _require_nonneg_int(
        summary.get("peak_crew_review_minutes_per_day"), "aws summary.peak_crew_review_minutes_per_day"
    )
    unmitigated = _require_nonneg_int(
        summary.get("total_unmitigated_collisions"), "aws summary.total_unmitigated_collisions"
    )

    anchors: dict[str, Any] = {
        "aws_day2_backlog_drain_minutes": day2_drain_min,
        "aws_leo_16orbit_downlinks_per_day": leo_downlinks,
        "aws_leo_16orbit_eclipse_collisions": leo_collisions,
        "aws_peak_crew_review_minutes_per_day": peak_review_min,
        "aws_preflight_check_count": len(checks),
        "aws_preflight_error_count": err_count,
        "aws_preflight_pin_count": pin_count,
        "aws_total_unmitigated_collisions": unmitigated,
    }
    domain_summary: dict[str, Any] = {
        "audit_schema": _ascii_safe(audit["schema"]),
        "peak_crew_review_day": _ascii_safe(summary.get("peak_crew_review_day", ""), 64),
        "preflight_schema": _ascii_safe(preflight["schema"]),
        "safety_boundaries": {
            "construction_authorized": False,
            "controls_flight": False,
            "controls_robot": False,
            "habitability_assessed": False,
            "human_review_still_required": True,
            "physical_flight_ready": False,
            "physical_operation_authorized": False,
            "simulation_only": True,
        },
        "settlement": _ascii_safe(preflight.get("settlement", "007"), 16),
    }
    return anchors, domain_summary


def _extract_follow_me_drone(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    spc = docs["examples/settlement-007/r3-spc-batch-and-lip-trade.json"]
    ops = docs.get("examples/settlement-007/operations-contribution.json")

    if spc.get("schema") != "follow-me-drone-r3-spc-batch-and-lip-trade/1":
        raise ValueError(f"Unexpected follow-me-drone-agent spc schema={spc.get('schema')!r}")

    for flag in ("all_cad_parts_unprinted", "nothing_has_flown", "owner_measurement_pending", "synthetic"):
        if spc.get(flag) is not True:
            raise ValueError(f"follow-me-drone-agent spc requires {flag} == True")
    for flag in (
        "measured_hardware_mass_or_time",
        "physical_flight_ready",
        "physical_operation_authorized",
        "r3_printed",
        "r4_tested",
        "r5_released",
        "resolves_human_gate",
    ):
        if spc.get(flag) is not False:
            raise ValueError(f"follow-me-drone-agent spc requires {flag} == False")

    raw_readiness = spc.get("hardware_readiness")
    if (
        not isinstance(raw_readiness, str)
        or not raw_readiness.strip()
        or not _is_printable_ascii(raw_readiness.strip())
    ):
        raise ValueError("follow-me-drone-agent spc requires non-empty printable ASCII hardware_readiness")
    hardware_readiness = raw_readiness.strip()[:32]

    harness = spc.get("spc_batch_harness")
    if not isinstance(harness, dict):
        raise ValueError("follow-me-drone-agent spc requires spc_batch_harness dict")
    if harness.get("mutates_repository_state") is not False:
        raise ValueError("follow-me-drone-agent spc_batch_harness requires mutates_repository_state == False")
    h_summary = harness.get("summary")
    if not isinstance(h_summary, dict):
        raise ValueError("follow-me-drone-agent spc_batch_harness requires summary dict")
    if h_summary.get("all_samples_preserve_r3_false_r5_false_flight_false") is not True:
        raise ValueError(
            "follow-me-drone-agent spc_batch_harness.summary requires all_samples_preserve_r3_false_r5_false_flight_false == True"
        )
    adv_accepted = _require_nonneg_int(
        h_summary.get("adversarial_samples_accepted"), "fmd spc_batch_harness.summary.adversarial_samples_accepted"
    )
    if adv_accepted != 0:
        raise ValueError("follow-me-drone-agent spc_batch_harness requires adversarial_samples_accepted == 0")
    total_batches = _require_nonneg_int(
        h_summary.get("total_batches"), "fmd spc_batch_harness.summary.total_batches"
    )
    evaluated_parts = harness.get("evaluated_parts")
    adv_classes = harness.get("adversarial_attack_classes")
    if not isinstance(evaluated_parts, list) or not evaluated_parts:
        raise ValueError("follow-me-drone-agent spc_batch_harness requires non-empty evaluated_parts list")
    if not isinstance(adv_classes, list) or not adv_classes:
        raise ValueError("follow-me-drone-agent spc_batch_harness requires non-empty adversarial_attack_classes list")

    lip = spc.get("tag_enclosure_lip_trade_table")
    if not isinstance(lip, dict):
        raise ValueError("follow-me-drone-agent spc requires tag_enclosure_lip_trade_table dict")
    if lip.get("auto_applied") is not False or lip.get("cad_file_modified") is not False:
        raise ValueError("follow-me-drone-agent lip trade table requires auto_applied == False and cad_file_modified == False")
    lip_rows = _require_nonneg_int(lip.get("row_count"), "fmd lip_trade.row_count")
    lip_clearing = _require_nonneg_int(lip.get("clearing_row_count"), "fmd lip_trade.clearing_row_count")
    if lip_clearing > lip_rows:
        raise ValueError("follow-me-drone-agent lip_trade clearing_row_count cannot exceed row_count")

    pla_grams: float | None = None
    base_geom = lip.get("baseline_geometry")
    if base_geom is not None:
        if not isinstance(base_geom, dict):
            raise ValueError("follow-me-drone-agent lip_trade.baseline_geometry must be a dict")
        if "baseline_r2_slicer_pla_grams" in base_geom:
            pla_grams = _require_finite_decimal_float(
                base_geom.get("baseline_r2_slicer_pla_grams"),
                "fmd lip_trade.baseline_geometry.baseline_r2_slicer_pla_grams",
            )
            if pla_grams <= 0.0:
                raise ValueError("follow-me-drone-agent baseline_r2_slicer_pla_grams must be > 0")

    raw_scenario = spc.get("scenario_id")
    if raw_scenario is not None:
        if not isinstance(raw_scenario, str) or not raw_scenario.strip() or not _is_printable_ascii(raw_scenario.strip()):
            raise ValueError("follow-me-drone-agent spc requires non-empty printable ASCII scenario_id")

    anchors: dict[str, Any] = {
        "fmd_lip_clearing_rows": lip_clearing,
        "fmd_lip_trade_rows": lip_rows,
        "fmd_spc_adversarial_accepted": adv_accepted,
        "fmd_spc_adversarial_classes": len(adv_classes),
        "fmd_spc_evaluated_parts": len(evaluated_parts),
        "fmd_spc_total_batches": total_batches,
    }
    if pla_grams is not None:
        anchors["drone_tag_enclosure_pla_g"] = pla_grams

    domain_summary: dict[str, Any] = {
        "hardware_readiness": hardware_readiness,
        "safety_boundaries": {
            "all_cad_parts_unprinted": True,
            "measured_hardware_mass_or_time": False,
            "nothing_has_flown": True,
            "owner_measurement_pending": True,
            "physical_flight_ready": False,
            "physical_operation_authorized": False,
            "r3_printed": False,
            "r5_released": False,
            "simulation_only": True,
        },
        "spc_schema": _ascii_safe(spc["schema"]),
    }

    if ops is not None:
        if ops.get("schema") != "operations-contribution/5":
            raise ValueError(f"Unexpected follow-me-drone-agent ops schema={ops.get('schema')!r}")
        gates = ops.get("gates")
        tasks = ops.get("tasks")
        capabilities = ops.get("capabilities")
        if not (isinstance(gates, list) and isinstance(tasks, list) and isinstance(capabilities, list)):
            raise ValueError("follow-me-drone-agent operations-contribution requires gates, tasks, and capabilities lists")
        anchors.update(
            {
                "fmd_ops_capability_count": len(capabilities),
                "fmd_ops_gate_count": len(gates),
                "fmd_ops_task_count": len(tasks),
            }
        )
        domain_summary["ops_schema"] = _ascii_safe(ops["schema"])

    return anchors, domain_summary


GCA_REQUIRED_STATUS = "review_navigation_and_decision_branches_not_drug_or_evidence_ranking"
_GCA_ISO_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$", re.ASCII)
_GCA_CLAUSE_SPLIT_RE = re.compile(r"[.;]+")
_GCA_PROHIBIT_PATTERNS: tuple[re.Pattern[str], ...] = (
    re.compile(
        r"\b(?:no|none\s+of(?:\s+(?:the|these))?)\s+(?:[a-z0-9_-]+(?:\s+or\s+|\s+)){1,5}"
        r"(?:is|are)\s+(?:selected|approved|authorized|intended|recommended|permitted)\s+for\s+human\s+administration\b",
        re.ASCII,
    ),
    re.compile(
        r"\bnot\s+(?:selected|approved|authorized|intended|recommended|cleared|permitted|allowed|for)\s+"
        r"(?:for\s+)?human\s+administration\b",
        re.ASCII,
    ),
    re.compile(r"\b(?:no|prohibits?|forbids?|excludes?|bars?)\s+human\s+administration\b", re.ASCII),
    re.compile(
        r"\bhuman\s+administration\s+(?:is|remains)\s+(?:prohibited|forbidden|excluded|disallowed|barred|"
        r"not\s+(?:selected|approved|authorized|permitted|intended|recommended|allowed))\b",
        re.ASCII,
    ),
)
_GCA_AFFIRMATIVE_ADMIN_RE = re.compile(
    r"\b(?:selected|approved|authorized|intended|recommended|cleared|permitted|allowed)\s+for\s+human\s+administration\b|"
    r"\bhuman\s+administration\s+(?:is|remains)\s+(?:selected|approved|authorized|permitted|allowed|recommended)\b",
    re.ASCII,
)


def _gca_limits_prohibit_human_admin(clean_limits: list[str]) -> bool:
    has_prohibition = False
    for lim in clean_limits:
        for raw_clause in _GCA_CLAUSE_SPLIT_RE.split(lim.lower()):
            clause = raw_clause.strip()
            if not clause:
                continue
            if any(pat.search(clause) for pat in _GCA_PROHIBIT_PATTERNS):
                has_prohibition = True
            elif _GCA_AFFIRMATIVE_ADMIN_RE.search(clause):
                return False
    return has_prohibition


def _gca_valid_rel_path(raw_path: Any) -> str:
    if (
        not isinstance(raw_path, str)
        or not raw_path
        or raw_path != raw_path.strip()
        or len(raw_path) > 240
        or not _is_printable_ascii(raw_path)
    ):
        raise ValueError("geroscience-compound-atlas input_provenance requires trimmed printable ASCII path")
    if raw_path.startswith("/") or "\\" in raw_path or ".." in raw_path.split("/"):
        raise ValueError("geroscience-compound-atlas input_provenance path must be a safe repo-relative POSIX path")
    if _has_host_path(raw_path):
        raise ValueError("geroscience-compound-atlas input_provenance path must not contain host path tokens")
    return raw_path


def _extract_geroscience_compound_atlas(docs: dict[str, dict[str, Any]]) -> tuple[dict[str, Any], dict[str, Any]]:
    cat = docs["site/research-catalog.json"]

    sv = cat.get("schema_version")
    if isinstance(sv, bool) or not isinstance(sv, int) or sv != 1:
        raise ValueError(f"geroscience-compound-atlas requires schema_version == 1, got {sv!r}")
    if cat.get("status") != GCA_REQUIRED_STATUS:
        raise ValueError(f"geroscience-compound-atlas unexpected status={cat.get('status')!r}")

    raw_date = cat.get("snapshot_date")
    if (
        not isinstance(raw_date, str)
        or raw_date != raw_date.strip()
        or _GCA_ISO_DATE_RE.fullmatch(raw_date) is None
    ):
        raise ValueError("geroscience-compound-atlas requires valid YYYY-MM-DD snapshot_date")
    try:
        date.fromisoformat(raw_date)
    except ValueError as exc:
        raise ValueError("geroscience-compound-atlas snapshot_date must be a valid calendar date") from exc
    snapshot_date = raw_date

    programs = cat.get("programs")
    if not isinstance(programs, list) or not programs:
        raise ValueError("geroscience-compound-atlas requires non-empty programs list")
    program_ids: list[str] = []
    seen_programs: set[str] = set()
    for pr in programs:
        if not isinstance(pr, dict):
            raise ValueError("geroscience-compound-atlas program entry must be a dict")
        raw_pid = pr.get("id")
        if (
            not isinstance(raw_pid, str)
            or not raw_pid
            or raw_pid != raw_pid.strip()
            or len(raw_pid) > 80
            or not _is_printable_ascii(raw_pid)
        ):
            raise ValueError("geroscience-compound-atlas program requires trimmed printable ASCII string id")
        if raw_pid in seen_programs:
            raise ValueError(f"geroscience-compound-atlas duplicate program id {raw_pid!r}")
        seen_programs.add(raw_pid)
        program_ids.append(raw_pid)

    records = cat.get("records")
    if not isinstance(records, list) or not records:
        raise ValueError("geroscience-compound-atlas requires non-empty records list")
    seen_record_ids: set[str] = set()
    dataset_ids_set: set[str] = set()
    observed_roles: dict[str, int] = {}
    for rec in records:
        if not isinstance(rec, dict):
            raise ValueError("geroscience-compound-atlas record entry must be a dict")
        raw_rid = rec.get("id")
        raw_ds = rec.get("dataset_id")
        raw_role = rec.get("graph_role")
        for label, raw_val in (("id", raw_rid), ("dataset_id", raw_ds), ("graph_role", raw_role)):
            if (
                not isinstance(raw_val, str)
                or not raw_val
                or raw_val != raw_val.strip()
                or len(raw_val) > 80
                or not _is_printable_ascii(raw_val)
            ):
                raise ValueError(f"geroscience-compound-atlas record requires trimmed printable ASCII string {label}")
        if raw_rid in seen_record_ids:
            raise ValueError(f"geroscience-compound-atlas duplicate record id {raw_rid!r}")
        seen_record_ids.add(raw_rid)
        dataset_ids_set.add(raw_ds)
        observed_roles[raw_role] = observed_roles.get(raw_role, 0) + 1

    raw_role_counts = cat.get("role_counts")
    if not isinstance(raw_role_counts, dict) or not raw_role_counts:
        raise ValueError("geroscience-compound-atlas requires non-empty role_counts dict")
    parsed_role_counts: dict[str, int] = {}
    for rk, rv in raw_role_counts.items():
        if (
            not isinstance(rk, str)
            or not rk
            or rk != rk.strip()
            or len(rk) > 80
            or not _is_printable_ascii(rk)
        ):
            raise ValueError("geroscience-compound-atlas role_counts keys must be trimmed printable ASCII strings")
        if rk in parsed_role_counts:
            raise ValueError(f"geroscience-compound-atlas duplicate role_counts key {rk!r}")
        parsed_role_counts[rk] = _require_nonneg_int(rv, f"gca role_counts.{rk}")
    if parsed_role_counts != observed_roles:
        raise ValueError("geroscience-compound-atlas role_counts must match observed record graph_role tally")

    role_defs = cat.get("role_definitions")
    if not isinstance(role_defs, dict) or not role_defs:
        raise ValueError("geroscience-compound-atlas requires non-empty role_definitions dict")
    for rdk, rdv in role_defs.items():
        if (
            not isinstance(rdk, str)
            or not rdk
            or rdk != rdk.strip()
            or len(rdk) > 80
            or not _is_printable_ascii(rdk)
        ):
            raise ValueError("geroscience-compound-atlas role_definitions keys must be trimmed printable ASCII strings")
        if not isinstance(rdv, str) or not rdv.strip() or not _is_printable_ascii(rdv.strip()):
            raise ValueError("geroscience-compound-atlas role_definitions values must be non-empty printable ASCII strings")
    if not set(parsed_role_counts.keys()).issubset(set(role_defs.keys())):
        raise ValueError("geroscience-compound-atlas role_definitions must cover all role_counts keys")

    input_prov = cat.get("input_provenance")
    if not isinstance(input_prov, list) or not input_prov:
        raise ValueError("geroscience-compound-atlas requires non-empty input_provenance list")
    seen_prov_paths: set[str] = set()
    for ip in input_prov:
        if not isinstance(ip, dict):
            raise ValueError("geroscience-compound-atlas input_provenance entry must be a dict")
        prov_path = _gca_valid_rel_path(ip.get("path"))
        if prov_path in seen_prov_paths:
            raise ValueError(f"geroscience-compound-atlas duplicate input_provenance path {prov_path!r}")
        seen_prov_paths.add(prov_path)
        if not is_hex(ip.get("sha256"), 64):
            raise ValueError("geroscience-compound-atlas input_provenance requires 64-hex sha256")
        arc_limits = ip.get("archive_limits")
        if not isinstance(arc_limits, list) or not arc_limits:
            raise ValueError("geroscience-compound-atlas requires non-empty archive_limits list")
        for al in arc_limits:
            if not isinstance(al, str) or not al.strip() or not _is_printable_ascii(al.strip()):
                raise ValueError("geroscience-compound-atlas archive_limits entries must be printable ASCII strings")

    limits = cat.get("limits")
    if not isinstance(limits, list) or not limits:
        raise ValueError("geroscience-compound-atlas requires non-empty limits list")
    clean_limits: list[str] = []
    for lim in limits:
        if not isinstance(lim, str) or not lim.strip() or not _is_printable_ascii(lim.strip()):
            raise ValueError("geroscience-compound-atlas limits entries must be printable ASCII strings")
        clean_limits.append(lim.strip())
    if not _gca_limits_prohibit_human_admin(clean_limits):
        raise ValueError("geroscience-compound-atlas limits must explicitly prohibit human administration")

    dataset_ids = sorted(dataset_ids_set)
    anchors: dict[str, Any] = {
        "gca_dataset_count": len(dataset_ids),
        "gca_input_provenance_count": len(input_prov),
        "gca_limit_count": len(clean_limits),
        "gca_program_count": len(program_ids),
        "gca_record_count": len(records),
        "gca_role_category_count": len(parsed_role_counts),
    }
    domain_summary: dict[str, Any] = {
        "catalog_schema_version": 1,
        "dataset_ids": dataset_ids,
        "program_ids": sorted(program_ids),
        "role_counts": {k: parsed_role_counts[k] for k in sorted(parsed_role_counts.keys())},
        "safety_boundaries": {
            "clinical_or_therapeutic_authorized": False,
            "drug_or_evidence_ranking": False,
            "human_administration_selected": False,
            "simulation_only": True,
        },
        "snapshot_date": snapshot_date,
        "status": GCA_REQUIRED_STATUS,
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
        "extractor": _extract_bioprinting,
    },
    "anagen": {
        "default_ref": "origin/agy/settlement-007",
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
            errors.append(f"{repo_id}: invalid 40-hex source_commit_sha={commit_sha!r}")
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
