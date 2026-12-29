"""Pure-stdlib shared validators for companion lab feeds and offline pins."""

from __future__ import annotations

import math
import re
from collections.abc import Mapping
from datetime import date
from types import MappingProxyType
from typing import Any

__all__ = [
    "AWS_SAFETY_BOUNDARIES",
    "BIOPRINT_GPU_SAFETY_BOUNDARIES",
    "DCM_BASE_SAFETY_BOUNDARIES",
    "DCM_SAFETY_BOUNDARIES",
    "DWPM_BASE_SAFETY_BOUNDARIES",
    "DWPM_SAFETY_BOUNDARIES",
    "FMD_SAFETY_BOUNDARIES",
    "FORBIDDEN_ANAGEN_ATLAS_SLUG",
    "GCA_REQUIRED_STATUS",
    "GCA_SAFETY_BOUNDARIES",
    "IRIS_WAVE29_SAFETY_BOUNDARIES",
    "UNISTEM_SAFETY_BOUNDARIES",
    "UNISTEM_VALID_TRACK_GROUPS",
    "ascii_safe",
    "contains_forbidden_slug",
    "gca_limits_prohibit_human_admin",
    "gca_valid_rel_path",
    "is_printable_ascii",
    "is_strict_int",
    "parse_aerial_workload_audit",
    "parse_aerial_workload_preflight",
    "parse_aerial_workload_study_docs",
    "parse_bioprinting_gpu_studies_manifest",
    "parse_dcm_btp_rig",
    "parse_dcm_closed_loop_sim",
    "parse_dcm_home_fit",
    "parse_diaper_changing_machines_docs",
    "parse_dog_walk_potty_machines_docs",
    "parse_dwpm_ctp_rig",
    "parse_dwpm_home_fit",
    "parse_dwpm_safety_hil",
    "parse_follow_me_drone_docs",
    "parse_follow_me_drone_ops",
    "parse_follow_me_drone_spc",
    "parse_geroscience_compound_atlas_catalog",
    "parse_iris_wave29_receipt",
    "parse_unistem_curriculum_map",
    "require_finite_decimal_float",
    "require_finite_float",
    "require_nonneg_int",
]

FORBIDDEN_ANAGEN_ATLAS_SLUG = "-".join(("geroscience", "compound", "atlas"))
GCA_REQUIRED_STATUS = "review_navigation_and_decision_branches_not_drug_or_evidence_ranking"
UNISTEM_VALID_TRACK_GROUPS = frozenset({"mission", "discipline"})

# Live Hub feeds start from DWPM_BASE_SAFETY_BOUNDARIES and add simulation_rehearsal_only
# only when optional machines/ctp-test-rig-summary.json validates; offline sync requires all 3 docs.
DWPM_BASE_SAFETY_BOUNDARIES: Mapping[str, Any] = MappingProxyType(
    {
        "hardware_status": "unmeasured",
        "human_review_required": True,
        "manufacturing_release": False,
        "physical_operation_authorized": False,
        "simulation_only": True,
        "veterinary_or_animal_tested": False,
    }
)
DWPM_SAFETY_BOUNDARIES: Mapping[str, Any] = MappingProxyType(
    {
        **DWPM_BASE_SAFETY_BOUNDARIES,
        "simulation_rehearsal_only": True,
    }
)
UNISTEM_SAFETY_BOUNDARIES: Mapping[str, Any] = MappingProxyType(
    {
        "academic_credit_or_equivalency_claimed": False,
        "non_credential_planning_only": True,
    }
)
AWS_SAFETY_BOUNDARIES: Mapping[str, Any] = MappingProxyType(
    {
        "construction_authorized": False,
        "controls_flight": False,
        "controls_robot": False,
        "habitability_assessed": False,
        "human_review_still_required": True,
        "physical_flight_ready": False,
        "physical_operation_authorized": False,
        "simulation_only": True,
    }
)
FMD_SAFETY_BOUNDARIES: Mapping[str, Any] = MappingProxyType(
    {
        "all_cad_parts_unprinted": True,
        "measured_hardware_mass_or_time": False,
        "nothing_has_flown": True,
        "owner_measurement_pending": True,
        "physical_flight_ready": False,
        "physical_operation_authorized": False,
        "r3_printed": False,
        "r5_released": False,
        "simulation_only": True,
    }
)
GCA_SAFETY_BOUNDARIES: Mapping[str, Any] = MappingProxyType(
    {
        "clinical_or_therapeutic_authorized": False,
        "drug_or_evidence_ranking": False,
        "human_administration_selected": False,
        "simulation_only": True,
    }
)
BIOPRINT_GPU_SAFETY_BOUNDARIES: Mapping[str, Any] = MappingProxyType(
    {
        "not_independently_scientifically_reviewed": True,
        "not_wet_lab_validated": True,
        "synthetic_in_silico_gpu_study": True,
    }
)
IRIS_WAVE29_SAFETY_BOUNDARIES: Mapping[str, Any] = MappingProxyType(
    {
        "candidate_promotion_allowed": False,
        "colab_allowed": False,
        "distance_contacts_are_not_hbond_validation": True,
        "docking_executed": False,
        "native_gate_cleared": False,
    }
)
DCM_BASE_SAFETY_BOUNDARIES: Mapping[str, Any] = MappingProxyType(
    {
        "human_review_required": True,
        "manufacturing_release": False,
        "ordinary_task_benchmarks_accepted_as_proof": False,
        "physical_operation_authorized": False,
        "simulation_only": True,
    }
)
DCM_SAFETY_BOUNDARIES: Mapping[str, Any] = MappingProxyType(
    {
        **DCM_BASE_SAFETY_BOUNDARIES,
        "hardware_status": "unmeasured",
        "simulation_rehearsal_only": True,
        "software_safety_reliance": False,
    }
)
_FINITE_DECIMAL_STR_RE = re.compile(r"^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$", re.ASCII)

_GCA_HOST_PATH_TOKENS: tuple[str, ...] = (
    "/" + "workspace/",
    "/" + "home/",
    "/" + "Users/",
    "C:" + "\\",
)
_GCA_WINDOWS_DRIVE_RE = re.compile(r"(?:^|[^A-Za-z0-9_])[A-Za-z]:\\")
_GCA_ISO_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$", re.ASCII)
_GCA_LOWER_SHA256_RE = re.compile(r"^[0-9a-f]{64}$", re.ASCII)
_GCA_CLAUSE_SPLIT_RE = re.compile(r"[.;?!]+")

_GCA_NEGATED_PROHIBIT_RE = re.compile(
    r"\b(?:not|never|nothing|neither|none|without|no\s+longer|hardly|scarcely|cannot|can't|"
    r"doesn't|don't|didn't|won't|wouldn't|shouldn't|isn't|aren't|no\s+[a-z0-9_-]+)"
    r"(?:(?:\s*,\s*|\s+)[a-z0-9_-]+){0,4}\s*,?\s+"
    r"(?:prohibit(?:s|ed|ing)?|forbid(?:s|ding|den)?|exclude(?:s|d|ing)?|"
    r"bar(?:s|red|ring)?|disallow(?:s|ed|ing)?)\s+human\s+administration\b|"
    r"\bhuman\s+administration(?:\s*,\s*[a-z0-9_\s-]{1,40},\s*|\s+)"
    r"(?:is|are|remains)\s+(?:[a-z0-9_-]+\s+){0,2}not\s+(?:[a-z0-9_-]+\s+){0,2}"
    r"(?:prohibited|forbidden|excluded|disallowed|barred)\b",
    re.ASCII,
)

