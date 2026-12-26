"""Isolated git worktree manager, 5-second watcher, actions, sessions, and guarded merge."""

from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import math
import os
import re
import shutil
import signal
import stat
import time
import unicodedata
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Awaitable, Callable

from hub.feeds import (
    MAX_ANTHRO_POLICY_BYTES,
    MAX_FEED_META_BYTES,
    _get_cached_policy_meta,
    _put_cached_policy_meta,
    _read_regular_file_bounded,
    _sanitize_log_preview,
    compute_repo_feed,
    count_repo_artifacts,
    count_repo_promotions,
    count_repo_telemetry_artifacts,
    discover_anthro_policies,
    has_repo_intake_contract,
    is_valid_anthro_policy_id,
    validate_anthro_policy_bytes,
)
from hub.json_guard import JsonDepthError, loads_bounded
from hub.registry import (
    ActionParamError,
    Registry,
    RegistryError,
    RepoEntry,
    bind_action_argv,
    resolve_contained_path,
)
from hub.storage import (
    HubStorage,
    utc_now_iso,
)

LOGGER = logging.getLogger("settlement_hub.worktrees")

SIM_BRANCH = "settlement-sim/live"
SIM_REF = f"refs/heads/{SIM_BRANCH}"
FALLBACK_GIT_AUTHOR = ("Living Settlement Hub", "hub@localhost.invalid")

ACTION_ENV_ALLOWLIST = ("PATH", "HOME", "LANG", "LC_ALL", "PYTHONUTF8", "UV_CACHE_DIR")
GIT_ENV_ALLOWLIST = ("PATH", "HOME", "LANG", "LC_ALL")
OUTPUT_CAP_BYTES = 256 * 1024  # 256 KiB per stream
GIT_OUTPUT_CAP_BYTES = 4 * 1024 * 1024  # 4 MiB per stream
STREAM_CHUNK_BYTES = 8192
MAX_SESSION_BODY_BYTES = 256 * 1024  # 256 KiB
MAX_ARTIFACT_BYTES = 1024 * 1024  # 1 MiB UTF-8 content cap
MAX_ARTIFACT_REQUEST_BYTES = 2 * 1024 * 1024  # 2 MiB JSON envelope cap
MAX_PROMOTION_BYTES = 1024 * 1024  # 1 MiB promotion bundle cap
ARTIFACT_FILENAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,95}\.(json|md)$", re.ASCII)
CONTRIBUTION_SCHEMA = "settlement-sim/contribution/1"
CONTRIBUTION_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{2,95}$", re.ASCII)
GIT_SHA40_RE = re.compile(r"^[0-9a-f]{40}$", re.ASCII)
ZERO_GIT_SHA = "0" * 40
UTC_ISO8601_RE = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$", re.ASCII)
MAX_PROMOTION_NOTES_LEN = 4096
MAX_SAVE_ID_LEN = 128
VALID_AUTHOR_MODES = frozenset({"single_user", "external_contributor"})
VALID_PROMOTION_DIRECTIONS = frozenset(
    {"benchmark_run", "covering_trade", "policy_direction", "fleet_dispatch"}
)
REPO_PROMOTION_DIRECTIONS: dict[str, frozenset[str]] = {
    "humanoid-robotics": VALID_PROMOTION_DIRECTIONS,
    "reversible-iris-color-change": frozenset(
        {"pk_optics_scenario", "uncertainty_sweep", "gate_readiness", "pigment_model_note"}
    ),
    "base-editing-hub": frozenset(
        {"locus_analysis", "editing_window_trade", "mosaicism_scenario", "perturbation_request"}
    ),
    "bioprinting-workbench": frozenset(
        {"extrusion_parameter_sweep", "scaffold_hypothesis", "vascular_skin_trade", "virtual_cell_exchange"}
    ),
    "anagen": frozenset(
        {"follicle_atlas_note", "trial_refresh_audit", "virtual_cell_fixture", "pigment_hair_density_trade"}
    ),
    "regen-workbench": frozenset(
        {"virtual_cell_dry_run", "assay_incubation_sweep", "progress_audit_note", "cross_project_handoff"}
    ),
}
ALL_VALID_PROMOTION_DIRECTIONS: frozenset[str] = frozenset().union(*REPO_PROMOTION_DIRECTIONS.values())
FORBIDDEN_ANAGEN_COUPLING_SLUG = "-".join(("geroscience", "compound", "atlas"))
IRIS_FORBIDDEN_POOLING_KEYS = frozenset(
    {
        "pooled_wilson_ci",
        "wilson_ci",
        "wilson_interval",
        "pooled_estimate",
        "pooled_ci",
        "pooled_p_value",
        "pooled_scenarios",
    }
)
REQUIRED_CONTRIBUTION_KEYS = frozenset(
    {
        "schema",
        "contribution_id",
        "created_at",
        "save_id",
        "sim_sha",
        "repo_sha",
        "author",
        "direction",
        "metrics",
        "notes",
        "simulation_only",
        "physical_operation_authorized",
        "manufacturing_release",
        "human_review_required",
    }
)
VALID_EXPERIMENT_IDS = frozenset(
    {"locomotion_benchmark", "dexterous_manipulation", "thermal_wear_stress", "vascular_skin_flex"}
)
VALID_COVERINGS = frozenset(
    {"none", "legacy_printed_shell", "printed_polymer", "printed_metal", "bioprinted_skin"}
)
VALID_ARCHETYPES = frozenset({"standard_anthro", "compact_lab", "heavy_utility"})
FORBIDDEN_PROTOTYPE_KEYS = frozenset({"__proto__", "constructor", "prototype"})
FORBIDDEN_TRUE_FLAGS = frozenset(
    {
        "biologicalMaterialPresent",
        "biological_material_present",
        "claimsTissueViability",
        "claims_tissue_viability",
        "claimsPrintability",
        "claims_printability",
        "robotActuationAuthorized",
        "robot_actuation_authorized",
        "human_intervention_authorized",
        "humanInterventionAuthorized",
        "clinicalOrSurgicalRelease",
        "clinical_or_surgical_release",
        "clinical_or_therapeutic_authorized",
        "clinical_or_cosmetic_intervention_authorized",
        "physical_or_clinical_authorization",
        "biological_claim_allowed",
        "confirmatory_claim_allowed",
        "manufacturing_release",
        "physical_operation_authorized",
        "physical_operation_allowed",
        "resolves_human_gate",
        "guide_design_provided",
        "guide_design_or_protocol_provided",
        "guide_rna_sequences_included",
        "personal_genome_accepted",
        "clinical_or_agronomic_efficacy_established",
        "human_benefit_or_rejuvenation_assessed",
        "authorizing",
        "trial_phase_upgraded",
        "approval_upgraded",
        "clinic_pricing_claim",
        "missing_strata_coerced_to_zero",
        "coerced_unknown_denominator_to_zero",
        "pooled_across_scenarios",
        "human_administration_selected",
        "drug_or_evidence_ranking",
        "remote_execution_via_desk_allowed",
        "controls_flight",
        "academic_credit_or_equivalency_claimed",
        "veterinary_or_animal_tested",
        "candidate_promotion_allowed",
    }
)
ARTIFACT_SUBDIR = "settlement_artifacts"
PROMOTION_SUBDIR = "settlement_runs"
RAW_SAVE_SCHEMA_PREFIX = "living-settlement-sim/save/"
RAW_SAVE_BLOCK_KEYS = frozenset(
    {
        "economy",
        "weather",
        "save_slots",
        "world_state",
        "buildings",
        "agents",
        "inventory",
        "autosave",
        "fleet",
        "colonists",
        "crops",
        "hydroponics",
        "hazards",
        "bioprinted_skin_batches",
        "fabricated_coverings_history",
        "covering_inventory",
        "fabricated_coverings_total",
    }
)
RAW_SAVE_TOP_KEYS = RAW_SAVE_BLOCK_KEYS | frozenset({"robots"})
HOST_PATH_PREFIXES = ("/workspace/", "/home/", "/Users/")
WINDOWS_HOST_DRIVE_RE = re.compile(r"(?:^|[^A-Za-z0-9_])[A-Za-z]:\\")
MAX_COMMIT_MESSAGE_LEN = 200
WINDOWS_RESERVED_STEMS = frozenset(
    {"CON", "PRN", "AUX", "NUL", *(f"COM{i}" for i in range(1, 10)), *(f"LPT{i}" for i in range(1, 10))}
)

EventEmitter = Callable[[str, dict[str, Any]], Awaitable[None]]


def _validate_artifact_filename(raw_filename: Any) -> str:
    if not isinstance(raw_filename, str) or not raw_filename:
        raise HubOperationError(400, "invalid_filename", "filename must be a non-empty string")
    if "/" in raw_filename or "\\" in raw_filename or ".." in raw_filename or "\x00" in raw_filename:
        raise HubOperationError(400, "invalid_filename", "filename contains forbidden path characters")
    if ARTIFACT_FILENAME_RE.fullmatch(raw_filename) is None:
        raise HubOperationError(
            400,
            "invalid_filename",
            "filename must match ^[A-Za-z0-9][A-Za-z0-9._-]{0,95}\\.(json|md)$",
        )
    base_stem = raw_filename.split(".", 1)[0].upper()
    if base_stem in WINDOWS_RESERVED_STEMS:
        raise HubOperationError(400, "invalid_filename", "filename uses a reserved device name")
    return raw_filename


def _is_reserved_contribution_id(cid: str) -> bool:
    low = cid.strip().lower()
    if not low:
        return True
    if low in ("schema", "readme"):
        return True
    if low.startswith("schema.") or low.startswith("schema_") or low.startswith("example_"):
        return True
    return False


def _write_experiment_subdir_file_strict(
    wt_path: Path,
    subdir_name: str,
    filename: str,
    content_bytes: bytes,
    *,
    forbid_overwrite_different: bool = False,
) -> tuple[str, Path]:
    """Write file strictly inside <wt_path>/experiments/<subdir_name>/<filename>, rejecting symlinks."""
    if subdir_name not in (ARTIFACT_SUBDIR, PROMOTION_SUBDIR):
        raise HubOperationError(400, "invalid_artifact_dir", "unsupported experiments subdirectory")
    try:
        wt_real = wt_path.resolve(strict=True)
    except (RuntimeError, OSError) as exc:
        LOGGER.warning("Artifact write refused: worktree resolve failed (%s)", exc)
        raise HubOperationError(409, "repo_unavailable", "worktree path unavailable") from exc

    exp_dir = wt_real / "experiments"
    if exp_dir.is_symlink():
        raise HubOperationError(400, "symlink_rejected", "experiments directory must not be a symlink")
    if exp_dir.exists() and not exp_dir.is_dir():
        raise HubOperationError(409, "invalid_artifact_dir", "experiments exists and is not a directory")
    exp_dir.mkdir(exist_ok=True)

    sub_dir = exp_dir / subdir_name
    if sub_dir.is_symlink():
        raise HubOperationError(400, "symlink_rejected", f"experiments/{subdir_name} must not be a symlink")
    if sub_dir.exists() and not sub_dir.is_dir():
        raise HubOperationError(409, "invalid_artifact_dir", f"experiments/{subdir_name} is not a directory")
    sub_dir.mkdir(exist_ok=True)

    try:
        sub_real = sub_dir.resolve(strict=True)
    except (RuntimeError, OSError) as exc:
        LOGGER.warning("Artifact write refused: artifact dir resolve failed (%s)", exc)
        raise HubOperationError(409, "invalid_artifact_dir", "artifact directory unavailable") from exc

    expected_sub = wt_real / "experiments" / subdir_name
    if not sub_real.is_relative_to(wt_real) or sub_real != expected_sub:
        raise HubOperationError(400, "symlink_rejected", "artifact directory resolved outside worktree")

    target = sub_real / filename
    if target.is_symlink():
        raise HubOperationError(400, "symlink_rejected", "artifact target path must not be a symlink")
    if target.exists() and target.is_dir():
        raise HubOperationError(400, "invalid_filename", "artifact target path is an existing directory")

    try:
        target_resolved = target.resolve(strict=False)
    except (RuntimeError, OSError) as exc:
        LOGGER.warning("Artifact write refused: target resolve failed (%s)", exc)
        raise HubOperationError(400, "invalid_filename", "invalid artifact target path") from exc
    if target_resolved.parent != sub_real or not target_resolved.is_relative_to(sub_real):
        raise HubOperationError(400, "symlink_rejected", f"artifact target resolved outside experiments/{subdir_name}")

    if forbid_overwrite_different and target.exists():
        try:
            existing_bytes = target.read_bytes()
        except OSError as exc:
            raise HubOperationError(409, "contribution_already_exists", "unable to verify existing contribution file") from exc
        if existing_bytes != content_bytes:
            raise HubOperationError(
                409,
                "contribution_already_exists",
                f"experiments/{subdir_name}/{filename} already exists with different content; choose a new contribution_id",
            )
        return f"experiments/{subdir_name}/{filename}", target

    nofollow = getattr(os, "O_NOFOLLOW", 0)
    try:
        if os.name != "nt":
            flags = os.O_WRONLY | os.O_CREAT | os.O_TRUNC | nofollow
            fd = os.open(str(target), flags, 0o644)
            try:
                st = os.fstat(fd)
                if not stat.S_ISREG(st.st_mode):
                    raise HubOperationError(400, "symlink_rejected", "artifact target is not a regular file")
                with os.fdopen(fd, "wb") as fh:
                    fd = -1
                    fh.write(content_bytes)
            finally:
                if fd >= 0:
                    os.close(fd)
        else:
            target.write_bytes(content_bytes)
    except HubOperationError:
        raise
    except OSError as exc:
        LOGGER.warning("Artifact write refused safely (%s)", exc)
        raise HubOperationError(400, "symlink_rejected", "unable to write artifact file safely") from exc

    relpath = f"experiments/{subdir_name}/{filename}"
    return relpath, target


