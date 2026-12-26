"""Pure-stdlib shared validators for companion lab feeds and offline pins."""

from __future__ import annotations

import re
from datetime import date
from typing import Any

FORBIDDEN_ANAGEN_ATLAS_SLUG = "-".join(("geroscience", "compound", "atlas"))
GCA_REQUIRED_STATUS = "review_navigation_and_decision_branches_not_drug_or_evidence_ranking"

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


def _is_printable_ascii(text: str) -> bool:
    return all(0x20 <= ord(ch) <= 0x7E for ch in text)


def _is_strict_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def _require_nonneg_int(value: Any, label: str) -> int:
    if not _is_strict_int(value) or value < 0:
        raise ValueError(f"{label} must be a non-negative integer")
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