_GCA_PROHIBIT_PATTERNS: tuple[re.Pattern[str], ...] = (
    re.compile(
        r"\b(?:no|none\s+of(?:\s+(?:the|these))?)\s+"
        r"(?:[a-z0-9_-]+(?:\s*,\s*(?:or\s+|and\s+)?|\s+(?:or|and)\s+|\s+)){1,6}"
        r"(?:is|are)\s+(?:selected|approved|authorized|intended|recommended|permitted|cleared|allowed)\s+"
        r"for\s+human\s+administration\b",
        re.ASCII,
    ),
    re.compile(
        r"\bnot\s+(?:selected|approved|authorized|intended|recommended|cleared|permitted|allowed|for)\s+"
        r"(?:for\s+)?human\s+administration\b",
        re.ASCII,
    ),
    re.compile(
        r"\bno\s+human\s+administration\b"
        r"(?!\s+(?:restrictions?|limits?|limitations?|bans?|prohibitions?|barriers?|obstacles?|"
        r"blockers?|guards?|safeguards?|boundaries|policy|policies|rules?|clauses?)\b)",
        re.ASCII,
    ),
    re.compile(
        r"\b(?:prohibits?|forbids?|excludes?|bars?|disallows?)\s+human\s+administration\b",
        re.ASCII,
    ),
    re.compile(
        r"\bhuman\s+administration\s+(?:is|remains)\s+(?:prohibited|forbidden|excluded|disallowed|barred|"
        r"not\s+(?:selected|approved|authorized|permitted|intended|recommended|allowed|cleared))\b",
        re.ASCII,
    ),
)

_GCA_AFFIRMATIVE_ADMIN_RE = re.compile(
    r"\b(?:selected|approved|authorized|intended|recommended|cleared|permitted|allowed)\s+for\s+human\s+administration\b|"
    r"\bhuman\s+administration(?:\s*,\s*[a-z0-9_\s-]{1,40},\s*|\s*)"
    r"(?::\s*|(?:is|are|remains|may\s+be|can\s+be|will\s+be|has\s+been|have\s+been)(?:\s+[a-z0-9_-]+){0,2}\s+)"
    r"(?:selected|approved|authorized|intended|cleared|permitted|allowed|recommended)\b",
    re.ASCII,
)


def is_printable_ascii(text: str) -> bool:
    return all(0x20 <= ord(ch) <= 0x7E for ch in text)


def is_strict_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def require_nonneg_int(value: Any, label: str) -> int:
    if not is_strict_int(value) or value < 0:
        raise ValueError(f"{label} must be a non-negative integer")
    return value


def require_finite_float(value: Any, label: str) -> float:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise ValueError(f"{label} must be a finite number")
    fval = float(value)
    if not math.isfinite(fval):
        raise ValueError(f"{label} must be finite")
    return fval


def require_finite_decimal_float(value: Any, label: str) -> float:
    """Parse a finite JSON number or strict ASCII numeric string (rejecting bool/NaN/Inf)."""
    if isinstance(value, str):
        cleaned = value.strip()
        if not cleaned or len(cleaned) > 64 or _FINITE_DECIMAL_STR_RE.fullmatch(cleaned) is None:
            raise ValueError(f"{label} must be a finite number")
        fval = float(cleaned)
        if not math.isfinite(fval):
            raise ValueError(f"{label} must be finite")
        return fval
    return require_finite_float(value, label)


def ascii_safe(text: Any, max_len: int = 240) -> str:
    """Sanitize a JSON string to bounded printable ASCII (0x20..0x7E), rejecting non-str containers."""
    if not isinstance(text, str) or max_len <= 0:
        return ""
    raw = text.lstrip()[: max_len * 4]
    cleaned = "".join(
        " " if ch in ("\r", "\n", "\t") else (ch if 0x20 <= ord(ch) <= 0x7E else "?")
        for ch in raw
    ).strip()
    return cleaned[:max_len]


# Internal aliases retained for readability inside this module.
_is_printable_ascii = is_printable_ascii
_is_strict_int = is_strict_int
_require_nonneg_int = require_nonneg_int
_require_finite_float = require_finite_float
_require_finite_decimal_float = require_finite_decimal_float
_ascii_safe = ascii_safe


def _require_trimmed_ascii(value: Any, label: str, max_len: int = 80) -> str:
    if (
        not isinstance(value, str)
        or not value
        or value != value.strip()
        or len(value) > max_len
        or not _is_printable_ascii(value)
    ):
        raise ValueError(f"{label} must be a trimmed printable ASCII string (<= {max_len} chars)")
    return value


def _short_repr(value: Any, limit: int = 120) -> str:
    """Format an untrusted value for error messages with strict O(limit) bounds."""
    if isinstance(value, str):
        if len(value) > limit:
            return repr(value[:limit]) + "...(truncated)"
        return repr(value)
    if isinstance(value, (dict, list, tuple, set)):
        return f"<{type(value).__name__} len={len(value)}>"
    text = repr(value)
    if len(text) > limit:
        return text[:limit] + "...(truncated)"
    return text


def contains_forbidden_slug(node: Any, slug: str) -> bool:
    """Iteratively check any JSON-like tree for case-insensitive occurrences of slug in keys or string values."""
    needle = slug.lower()
    stack: list[Any] = [node]
    while stack:
        cur = stack.pop()
        if isinstance(cur, dict):
            for k, v in cur.items():
                if isinstance(k, str) and needle in k.lower():
                    return True
                if isinstance(v, (dict, list)):
                    stack.append(v)
                elif isinstance(v, str) and needle in v.lower():
                    return True
        elif isinstance(cur, list):
            for item in cur:
                if isinstance(item, (dict, list)):
                    stack.append(item)
                elif isinstance(item, str) and needle in item.lower():
                    return True
    return False


def gca_limits_prohibit_human_admin(clean_limits: list[str]) -> tuple[bool, str]:
    """Verify catalog limits explicitly prohibit human administration without affirmative or negated-prohibition clauses."""
    has_prohibition = False
    for lim in clean_limits:
        for raw_clause in _GCA_CLAUSE_SPLIT_RE.split(lim.lower()):
            clause = raw_clause.strip()
            if not clause:
                continue
            if _GCA_NEGATED_PROHIBIT_RE.search(clause):
                return False, "limits contain a negated human-administration prohibition"
            residual = clause
            clause_prohibited = False
            for pat in _GCA_PROHIBIT_PATTERNS:
                residual, count = pat.subn(" ", residual)
                if count:
                    clause_prohibited = True
            if _GCA_AFFIRMATIVE_ADMIN_RE.search(residual):
                return False, "limits contain an affirmative human-administration claim"
            if clause_prohibited:
                has_prohibition = True
    if not has_prohibition:
        return False, "limits must explicitly prohibit human administration"
    return True, ""


def gca_valid_rel_path(raw_path: Any, idx: int | None = None) -> str:
    prefix = f"input_provenance[{idx}]" if idx is not None else "input_provenance entry"
    if (
        not isinstance(raw_path, str)
        or not raw_path
        or raw_path != raw_path.strip()
        or len(raw_path) > 240
        or not _is_printable_ascii(raw_path)
    ):
        raise ValueError(f"{prefix} requires trimmed printable ASCII path")
    if raw_path.startswith("/") or "\\" in raw_path or ".." in raw_path.split("/"):
        raise ValueError(f"{prefix} path must be a safe repo-relative POSIX path")
    if any(tok in raw_path for tok in _GCA_HOST_PATH_TOKENS) or _GCA_WINDOWS_DRIVE_RE.search(raw_path):
        raise ValueError(f"{prefix} path must not contain host path tokens")
    return raw_path