def _write_artifact_file_strict(wt_path: Path, filename: str, content_bytes: bytes) -> tuple[str, Path]:
    """Write legacy telemetry artifact strictly inside <wt_path>/experiments/settlement_artifacts/<filename>."""
    return _write_experiment_subdir_file_strict(wt_path, ARTIFACT_SUBDIR, filename, content_bytes)


def _reject_duplicate_json_keys(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    obj: dict[str, Any] = {}
    for k, v in pairs:
        if k in obj:
            raise ValueError(f"duplicate JSON key not allowed: {k!r}")
        obj[k] = v
    return obj


def _has_host_path_leak(text: str) -> bool:
    if any(prefix in text for prefix in HOST_PATH_PREFIXES):
        return True
    if WINDOWS_HOST_DRIVE_RE.search(text) is not None:
        return True
    return False


def _contains_raw_save_schema(root_obj: Any) -> bool:
    stack: list[Any] = [root_obj]
    while stack:
        cur = stack.pop()
        if isinstance(cur, dict):
            schema_val = cur.get("schema")
            if isinstance(schema_val, str) and schema_val.startswith(RAW_SAVE_SCHEMA_PREFIX):
                return True
            for v in cur.values():
                if isinstance(v, (dict, list)):
                    stack.append(v)
        elif isinstance(cur, list):
            for item in cur:
                if isinstance(item, (dict, list)):
                    stack.append(item)
    return False


def _has_disallowed_control_char(text: str, *, allow_newline: bool) -> bool:
    for ch in text:
        if allow_newline and ch == "\n":
            continue
        code = ord(ch)
        if code < 32 or code == 127 or (0x80 <= code <= 0x9F) or unicodedata.category(ch).startswith("C"):
            return True
    return False


def _scan_promotion_tree(root_obj: Any) -> None:
    """Iteratively reject prototype pollution, NUL/control chars, host paths, non-finite numbers, forbidden true flags, and raw save blocks/schemas."""
    stack: list[Any] = [root_obj]
    while stack:
        cur = stack.pop()
        if isinstance(cur, dict):
            schema_val = cur.get("schema")
            if isinstance(schema_val, str) and schema_val.startswith(RAW_SAVE_SCHEMA_PREFIX):
                raise HubOperationError(
                    400,
                    "raw_save_rejected",
                    "raw living-settlement-sim/save payload is not permitted in a promotion bundle",
                )
            for k, v in cur.items():
                if not isinstance(k, str):
                    raise HubOperationError(400, "invalid_bundle", "JSON object keys must be strings")
                if "\x00" in k:
                    raise HubOperationError(400, "nul_byte_rejected", "NUL bytes are forbidden")
                if _has_disallowed_control_char(k, allow_newline=False):
                    raise HubOperationError(400, "control_char_rejected", "control characters in keys are forbidden")
                if _has_host_path_leak(k):
                    raise HubOperationError(400, "host_path_leak", "absolute host paths are forbidden in keys")
                if k.lower() in FORBIDDEN_PROTOTYPE_KEYS:
                    raise HubOperationError(400, "forbidden_key", f"forbidden key {k!r} in promotion bundle")
                if k in RAW_SAVE_BLOCK_KEYS or (k == "robots" and isinstance(v, dict)):
                    raise HubOperationError(
                        400,
                        "raw_save_rejected",
                        f"raw save-state block {k!r} is not permitted in a promotion bundle",
                    )
                if k in FORBIDDEN_TRUE_FLAGS and v is True:
                    raise HubOperationError(400, "forbidden_flag", f"flag {k!r} must never be true")
                if isinstance(v, (dict, list)):
                    stack.append(v)
                elif isinstance(v, str):
                    if "\x00" in v:
                        raise HubOperationError(400, "nul_byte_rejected", "NUL bytes are forbidden")
                    if _has_disallowed_control_char(v, allow_newline=True):
                        raise HubOperationError(
                            400, "control_char_rejected", "disallowed control characters are forbidden"
                        )
                    if _has_host_path_leak(v):
                        raise HubOperationError(400, "host_path_leak", "absolute host paths are forbidden")
                elif isinstance(v, float) and not math.isfinite(v):
                    raise HubOperationError(400, "non_finite_number", "non-finite numbers are forbidden")
        elif isinstance(cur, list):
            for item in cur:
                if isinstance(item, (dict, list)):
                    stack.append(item)
                elif isinstance(item, str):
                    if "\x00" in item:
                        raise HubOperationError(400, "nul_byte_rejected", "NUL bytes are forbidden")
                    if _has_disallowed_control_char(item, allow_newline=True):
                        raise HubOperationError(
                            400, "control_char_rejected", "disallowed control characters are forbidden"
                        )
                    if _has_host_path_leak(item):
                        raise HubOperationError(400, "host_path_leak", "absolute host paths are forbidden")
                elif isinstance(item, float) and not math.isfinite(item):
                    raise HubOperationError(400, "non_finite_number", "non-finite numbers are forbidden")


def _validate_run_metrics_entry(entry: Any, index: int) -> None:
    if not isinstance(entry, dict):
        raise HubOperationError(400, "invalid_metrics", f"metrics.runs[{index}] must be an object")
    for id_key in ("experiment_id", "benchmark_id"):
        if id_key in entry and entry[id_key] is not None:
            val = entry[id_key]
            if not isinstance(val, str) or val not in VALID_EXPERIMENT_IDS:
                raise HubOperationError(
                    400,
                    "invalid_metrics",
                    f"metrics.runs[{index}].{id_key} is not a recognized benchmark/experiment ID",
                )
    if "covering" in entry and entry["covering"] is not None:
        cov = entry["covering"]
        if not isinstance(cov, str) or cov not in VALID_COVERINGS:
            raise HubOperationError(400, "invalid_metrics", f"metrics.runs[{index}].covering is invalid")
    if "archetype" in entry and entry["archetype"] is not None:
        arch = entry["archetype"]
        if not isinstance(arch, str) or arch not in VALID_ARCHETYPES:
            raise HubOperationError(400, "invalid_metrics", f"metrics.runs[{index}].archetype is invalid")


def _validate_repo_specific_boundaries(doc: dict[str, Any], repo_id: str) -> None:
    """Enforce domain-specific epistemic & safety boundaries for each target companion repo."""
    stack: list[Any] = [doc]
    while stack:
        cur = stack.pop()
        if isinstance(cur, dict):
            for k, v in cur.items():
                k_low = k.lower() if isinstance(k, str) else ""
                if repo_id == "reversible-iris-color-change":
                    if (
                        k_low in IRIS_FORBIDDEN_POOLING_KEYS
                        or (k_low == "pooled" and v is True)
                        or (k_low == "pooled_across_scenarios" and v is not False)
                    ):
                        raise HubOperationError(
                            400,
                            "domain_boundary_violation",
                            f"reversible-iris-color-change forbids pooled cross-scenario statistic key {k!r}",
                        )
                    if isinstance(v, str) and ("wilson_ci" in v.lower() or "pooled_wilson" in v.lower()):
                        raise HubOperationError(
                            400,
                            "domain_boundary_violation",
                            "reversible-iris-color-change forbids pooled Wilson CI claims",
                        )
                elif repo_id == "bioprinting-workbench":
                    if k == "publicationReviewStatus" and v != "not-approved":
                        raise HubOperationError(
                            400,
                            "domain_boundary_violation",
                            "bioprinting-workbench requires publicationReviewStatus == 'not-approved'",
                        )
                elif repo_id == "anagen":
                    if FORBIDDEN_ANAGEN_COUPLING_SLUG in k_low:
                        raise HubOperationError(
                            400,
                            "domain_boundary_violation",
                            "anagen forbids cross-repo coupling to geroscience atlas slug",
                        )
                    if k == "human_owner_approval_required" and v is not True:
                        raise HubOperationError(
                            400,
                            "domain_boundary_violation",
                            "anagen requires human_owner_approval_required == true",
                        )
                    if isinstance(v, str) and FORBIDDEN_ANAGEN_COUPLING_SLUG in v.lower():
                        raise HubOperationError(
                            400,
                            "domain_boundary_violation",
                            "anagen forbids references to geroscience atlas slug",
                        )
                elif repo_id == "regen-workbench":
                    if k == "scientific_review" and v != "not_established_by_this_tool":
                        raise HubOperationError(
                            400,
                            "domain_boundary_violation",
                            "regen-workbench requires scientific_review == 'not_established_by_this_tool'",
                        )
                if isinstance(v, (dict, list)):
                    stack.append(v)
        elif isinstance(cur, list):
            for item in cur:
                if isinstance(item, (dict, list)):
                    stack.append(item)
                elif isinstance(item, str):
                    if repo_id == "anagen" and FORBIDDEN_ANAGEN_COUPLING_SLUG in item.lower():
                        raise HubOperationError(
                            400,
                            "domain_boundary_violation",
                            "anagen forbids references to geroscience atlas slug",
                        )
                    if repo_id == "reversible-iris-color-change" and (
                        "wilson_ci" in item.lower() or "pooled_wilson" in item.lower()
                    ):
                        raise HubOperationError(
                            400,
                            "domain_boundary_violation",
                            "reversible-iris-color-change forbids pooled Wilson CI claims",
                        )


def validate_promotion_bundle(doc: Any, *, repo_id: str | None = None) -> dict[str, Any]:
    """Validate a settlement-sim/contribution/1 promotion bundle fail-closed (repo-aware)."""
    if not isinstance(doc, dict):
        raise HubOperationError(400, "invalid_bundle", "promotion bundle must be a JSON object")

    schema = doc.get("schema")
    if isinstance(schema, str) and schema.startswith(RAW_SAVE_SCHEMA_PREFIX):
        raise HubOperationError(
            400,
            "raw_save_rejected",
            "raw living-settlement-sim/save payload is not a promotion bundle",
        )
    for raw_key in RAW_SAVE_TOP_KEYS:
        if raw_key in doc:
            raise HubOperationError(
                400,
                "raw_save_rejected",
                f"raw save state block {raw_key!r} is not permitted in a promotion bundle",
            )

    _scan_promotion_tree(doc)

    if schema != CONTRIBUTION_SCHEMA:
        raise HubOperationError(
            400,
            "invalid_schema",
            f"schema must be {CONTRIBUTION_SCHEMA!r}",
        )

    missing_keys = sorted(REQUIRED_CONTRIBUTION_KEYS - set(doc.keys()))
    if missing_keys:
        raise HubOperationError(
            400,
            "missing_keys",
            f"missing required top-level keys: {', '.join(missing_keys)}",
        )
    extra_keys = sorted(set(doc.keys()) - REQUIRED_CONTRIBUTION_KEYS)
    if extra_keys:
        raise HubOperationError(
            400,
            "unexpected_keys",
            f"unexpected top-level keys: {', '.join(extra_keys)}",
        )

    cid = doc.get("contribution_id")
    if not isinstance(cid, str) or not cid or ".." in cid or CONTRIBUTION_ID_RE.fullmatch(cid) is None:
        raise HubOperationError(
            400,
            "invalid_contribution_id",
            "contribution_id must match ^[A-Za-z0-9][A-Za-z0-9._-]{2,95}$ without '..'",
        )
    if (
        cid.lower() in FORBIDDEN_PROTOTYPE_KEYS
        or cid.split(".", 1)[0].upper() in WINDOWS_RESERVED_STEMS
        or _is_reserved_contribution_id(cid)
    ):
        raise HubOperationError(400, "invalid_contribution_id", "contribution_id uses a forbidden or reserved stem")

    created_at = doc.get("created_at")
    if not isinstance(created_at, str) or UTC_ISO8601_RE.fullmatch(created_at) is None:
        raise HubOperationError(400, "invalid_created_at", "created_at must be UTC ISO-8601 YYYY-MM-DDTHH:MM:SSZ")
    try:
        datetime.strptime(created_at, "%Y-%m-%dT%H:%M:%SZ")
    except ValueError as exc:
        raise HubOperationError(400, "invalid_created_at", "created_at is not a valid calendar timestamp") from exc

    save_id = doc.get("save_id")
    if (
        not isinstance(save_id, str)
        or not save_id.strip()
        or len(save_id) > MAX_SAVE_ID_LEN
        or not all(32 <= ord(ch) <= 126 for ch in save_id)
    ):
        raise HubOperationError(
            400,
            "invalid_save_id",
            f"save_id must be a non-empty printable ASCII string (<= {MAX_SAVE_ID_LEN} chars)",
        )

    sim_sha = doc.get("sim_sha")
    if not isinstance(sim_sha, str) or GIT_SHA40_RE.fullmatch(sim_sha) is None or sim_sha == ZERO_GIT_SHA:
        raise HubOperationError(
            400,
            "invalid_sim_sha",
            "sim_sha must be a non-zero 40-char lowercase hex git commit SHA",
        )

    repo_sha = doc.get("repo_sha")
    if not isinstance(repo_sha, str) or GIT_SHA40_RE.fullmatch(repo_sha) is None or repo_sha == ZERO_GIT_SHA:
        raise HubOperationError(
            400,
            "invalid_repo_sha",
            "repo_sha must be a non-zero 40-char lowercase hex git commit SHA",
        )

    author = doc.get("author")
    if not isinstance(author, dict) or set(author.keys()) != {"handle", "mode"}:
        raise HubOperationError(400, "invalid_author", "author must be an object with exactly 'handle' and 'mode'")
    handle = author.get("handle")
    if (
        not isinstance(handle, str)
        or not handle.strip()
        or len(handle) > 128
        or not all(32 <= ord(ch) <= 126 for ch in handle)
    ):
        raise HubOperationError(
            400,
            "invalid_author",
            "author.handle must be a non-empty printable ASCII string (<= 128 chars)",
        )
    mode = author.get("mode")
    if not isinstance(mode, str) or mode not in VALID_AUTHOR_MODES:
        raise HubOperationError(
            400,
            "invalid_author",
            "author.mode must be 'single_user' or 'external_contributor'",
        )

    effective_repo = repo_id if repo_id is not None else "humanoid-robotics"
    allowed_dirs = REPO_PROMOTION_DIRECTIONS.get(effective_repo, ALL_VALID_PROMOTION_DIRECTIONS)
    direction = doc.get("direction")
    if isinstance(direction, str):
        if direction not in allowed_dirs:
            raise HubOperationError(
                400,
                "invalid_direction",
                f"direction string for {effective_repo} must be one of {sorted(allowed_dirs)!r}",
            )
    elif isinstance(direction, dict):
        if len(direction) == 0:
            raise HubOperationError(400, "invalid_direction", "direction object must not be empty")
    else:
        raise HubOperationError(400, "invalid_direction", "direction must be a recognized string or non-empty object")

    metrics = doc.get("metrics")
    if not isinstance(metrics, dict) or len(metrics) == 0:
        raise HubOperationError(400, "invalid_metrics", "metrics must be a non-empty JSON object")
    if effective_repo == "humanoid-robotics":
        for id_key in ("experiment_id", "benchmark_id"):
            if id_key in metrics and metrics[id_key] is not None:
                val = metrics[id_key]
                if not isinstance(val, str) or val not in VALID_EXPERIMENT_IDS:
                    raise HubOperationError(400, "invalid_metrics", f"metrics.{id_key} is invalid")
        if "covering" in metrics and metrics["covering"] is not None:
            if not isinstance(metrics["covering"], str) or metrics["covering"] not in VALID_COVERINGS:
                raise HubOperationError(400, "invalid_metrics", "metrics.covering is invalid")
        if "archetype" in metrics and metrics["archetype"] is not None:
            if not isinstance(metrics["archetype"], str) or metrics["archetype"] not in VALID_ARCHETYPES:
                raise HubOperationError(400, "invalid_metrics", "metrics.archetype is invalid")
        if "runs" in metrics and metrics["runs"] is not None:
            runs = metrics["runs"]
            if not isinstance(runs, list):
                raise HubOperationError(400, "invalid_metrics", "metrics.runs must be an array")
            for idx, run_item in enumerate(runs):
                _validate_run_metrics_entry(run_item, idx)
    elif "runs" in metrics and metrics["runs"] is not None and not isinstance(metrics["runs"], list):
        raise HubOperationError(400, "invalid_metrics", "metrics.runs must be an array")

    notes = doc.get("notes")
    if (
        not isinstance(notes, str)
        or len(notes) > MAX_PROMOTION_NOTES_LEN
        or _has_disallowed_control_char(notes, allow_newline=True)
    ):
        raise HubOperationError(
            400,
            "invalid_notes",
            f"notes must be a string (<= {MAX_PROMOTION_NOTES_LEN} chars) without control characters",
        )

    if doc.get("simulation_only") is not True:
        raise HubOperationError(400, "safety_boundary_violation", "simulation_only must be boolean true")
    if doc.get("physical_operation_authorized") is not False:
        raise HubOperationError(400, "safety_boundary_violation", "physical_operation_authorized must be boolean false")
    if doc.get("manufacturing_release") is not False:
        raise HubOperationError(400, "safety_boundary_violation", "manufacturing_release must be boolean false")
    if doc.get("human_review_required") is not True:
        raise HubOperationError(400, "safety_boundary_violation", "human_review_required must be boolean true")

    _validate_repo_specific_boundaries(doc, effective_repo)

    return doc


def _validate_and_serialize_promotion(bundle: dict[str, Any], repo_id: str) -> tuple[str, str, bytes, str]:
    """Validate a promotion bundle and return (contribution_id, filename, canonical_bytes, sha256)."""
    validate_promotion_bundle(bundle, repo_id=repo_id)
    contribution_id = bundle["contribution_id"]
    filename = f"{contribution_id}.json"
    _validate_artifact_filename(filename)
    canonical_text = json.dumps(bundle, indent=2, sort_keys=True, ensure_ascii=True, allow_nan=False) + "\n"
    canonical_bytes = canonical_text.encode("ascii")
    if len(canonical_bytes) > MAX_PROMOTION_BYTES:
        raise HubOperationError(413, "payload_too_large", "canonical promotion bundle exceeds 1 MiB limit")
    sha256 = hashlib.sha256(canonical_bytes).hexdigest()
    return contribution_id, filename, canonical_bytes, sha256


def _read_pin_manifest_json(sim_root: Path, rel_path: str) -> dict[str, Any] | None:
    """Safely read a bounded regular pin manifest JSON strictly inside `sim_root` with path-free logging."""
    try:
        root_real = sim_root.resolve(strict=True)
    except (RuntimeError, OSError):
        LOGGER.warning("Unable to resolve sim repo root while reading %s", rel_path)
        return None
    candidate = root_real / rel_path
    try:
        st_l = os.lstat(candidate)
    except FileNotFoundError:
        return None
    except OSError:
        LOGGER.warning("Failed to inspect pin manifest %s", rel_path)
        return None
    if stat.S_ISLNK(st_l.st_mode):
        LOGGER.warning("Refusing symlinked pin manifest %s", rel_path)
        return None
    read_res = _read_regular_file_bounded(candidate, root_real, MAX_FEED_META_BYTES)
    if read_res is None:
        LOGGER.warning(
            "Pin manifest %s is unreadable, non-regular, or exceeds %d bytes",
            rel_path,
            MAX_FEED_META_BYTES,
        )
        return None
    raw_bytes, _st = read_res
    try:
        doc = loads_bounded(raw_bytes.decode("utf-8"))
    except JsonDepthError as exc:
        LOGGER.warning("Pin manifest %s rejected: %s", rel_path, exc)
        return None
    except (UnicodeDecodeError, ValueError, RecursionError):
        LOGGER.warning("Pin manifest %s contains invalid UTF-8 or malformed JSON", rel_path)
        return None
    if not isinstance(doc, dict):
        LOGGER.warning("Pin manifest %s must be a JSON object", rel_path)
        return None
    return doc


class HubOperationError(Exception):
    """Structured error mapped directly to an HTTP response status code."""

    def __init__(self, status: int, reason: str, detail: str = "") -> None:
        super().__init__(detail or reason)
        self.status = status
        self.reason = reason
        self.detail = detail or reason


@dataclass
class _CmdResult:
    returncode: int
    stdout: bytes
    stderr: bytes
    stdout_truncated: bool = False
    stderr_truncated: bool = False
    timed_out: bool = False

    @property
    def stdout_text(self) -> str:
        return self.stdout.decode("utf-8", errors="replace")

    @property
    def stderr_text(self) -> str:
        return self.stderr.decode("utf-8", errors="replace")


@dataclass
class RepoRuntimeState:
    repo_id: str
    user_head: str | None = None
    user_branch: str | None = None
    user_dirty: bool = False
    sim_head: str | None = None
    ahead: int = 0
    behind: int = 0
    sync_state: str = "missing"
    last_error: str | None = None
    last_run: dict[str, Any] | None = None
    worktree_ready: bool = False
    conflict_pair: tuple[str, str] | None = None
    dirty_attention_pair: tuple[str, str] | None = None
    last_anthro_digest: str | None = None
    last_feed: dict[str, Any] | None = None

    def snapshot_key(self) -> tuple[Any, ...]:
        return (
            self.user_head,
            self.user_branch,
            self.user_dirty,
            self.sim_head,
            self.ahead,
            self.behind,
            self.sync_state,
            self.last_error,
            self.last_feed.get("digest") if self.last_feed else None,
        )

    def to_status_dict(self, entry: RepoEntry) -> dict[str, Any]:
        return {
            **entry.to_public_dict(),
            "user_head": self.user_head,
            "user_branch": self.user_branch,
            "user_dirty": self.user_dirty,
            "sim_head": self.sim_head,
            "ahead": self.ahead,
            "behind": self.behind,
            "sync_state": self.sync_state,
            "last_error": self.last_error,
            "last_run": self.last_run,
            "worktree_ready": self.worktree_ready,
        }


def _build_env(allowlist: tuple[str, ...], extra: dict[str, str] | None = None) -> dict[str, str]:
    env: dict[str, str] = {}
    for key in allowlist:
        val = os.environ.get(key)
        if val is not None:
            env[key] = val
    if extra:
        env.update(extra)
    return env


async def _read_stream_capped(stream: asyncio.StreamReader | None, cap_bytes: int) -> tuple[bytes, bool]:
    """Incrementally read a subprocess pipe keeping at most `cap_bytes` in memory."""
    if stream is None:
        return b"", False
    buf = bytearray()
    truncated = False
    while True:
        chunk = await stream.read(STREAM_CHUNK_BYTES)
        if not chunk:
            break
        remaining = cap_bytes - len(buf)
        if remaining > 0:
            buf.extend(chunk[:remaining])
            if len(chunk) > remaining:
                truncated = True
        else:
            truncated = True
    return bytes(buf), truncated


def _kill_process_tree(proc: asyncio.subprocess.Process) -> None:
    if proc.returncode is not None:
        return
    if os.name != "nt" and proc.pid:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
            return
        except ProcessLookupError:
            return
        except PermissionError:
            pass
    try:
        proc.kill()
    except ProcessLookupError:
        pass


async def _run_subprocess(
    argv: list[str],
    *,
    cwd: Path,
    env: dict[str, str],
    timeout_sec: float,
    cap_bytes: int = OUTPUT_CAP_BYTES,
) -> _CmdResult:
    kwargs: dict[str, Any] = {}
    if os.name != "nt":
        kwargs["start_new_session"] = True

    proc = await asyncio.create_subprocess_exec(
        *argv,
        cwd=str(cwd),
        env=env,
        stdin=asyncio.subprocess.DEVNULL,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.PIPE,
        **kwargs,
    )
    out_task = asyncio.create_task(_read_stream_capped(proc.stdout, cap_bytes))
    err_task = asyncio.create_task(_read_stream_capped(proc.stderr, cap_bytes))
    wait_task = asyncio.create_task(proc.wait())
    all_tasks: set[asyncio.Task[Any]] = {out_task, err_task, wait_task}
    try:
        _done, pending = await asyncio.wait(all_tasks, timeout=timeout_sec)
        if not pending:
            out_bytes, out_trunc = out_task.result()
            err_bytes, err_trunc = err_task.result()
            rc = wait_task.result()
            return _CmdResult(
                returncode=int(rc or 0),
                stdout=out_bytes,
                stderr=err_bytes,
                stdout_truncated=out_trunc,
                stderr_truncated=err_trunc,
                timed_out=False,
            )

        _kill_process_tree(proc)
        # Bound post-kill reap/drain so leaked child FDs can never hang the hub or lock.
        _done2, still_pending = await asyncio.wait(pending, timeout=2.0)
        for task in still_pending:
            task.cancel()
        if still_pending:
            await asyncio.gather(*still_pending, return_exceptions=True)

        def _safe_stream(task: asyncio.Task[tuple[bytes, bool]]) -> tuple[bytes, bool]:
            if task.done() and not task.cancelled() and task.exception() is None:
                return task.result()
            return b"", False

        out_bytes, out_trunc = _safe_stream(out_task)
        err_bytes, err_trunc = _safe_stream(err_task)
        return _CmdResult(
            returncode=-1,
            stdout=out_bytes,
            stderr=err_bytes,
            stdout_truncated=out_trunc,
            stderr_truncated=err_trunc,
            timed_out=True,
        )
    except BaseException:
        _kill_process_tree(proc)
        for task in all_tasks:
            if not task.done():
                task.cancel()
        await asyncio.gather(*all_tasks, return_exceptions=True)
        raise


async def _run_git(repo_dir: Path, args: list[str], *, timeout_sec: float = 60.0) -> _CmdResult:
    env = _build_env(GIT_ENV_ALLOWLIST, {"GIT_TERMINAL_PROMPT": "0", "LC_ALL": "C"})
    return await _run_subprocess(
        ["git", "-C", str(repo_dir), "-c", "maintenance.auto=false", "-c", "gc.auto=0", *args],
        cwd=repo_dir,
        env=env,
        timeout_sec=timeout_sec,
        cap_bytes=GIT_OUTPUT_CAP_BYTES,
    )


def _is_windows_drive_or_unc_path(raw_path: str) -> bool:
    """Return True if `raw_path` uses Windows drive-letter (C:/, D:\\) or UNC (//server, \\\\server) syntax."""
    if (
        len(raw_path) >= 3
        and raw_path[0].isascii()
        and raw_path[0].isalpha()
        and raw_path[1] == ":"
        and raw_path[2] in ("/", "\\")
    ):
        return True
    if raw_path.startswith("\\\\"):
        return True
    if raw_path.startswith("//") and len(raw_path) > 2 and raw_path[2] != "/":
        return True
    return False


def _sanitize_argv_for_meta(argv: list[str]) -> list[str]:
    """Ensure committed run metadata never records absolute host paths."""
    sanitized: list[str] = []
    for idx, token in enumerate(argv):
        if idx == 0 and (token.startswith("/") or "\\" in token or (len(token) >= 2 and token[1] == ":")):
            sanitized.append(Path(token).name)
        else:
            sanitized.append(token)
    return sanitized


def _utc_compact_stamp() -> str:
    return datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")


class WorktreeManager:
    """Manages isolated settlement-sim/live worktrees for all registered repos."""

    def __init__(
        self,
        *,
        workspace_dir: Path,
        data_dir: Path,
        registry: Registry,
        storage: HubStorage,
        emit_event: EventEmitter,
        push_enabled: bool = False,
        watch_interval: float = 5.0,
        sim_repo_dir: Path | None = None,
    ) -> None:
        self.workspace_dir = workspace_dir.resolve()
        self.data_dir = data_dir.resolve()
        self.worktrees_root = self.data_dir / "worktrees"
        self.worktrees_root.mkdir(parents=True, exist_ok=True)
        self.registry = registry
        self.storage = storage
        self.emit_event = emit_event
        self.push_enabled = bool(push_enabled)
        self.watch_interval = float(watch_interval)
        self.sim_repo_dir = (
            sim_repo_dir if sim_repo_dir is not None else Path(__file__).resolve().parents[1]
        ).resolve(strict=False)

        self._locks: dict[str, asyncio.Lock] = {r.id: asyncio.Lock() for r in registry.repos}
        self._states: dict[str, RepoRuntimeState] = {r.id: RepoRuntimeState(repo_id=r.id) for r in registry.repos}
        self._watcher_task: asyncio.Task[None] | None = None
        self._stop_event = asyncio.Event()

    async def resolve_sim_sha(self) -> str | None:
        """Resolve the committed HEAD SHA of `self.sim_repo_dir` without reading dirty working tree files."""
        if not self.sim_repo_dir.is_dir():
            return None
        res = await _run_git(self.sim_repo_dir, ["rev-parse", "--verify", "HEAD^{commit}"])
        if res.returncode != 0:
            return None
        sha = res.stdout_text.strip().lower()
        if GIT_SHA40_RE.fullmatch(sha) is None or sha == ZERO_GIT_SHA:
            return None
        return sha

    def _get_entry(self, repo_id: str) -> RepoEntry:
        entry = self.registry.get(repo_id)
        if entry is None:
            raise HubOperationError(404, "unknown_repo", f"unknown repository {repo_id!r}")
        return entry

    def get_worktree_path(self, repo_id: str) -> Path:
        self._get_entry(repo_id)
        return (self.worktrees_root / repo_id).resolve()

    async def ensure_worktree(self, repo_id: str) -> Path | None:
        """Ensure the isolated worktree for `repo_id` exists, using a lock-free fast path when ready."""
        entry = self._get_entry(repo_id)
        state = self._states[entry.id]
        wt_path = (self.worktrees_root / entry.id).resolve()
        if state.worktree_ready and wt_path.is_dir() and (wt_path / ".git").exists():
            return wt_path
        async with self._locks[entry.id]:
            return await self._ensure_worktree_unlocked(entry, state)

    def _resolve_user_repo(self, entry: RepoEntry) -> Path | None:
        try:
            path = resolve_contained_path(self.workspace_dir, entry.rel_path, allow_root=False)
        except (RegistryError, RuntimeError, OSError):
            return None
        if not path.is_dir():
            return None
        return path

    async def _git_author_args(self, repo_dir: Path) -> list[str]:
        name_res = await _run_git(repo_dir, ["config", "--get", "user.name"])
        email_res = await _run_git(repo_dir, ["config", "--get", "user.email"])
        args: list[str] = []
        if name_res.returncode != 0 or not name_res.stdout_text.strip():
            args.extend(["-c", f"user.name={FALLBACK_GIT_AUTHOR[0]}"])
        if email_res.returncode != 0 or not email_res.stdout_text.strip():
            args.extend(["-c", f"user.email={FALLBACK_GIT_AUTHOR[1]}"])
        return args

    async def _is_valid_git_repo_with_head(self, repo_dir: Path) -> bool:
        check = await _run_git(repo_dir, ["rev-parse", "--verify", "HEAD"])
        return check.returncode == 0

    async def _ensure_worktree_unlocked(self, entry: RepoEntry, state: RepoRuntimeState) -> Path | None:
        user_repo = self._resolve_user_repo(entry)
        if user_repo is None or not await self._is_valid_git_repo_with_head(user_repo):
            state.user_head = None
            state.user_branch = None
            state.user_dirty = False
            state.sim_head = None
            state.ahead = 0
            state.behind = 0
            state.sync_state = "missing"
            state.worktree_ready = False
            state.last_error = None
            return None

        wt_path = (self.worktrees_root / entry.id).resolve()

        # Check if wt_path is already a live worktree on SIM_BRANCH.
        if wt_path.is_dir() and (wt_path / ".git").exists():
            wt_head = await _run_git(wt_path, ["rev-parse", "--abbrev-ref", "HEAD"])
            wt_top = await _run_git(wt_path, ["rev-parse", "--show-toplevel"])
            if wt_head.returncode == 0 and wt_top.returncode == 0:
                if Path(wt_top.stdout_text.strip()).resolve() == wt_path:
                    branch_name = wt_head.stdout_text.strip()
                    if branch_name == SIM_BRANCH:
                        state.worktree_ready = True
                        return wt_path

        # Check if SIM_REF already exists (preserve any prior settlement-sim commits!).
        ref_check = await _run_git(user_repo, ["show-ref", "--verify", "--quiet", SIM_REF])
        ref_exists = ref_check.returncode == 0

        if ref_exists:
            existing_wt = await self._find_branch_worktree(user_repo, SIM_REF)
            if (
                existing_wt is not None
                and existing_wt.is_dir()
                and (existing_wt / ".git").exists()
                and existing_wt.resolve() == wt_path
            ):
                state.worktree_ready = True
                return wt_path

            existing_wt_resolved: Path | None = None
            if existing_wt is not None:
                worktrees_root_real = self.worktrees_root.resolve()
                try:
                    existing_wt_resolved = existing_wt.resolve(strict=False)
                except (RuntimeError, OSError):
                    existing_wt_resolved = None

                if (
                    existing_wt.is_dir()
                    and (existing_wt / ".git").exists()
                    and existing_wt_resolved != wt_path
                ):
                    state.sync_state = "needs_attention"
                    state.worktree_ready = False
                    state.last_error = f"branch {SIM_BRANCH} is already checked out in another worktree"
                    return None

                inside_hub_root = (
                    existing_wt_resolved is not None
                    and existing_wt.is_absolute()
                    and existing_wt_resolved.is_relative_to(worktrees_root_real)
                    and existing_wt_resolved != worktrees_root_real
                )
                if not inside_hub_root:
                    state.sync_state = "needs_attention"
                    state.worktree_ready = False
                    state.last_error = f"branch {SIM_BRANCH} points to a stale worktree outside hub data dir"
                    return None

            if not await self._guard_unlocked_foreign_stale_worktrees(user_repo, state):
                return None

            if wt_path.exists() and not (wt_path / ".git").exists():
                shutil.rmtree(wt_path)

            if existing_wt is not None:
                # Remove ONLY the matching stale hub worktree admin entry; never run unscoped `git worktree prune`.
                assert existing_wt_resolved is not None
                removed = await self._remove_scoped_stale_worktree_admin(user_repo, existing_wt_resolved)
                if not removed:
                    state.sync_state = "needs_attention"
                    state.worktree_ready = False
                    state.last_error = f"unable to locate stale worktree admin entry for {SIM_BRANCH}"
                    return None

            add_res = await _run_git(user_repo, ["worktree", "add", str(wt_path), SIM_BRANCH])
        else:
            if not await self._guard_unlocked_foreign_stale_worktrees(user_repo, state):
                return None
            if wt_path.exists():
                shutil.rmtree(wt_path)
            user_head_res = await _run_git(user_repo, ["rev-parse", "HEAD"])
            if user_head_res.returncode != 0:
                state.sync_state = "missing"
                state.worktree_ready = False
                return None
            user_head = user_head_res.stdout_text.strip()
            add_res = await _run_git(user_repo, ["worktree", "add", "-b", SIM_BRANCH, str(wt_path), user_head])

        if add_res.returncode != 0:
            state.sync_state = "needs_attention"
            state.worktree_ready = False
            state.last_error = f"failed to initialize worktree: {add_res.stderr_text.strip()[:240]}"
            return None

        state.worktree_ready = True
        state.last_error = None
        return wt_path

    async def _resolve_git_worktrees_admin_root(self, user_repo: Path) -> Path | None:
        common_res = await _run_git(user_repo, ["rev-parse", "--git-common-dir"])
        if common_res.returncode != 0:
            return None
        raw_common = common_res.stdout_text.strip()
        if not raw_common:
            return None
        common_dir = Path(raw_common)
        if not common_dir.is_absolute():
            common_dir = user_repo / common_dir
        try:
            common_dir_real = common_dir.resolve()
        except (RuntimeError, OSError):
            return None
        worktrees_admin_root = common_dir_real / "worktrees"
        if worktrees_admin_root.is_symlink() or not worktrees_admin_root.is_dir():
            return None
        try:
            return worktrees_admin_root.resolve()
        except (RuntimeError, OSError):
            return None

    async def _find_unlocked_foreign_stale_worktrees(self, user_repo: Path) -> list[str]:
        """Return names of unlocked stale worktree admin entries outside `self.worktrees_root`.

        Git 2.56+ runs `maintenance.worktree-prune.auto` during commit/merge/worktree
        operations and can automatically delete unlocked stale worktree metadata
        (including cross-OS worktrees whose gitdir paths do not exist on this OS).
        """
        worktrees_admin_root = await self._resolve_git_worktrees_admin_root(user_repo)
        if worktrees_admin_root is None:
            return []

        worktrees_root_real = self.worktrees_root.resolve()
        stale_names: list[str] = []

        for admin_dir in sorted(worktrees_admin_root.iterdir(), key=lambda p: p.name):
            if admin_dir.is_symlink() or not admin_dir.is_dir():
                continue
            try:
                admin_dir_real = admin_dir.resolve()
            except (RuntimeError, OSError):
                continue
            if admin_dir_real.parent != worktrees_admin_root:
                continue

            # Locked entries are never pruned by Git (`worktree.c:should_prune_worktree`).
            if (admin_dir_real / "locked").exists():
                continue

            gitdir_file = admin_dir_real / "gitdir"
            if gitdir_file.is_symlink() or not gitdir_file.is_file():
                stale_names.append(admin_dir.name)
                continue
            try:
                raw_gitdir = gitdir_file.read_text(encoding="utf-8", errors="replace").strip()
            except OSError:
                stale_names.append(admin_dir.name)
                continue
            if not raw_gitdir:
                stale_names.append(admin_dir.name)
                continue

            # On POSIX, Windows drive-letter or UNC paths are always foreign and non-existent here.
            if os.name != "nt" and _is_windows_drive_or_unc_path(raw_gitdir):
                stale_names.append(admin_dir.name)
                continue

            recorded = Path(raw_gitdir)
            if not recorded.is_absolute():
                recorded = admin_dir_real / recorded
            try:
                recorded_resolved = recorded.resolve(strict=False)
            except (RuntimeError, OSError):
                stale_names.append(admin_dir.name)
                continue

            # Skip entries belonging to this hub's own `worktrees_root`.
            if (
                recorded_resolved.is_relative_to(worktrees_root_real)
                and recorded_resolved != worktrees_root_real
            ):
                continue

            if not recorded_resolved.exists():
                stale_names.append(admin_dir.name)

        return stale_names

    async def _guard_unlocked_foreign_stale_worktrees(
        self, user_repo: Path, state: RepoRuntimeState
    ) -> bool:
        """Return True when safe to run `git worktree add`; otherwise mark `needs_attention` and return False."""
        unlocked_foreign = await self._find_unlocked_foreign_stale_worktrees(user_repo)
        if not unlocked_foreign:
            return True
        names_preview = ", ".join(unlocked_foreign[:5])
        if len(unlocked_foreign) > 5:
            names_preview += f" (+{len(unlocked_foreign) - 5} more)"
        state.sync_state = "needs_attention"
        state.worktree_ready = False
        state.last_error = (
            f"Refusing to initialize worktree: repository has unlocked stale worktree metadata "
            f"from another OS or a deleted checkout ({names_preview}). "
            f"Git 2.56+ auto-maintenance can prune unlocked stale worktrees during commit, merge, "
            f"or worktree operations. Run the hub on the OS that owns those worktrees, or lock "
            f"them first with `git worktree lock <path>`."
        )
        return False

    async def _remove_scoped_stale_worktree_admin(self, user_repo: Path, stale_wt_path: Path) -> bool:
        """Remove ONLY the single stale `.git/worktrees/<name>` admin dir for `stale_wt_path`.

        Never runs unscoped `git worktree prune`, preserving foreign/cross-OS worktrees.
        """
        worktrees_admin_root = await self._resolve_git_worktrees_admin_root(user_repo)
        if worktrees_admin_root is None:
            return False

        expected_gitdir = (stale_wt_path / ".git").resolve(strict=False)
        if expected_gitdir.exists():
            return False

        for admin_dir in sorted(worktrees_admin_root.iterdir(), key=lambda p: p.name):
            if admin_dir.is_symlink() or not admin_dir.is_dir():
                continue
            try:
                admin_dir_real = admin_dir.resolve()
            except (RuntimeError, OSError):
                continue
            if admin_dir_real.parent != worktrees_admin_root:
                continue

            gitdir_file = admin_dir_real / "gitdir"
            if gitdir_file.is_symlink() or not gitdir_file.is_file():
                continue
            try:
                raw_gitdir = gitdir_file.read_text(encoding="utf-8", errors="replace").strip()
            except OSError:
                continue
            if not raw_gitdir:
                continue
            if os.name != "nt" and _is_windows_drive_or_unc_path(raw_gitdir):
                continue

            recorded = Path(raw_gitdir)
            if not recorded.is_absolute():
                recorded = admin_dir_real / recorded
            try:
                recorded_resolved = recorded.resolve(strict=False)
            except (RuntimeError, OSError):
                continue
            if recorded_resolved != expected_gitdir:
                continue

            head_file = admin_dir_real / "HEAD"
            if head_file.is_symlink() or not head_file.is_file():
                continue
            try:
                head_text = head_file.read_text(encoding="utf-8", errors="replace").strip()
            except OSError:
                continue
            if head_text != f"ref: {SIM_REF}":
                continue

            shutil.rmtree(admin_dir_real)
            return True

        return False

    async def _find_branch_worktree(self, user_repo: Path, branch_ref: str) -> Path | None:
        res = await _run_git(user_repo, ["worktree", "list", "--porcelain"])
        if res.returncode != 0:
            return None
        current_path: Path | None = None
        for line in res.stdout_text.splitlines():
            if line.startswith("worktree "):
                current_path = Path(line[len("worktree ") :].strip())
            elif line.startswith("branch ") and line[len("branch ") :].strip() == branch_ref:
                return current_path
            elif not line.strip():
                current_path = None
        return None

    async def _inspect_unlocked(self, entry: RepoEntry, state: RepoRuntimeState, wt_path: Path | None) -> bool:
        """Refresh git status fields in `state`. Returns True if worktree is clean."""
        user_repo = self._resolve_user_repo(entry)
        if user_repo is None or wt_path is None or not wt_path.is_dir():
            state.worktree_ready = False
            if user_repo is None:
                state.sync_state = "missing"
            return False

        u_head = await _run_git(user_repo, ["rev-parse", "HEAD"])
        u_branch = await _run_git(user_repo, ["symbolic-ref", "--short", "HEAD"])
        u_status = await _run_git(user_repo, ["status", "--porcelain", "--untracked-files=normal"])
        s_head = await _run_git(wt_path, ["rev-parse", "HEAD"])
        wt_status = await _run_git(wt_path, ["status", "--porcelain", "--untracked-files=normal"])

        if u_head.returncode != 0 or s_head.returncode != 0:
            state.sync_state = "missing"
            state.worktree_ready = False
            return False

        state.user_head = u_head.stdout_text.strip()
        state.user_branch = u_branch.stdout_text.strip() if u_branch.returncode == 0 else None
        state.user_dirty = bool(u_status.stdout_text.strip())
        state.sim_head = s_head.stdout_text.strip()
        worktree_clean = not bool(wt_status.stdout_text.strip())

        counts = await _run_git(wt_path, ["rev-list", "--left-right", "--count", f"{state.sim_head}...{state.user_head}"])
        if counts.returncode == 0:
            parts = counts.stdout_text.strip().split()
            if len(parts) == 2:
                state.ahead = int(parts[0])
                state.behind = int(parts[1])
            else:
                state.ahead = 0
                state.behind = 0
        else:
            state.ahead = 0
            state.behind = 0

        if worktree_clean or state.behind == 0:
            state.dirty_attention_pair = None

        if state.conflict_pair is not None and state.conflict_pair == (state.user_head, state.sim_head):
            state.sync_state = "needs_attention"
        elif (
            not worktree_clean
            and state.behind > 0
            and state.dirty_attention_pair == (state.user_head, state.sim_head)
        ):
            state.sync_state = "needs_attention"
        else:
            state.conflict_pair = None
            if state.ahead == 0 and state.behind == 0:
                state.sync_state = "synced"
                state.last_error = None
            elif state.ahead > 0 and state.behind == 0:
                state.sync_state = "ahead"
                state.last_error = None
            else:
                state.sync_state = "behind"

        recent = await asyncio.to_thread(self.storage.list_runs, entry.id, limit=1)
        state.last_run = recent[0] if recent else None
        return worktree_clean

    async def _refresh_feed_unlocked(
        self,
        entry: RepoEntry,
        state: RepoRuntimeState,
        wt_path: Path | None,
        *,
        collect_anthro_event: bool,
    ) -> list[tuple[str, dict[str, Any]]]:
        repo_status = state.to_status_dict(entry)
        prev_errors = tuple((state.last_feed or {}).get("errors") or ())
        feed = await asyncio.to_thread(
            compute_repo_feed, entry, wt_path, repo_status=repo_status, log_errors=False
        )
        state.last_feed = feed
        new_errors = tuple(feed.get("errors") or ())
        if new_errors and new_errors != prev_errors:
            LOGGER.warning(
                "Live feed adapter %s for %s reported %d error(s): %s",
                entry.feed_adapter,
                entry.id,
                len(new_errors),
                _sanitize_log_preview(new_errors[0]),
            )
        pending: list[tuple[str, dict[str, Any]]] = []

        if entry.feed_adapter == "humanoid_robotics":
            new_digest = feed.get("data", {}).get("anthro_digest")
            prev_digest = state.last_anthro_digest
            state.last_anthro_digest = new_digest
            if (
                collect_anthro_event
                and prev_digest is not None
                and new_digest is not None
                and new_digest != prev_digest
            ):
                pending.append(
                    (
                        "anthro.model_updated",
                        {
                            "repo_id": entry.id,
                            "previous_digest": prev_digest,
                            "anthro_digest": new_digest,
                            "sim_head": state.sim_head,
                            "profile": feed.get("data", {}).get("profile", {}),
                            "policies": feed.get("data", {}).get("policies", []),
                        },
                    )
                )
        return pending

    async def _flush_events(self, events: list[tuple[str, dict[str, Any]]]) -> None:
        for ev_type, payload in events:
            await self.emit_event(ev_type, payload)

    async def initialize(self) -> None:
        """Ensure worktrees and compute initial feeds for all registered repositories."""
        for entry in self.registry.repos:
            async with self._locks[entry.id]:
                state = self._states[entry.id]
                wt_path = await self._ensure_worktree_unlocked(entry, state)
                await self._inspect_unlocked(entry, state, wt_path)
                await self._refresh_feed_unlocked(entry, state, wt_path, collect_anthro_event=False)

    async def sync_repo_once(self, repo_id: str, *, emit_events: bool = True) -> dict[str, Any]:
        """Poll and safely synchronize one repository's isolated worktree."""
        entry = self._get_entry(repo_id)
        pending_events: list[tuple[str, dict[str, Any]]] = []

        async with self._locks[entry.id]:
            state = self._states[entry.id]
            prev_key = state.snapshot_key()
            wt_path = await self._ensure_worktree_unlocked(entry, state)
            worktree_clean = await self._inspect_unlocked(entry, state, wt_path)
            attention_reason: str | None = None

            if wt_path is not None and state.behind > 0 and state.user_head is not None:
                if state.conflict_pair == (state.user_head, state.sim_head):
                    state.sync_state = "needs_attention"
                elif worktree_clean:
                    if state.ahead == 0:
                        reset_res = await _run_git(wt_path, ["reset", "--hard", state.user_head])
                        await self._inspect_unlocked(entry, state, wt_path)
                        if reset_res.returncode == 0:
                            state.last_error = None
                            state.conflict_pair = None
                        else:
                            state.sync_state = "needs_attention"
                            state.last_error = f"worktree reset failed: {reset_res.stderr_text.strip()[:240]}"
                            attention_reason = "reset_failed"
                    else:
                        author_args = await self._git_author_args(wt_path)
                        rebase_res = await _run_git(
                            wt_path,
                            [*author_args, "-c", "commit.gpgsign=false", "rebase", state.user_head],
                        )
                        if rebase_res.returncode == 0:
                            state.last_error = None
                            state.conflict_pair = None
                            await self._inspect_unlocked(entry, state, wt_path)
                        else:
                            await _run_git(wt_path, ["rebase", "--abort"])
                            await self._inspect_unlocked(entry, state, wt_path)
                            state.conflict_pair = (state.user_head or "", state.sim_head or "")
                            state.sync_state = "needs_attention"
                            state.last_error = "Rebase onto user HEAD conflicted; rebase aborted cleanly."
                            attention_reason = "rebase_conflict"
                else:
                    dirty_pair = (state.user_head, state.sim_head or "")
                    state.sync_state = "needs_attention"
                    state.last_error = "Worktree has uncommitted changes; automatic sync skipped."
                    if state.dirty_attention_pair != dirty_pair:
                        state.dirty_attention_pair = dirty_pair
                        attention_reason = "dirty_worktree"

            anthro_events = await self._refresh_feed_unlocked(entry, state, wt_path, collect_anthro_event=emit_events)
            status_dict = state.to_status_dict(entry)

            if emit_events:
                pending_events.extend(anthro_events)
                if attention_reason is not None:
                    pending_events.append(
                        (
                            "repo.needs_attention",
                            {
                                "repo_id": entry.id,
                                "reason": attention_reason,
                                "error": state.last_error,
                                "repo": status_dict,
                            },
                        )
                    )
                if attention_reason is not None or state.snapshot_key() != prev_key:
                    pending_events.append(("repo.updated", {"repo_id": entry.id, "repo": status_dict}))
                    pending_events.append(
                        (
                            "sync.status_updated",
                            {
                                "repo_id": entry.id,
                                "sync_state": state.sync_state,
                                "user_head": state.user_head,
                                "user_dirty": state.user_dirty,
                                "sim_head": state.sim_head,
                            },
                        )
                    )

        # Always emit events after releasing per-repo lock so stalled WS clients never hold locks.
        await self._flush_events(pending_events)
        return status_dict

    async def poll_once(self, *, emit_events: bool = True) -> list[dict[str, Any]]:
        """Run one non-blocking watcher pass, skipping repos currently running an operation."""
        results: list[dict[str, Any]] = []
        for entry in self.registry.repos:
            if self._locks[entry.id].locked():
                results.append(self._states[entry.id].to_status_dict(entry))
                continue
            results.append(await self.sync_repo_once(entry.id, emit_events=emit_events))
        return results

    def start_watcher(self) -> None:
        if self._watcher_task is not None and not self._watcher_task.done():
            return
        self._stop_event.clear()
        self._watcher_task = asyncio.create_task(self._watch_loop(), name="settlement_hub_watcher")

    async def stop_watcher(self) -> None:
        self._stop_event.set()
        task = self._watcher_task
        self._watcher_task = None
        if task is not None and not task.done():
            task.cancel()
            try:
                await task
            except asyncio.CancelledError:
                pass

    async def _watch_loop(self) -> None:
        try:
            while not self._stop_event.is_set():
                try:
                    await asyncio.wait_for(self._stop_event.wait(), timeout=self.watch_interval)
                    break
                except asyncio.TimeoutError:
                    pass
                try:
                    await self.poll_once(emit_events=True)
                except Exception:
                    LOGGER.exception("Unhandled error during repository watcher poll")
        except asyncio.CancelledError:
            raise

    def list_repos(self) -> list[dict[str, Any]]:
        return [self._states[r.id].to_status_dict(r) for r in self.registry.repos]

    def get_repo(self, repo_id: str) -> dict[str, Any]:
        entry = self._get_entry(repo_id)
        return self._states[entry.id].to_status_dict(entry)

    def get_repo_feed(self, repo_id: str) -> dict[str, Any]:
        entry = self._get_entry(repo_id)
        state = self._states[entry.id]
        if state.last_feed is None:
            wt = self.get_worktree_path(entry.id) if state.worktree_ready else None
            state.last_feed = compute_repo_feed(entry, wt, repo_status=state.to_status_dict(entry))
        return state.last_feed

    async def get_repo_feed_async(self, repo_id: str) -> dict[str, Any]:
        entry = self._get_entry(repo_id)
        state = self._states[entry.id]
        if state.last_feed is None:
            wt = self.get_worktree_path(entry.id) if state.worktree_ready else None
            status_dict = state.to_status_dict(entry)
            state.last_feed = await asyncio.to_thread(compute_repo_feed, entry, wt, repo_status=status_dict)
        return state.last_feed

    def get_all_feeds(self) -> dict[str, Any]:
        repos_map: dict[str, dict[str, Any]] = {}
        merged_anchors: dict[str, Any] = {}
        for entry in self.registry.repos:
            feed = self.get_repo_feed(entry.id)
            repos_map[entry.id] = feed
            for k, v in feed.get("verified_anchors", {}).items():
                merged_anchors[k] = v
        return {
            "repos": repos_map,
            "verified_anchors": merged_anchors,
            "generated_at": utc_now_iso(),
        }

    async def get_all_feeds_async(self) -> dict[str, Any]:
        repos_map: dict[str, dict[str, Any]] = {}
        merged_anchors: dict[str, Any] = {}
        for entry in self.registry.repos:
            feed = await self.get_repo_feed_async(entry.id)
            repos_map[entry.id] = feed
            for k, v in feed.get("verified_anchors", {}).items():
                merged_anchors[k] = v
        return {
            "repos": repos_map,
            "verified_anchors": merged_anchors,
            "generated_at": utc_now_iso(),
        }

    def _allocate_run_dir(self, wt_path: Path, action_id: str) -> tuple[str, Path]:
        base = f"{_utc_compact_stamp()}-{action_id}"
        runs_root = wt_path / "settlement-sim" / "runs"
        runs_root.mkdir(parents=True, exist_ok=True)
        candidate = runs_root / base
        if not candidate.exists():
            candidate.mkdir(parents=True, exist_ok=False)
            return base, candidate
        for seq in range(1, 1000):
            run_id = f"{base}-{seq:02d}"
            candidate = runs_root / run_id
            if not candidate.exists():
                candidate.mkdir(parents=True, exist_ok=False)
                return run_id, candidate
        raise HubOperationError(500, "run_dir_exhausted", "unable to allocate unique run directory")

    def _allocate_session_file(self, wt_path: Path) -> tuple[str, Path]:
        base = f"{_utc_compact_stamp()}-session"
        sessions_root = wt_path / "settlement-sim" / "sessions"
        candidate = sessions_root / f"{base}.json"
        if not candidate.exists():
            return base, candidate
        for seq in range(1, 1000):
            sid = f"{base}-{seq:02d}"
            candidate = sessions_root / f"{sid}.json"
            if not candidate.exists():
                return sid, candidate
        raise HubOperationError(500, "session_file_exhausted", "unable to allocate unique session file")

    async def run_action(self, repo_id: str, action_id: str, raw_params: Any = None) -> dict[str, Any]:
        """Run an allowlisted argv action inside the repo worktree and commit run artifacts."""
        entry = self._get_entry(repo_id)
        action = entry.actions.get(action_id)
        if action is None:
            raise HubOperationError(404, "unknown_action", f"unknown action {action_id!r} for {repo_id!r}")

        try:
            bound_argv, validated_params = bind_action_argv(action, raw_params)
        except ActionParamError as exc:
            raise HubOperationError(400, "invalid_params", str(exc)) from exc

        pending_events: list[tuple[str, dict[str, Any]]] = []
        async with self._locks[entry.id]:
            state = self._states[entry.id]
            wt_path = await self._ensure_worktree_unlocked(entry, state)
            if wt_path is None:
                raise HubOperationError(409, "repo_unavailable", f"repository {repo_id!r} worktree is unavailable")

            started_at = utc_now_iso()
            t0 = time.monotonic()
            clean_env = _build_env(ACTION_ENV_ALLOWLIST, {"PYTHONDONTWRITEBYTECODE": "1"})
            try:
                cmd_res = await _run_subprocess(
                    bound_argv,
                    cwd=wt_path,
                    env=clean_env,
                    timeout_sec=action.timeout_sec,
                    cap_bytes=OUTPUT_CAP_BYTES,
                )
            except FileNotFoundError as exc:
                cmd_res = _CmdResult(
                    returncode=127,
                    stdout=b"",
                    stderr=f"executable not found: {exc.filename or bound_argv[0]}\n".encode("utf-8"),
                    timed_out=False,
                )
            duration_ms = int((time.monotonic() - t0) * 1000)
            finished_at = utc_now_iso()

            stdout_capped = cmd_res.stdout
            stderr_capped = cmd_res.stderr
            stdout_trunc = cmd_res.stdout_truncated
            stderr_trunc = cmd_res.stderr_truncated

            if cmd_res.timed_out:
                status = "timeout"
                exit_code: int | None = None
            elif cmd_res.returncode == 0:
                status = "succeeded"
                exit_code = 0
            else:
                status = "failed"
                exit_code = int(cmd_res.returncode)

            run_id, run_dir = self._allocate_run_dir(wt_path, action.id)
            rel_run_dir = f"settlement-sim/runs/{run_id}"

            meta: dict[str, Any] = {
                "schema": "living-settlement-hub/run/1",
                "run_id": run_id,
                "repo_id": entry.id,
                "action_id": action.id,
                "argv": _sanitize_argv_for_meta(bound_argv),
                "params": validated_params,
                "status": status,
                "exit_code": exit_code,
                "started_at": started_at,
                "finished_at": finished_at,
                "duration_ms": duration_ms,
                "stdout_bytes": len(stdout_capped),
                "stderr_bytes": len(stderr_capped),
                "stdout_truncated": stdout_trunc,
                "stderr_truncated": stderr_trunc,
            }

            (run_dir / "stdout.txt").write_bytes(stdout_capped)
            (run_dir / "stderr.txt").write_bytes(stderr_capped)
            (run_dir / "meta.json").write_text(
                json.dumps(meta, indent=2, sort_keys=True, ensure_ascii=True, allow_nan=False) + "\n",
                encoding="ascii",
            )

            add_res = await _run_git(wt_path, ["add", "-f", "--", rel_run_dir])
            if add_res.returncode != 0:
                raise HubOperationError(500, "git_stage_failed", add_res.stderr_text.strip()[:240])

            author_args = await self._git_author_args(wt_path)
            commit_msg = f"settlement-sim: action {action.id} ({status})"
            commit_res = await _run_git(
                wt_path,
                [
                    *author_args,
                    "-c",
                    "commit.gpgsign=false",
                    "commit",
                    "--no-verify",
                    "-m",
                    commit_msg,
                    "--only",
                    "--",
                    rel_run_dir,
                ],
            )
            if commit_res.returncode != 0:
                raise HubOperationError(500, "git_commit_failed", commit_res.stderr_text.strip()[:240])

            head_res = await _run_git(wt_path, ["rev-parse", "HEAD"])
            commit_sha = head_res.stdout_text.strip() if head_res.returncode == 0 else None

            run_record = {
                "run_id": run_id,
                "repo_id": entry.id,
                "action_id": action.id,
                "status": status,
                "exit_code": exit_code,
                "started_at": started_at,
                "finished_at": finished_at,
                "duration_ms": duration_ms,
                "commit_sha": commit_sha,
                "artifact_rel_path": rel_run_dir,
                "params": validated_params,
                "summary": {
                    "stdout_preview": stdout_capped[:512].decode("utf-8", errors="replace"),
                    "stderr_preview": stderr_capped[:512].decode("utf-8", errors="replace"),
                    "stdout_truncated": stdout_trunc,
                    "stderr_truncated": stderr_trunc,
                },
            }
            await asyncio.to_thread(self.storage.record_run, run_record)

            await self._inspect_unlocked(entry, state, wt_path)
            pending_events.extend(await self._refresh_feed_unlocked(entry, state, wt_path, collect_anthro_event=True))
            status_dict = state.to_status_dict(entry)

            pending_events.append(
                (
                    "repo.action_completed",
                    {
                        "repo_id": entry.id,
                        "action_id": action.id,
                        "run": run_record,
                    },
                )
            )
            pending_events.append(("repo.updated", {"repo_id": entry.id, "repo": status_dict}))

        await self._flush_events(pending_events)
        return {
            "run": run_record,
            "stdout": stdout_capped.decode("utf-8", errors="replace"),
            "stderr": stderr_capped.decode("utf-8", errors="replace"),
            "repo": status_dict,
        }

    async def commit_session(self, repo_id: str, raw_body: bytes) -> dict[str, Any]:
        """Validate session JSON, write to worktree, and commit on settlement-sim/live."""
        entry = self._get_entry(repo_id)
        if len(raw_body) > MAX_SESSION_BODY_BYTES:
            raise HubOperationError(413, "payload_too_large", "session payload exceeds 256 KiB")
        try:
            body = await asyncio.to_thread(loads_bounded, raw_body.decode("utf-8"))
        except JsonDepthError as exc:
            raise HubOperationError(400, "invalid_json", str(exc)) from exc
        except (UnicodeDecodeError, ValueError, RecursionError) as exc:
            raise HubOperationError(400, "invalid_json", "invalid session JSON") from exc
        if not isinstance(body, dict):
            raise HubOperationError(400, "invalid_session", "session body must be a JSON object")

        summary = body.get("summary")
        if not isinstance(summary, str) or not summary.strip() or len(summary) > 500:
            raise HubOperationError(400, "invalid_summary", "summary must be a non-empty string (<= 500 chars)")
        notes = body.get("notes", "")
        if not isinstance(notes, str) or len(notes) > 16384:
            raise HubOperationError(400, "invalid_notes", "notes must be a string (<= 16384 chars)")
        metrics = body.get("metrics", {})
        if not isinstance(metrics, dict):
            raise HubOperationError(400, "invalid_metrics", "metrics must be a JSON object")
        data = body.get("data", {})
        if not isinstance(data, dict):
            raise HubOperationError(400, "invalid_data", "data must be a JSON object")

        pending_events: list[tuple[str, dict[str, Any]]] = []
        async with self._locks[entry.id]:
            state = self._states[entry.id]
            wt_path = await self._ensure_worktree_unlocked(entry, state)
            if wt_path is None:
                raise HubOperationError(409, "repo_unavailable", f"repository {repo_id!r} worktree is unavailable")

            created_at = utc_now_iso()
            session_id, session_file = self._allocate_session_file(wt_path)
            rel_path = f"settlement-sim/sessions/{session_file.name}"

            payload = {
                "schema": "living-settlement-hub/session/1",
                "session_id": session_id,
                "repo_id": entry.id,
                "created_at": created_at,
                "summary": summary.strip(),
                "notes": notes,
                "metrics": metrics,
                "data": data,
            }
            try:
                serialized = await asyncio.to_thread(
                    lambda: json.dumps(payload, indent=2, sort_keys=True, ensure_ascii=True, allow_nan=False) + "\n"
                )
            except ValueError as exc:
                raise HubOperationError(400, "invalid_json", f"invalid numeric value in session payload: {exc}") from exc
            serialized_bytes = serialized.encode("ascii")
            if len(serialized_bytes) > MAX_FEED_META_BYTES:
                raise HubOperationError(
                    413,
                    "payload_too_large",
                    f"serialized session exceeds {MAX_FEED_META_BYTES} bytes",
                )

            def _write_session_bytes() -> None:
                session_file.parent.mkdir(parents=True, exist_ok=True)
                session_file.write_bytes(serialized_bytes)

            await asyncio.to_thread(_write_session_bytes)

            add_res = await _run_git(wt_path, ["add", "-f", "--", rel_path])
            if add_res.returncode != 0:
                raise HubOperationError(500, "git_stage_failed", add_res.stderr_text.strip()[:240])

            author_args = await self._git_author_args(wt_path)
            commit_res = await _run_git(
                wt_path,
                [
                    *author_args,
                    "-c",
                    "commit.gpgsign=false",
                    "commit",
                    "--no-verify",
                    "-m",
                    f"settlement-sim: session {session_id}",
                    "--only",
                    "--",
                    rel_path,
                ],
            )
            if commit_res.returncode != 0:
                raise HubOperationError(500, "git_commit_failed", commit_res.stderr_text.strip()[:240])

            head_res = await _run_git(wt_path, ["rev-parse", "HEAD"])
            commit_sha = head_res.stdout_text.strip() if head_res.returncode == 0 else None

            session_record = {
                "session_id": session_id,
                "repo_id": entry.id,
                "summary": summary.strip(),
                "commit_sha": commit_sha,
                "artifact_rel_path": rel_path,
                "created_at": created_at,
                "payload": payload,
            }
            await asyncio.to_thread(self.storage.record_session, session_record)

            await self._inspect_unlocked(entry, state, wt_path)
            pending_events.extend(await self._refresh_feed_unlocked(entry, state, wt_path, collect_anthro_event=True))
            status_dict = state.to_status_dict(entry)
            pending_events.append(("repo.updated", {"repo_id": entry.id, "repo": status_dict}))

        await self._flush_events(pending_events)
        return {
            "session": session_record,
            "repo": status_dict,
        }

    async def _user_has_operation_in_progress(self, user_repo: Path) -> bool:
        markers = ("MERGE_HEAD", "REBASE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "rebase-merge", "rebase-apply")
        for marker in markers:
            res = await _run_git(user_repo, ["rev-parse", "--git-path", marker])
            if res.returncode != 0:
                continue
            raw = res.stdout_text.strip()
            if not raw:
                continue
            p = Path(raw)
            if not p.is_absolute():
                p = user_repo / p
            if p.exists():
                return True
        return False

    async def _check_merge_conflicts(self, user_repo: Path) -> bool:
        """Return True if merging SIM_BRANCH into user HEAD would conflict (pure read-only check)."""
        res = await _run_git(user_repo, ["merge-tree", "--write-tree", "HEAD", SIM_BRANCH])
        if res.returncode == 0:
            return False
        if res.returncode == 1:
            return True

        # Clean fallback for older git versions without `merge-tree --write-tree`.
        base_res = await _run_git(user_repo, ["merge-base", "HEAD", SIM_BRANCH])
        if base_res.returncode != 0:
            return True
        base = base_res.stdout_text.strip()
        legacy = await _run_git(user_repo, ["merge-tree", base, "HEAD", SIM_BRANCH])
        out = legacy.stdout_text
        conflict_tokens = ("<<<<<<<", "changed in both", "added in both", "removed in remote", "removed in local")
        return any(tok in out for tok in conflict_tokens)

    async def merge_to_user(self, repo_id: str, *, push: bool = False) -> dict[str, Any]:
        """Guarded merge of settlement-sim/live into user's active branch."""
        entry = self._get_entry(repo_id)
        if push and not self.push_enabled:
            raise HubOperationError(403, "push_disabled", "git push is disabled unless server starts with --push")

        pending_events: list[tuple[str, dict[str, Any]]] = []
        async with self._locks[entry.id]:
            state = self._states[entry.id]
            wt_path = await self._ensure_worktree_unlocked(entry, state)
            user_repo = self._resolve_user_repo(entry)
            if wt_path is None or user_repo is None:
                raise HubOperationError(409, "repo_unavailable", f"repository {repo_id!r} is unavailable")

            await self._inspect_unlocked(entry, state, wt_path)

            if state.user_dirty:
                raise HubOperationError(
                    409,
                    "user_checkout_dirty",
                    "refusing merge because user checkout has uncommitted or untracked changes",
                )
            if state.user_branch is None:
                raise HubOperationError(
                    409,
                    "detached_head",
                    "refusing merge because user checkout is on a detached HEAD",
                )
            if await self._user_has_operation_in_progress(user_repo):
                raise HubOperationError(
                    409,
                    "operation_in_progress",
                    "refusing merge because user checkout has an ongoing merge or rebase",
                )

            if state.ahead == 0:
                return {
                    "merged": False,
                    "pushed": False,
                    "reason": "up_to_date",
                    "repo": state.to_status_dict(entry),
                }

            if await self._check_merge_conflicts(user_repo):
                raise HubOperationError(
                    409,
                    "merge_conflict",
                    "refusing merge because merging settlement-sim/live into active branch has conflicts",
                )

            author_args = await self._git_author_args(user_repo)
            merge_res = await _run_git(user_repo, [*author_args, "merge", "--no-edit", SIM_BRANCH])
            if merge_res.returncode != 0:
                await _run_git(user_repo, ["merge", "--abort"])
                raise HubOperationError(
                    409,
                    "merge_failed",
                    f"git merge failed cleanly and was aborted: {merge_res.stderr_text.strip()[:240]}",
                )

            new_head_res = await _run_git(user_repo, ["rev-parse", "HEAD"])
            new_user_head = new_head_res.stdout_text.strip() if new_head_res.returncode == 0 else None

            wt_status = await _run_git(wt_path, ["status", "--porcelain", "--untracked-files=normal"])
            if new_user_head and not wt_status.stdout_text.strip():
                await _run_git(wt_path, ["reset", "--hard", new_user_head])

            pushed = False
            push_error: str | None = None
            if push and self.push_enabled:
                push_res = await _run_git(user_repo, ["push"])
                if push_res.returncode == 0:
                    pushed = True
                else:
                    push_error = push_res.stderr_text.strip()[:240]

            state.conflict_pair = None
            await self._inspect_unlocked(entry, state, wt_path)
            if push_error is not None:
                state.sync_state = "needs_attention"
                state.last_error = f"git push failed: {push_error}"
            else:
                state.last_error = None
            pending_events.extend(await self._refresh_feed_unlocked(entry, state, wt_path, collect_anthro_event=True))
            status_dict = state.to_status_dict(entry)

            pending_events.append(
                (
                    "repo.merged",
                    {
                        "repo_id": entry.id,
                        "user_branch": state.user_branch,
                        "merge_commit": new_user_head,
                        "pushed": pushed,
                        "push_error": push_error,
                    },
                )
            )
            if push_error is not None:
                pending_events.append(
                    (
                        "repo.needs_attention",
                        {
                            "repo_id": entry.id,
                            "reason": "push_failed",
                            "error": state.last_error,
                            "repo": status_dict,
                        },
                    )
                )
            pending_events.append(("repo.updated", {"repo_id": entry.id, "repo": status_dict}))

        await self._flush_events(pending_events)
        result: dict[str, Any] = {
            "merged": True,
            "pushed": pushed,
            "merge_commit": new_user_head,
            "user_branch": state.user_branch,
            "repo": status_dict,
        }
        if push_error is not None:
            result["push_error"] = push_error
        return result

    async def save_artifact(self, repo_id: str, raw_body: bytes) -> dict[str, Any]:
        """Write a validated .json/.md telemetry artifact into <worktree>/experiments/settlement_artifacts/ and optionally commit."""
        entry = self._get_entry(repo_id)
        if len(raw_body) > MAX_ARTIFACT_REQUEST_BYTES:
            raise HubOperationError(413, "payload_too_large", "artifact request exceeds maximum size")
        try:
            body = await asyncio.to_thread(loads_bounded, raw_body.decode("utf-8"))
        except JsonDepthError as exc:
            raise HubOperationError(400, "invalid_json", str(exc)) from exc
        except (UnicodeDecodeError, ValueError, RecursionError) as exc:
            raise HubOperationError(400, "invalid_json", "invalid artifact request JSON") from exc
        if not isinstance(body, dict):
            raise HubOperationError(400, "invalid_artifact", "artifact request body must be a JSON object")

        filename = _validate_artifact_filename(body.get("filename"))

        content = body.get("content")
        if not isinstance(content, str):
            raise HubOperationError(400, "invalid_content", "content must be a UTF-8 string")
        if "\x00" in content:
            raise HubOperationError(400, "invalid_content", "content must not contain NUL bytes")
        if _has_host_path_leak(content):
            raise HubOperationError(400, "host_path_leak", "absolute host paths are forbidden in artifact content")
        try:
            content_bytes = content.encode("utf-8")
        except UnicodeEncodeError as exc:
            raise HubOperationError(
                400, "invalid_content", "content must be valid UTF-8 without lone surrogates"
            ) from exc
        if len(content_bytes) == 0:
            raise HubOperationError(400, "empty_content", "content must not be empty")
        if len(content_bytes) > MAX_ARTIFACT_BYTES:
            raise HubOperationError(413, "payload_too_large", "artifact content exceeds 1 MiB limit")

        if filename.lower().endswith(".json"):
            try:
                parsed_content = await asyncio.to_thread(
                    loads_bounded,
                    content,
                    object_pairs_hook=_reject_duplicate_json_keys,
                )
            except JsonDepthError as exc:
                raise HubOperationError(400, "invalid_artifact_json", str(exc)) from exc
            except (ValueError, RecursionError) as exc:
                raise HubOperationError(400, "invalid_artifact_json", "artifact .json content is invalid") from exc
            if _contains_raw_save_schema(parsed_content):
                raise HubOperationError(
                    400,
                    "raw_save_rejected",
                    "uncurated living-settlement-sim/save payloads cannot be written to companion repos",
                )
            await asyncio.to_thread(_scan_promotion_tree, parsed_content)
        else:
            # Markdown telemetry hygiene: forbid raw control chars outside LF/TAB and reject raw save schema markers
            for ch in content:
                if ch in ("\n", "\t"):
                    continue
                code = ord(ch)
                if code < 32 or code == 127 or (0x80 <= code <= 0x9F) or unicodedata.category(ch).startswith("C"):
                    raise HubOperationError(
                        400, "control_char_rejected", "disallowed control characters are forbidden in markdown artifacts"
                    )
            if RAW_SAVE_SCHEMA_PREFIX in content:
                raise HubOperationError(
                    400,
                    "raw_save_rejected",
                    "uncurated living-settlement-sim/save payloads cannot be written to companion repos",
                )

        auto_commit = body.get("auto_commit", True)
        if not isinstance(auto_commit, bool):
            raise HubOperationError(400, "invalid_auto_commit", "auto_commit must be a boolean")

        raw_msg = body.get("commit_message")
        if raw_msg is None or raw_msg == "":
            commit_msg = f"settlement-sim: save artifact {filename}"
        elif isinstance(raw_msg, str):
            cleaned_msg = raw_msg.strip()
            if (
                not cleaned_msg
                or len(cleaned_msg) > MAX_COMMIT_MESSAGE_LEN
                or any(ch in ("\r", "\n", "\x00") for ch in cleaned_msg)
                or not all(32 <= ord(ch) <= 126 for ch in cleaned_msg)
            ):
                raise HubOperationError(
                    400,
                    "invalid_commit_message",
                    f"commit_message must be single-line printable ASCII (<= {MAX_COMMIT_MESSAGE_LEN} chars)",
                )
            commit_msg = cleaned_msg
        else:
            raise HubOperationError(400, "invalid_commit_message", "commit_message must be a string")

        sha256 = hashlib.sha256(content_bytes).hexdigest()
        pending_events: list[tuple[str, dict[str, Any]]] = []

        async with self._locks[entry.id]:
            state = self._states[entry.id]
            wt_path = await self._ensure_worktree_unlocked(entry, state)
            if wt_path is None:
                raise HubOperationError(
                    409,
                    "repo_unavailable",
                    state.last_error or f"repository {repo_id!r} worktree is unavailable",
                )

            relpath, _target = _write_experiment_subdir_file_strict(wt_path, ARTIFACT_SUBDIR, filename, content_bytes)

            committed = False
            commit_sha: str | None = None
            if auto_commit:
                add_res = await _run_git(wt_path, ["add", "-f", "--", relpath])
                if add_res.returncode != 0:
                    raise HubOperationError(500, "git_stage_failed", add_res.stderr_text.strip()[:240])

                status_res = await _run_git(wt_path, ["status", "--porcelain", "--", relpath])
                if status_res.returncode != 0:
                    raise HubOperationError(500, "git_status_failed", status_res.stderr_text.strip()[:240])
                if status_res.stdout_text.strip():
                    author_args = await self._git_author_args(wt_path)
                    commit_res = await _run_git(
                        wt_path,
                        [
                            *author_args,
                            "-c",
                            "commit.gpgsign=false",
                            "commit",
                            "--no-verify",
                            "--only",
                            "-m",
                            commit_msg,
                            "--",
                            relpath,
                        ],
                    )
                    if commit_res.returncode != 0:
                        raise HubOperationError(500, "git_commit_failed", commit_res.stderr_text.strip()[:240])
                    committed = True

                head_res = await _run_git(wt_path, ["rev-parse", "HEAD"])
                commit_sha = head_res.stdout_text.strip() if head_res.returncode == 0 else None

            await self._inspect_unlocked(entry, state, wt_path)
            pending_events.extend(await self._refresh_feed_unlocked(entry, state, wt_path, collect_anthro_event=True))
            status_dict = state.to_status_dict(entry)

            artifact_event = {
                "repo_id": entry.id,
                "filename": filename,
                "relpath": relpath,
                "sha256": sha256,
                "bytes": len(content_bytes),
                "committed": committed,
                "commit_sha": commit_sha,
            }
            pending_events.append(("repo.artifact_saved", artifact_event))
            pending_events.append(("repo.updated", {"repo_id": entry.id, "repo": status_dict}))

        await self._flush_events(pending_events)
        return {
            "ok": True,
            "repo_id": entry.id,
            "filename": filename,
            "relpath": relpath,
            "sha256": sha256,
            "bytes": len(content_bytes),
            "committed": committed,
            "commit_sha": commit_sha,
            "repo": status_dict,
        }

    async def promote_contribution(
        self,
        repo_id: str,
        raw_body: bytes,
        *,
        auto_commit: bool = True,
        save_version: int | None = None,
    ) -> dict[str, Any]:
        """Validate a settlement-sim/contribution/1 bundle, resolve auto SHAs, and write/commit onto settlement-sim/live."""
        if not isinstance(auto_commit, bool):
            raise HubOperationError(400, "invalid_auto_commit", "auto_commit must be a boolean")
        entry = self._get_entry(repo_id)
        if len(raw_body) > MAX_PROMOTION_BYTES:
            raise HubOperationError(413, "payload_too_large", "promotion bundle exceeds 1 MiB limit")
        if len(raw_body) == 0:
            raise HubOperationError(400, "invalid_json", "promotion bundle must not be empty")
        try:
            text = raw_body.decode("utf-8")
            if "\x00" in text:
                raise ValueError("NUL byte not allowed")
            bundle = await asyncio.to_thread(
                loads_bounded,
                text,
                object_pairs_hook=_reject_duplicate_json_keys,
            )
        except JsonDepthError as exc:
            raise HubOperationError(400, "invalid_json", str(exc)) from exc
        except (UnicodeDecodeError, ValueError, RecursionError) as exc:
            raise HubOperationError(400, "invalid_json", "invalid promotion bundle JSON") from exc

        if not isinstance(bundle, dict):
            raise HubOperationError(400, "invalid_bundle", "promotion bundle must be a JSON object")

        raw_schema = bundle.get("schema")
        if isinstance(raw_schema, str) and raw_schema.startswith(RAW_SAVE_SCHEMA_PREFIX):
            raise HubOperationError(
                400,
                "raw_save_rejected",
                "raw living-settlement-sim/save payload is not a promotion bundle",
            )

        if bundle.get("sim_sha") in ("auto", ""):
            resolved_sim_sha = await self.resolve_sim_sha()
            if resolved_sim_sha is None:
                raise HubOperationError(
                    409,
                    "sim_repo_unavailable",
                    "living-settlement-sim repository HEAD is unavailable for sim_sha resolution",
                )
            bundle["sim_sha"] = resolved_sim_sha

        pending_events: list[tuple[str, dict[str, Any]]] = []
        async with self._locks[entry.id]:
            state = self._states[entry.id]
            wt_path = await self._ensure_worktree_unlocked(entry, state)
            if wt_path is None:
                raise HubOperationError(
                    409,
                    "repo_unavailable",
                    state.last_error or f"repository {repo_id!r} worktree is unavailable",
                )

            if bundle.get("repo_sha") in ("auto", ""):
                wt_head_res = await _run_git(wt_path, ["rev-parse", "--verify", "HEAD^{commit}"])
                resolved_repo_sha = wt_head_res.stdout_text.strip().lower() if wt_head_res.returncode == 0 else ""
                if GIT_SHA40_RE.fullmatch(resolved_repo_sha) is None or resolved_repo_sha == ZERO_GIT_SHA:
                    raise HubOperationError(
                        409,
                        "repo_unavailable",
                        f"repository {repo_id!r} worktree HEAD is unavailable",
                    )
                bundle["repo_sha"] = resolved_repo_sha

            contribution_id, filename, canonical_bytes, sha256 = await asyncio.to_thread(
                _validate_and_serialize_promotion,
                bundle,
                entry.id,
            )

            branch_res = await _run_git(wt_path, ["rev-parse", "--abbrev-ref", "HEAD"])
            if branch_res.returncode != 0 or branch_res.stdout_text.strip() != SIM_BRANCH:
                raise HubOperationError(
                    409,
                    "repo_unavailable",
                    f"repository {repo_id!r} worktree is not on isolated {SIM_BRANCH} branch",
                )

            relpath, _target = _write_experiment_subdir_file_strict(
                wt_path,
                PROMOTION_SUBDIR,
                filename,
                canonical_bytes,
                forbid_overwrite_different=True,
            )

            committed = False
            commit_sha = ""
            if auto_commit:
                add_res = await _run_git(wt_path, ["add", "-f", "--", relpath])
                if add_res.returncode != 0:
                    raise HubOperationError(500, "git_stage_failed", add_res.stderr_text.strip()[:240])

                status_res = await _run_git(wt_path, ["status", "--porcelain", "--", relpath])
                if status_res.returncode != 0:
                    raise HubOperationError(500, "git_status_failed", status_res.stderr_text.strip()[:240])

                if status_res.stdout_text.strip():
                    author_args = await self._git_author_args(wt_path)
                    commit_msg = f"settlement-sim: promote {contribution_id}"
                    commit_res = await _run_git(
                        wt_path,
                        [
                            *author_args,
                            "-c",
                            "commit.gpgsign=false",
                            "commit",
                            "--no-verify",
                            "--only",
                            "-m",
                            commit_msg,
                            "--",
                            relpath,
                        ],
                    )
                    if commit_res.returncode != 0:
                        raise HubOperationError(500, "git_commit_failed", commit_res.stderr_text.strip()[:240])
                    committed = True

                head_res = await _run_git(wt_path, ["rev-parse", "HEAD"])
                commit_sha = head_res.stdout_text.strip() if head_res.returncode == 0 else ""

            direction_val = bundle["direction"]
            if isinstance(direction_val, str):
                direction_label = direction_val
            elif isinstance(direction_val, dict):
                direction_label = str(direction_val.get("kind") or direction_val.get("type") or "custom_object")[:64]
            else:
                direction_label = "custom_object"

            ledger_row = await asyncio.to_thread(
                self.storage.record_promotion,
                {
                    "contribution_id": contribution_id,
                    "repo_id": entry.id,
                    "save_id": bundle["save_id"],
                    "save_version": save_version,
                    "sim_sha": bundle["sim_sha"],
                    "repo_sha": bundle["repo_sha"],
                    "direction": direction_label,
                    "author_mode": bundle["author"]["mode"],
                    "author_handle": bundle["author"]["handle"],
                    "relpath": relpath,
                    "sha256": sha256,
                    "commit_sha": commit_sha,
                    "created_at": bundle["created_at"],
                    "review_status": "committed_on_sim_live" if (committed or commit_sha) else "staged_uncommitted",
                },
            )

            await self._inspect_unlocked(entry, state, wt_path)
            pending_events.extend(await self._refresh_feed_unlocked(entry, state, wt_path, collect_anthro_event=True))
            status_dict = state.to_status_dict(entry)

            promo_event = {
                "repo_id": entry.id,
                "contribution_id": contribution_id,
                "relpath": relpath,
                "sha256": sha256,
                "bytes": len(canonical_bytes),
                "committed": committed,
                "commit_sha": commit_sha,
                "branch": SIM_BRANCH,
                "save_id": bundle["save_id"],
                "save_version": save_version,
                "sim_sha": bundle["sim_sha"],
                "repo_sha": bundle["repo_sha"],
                "direction": bundle["direction"],
                "author": bundle["author"],
                "review_status": ledger_row["review_status"],
            }
            pending_events.append(("repo.contribution_promoted", promo_event))
            pending_events.append(("repo.updated", {"repo_id": entry.id, "repo": status_dict}))
            pending_events.append(
                (
                    "sync.status_updated",
                    {
                        "repo_id": entry.id,
                        "contribution_id": contribution_id,
                        "commit_sha": commit_sha,
                        "sync_state": state.sync_state,
                    },
                )
            )

        await self._flush_events(pending_events)
        return {
            "ok": True,
            "repo_id": entry.id,
            "contribution_id": contribution_id,
            "relpath": relpath,
            "sha256": sha256,
            "bytes": len(canonical_bytes),
            "committed": committed,
            "commit_sha": commit_sha,
            "branch": SIM_BRANCH,
            "sim_sha": bundle["sim_sha"],
            "repo_sha": bundle["repo_sha"],
            "promotion": ledger_row,
            "repo": status_dict,
        }

    def _anthro_policy_roots(self) -> list[Path]:
        entry = self.registry.get("humanoid-robotics")
        if entry is None:
            for item in self.registry.repos:
                if item.feed_adapter == "humanoid_robotics":
                    entry = item
                    break
        if entry is None:
            return []

        roots: list[Path] = []
        state = self._states.get(entry.id)
        wt_path = (self.worktrees_root / entry.id).resolve()
        if state is not None and state.worktree_ready and wt_path.is_dir():
            roots.append(wt_path)
        user_repo = self._resolve_user_repo(entry)
        if user_repo is not None and user_repo.is_dir():
            roots.append(user_repo)
        return roots

    def list_anthro_policies(self) -> list[dict[str, Any]]:
        """Discover valid Anthro-01 RL policy exports across humanoid-robotics worktree and checkout."""
        return [summary for summary, _file_path, _root in discover_anthro_policies(self._anthro_policy_roots())]

    def read_anthro_policy(self, policy_id: str) -> bytes:
        """Read and verify a discovered Anthro-01 RL policy JSON by strict policy_id (stat-cached to avoid double parse)."""
        if not is_valid_anthro_policy_id(policy_id):
            raise HubOperationError(400, "invalid_policy_id", "policy_id must match ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")
        for summary, file_real, root_real in discover_anthro_policies(self._anthro_policy_roots()):
            if summary["policy_id"] != policy_id:
                continue
            read_res = _read_regular_file_bounded(file_real, root_real, MAX_ANTHRO_POLICY_BYTES)
            if read_res is None:
                raise HubOperationError(404, "policy_not_found", "policy file is unavailable")
            raw_bytes, st = read_res
            cache_hit, meta = _get_cached_policy_meta(
                file_real, st.st_mtime_ns, st.st_size, st_dev=st.st_dev, st_ino=st.st_ino
            )
            if not cache_hit:
                meta = validate_anthro_policy_bytes(raw_bytes)
                _put_cached_policy_meta(
                    file_real, st.st_mtime_ns, st.st_size, meta, st_dev=st.st_dev, st_ino=st.st_ino
                )
            if meta is None:
                raise HubOperationError(404, "policy_invalid", "policy file failed schema validation")
            return raw_bytes
        raise HubOperationError(404, "policy_not_found", f"unknown policy {policy_id!r}")

    def load_pinned_companion_refs(self) -> dict[str, dict[str, Any]]:
        """Read Outside->Inside pinned SHAs from anthro-model-pin.json and companion-labs-pin.json."""
        pins: dict[str, dict[str, Any]] = {}
        sim_root = self.sim_repo_dir

        anthro_rel = "project/data/anthro/anthro-model-pin.json"
        anthro_doc = _read_pin_manifest_json(sim_root, anthro_rel)
        if anthro_doc is not None:
            sha = str(anthro_doc.get("source_commit_sha") or "").strip().lower()
            if GIT_SHA40_RE.fullmatch(sha) and sha != ZERO_GIT_SHA:
                files_obj = anthro_doc.get("files")
                pins["humanoid-robotics"] = {
                    "pinned_sha": sha,
                    "pinned_ref": str(anthro_doc.get("source_ref") or "main"),
                    "pinned_file_count": len(files_obj) if isinstance(files_obj, dict) else 0,
                    "pin_source": anthro_rel,
                }
            else:
                LOGGER.warning("Pin manifest %s missing valid 40-hex source_commit_sha", anthro_rel)

        comp_rel = "project/data/companions/companion-labs-pin.json"
        comp_doc = _read_pin_manifest_json(sim_root, comp_rel)
        if comp_doc is not None:
            repos_obj = comp_doc.get("repos")
            if not isinstance(repos_obj, dict):
                LOGGER.warning("Pin manifest %s missing 'repos' object", comp_rel)
            else:
                for rid, rinfo in repos_obj.items():
                    if not isinstance(rinfo, dict):
                        continue
                    sha = str(rinfo.get("source_commit_sha") or "").strip().lower()
                    if GIT_SHA40_RE.fullmatch(sha) and sha != ZERO_GIT_SHA:
                        sfiles = rinfo.get("source_files")
                        pins[str(rid)] = {
                            "pinned_sha": sha,
                            "pinned_ref": str(rinfo.get("source_ref") or ""),
                            "pinned_file_count": len(sfiles) if isinstance(sfiles, dict) else 0,
                            "pin_source": comp_rel,
                        }

        return pins

    async def _classify_pin_relation(self, user_repo: Path | None, pinned_sha: str | None, user_head: str | None) -> str:
        if user_repo is None or not user_head:
            return "missing"
        if not pinned_sha:
            return "unpinned"
        if user_head.lower() == pinned_sha.lower():
            return "pinned"
        cat_res = await _run_git(user_repo, ["cat-file", "-e", f"{pinned_sha}^{{commit}}"])
        if cat_res.returncode != 0:
            return "drifted"
        anc_pin_to_head = await _run_git(user_repo, ["merge-base", "--is-ancestor", pinned_sha, user_head])
        if anc_pin_to_head.returncode == 0:
            return "ahead"
        anc_head_to_pin = await _run_git(user_repo, ["merge-base", "--is-ancestor", user_head, pinned_sha])
        if anc_head_to_pin.returncode == 0:
            return "behind"
        return "drifted"

    async def get_sync_status(self) -> dict[str, Any]:
        """Build unified Outside->Inside & Inside->Outside sync and promotion status matrix (zero host paths)."""
        pins = await asyncio.to_thread(self.load_pinned_companion_refs)
        ledger_counts = await asyncio.to_thread(self.storage.get_promotion_counts_by_repo)
        recent_promos = await asyncio.to_thread(self.storage.list_promotions, limit=100)
        latest_promo_by_repo: dict[str, dict[str, Any]] = {}
        for p in recent_promos:
            rid = p["repo_id"]
            if rid not in latest_promo_by_repo:
                latest_promo_by_repo[rid] = p

        repos_out: list[dict[str, Any]] = []
        summary_counts = {
            "total": 0,
            "pinned_repos": 0,
            "pinned": 0,
            "dirty": 0,
            "ahead": 0,
            "behind": 0,
            "drifted": 0,
            "missing": 0,
            "intake_ready": 0,
            "total_promotions": sum(ledger_counts.values()),
        }

        wt_paths_by_id: dict[str, Path | None] = {
            entry.id: ((self.worktrees_root / entry.id).resolve() if self._states[entry.id].worktree_ready else None)
            for entry in self.registry.repos
        }

        def _collect_worktree_counts() -> dict[str, tuple[int, int, bool]]:
            return {
                rid: (
                    count_repo_promotions(wtp),
                    count_repo_telemetry_artifacts(wtp),
                    has_repo_intake_contract(wtp),
                )
                for rid, wtp in wt_paths_by_id.items()
            }

        wt_counts_by_id = await asyncio.to_thread(_collect_worktree_counts)

        for entry in self.registry.repos:
            state = self._states[entry.id]
            user_repo = self._resolve_user_repo(entry)
            pin_info = pins.get(entry.id)
            pinned_sha = pin_info["pinned_sha"] if pin_info else None
            committed_rel = await self._classify_pin_relation(user_repo, pinned_sha, state.user_head)

            if user_repo is None or state.user_head is None:
                drift_state = "missing"
            elif pinned_sha is None:
                drift_state = "dirty" if state.user_dirty else "unpinned"
            elif state.user_dirty:
                drift_state = "dirty"
            else:
                drift_state = committed_rel

            promoted_files_count, telemetry_count, intake_ready = wt_counts_by_id.get(entry.id, (0, 0, False))
            intake_action_id = "audit_settlement_run" if "audit_settlement_run" in entry.actions else None
            feed = state.last_feed or {}
            anchors = feed.get("verified_anchors") if isinstance(feed, dict) else {}
            live_anchor_count = len(anchors) if isinstance(anchors, dict) else 0
            raw_feed_errors = feed.get("errors") if isinstance(feed, dict) else []
            feed_error_count = len(raw_feed_errors) if isinstance(raw_feed_errors, list) else 0
            allowed_dirs = sorted(REPO_PROMOTION_DIRECTIONS.get(entry.id, ALL_VALID_PROMOTION_DIRECTIONS))

            summary_counts["total"] += 1
            if pin_info is not None:
                summary_counts["pinned_repos"] += 1
            if drift_state in summary_counts:
                summary_counts[drift_state] += 1
            if intake_ready:
                summary_counts["intake_ready"] += 1

            repos_out.append(
                {
                    "repo_id": entry.id,
                    "title": entry.title,
                    "zone_id": entry.zone_id,
                    "feed_adapter": entry.feed_adapter,
                    "pinned": pin_info is not None,
                    "pinned_sha": pinned_sha,
                    "pinned_ref": pin_info["pinned_ref"] if pin_info else None,
                    "pinned_file_count": pin_info["pinned_file_count"] if pin_info else 0,
                    "user_head": state.user_head,
                    "user_branch": state.user_branch,
                    "user_dirty": state.user_dirty,
                    "sim_head": state.sim_head,
                    "ahead": state.ahead,
                    "behind": state.behind,
                    "worktree_ready": state.worktree_ready,
                    "worktree_sync_state": state.sync_state,
                    "drift_state": drift_state,
                    "committed_relation": committed_rel,
                    "promoted_count": promoted_files_count,
                    "ledger_promotion_count": ledger_counts.get(entry.id, 0),
                    "telemetry_artifact_count": telemetry_count,
                    "intake_ready": intake_ready,
                    "intake_action_id": intake_action_id,
                    "latest_promotion": latest_promo_by_repo.get(entry.id),
                    "live_anchor_count": live_anchor_count,
                    "feed_error_count": feed_error_count,
                    "allowed_directions": allowed_dirs,
                }
            )

        registered_pinned = [entry.id for entry in self.registry.repos if entry.id in pins]
        synced_companion_ids = (
            (["humanoid-robotics"] if "humanoid-robotics" in registered_pinned else [])
            + sorted(rid for rid in registered_pinned if rid != "humanoid-robotics")
        )
        return {
            "ok": True,
            "generated_at": utc_now_iso(),
            "sim_sha": (await self.resolve_sim_sha()) or "",
            "synced_companion_ids": synced_companion_ids,
            "summary": summary_counts,
            "repos": repos_out,
        }

    def get_spectator_repo_summaries(
        self,
        *,
        sync_rows_by_id: dict[str, dict[str, Any]] | None = None,
    ) -> list[dict[str, Any]]:
        """Return sanitized read-only repo metadata for the opt-in spectator gallery (zero host paths or tokens)."""
        pins = self.load_pinned_companion_refs()
        ledger_counts = self.storage.get_promotion_counts_by_repo()
        summaries: list[dict[str, Any]] = []
        for entry in self.registry.repos:
            state = self._states[entry.id]
            wt_path = (self.worktrees_root / entry.id).resolve() if state.worktree_ready else None
            artifact_count = count_repo_artifacts(wt_path)
            promoted_count = max(count_repo_promotions(wt_path), ledger_counts.get(entry.id, 0))
            intake_ready = has_repo_intake_contract(wt_path)
            sync_row = sync_rows_by_id.get(entry.id) if sync_rows_by_id else None
            pin_info = pins.get(entry.id)
            pinned_sha = (
                sync_row.get("pinned_sha")
                if sync_row is not None
                else (pin_info["pinned_sha"] if pin_info else None)
            )
            drift_state = (
                sync_row.get("drift_state")
                if sync_row is not None
                else ("missing" if state.user_head is None else ("dirty" if state.user_dirty else ("pinned" if pinned_sha and state.user_head == pinned_sha else ("drifted" if pinned_sha else "unpinned"))))
            )
            latest_action: dict[str, Any] | None = None
            if isinstance(state.last_run, dict):
                latest_action = {
                    "action_id": str(state.last_run.get("action_id") or ""),
                    "status": str(state.last_run.get("status") or ""),
                    "exit_code": state.last_run.get("exit_code"),
                    "finished_at": str(state.last_run.get("finished_at") or ""),
                    "commit_sha": state.last_run.get("commit_sha"),
                }
            summaries.append(
                {
                    "id": entry.id,
                    "title": entry.title,
                    "zone_id": entry.zone_id,
                    "description": entry.description,
                    "sync_state": state.sync_state,
                    "head_sha": state.sim_head or state.user_head,
                    "pinned_sha": pinned_sha,
                    "drift_state": drift_state,
                    "user_branch": state.user_branch,
                    "ahead": state.ahead,
                    "behind": state.behind,
                    "worktree_ready": state.worktree_ready,
                    "latest_action": latest_action,
                    "artifact_count": artifact_count,
                    "promotion_count": promoted_count,
                    "intake_ready": intake_ready,
                }
            )
        return summaries