def parse_geroscience_compound_atlas_catalog(doc: Any) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed validator for geroscience-compound-atlas site/research-catalog.json.

    Returns (verified_anchors, catalog_metadata) shared identically by live Hub feeds and offline pin sync.
    """
    if not isinstance(doc, dict):
        raise ValueError(f"catalog root must be a JSON object, got {type(doc).__name__}")

    sv = doc.get("schema_version")
    if not _is_strict_int(sv) or sv != 1:
        raise ValueError(f"schema_version must be 1, got {_short_repr(sv)}")
    status = doc.get("status")
    if status != GCA_REQUIRED_STATUS:
        raise ValueError(f"unexpected status {_short_repr(status)}")

    raw_date = doc.get("snapshot_date")
    if (
        not isinstance(raw_date, str)
        or raw_date != raw_date.strip()
        or _GCA_ISO_DATE_RE.fullmatch(raw_date) is None
    ):
        raise ValueError("snapshot_date must be a valid YYYY-MM-DD date string")
    try:
        date.fromisoformat(raw_date)
    except ValueError as exc:
        raise ValueError("snapshot_date must be a valid calendar date") from exc
    snapshot_date = raw_date

    programs = doc.get("programs")
    if not isinstance(programs, list) or not programs:
        raise ValueError("programs must be a non-empty list")
    program_ids: list[str] = []
    seen_programs: set[str] = set()
    for idx, pr in enumerate(programs):
        if not isinstance(pr, dict):
            raise ValueError(f"programs[{idx}] must be an object")
        raw_pid = pr.get("id")
        if (
            not isinstance(raw_pid, str)
            or not raw_pid
            or raw_pid != raw_pid.strip()
            or len(raw_pid) > 80
            or not _is_printable_ascii(raw_pid)
        ):
            raise ValueError(f"programs[{idx}] requires trimmed printable ASCII string id")
        if raw_pid in seen_programs:
            raise ValueError(f"duplicate program id {_short_repr(raw_pid)} at programs[{idx}]")
        seen_programs.add(raw_pid)
        program_ids.append(raw_pid)

    records = doc.get("records")
    if not isinstance(records, list) or not records:
        raise ValueError("records must be a non-empty list")
    seen_record_ids: set[str] = set()
    dataset_ids_set: set[str] = set()
    observed_roles: dict[str, int] = {}
    for idx, rec in enumerate(records):
        if not isinstance(rec, dict):
            raise ValueError(f"records[{idx}] must be an object")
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
                raise ValueError(f"records[{idx}] requires trimmed printable ASCII string {label}")
        if raw_rid in seen_record_ids:
            raise ValueError(f"duplicate record id {_short_repr(raw_rid)} at records[{idx}]")
        seen_record_ids.add(raw_rid)
        dataset_ids_set.add(raw_ds)
        observed_roles[raw_role] = observed_roles.get(raw_role, 0) + 1

    raw_role_counts = doc.get("role_counts")
    if not isinstance(raw_role_counts, dict) or not raw_role_counts:
        raise ValueError("role_counts must be a non-empty object")
    parsed_role_counts: dict[str, int] = {}
    for rk, rv in raw_role_counts.items():
        if (
            not isinstance(rk, str)
            or not rk
            or rk != rk.strip()
            or len(rk) > 80
            or not _is_printable_ascii(rk)
        ):
            raise ValueError("role_counts keys must be trimmed printable ASCII strings")
        parsed_role_counts[rk] = _require_nonneg_int(rv, f"role_counts.{rk}")
    if parsed_role_counts != observed_roles:
        mismatched = sorted(
            k
            for k in (set(parsed_role_counts) | set(observed_roles))
            if parsed_role_counts.get(k) != observed_roles.get(k)
        )
        raise ValueError(f"role_counts mismatch against observed record graph_role tally for {mismatched[:6]}")

    role_defs = doc.get("role_definitions")
    if not isinstance(role_defs, dict) or not role_defs:
        raise ValueError("role_definitions must be a non-empty object")
    for rdk, rdv in role_defs.items():
        if (
            not isinstance(rdk, str)
            or not rdk
            or rdk != rdk.strip()
            or len(rdk) > 80
            or not _is_printable_ascii(rdk)
        ):
            raise ValueError("role_definitions keys must be trimmed printable ASCII strings")
        if not isinstance(rdv, str) or not rdv.strip() or not _is_printable_ascii(rdv.strip()):
            raise ValueError(f"role_definitions.{rdk} must be a non-empty printable ASCII string")
    missing_role_defs = sorted(set(parsed_role_counts.keys()) - set(role_defs.keys()))
    if missing_role_defs:
        raise ValueError(f"role_definitions missing keys: {missing_role_defs[:6]}")

    input_prov = doc.get("input_provenance")
    if not isinstance(input_prov, list) or not input_prov:
        raise ValueError("input_provenance must be a non-empty list")
    seen_prov_paths: set[str] = set()
    for idx, ip in enumerate(input_prov):
        if not isinstance(ip, dict):
            raise ValueError(f"input_provenance[{idx}] must be an object")
        prov_path = gca_valid_rel_path(ip.get("path"), idx=idx)
        if prov_path in seen_prov_paths:
            raise ValueError(f"duplicate input_provenance path {_short_repr(prov_path)} at input_provenance[{idx}]")
        seen_prov_paths.add(prov_path)
        raw_sha = ip.get("sha256")
        if not isinstance(raw_sha, str) or _GCA_LOWER_SHA256_RE.fullmatch(raw_sha) is None:
            raise ValueError(f"input_provenance[{idx}] requires lowercase 64-hex sha256")
        arc_limits = ip.get("archive_limits")
        if not isinstance(arc_limits, list) or not arc_limits:
            raise ValueError(f"input_provenance[{idx}] requires non-empty archive_limits list")
        for al_idx, al in enumerate(arc_limits):
            if not isinstance(al, str) or not al.strip() or not _is_printable_ascii(al.strip()):
                raise ValueError(f"input_provenance[{idx}].archive_limits[{al_idx}] must be printable ASCII")

    limits = doc.get("limits")
    if not isinstance(limits, list) or not limits:
        raise ValueError("limits must be a non-empty list")
    clean_limits: list[str] = []
    for idx, lim in enumerate(limits):
        if not isinstance(lim, str) or not lim.strip() or not _is_printable_ascii(lim.strip()):
            raise ValueError(f"limits[{idx}] must be a non-empty printable ASCII string")
        clean_limits.append(lim.strip())
    ok_limits, limit_reason = gca_limits_prohibit_human_admin(clean_limits)
    if not ok_limits:
        raise ValueError(limit_reason)

    dataset_ids = sorted(dataset_ids_set)
    anchors: dict[str, Any] = {
        "gca_dataset_count": len(dataset_ids),
        "gca_input_provenance_count": len(input_prov),
        "gca_limit_count": len(clean_limits),
        "gca_program_count": len(program_ids),
        "gca_record_count": len(records),
        "gca_role_category_count": len(parsed_role_counts),
    }
    metadata: dict[str, Any] = {
        "catalog_schema_version": 1,
        "dataset_ids": dataset_ids,
        "program_ids": sorted(program_ids),
        "role_counts": {k: parsed_role_counts[k] for k in sorted(parsed_role_counts.keys())},
        "snapshot_date": snapshot_date,
        "status": GCA_REQUIRED_STATUS,
    }
    return anchors, metadata


def parse_unistem_curriculum_map(doc: Any) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed validator for uniStemCourseSimulators content/curriculum-map.json."""
    if not isinstance(doc, dict):
        raise ValueError(f"curriculum-map root must be a JSON object, got {type(doc).__name__}")
    if doc.get("schema_version") != "1.0":
        raise ValueError(f"unexpected schema_version {_short_repr(doc.get('schema_version'))}")

    pathways = doc.get("pathways")
    degree_tracks = doc.get("degree_tracks")
    alignment_maps = doc.get("alignment_maps")
    if not isinstance(pathways, list) or not pathways:
        raise ValueError("pathways must be a non-empty list")
    if not isinstance(degree_tracks, list) or not degree_tracks:
        raise ValueError("degree_tracks must be a non-empty list")
    if not isinstance(alignment_maps, list):
        raise ValueError("alignment_maps must be a list")

    pathway_ids: list[str] = []
    seen_pathways: set[str] = set()
    mapped_courses: set[str] = set()
    for idx, pw in enumerate(pathways):
        if not isinstance(pw, dict):
            raise ValueError(f"pathways[{idx}] must be an object")
        pid = _require_trimmed_ascii(pw.get("id"), f"pathways[{idx}].id", max_len=80)
        if pid in seen_pathways:
            raise ValueError(f"duplicate pathway id {_short_repr(pid)} at pathways[{idx}]")
        seen_pathways.add(pid)
        pathway_ids.append(pid)

        cids = pw.get("course_ids", [])
        if not isinstance(cids, list):
            raise ValueError(f"pathways[{idx}].course_ids must be a list")
        for c_idx, cid in enumerate(cids):
            mapped_courses.add(_require_trimmed_ascii(cid, f"pathways[{idx}].course_ids[{c_idx}]", max_len=80))

    degree_track_ids: list[str] = []
    seen_tracks: set[str] = set()
    track_group_counts: dict[str, int] = {}
    missing_track_group_ids: list[str] = []
    for idx, dt in enumerate(degree_tracks):
        if not isinstance(dt, dict):
            raise ValueError(f"degree_tracks[{idx}] must be an object")
        dtid = _require_trimmed_ascii(dt.get("id"), f"degree_tracks[{idx}].id", max_len=80)
        if dtid in seen_tracks:
            raise ValueError(f"duplicate degree_track id {_short_repr(dtid)} at degree_tracks[{idx}]")
        seen_tracks.add(dtid)

        raw_disc = dt.get("non_credential_disclaimer")
        if (
            not isinstance(raw_disc, str)
            or not raw_disc.strip()
            or len(raw_disc.strip()) > 2048
            or not _is_printable_ascii(raw_disc.strip())
        ):
            raise ValueError(
                f"degree_tracks[{idx}] requires non-empty printable ASCII non_credential_disclaimer (<= 2048 chars)"
            )

        if "track_group" in dt:
            tg = _require_trimmed_ascii(dt.get("track_group"), f"degree_tracks[{idx}].track_group", max_len=32)
            if tg not in UNISTEM_VALID_TRACK_GROUPS:
                raise ValueError(
                    f"degree_tracks[{idx}].track_group must be one of {sorted(UNISTEM_VALID_TRACK_GROUPS)}, got {_short_repr(tg)}"
                )
            track_group_counts[tg] = track_group_counts.get(tg, 0) + 1
        else:
            missing_track_group_ids.append(dtid)

        degree_track_ids.append(dtid)
        for key in ("foundation_course_ids", "core_course_ids", "advanced_or_queued_course_ids"):
            cids = dt.get(key, [])
            if not isinstance(cids, list):
                raise ValueError(f"degree_tracks[{idx}].{key} must be a list")
            for c_idx, cid in enumerate(cids):
                mapped_courses.add(_require_trimmed_ascii(cid, f"degree_tracks[{idx}].{key}[{c_idx}]", max_len=80))

    if track_group_counts and missing_track_group_ids:
        raise ValueError(
            f"degree_tracks missing track_group on {len(missing_track_group_ids)}/{len(degree_tracks)} "
            f"track(s): {missing_track_group_ids[:6]}"
        )

    anchors: dict[str, Any] = {
        "unistem_alignment_map_count": len(alignment_maps),
        "unistem_degree_track_count": len(degree_tracks),
        "unistem_mapped_course_count": len(mapped_courses),
        "unistem_pathway_count": len(pathways),
    }
    metadata: dict[str, Any] = {
        "curriculum_schema_version": "1.0",
        "degree_track_ids": sorted(degree_track_ids),
        "pathway_ids": sorted(pathway_ids),
    }
    if track_group_counts:
        metadata["track_group_counts"] = {
            k: track_group_counts.get(k, 0) for k in sorted(UNISTEM_VALID_TRACK_GROUPS)
        }
    return anchors, metadata


def parse_follow_me_drone_spc(spc: Any) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed validator for follow-me-drone-agent r3-spc-batch-and-lip-trade.json."""
    if not isinstance(spc, dict):
        raise ValueError(f"spc root must be a JSON object, got {type(spc).__name__}")
    if spc.get("schema") != "follow-me-drone-r3-spc-batch-and-lip-trade/1":
        raise ValueError(f"unexpected spc schema {_short_repr(spc.get('schema'))}")

    for flag in ("all_cad_parts_unprinted", "nothing_has_flown", "owner_measurement_pending", "synthetic"):
        if spc.get(flag) is not True:
            raise ValueError(f"{flag} must be True")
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
            raise ValueError(f"{flag} must be False")

    raw_readiness = spc.get("hardware_readiness")
    if (
        not isinstance(raw_readiness, str)
        or not raw_readiness.strip()
        or not _is_printable_ascii(raw_readiness.strip())
    ):
        raise ValueError("hardware_readiness must be a non-empty printable ASCII string")
    hardware_readiness = raw_readiness.strip()[:32]

    harness = spc.get("spc_batch_harness")
    if not isinstance(harness, dict):
        raise ValueError("spc_batch_harness must be an object")
    if harness.get("mutates_repository_state") is not False:
        raise ValueError("spc_batch_harness.mutates_repository_state must be False")
    h_summary = harness.get("summary")
    if not isinstance(h_summary, dict):
        raise ValueError("spc_batch_harness.summary must be an object")
    if h_summary.get("all_samples_preserve_r3_false_r5_false_flight_false") is not True:
        raise ValueError(
            "spc_batch_harness.summary.all_samples_preserve_r3_false_r5_false_flight_false must be True"
        )
    adv_accepted = _require_nonneg_int(
        h_summary.get("adversarial_samples_accepted"),
        "spc_batch_harness.summary.adversarial_samples_accepted",
    )
    if adv_accepted != 0:
        raise ValueError("adversarial_samples_accepted must be 0")
    total_batches = _require_nonneg_int(
        h_summary.get("total_batches"),
        "spc_batch_harness.summary.total_batches",
    )
    evaluated_parts = harness.get("evaluated_parts")
    adv_classes = harness.get("adversarial_attack_classes")
    if not isinstance(evaluated_parts, list) or not evaluated_parts:
        raise ValueError("spc_batch_harness.evaluated_parts must be a non-empty list")
    if not isinstance(adv_classes, list) or not adv_classes:
        raise ValueError("spc_batch_harness.adversarial_attack_classes must be a non-empty list")

    lip = spc.get("tag_enclosure_lip_trade_table")
    if not isinstance(lip, dict):
        raise ValueError("tag_enclosure_lip_trade_table must be an object")
    if lip.get("auto_applied") is not False or lip.get("cad_file_modified") is not False:
        raise ValueError("tag_enclosure_lip_trade_table requires auto_applied == False and cad_file_modified == False")
    lip_rows = _require_nonneg_int(lip.get("row_count"), "tag_enclosure_lip_trade_table.row_count")
    lip_clearing = _require_nonneg_int(
        lip.get("clearing_row_count"),
        "tag_enclosure_lip_trade_table.clearing_row_count",
    )
    if lip_clearing > lip_rows:
        raise ValueError("clearing_row_count cannot exceed row_count")

    pla_grams: float | None = None
    base_geom = lip.get("baseline_geometry")
    if base_geom is not None:
        if not isinstance(base_geom, dict):
            raise ValueError("tag_enclosure_lip_trade_table.baseline_geometry must be an object")
        if "baseline_r2_slicer_pla_grams" in base_geom:
            pla_grams = _require_finite_decimal_float(
                base_geom.get("baseline_r2_slicer_pla_grams"),
                "baseline_r2_slicer_pla_grams",
            )
            if pla_grams <= 0.0:
                raise ValueError("baseline_r2_slicer_pla_grams must be > 0")

    raw_scenario = spc.get("scenario_id")
    if raw_scenario is None:
        scenario_id = "settlement-007"
    elif (
        isinstance(raw_scenario, str)
        and raw_scenario.strip()
        and _is_printable_ascii(raw_scenario.strip())
    ):
        scenario_id = raw_scenario.strip()[:64]
    else:
        raise ValueError("scenario_id must be a non-empty printable ASCII string")

    anchors: dict[str, Any] = {
        "fmd_lip_clearing_rows": lip_clearing,
        "fmd_lip_trade_rows": lip_rows,
        "fmd_spc_adversarial_accepted": adv_accepted,
        "fmd_spc_adversarial_classes": len(adv_classes),
        "fmd_spc_evaluated_parts": len(evaluated_parts),
        "fmd_spc_total_batches": total_batches,
    }
    metadata: dict[str, Any] = {
        "hardware_readiness": hardware_readiness,
        "scenario_id": scenario_id,
        "spc_schema": _ascii_safe(spc["schema"]),
    }
    if pla_grams is not None:
        anchors["drone_tag_enclosure_pla_g"] = pla_grams
        metadata["baseline_geometry"] = {"baseline_r2_slicer_pla_grams": pla_grams}
    return anchors, metadata


def parse_follow_me_drone_ops(ops: Any) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed validator for follow-me-drone-agent operations-contribution.json."""
    if not isinstance(ops, dict):
        raise ValueError(f"ops root must be a JSON object, got {type(ops).__name__}")
    if ops.get("schema") != "operations-contribution/5":
        raise ValueError(f"unexpected ops schema {_short_repr(ops.get('schema'))}")
    gates = ops.get("gates")
    tasks = ops.get("tasks")
    capabilities = ops.get("capabilities")
    if not (isinstance(gates, list) and isinstance(tasks, list) and isinstance(capabilities, list)):
        raise ValueError("operations-contribution requires gates, tasks, and capabilities lists")
    anchors: dict[str, Any] = {
        "fmd_ops_capability_count": len(capabilities),
        "fmd_ops_gate_count": len(gates),
        "fmd_ops_task_count": len(tasks),
    }
    metadata: dict[str, Any] = {
        "ops_schema": _ascii_safe(ops["schema"]),
    }
    return anchors, metadata


def parse_follow_me_drone_docs(spc: Any, ops: Any = None) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed combined validator for follow-me-drone-agent SPC + optional operations docs."""
    anchors, metadata = parse_follow_me_drone_spc(spc)
    if ops is not None:
        ops_anchors, ops_meta = parse_follow_me_drone_ops(ops)
        anchors.update(ops_anchors)
        metadata.update(ops_meta)
    return anchors, metadata


def _require_dwpm_status_boundary(doc: dict[str, Any], label: str) -> None:
    sb = doc.get("status_boundary")
    if not isinstance(sb, dict):
        raise ValueError(f"{label} missing status_boundary")
    if sb.get("simulation_only") is not True:
        raise ValueError(f"{label} requires simulation_only == True")
    if sb.get("human_review_required") is not True:
        raise ValueError(f"{label} requires human_review_required == True")
    for flag in ("physical_operation_authorized", "manufacturing_release", "veterinary_or_animal_tested"):
        if sb.get(flag) is not False:
            raise ValueError(f"{label} requires {flag} == False")


def parse_dwpm_home_fit(doc: Any) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed validator for dog-walk-potty-machines machines/home-fit-summary.json."""
    if not isinstance(doc, dict):
        raise ValueError(f"home-fit-summary root must be a JSON object, got {type(doc).__name__}")
    if doc.get("schema") != "dog-walk-potty-machines/home-fit/1":
        raise ValueError(f"unexpected home-fit schema {_short_repr(doc.get('schema'))}")
    _require_dwpm_status_boundary(doc, "home-fit-summary.json")

    machines = doc.get("machines")
    if not isinstance(machines, list) or not machines:
        raise ValueError("home-fit-summary requires non-empty machines list")
    tier_summary = doc.get("tier_summary")
    if not isinstance(tier_summary, dict):
        raise ValueError("home-fit-summary requires tier_summary object")
    tier_a = tier_summary.get("Tier A", [])
    tier_b = tier_summary.get("Tier B", [])
    tier_c = tier_summary.get("Tier C", [])
    if not (isinstance(tier_a, list) and isinstance(tier_b, list) and isinstance(tier_c, list)):
        raise ValueError("home-fit-summary tier_summary entries must be lists")

    machine_ids = sorted(
        mid
        for m in machines
        if isinstance(m, dict)
        for mid in (ascii_safe(m.get("id") or m.get("machine_id") or "", 32),)
        if mid
    )
    anchors: dict[str, Any] = {
        "dwpm_machine_count": len(machines),
        "dwpm_tier_a_count": len(tier_a),
        "dwpm_tier_b_count": len(tier_b),
        "dwpm_tier_c_count": len(tier_c),
    }
    metadata: dict[str, Any] = {
        "home_fit_schema": ascii_safe(doc["schema"]),
        "machine_ids": machine_ids,
        "tier_summary": {
            ascii_safe(k, 32): [ascii_safe(item, 32) for item in v if isinstance(item, str)]
            for k, v in sorted(
                (item for item in tier_summary.items() if isinstance(item[0], str) and isinstance(item[1], list))
            )
        },
    }
    return anchors, metadata


def parse_dwpm_safety_hil(doc: Any) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed validator for dog-walk-potty-machines machines/safety-hil-report.json."""
    if not isinstance(doc, dict):
        raise ValueError(f"safety-hil-report root must be a JSON object, got {type(doc).__name__}")
    if doc.get("schema") != "dog-walk-potty-machines/safety-hil/1":
        raise ValueError(f"unexpected safety-hil schema {_short_repr(doc.get('schema'))}")
    _require_dwpm_status_boundary(doc, "safety-hil-report.json")
    if doc.get("hardware_status") != "unmeasured":
        raise ValueError("safety-hil-report requires hardware_status == 'unmeasured'")
    hil_meas = doc.get("bench_measurements")
    if not isinstance(hil_meas, list) or len(hil_meas) != 0:
        raise ValueError("safety-hil-report requires empty bench_measurements while unmeasured")

    hil_scenarios = _require_nonneg_int(doc.get("scenario_count"), "hil.scenario_count")
    hil_passed = _require_nonneg_int(doc.get("passed_count"), "hil.passed_count")
    hil_tick_ms = _require_nonneg_int(doc.get("tick_resolution_ms"), "hil.tick_resolution_ms")
    if hil_passed > hil_scenarios:
        raise ValueError("safety-hil-report passed_count cannot exceed scenario_count")
    if hil_tick_ms <= 0:
        raise ValueError("safety-hil-report tick_resolution_ms must be > 0")

    anchors: dict[str, Any] = {
        "dwpm_bench_measurement_count": len(hil_meas),
        "dwpm_hil_passed_count": hil_passed,
        "dwpm_hil_scenario_count": hil_scenarios,
        "dwpm_hil_tick_resolution_ms": hil_tick_ms,
    }
    metadata: dict[str, Any] = {
        "overall_simulation_verdict": _ascii_safe(doc.get("overall_simulation_verdict", ""), 80),
        "safety_hil_schema": _ascii_safe(doc["schema"]),
    }
    return anchors, metadata


def parse_dwpm_ctp_rig(doc: Any) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed validator for dog-walk-potty-machines machines/ctp-test-rig-summary.json."""
    if not isinstance(doc, dict):
        raise ValueError(f"ctp-test-rig-summary root must be a JSON object, got {type(doc).__name__}")
    if doc.get("schema") != "dog-walk-potty-machines/ctp-test-rig/1":
        raise ValueError(f"unexpected ctp-test-rig schema {_short_repr(doc.get('schema'))}")
    _require_dwpm_status_boundary(doc, "ctp-test-rig-summary.json")
    if doc.get("hardware_status") != "unmeasured":
        raise ValueError("ctp-test-rig-summary requires hardware_status == 'unmeasured'")
    if doc.get("simulation_rehearsal_only") is not True:
        raise ValueError("ctp-test-rig-summary requires simulation_rehearsal_only == True")
    if "bench_measurements" in doc:
        ctp_meas = doc.get("bench_measurements")
        if not isinstance(ctp_meas, list) or len(ctp_meas) != 0:
            raise ValueError("ctp-test-rig-summary requires empty bench_measurements while unmeasured")
    fixtures = doc.get("fixtures")
    protocols = doc.get("ctp_protocol_matrix")
    if not isinstance(fixtures, list) or not isinstance(protocols, list):
        raise ValueError("ctp-test-rig-summary fixtures and ctp_protocol_matrix must be lists")

    anchors: dict[str, Any] = {
        "dwpm_ctp_fixture_count": len(fixtures),
        "dwpm_ctp_protocol_count": len(protocols),
    }
    metadata: dict[str, Any] = {
        "ctp_rig_schema": _ascii_safe(doc["schema"]),
    }
    return anchors, metadata


def parse_dog_walk_potty_machines_docs(
    home_fit: Any,
    hil: Any,
    ctp: Any,
) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed combined validator for all three dog-walk-potty-machines documents."""
    hf_anchors, hf_meta = parse_dwpm_home_fit(home_fit)
    hil_anchors, hil_meta = parse_dwpm_safety_hil(hil)
    ctp_anchors, ctp_meta = parse_dwpm_ctp_rig(ctp)
    anchors = {**hf_anchors, **hil_anchors, **ctp_anchors}
    metadata = {**hf_meta, **hil_meta, **ctp_meta}
    return anchors, metadata


def parse_aerial_workload_audit(doc: Any) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed validator for aerial-workload-study multiday-recovery-and-16orbit-leo-audit.json."""
    if not isinstance(doc, dict):
        raise ValueError(f"audit root must be a JSON object, got {type(doc).__name__}")
    if doc.get("schema") != "aerial-multiday-recovery-and-16orbit-leo-audit/1":
        raise ValueError(f"unexpected audit schema {_short_repr(doc.get('schema'))}")

    for flag in (
        "construction_authorized",
        "controls_flight",
        "controls_robot",
        "habitability_assessed",
        "physical_flight_ready",
        "physical_operation_authorized",
    ):
        if doc.get(flag) is not False:
            raise ValueError(f"audit requires {flag} == False")
    if doc.get("human_review_still_required") is not True:
        raise ValueError("audit requires human_review_still_required == True")

    summary = doc.get("summary")
    if not isinstance(summary, dict):
        raise ValueError("audit requires summary object")
    if summary.get("software_auto_clears_unconfirmed_or_overdue") is not False:
        raise ValueError("summary requires software_auto_clears_unconfirmed_or_overdue == False")

    leo_collisions = _require_nonneg_int(
        summary.get("leo_16orbit_eclipse_collisions"), "summary.leo_16orbit_eclipse_collisions"
    )
    leo_downlinks = _require_nonneg_int(
        summary.get("leo_16orbit_s0_downlink_count_per_day"), "summary.leo_16orbit_s0_downlink_count_per_day"
    )
    day2_drain_min = _require_nonneg_int(
        summary.get("day2_full_backlog_drain_minutes"), "summary.day2_full_backlog_drain_minutes"
    )
    peak_review_min = _require_nonneg_int(
        summary.get("peak_crew_review_minutes_per_day"), "summary.peak_crew_review_minutes_per_day"
    )
    unmitigated = _require_nonneg_int(
        summary.get("total_unmitigated_collisions"), "summary.total_unmitigated_collisions"
    )

    anchors: dict[str, Any] = {
        "aws_day2_backlog_drain_minutes": day2_drain_min,
        "aws_leo_16orbit_downlinks_per_day": leo_downlinks,
        "aws_leo_16orbit_eclipse_collisions": leo_collisions,
        "aws_peak_crew_review_minutes_per_day": peak_review_min,
        "aws_total_unmitigated_collisions": unmitigated,
    }
    metadata: dict[str, Any] = {
        "audit_schema": _ascii_safe(doc["schema"]),
        "peak_crew_review_day": _ascii_safe(summary.get("peak_crew_review_day", ""), 64),
    }
    return anchors, metadata


def parse_aerial_workload_preflight(doc: Any) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed validator for aerial-workload-study examples/settlement-preflight/settlement-007.json."""
    if not isinstance(doc, dict):
        raise ValueError(f"preflight root must be a JSON object, got {type(doc).__name__}")
    if doc.get("schema") != "synthetic-aerial-settlement-preflight/2":
        raise ValueError(f"unexpected preflight schema {_short_repr(doc.get('schema'))}")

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
        if doc.get(flag) is not False:
            raise ValueError(f"preflight requires {flag} == False")
    for flag in ("valid", "synthetic", "human_review_still_required"):
        if doc.get(flag) is not True:
            raise ValueError(f"preflight requires {flag} == True")

    err_count = _require_nonneg_int(doc.get("error_count"), "preflight.error_count")
    pin_count = _require_nonneg_int(doc.get("pin_count"), "preflight.pin_count")
    pin_failures = _require_nonneg_int(doc.get("pin_failures"), "preflight.pin_failures")
    if err_count != 0 or pin_failures != 0:
        raise ValueError("preflight requires error_count == 0 and pin_failures == 0")
    checks = doc.get("checks")
    if not isinstance(checks, dict) or not checks:
        raise ValueError("preflight requires non-empty checks object")
    if not all(isinstance(k, str) and v == "pass" for k, v in checks.items()):
        raise ValueError("preflight requires all checks == 'pass'")

    anchors: dict[str, Any] = {
        "aws_preflight_check_count": len(checks),
        "aws_preflight_error_count": err_count,
        "aws_preflight_pin_count": pin_count,
    }
    metadata: dict[str, Any] = {
        "preflight_schema": ascii_safe(doc["schema"]),
        "settlement": ascii_safe(doc.get("settlement"), 16) or "007",
    }
    return anchors, metadata


def parse_aerial_workload_study_docs(
    audit_doc: Any,
    preflight_doc: Any,
) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed combined validator for aerial-workload-study audit + preflight docs."""
    audit_anchors, audit_meta = parse_aerial_workload_audit(audit_doc)
    pre_anchors, pre_meta = parse_aerial_workload_preflight(preflight_doc)
    return {**audit_anchors, **pre_anchors}, {**audit_meta, **pre_meta}


def parse_bioprinting_gpu_studies_manifest(doc: Any) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed validator for bioprinting-workbench assets/gpu-studies/manifest.json."""
    if not isinstance(doc, dict):
        raise ValueError(f"gpu-studies manifest root must be a JSON object, got {type(doc).__name__}")
    if doc.get("schema") != "bioprinting-workbench/gpu-studies-manifest/1":
        raise ValueError(f"unexpected gpu-studies manifest schema {_short_repr(doc.get('schema'))}")
    for flag in (
        "synthetic_in_silico_gpu_study",
        "not_wet_lab_validated",
        "not_independently_scientifically_reviewed",
    ):
        if doc.get(flag) is not True:
            raise ValueError(f"gpu-studies manifest requires {flag} == True")

    total_bytes = _require_nonneg_int(doc.get("totalBytes"), "gpu-studies.totalBytes")
    max_total_bytes = _require_nonneg_int(doc.get("maxTotalBytes"), "gpu-studies.maxTotalBytes")
    if max_total_bytes <= 0 or total_bytes <= 0 or total_bytes > max_total_bytes:
        raise ValueError("gpu-studies manifest requires 0 < totalBytes <= maxTotalBytes")

    artifacts = doc.get("artifacts")
    if not isinstance(artifacts, list) or not artifacts:
        raise ValueError("gpu-studies manifest requires non-empty artifacts list")

    study_ids: list[str] = []
    seen_ids: set[str] = set()
    sum_bytes = 0
    for idx, entry in enumerate(artifacts):
        if not isinstance(entry, dict):
            raise ValueError(f"gpu-studies artifacts[{idx}] must be an object")
        aid = _require_trimmed_ascii(entry.get("id"), f"gpu-studies artifacts[{idx}].id", 80)
        if aid in seen_ids:
            raise ValueError(f"duplicate gpu-studies artifact id {aid!r}")
        seen_ids.add(aid)
        study_ids.append(aid)
        _require_trimmed_ascii(entry.get("schema"), f"gpu-studies artifacts[{idx}].schema", 120)
        art_bytes = _require_nonneg_int(entry.get("bytes"), f"gpu-studies artifacts[{idx}].bytes")
        art_max = _require_nonneg_int(entry.get("maxBytes"), f"gpu-studies artifacts[{idx}].maxBytes")
        if art_bytes <= 0 or art_max <= 0 or art_bytes > art_max:
            raise ValueError(f"gpu-studies artifacts[{idx}] requires 0 < bytes <= maxBytes")
        sha = entry.get("sha256")
        if not isinstance(sha, str) or _GCA_LOWER_SHA256_RE.fullmatch(sha) is None:
            raise ValueError(f"gpu-studies artifacts[{idx}].sha256 must be 64 lowercase hex chars")
        sum_bytes += art_bytes

    if sum_bytes != total_bytes:
        raise ValueError(f"gpu-studies totalBytes ({total_bytes}) does not match sum of artifact bytes ({sum_bytes})")

    anchors: dict[str, Any] = {
        "bioprint_gpu_study_count": len(study_ids),
        "bioprint_gpu_study_max_bytes": max_total_bytes,
        "bioprint_gpu_study_total_bytes": total_bytes,
    }
    metadata: dict[str, Any] = {
        "gpu_studies_generated_at": _ascii_safe(doc.get("generatedAt", ""), 40),
        "gpu_studies_schema": _ascii_safe(doc["schema"], 120),
        "gpu_study_ids": sorted(study_ids),
    }
    return anchors, metadata


def parse_iris_wave29_receipt(doc: Any) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed validator for reversible-iris-color-change Wave 29 native-recognition audit receipt."""
    if not isinstance(doc, dict):
        raise ValueError(f"iris wave29 receipt root must be a JSON object, got {type(doc).__name__}")
    if doc.get("schema") != "reversible-iris-color-change/bace-wave29-receipt/1":
        raise ValueError(f"unexpected iris wave29 receipt schema {_short_repr(doc.get('schema'))}")
    wave = _require_nonneg_int(doc.get("wave"), "iris wave29.wave")
    if wave != 29:
        raise ValueError(f"iris wave29 receipt requires wave == 29, got {wave}")

    claims = doc.get("claims")
    flags = doc.get("flags")
    if not isinstance(claims, dict) or not isinstance(flags, dict):
        raise ValueError("iris wave29 receipt requires claims and flags objects")
    for section_name, section in (("claims", claims), ("flags", flags)):
        for flag in ("candidate_promotion_allowed", "colab_allowed", "docking_executed", "native_gate_cleared"):
            if section.get(flag) is not False:
                raise ValueError(f"iris wave29 receipt requires {section_name}.{flag} == False")
    if claims.get("distance_contacts_are_not_hbond_validation") is not True:
        raise ValueError("iris wave29 receipt requires claims.distance_contacts_are_not_hbond_validation == True")

    output_count = _require_nonneg_int(doc.get("output_count"), "iris wave29.output_count")
    anchors: dict[str, Any] = {
        "iris_bace_wave29_output_count": output_count,
    }
    metadata: dict[str, Any] = {
        "iris_bace_wave29_schema": _ascii_safe(doc["schema"], 120),
    }
    return anchors, metadata


def _require_dcm_status_boundary(doc: dict[str, Any], label: str) -> None:
    sb = doc.get("status_boundary")
    if not isinstance(sb, dict):
        raise ValueError(f"{label} requires status_boundary object")
    for flag, expected in (
        ("simulation_only", True),
        ("physical_operation_authorized", False),
        ("manufacturing_release", False),
        ("human_review_required", True),
        ("ordinary_task_benchmarks_accepted_as_proof", False),
    ):
        if sb.get(flag) is not expected:
            raise ValueError(f"{label} status_boundary requires {flag} == {expected!r}")


def parse_dcm_home_fit(doc: Any) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed validator for diaper-changing-machines machines/home-fit-summary.json."""
    if not isinstance(doc, dict):
        raise ValueError(f"dcm home-fit root must be a JSON object, got {type(doc).__name__}")
    if doc.get("schema") != "diaper-changing-machines/home-fit/1":
        raise ValueError(f"unexpected dcm home-fit schema {_short_repr(doc.get('schema'))}")
    _require_dcm_status_boundary(doc, "home-fit-summary.json")

    machines = doc.get("machines")
    if not isinstance(machines, list) or not machines:
        raise ValueError("dcm home-fit requires non-empty machines list")
    track_summary = doc.get("track_summary")
    if not isinstance(track_summary, dict):
        raise ValueError("dcm home-fit requires track_summary object")

    tier_a_auto = track_summary.get("tier_a_automated_home")
    tier_a_zero = track_summary.get("tier_a_zero_electronics_home")
    tier_b = track_summary.get("tier_b_conditional_home")
    tier_c = track_summary.get("tier_c_not_home_class")
    if not all(isinstance(v, list) for v in (tier_a_auto, tier_a_zero, tier_b, tier_c)):
        raise ValueError("dcm home-fit track_summary tier lists must be JSON arrays")

    doorway_pass = _require_nonneg_int(track_summary.get("doorway_pass_count"), "track_summary.doorway_pass_count")
    carryable = _require_nonneg_int(
        track_summary.get("single_person_carryable_count"), "track_summary.single_person_carryable_count"
    )
    stability = _require_nonneg_int(
        track_summary.get("home_stability_tested_count"), "track_summary.home_stability_tested_count"
    )
    machine_codes = sorted(
        code
        for m in machines
        if isinstance(m, dict)
        for code in (ascii_safe(m.get("code") or m.get("machine_id") or "", 32),)
        if code
    )
    anchors: dict[str, Any] = {
        "dcm_carryable_count": carryable,
        "dcm_doorway_pass_count": doorway_pass,
        "dcm_machine_count": len(machines),
        "dcm_stability_tested_count": stability,
        "dcm_tier_a_automated_count": len(tier_a_auto),
        "dcm_tier_a_zero_elec_count": len(tier_a_zero),
        "dcm_tier_b_count": len(tier_b),
        "dcm_tier_c_count": len(tier_c),
    }
    metadata: dict[str, Any] = {
        "home_fit_schema": ascii_safe(doc["schema"], 120),
        "machine_codes": machine_codes,
    }
    return anchors, metadata


def parse_dcm_btp_rig(doc: Any) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed validator for diaper-changing-machines machines/btp-test-rig-summary.json."""
    if not isinstance(doc, dict):
        raise ValueError(f"dcm btp-test-rig root must be a JSON object, got {type(doc).__name__}")
    if doc.get("schema") != "diaper-changing-machines/btp-test-rig-summary/1":
        raise ValueError(f"unexpected dcm btp-test-rig schema {_short_repr(doc.get('schema'))}")
    _require_dcm_status_boundary(doc, "btp-test-rig-summary.json")
    if doc.get("hardware_status") != "unmeasured":
        raise ValueError("dcm btp-test-rig requires hardware_status == 'unmeasured'")
    if doc.get("simulation_rehearsal_only") is not True:
        raise ValueError("dcm btp-test-rig requires simulation_rehearsal_only == True")

    reh = doc.get("mujoco_virtual_rehearsals")
    if not isinstance(reh, dict):
        raise ValueError("dcm btp-test-rig requires mujoco_virtual_rehearsals object")
    if reh.get("simulation_rehearsal_only") is not True:
        raise ValueError("dcm mujoco_virtual_rehearsals requires simulation_rehearsal_only == True")
    if reh.get("hardware_status") != "unmeasured":
        raise ValueError("dcm mujoco_virtual_rehearsals requires hardware_status == 'unmeasured'")
    passed = _require_nonneg_int(reh.get("passed_checks"), "mujoco_virtual_rehearsals.passed_checks")
    total = _require_nonneg_int(reh.get("total_checks"), "mujoco_virtual_rehearsals.total_checks")
    if total <= 0 or passed > total:
        raise ValueError("dcm mujoco_virtual_rehearsals requires 0 <= passed_checks <= total_checks and total_checks > 0")

    cad = doc.get("rig_cad_summary")
    if not isinstance(cad, dict):
        raise ValueError("dcm btp-test-rig requires rig_cad_summary object")
    part_count = _require_nonneg_int(cad.get("part_count"), "rig_cad_summary.part_count")
    subassembly_count = _require_nonneg_int(cad.get("subassembly_count"), "rig_cad_summary.subassembly_count")
    floor_clip_count = _require_nonneg_int(cad.get("floor_clip_count"), "rig_cad_summary.floor_clip_count")
    interference_count = _require_nonneg_int(cad.get("interference_count"), "rig_cad_summary.interference_count")
    mujoco_ver = _require_trimmed_ascii(doc.get("mujoco_version"), "btp-test-rig.mujoco_version", 32)

    anchors: dict[str, Any] = {
        "dcm_btp_floor_clip_count": floor_clip_count,
        "dcm_btp_interference_count": interference_count,
        "dcm_btp_rehearsal_passed": passed,
        "dcm_btp_rehearsal_total": total,
        "dcm_btp_rig_part_count": part_count,
        "dcm_btp_rig_subassembly_count": subassembly_count,
    }
    metadata: dict[str, Any] = {
        "btp_rig_schema": ascii_safe(doc["schema"], 120),
        "mujoco_version": mujoco_ver,
    }
    return anchors, metadata


def parse_dcm_closed_loop_sim(doc: Any) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed validator for diaper-changing-machines machines/closed-loop-sim-summary.json."""
    if not isinstance(doc, dict):
        raise ValueError(f"dcm closed-loop-sim root must be a JSON object, got {type(doc).__name__}")
    if doc.get("schema") != "diaper-changing-machines/closed-loop-sim-summary/1":
        raise ValueError(f"unexpected dcm closed-loop-sim schema {_short_repr(doc.get('schema'))}")
    _require_dcm_status_boundary(doc, "closed-loop-sim-summary.json")
    if doc.get("hardware_status") != "unmeasured":
        raise ValueError("dcm closed-loop-sim requires hardware_status == 'unmeasured'")
    if doc.get("software_safety_reliance") is not False:
        raise ValueError("dcm closed-loop-sim requires software_safety_reliance == False")
    bench_meas = doc.get("bench_measurements")
    if not isinstance(bench_meas, list) or len(bench_meas) != 0:
        raise ValueError("dcm closed-loop-sim requires empty bench_measurements while unmeasured")

    overall_status = _require_trimmed_ascii(doc.get("overall_status"), "closed-loop-sim.overall_status", 64)
    mujoco_ver = _require_trimmed_ascii(doc.get("mujoco_version"), "closed-loop-sim.mujoco_version", 32)
    active_faults = doc.get("active_faults")
    if not isinstance(active_faults, dict) or not active_faults:
        raise ValueError("dcm closed-loop-sim requires non-empty active_faults object")
    fault_scenarios = 0
    for fk, fv in active_faults.items():
        if not isinstance(fk, str) or not fk.strip():
            raise ValueError("dcm active_faults keys must be non-empty strings")
        if isinstance(fv, dict):
            fault_scenarios += 1
        elif isinstance(fv, list) and fv and all(isinstance(item, dict) for item in fv):
            fault_scenarios += len(fv)
        else:
            raise ValueError(f"dcm active_faults[{_short_repr(fk)}] must be a dict or non-empty list of dicts")

    anchors: dict[str, Any] = {
        "dcm_closed_loop_fault_scenario_count": fault_scenarios,
    }
    metadata: dict[str, Any] = {
        "closed_loop_sim_schema": ascii_safe(doc["schema"], 120),
        "mujoco_version": mujoco_ver,
        "overall_closed_loop_status": overall_status,
    }
    return anchors, metadata


def parse_diaper_changing_machines_docs(
    home_fit: Any,
    btp_rig: Any,
    closed_loop: Any,
) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail-closed combined validator for all three diaper-changing-machines documents."""
    hf_anchors, hf_meta = parse_dcm_home_fit(home_fit)
    btp_anchors, btp_meta = parse_dcm_btp_rig(btp_rig)
    cl_anchors, cl_meta = parse_dcm_closed_loop_sim(closed_loop)
    return {**hf_anchors, **btp_anchors, **cl_anchors}, {**hf_meta, **btp_meta, **cl_meta}
