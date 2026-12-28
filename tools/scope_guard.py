#!/usr/bin/env python3
"""Detect scope narrowing, weakened checks, and removed work in a Git diff.

The guard compares the working tree against a base ref and reports changed
tests, CI steps, thresholds, exceptions, definitions, data entries, and
documentation that look like scope reductions. Findings are heuristic and
always include a file and, when available, a line and snippet for review.

High-severity findings cause a non-zero exit. Use --strict to also fail on
medium findings, or --base HEAD to inspect only uncommitted changes.
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from dataclasses import asdict, dataclass
from pathlib import Path, PurePosixPath

SCHEMA = "living-settlement-sim/scope-guard/1"
SEVERITY_ORDER = {"high": 0, "medium": 1, "info": 2}

SOURCE_SUFFIXES = {
    ".py",
    ".gd",
    ".js",
    ".cjs",
    ".mjs",
    ".ts",
    ".tsx",
    ".jsx",
    ".sh",
    ".html",
    ".css",
    ".rs",
    ".go",
    ".c",
    ".cc",
    ".cpp",
    ".h",
}
DATA_SUFFIXES = {".json", ".yaml", ".yml", ".toml", ".cfg", ".ini"}

HUNK_RE = re.compile(r"^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@")
ASSERT_RE = re.compile(r"\bassert\w*\b|\bexpect\s*\(|pytest\.raises\b")
TAUTOLOGY_RE = re.compile(r"^\s*(?:assert\s+True|expect\s*\(\s*true\s*\))\s*$")
OR_TRUE_RE = re.compile(r"\|\|\s*true\b")
CMP_RE = re.compile(
    r"(?P<lhs>[A-Za-z_][\w.\[\]]*)\s*(?P<op>>=|<=|==|!=|>|<)\s*(?P<num>-?\d+(?:\.\d+)?)\b"
)
ASSIGN_RE = re.compile(
    r"^\s*(?:export\s+)?(?:const|let|var|final|static|readonly)?\s*"
    r"([A-Za-z_][A-Za-z0-9_]*)\s*(?::=|=|:=)\s*(-?\d+(?:\.\d+)?)\s*;?\s*(?:(?:#|//).*)?$"
)
LIMIT_NAME_RE = re.compile(
    r"(?:MIN|MAX|LIMIT|THRESHOLD|RATIO|FPS|COVERAGE|TOLERANCE|MARGIN|SCORE|PERCENT|COUNT|STEPS?|ASSERT)"
)
LOWER_BOUND_NAME_RE = re.compile(
    r"(?:MIN|RATIO|FPS|COVERAGE|THRESHOLD|TOLERANCE|MARGIN|SCORE|PERCENT|COUNT|STEPS?)"
)
STEP_NAME_RE = re.compile(r"^\s*-\s+name:\s*(.+?)\s*$")
RUN_RE = re.compile(r"^\s*-?\s*run:", re.MULTILINE)

SKIP_MARKERS: tuple[tuple[re.Pattern[str], str], ...] = (
    (re.compile(r"\.skip\s*\("), "JS .skip()"),
    (re.compile(r"\.only\s*\("), "JS .only()"),
    (re.compile(r"\b(?:test|it|describe)\.todo\b"), "JS .todo"),
    (re.compile(r"pytest\.mark\.(?:skip|skipif|xfail)\b"), "pytest skip/xfail marker"),
    (re.compile(r"@unittest\.skip\b|\bunittest\.skip\b"), "unittest skip"),
    (re.compile(r"\bt\.Skip(?:f|Now)?\s*\("), "Go t.Skip"),
    (re.compile(r"\b(?:xit|fit|xdescribe|fdescribe)\s*\("), "focused/excluded JS test"),
)

ADDED_CODE_PATTERNS: tuple[tuple[re.Pattern[str], str, str, str], ...] = (
    (re.compile(r"\|\|\s*exit\s+0\b"), "high", "error-masking", "Error masking with '|| exit 0' added"),
    (re.compile(r"\bset\s+\+e\b"), "medium", "error-masking", "'set +e' added"),
    (
        re.compile(r"^\s*except\b[^:]*:\s*(?:pass|\.\.\.)\s*$"),
        "medium",
        "swallowed-exception",
        "Empty exception handler added",
    ),
    (
        re.compile(r"\bcatch\s*(?:\([^)]*\))?\s*\{\s*\}"),
        "medium",
        "swallowed-exception",
        "Empty catch block added",
    ),
    (re.compile(r"\bprocess\.exit\(\s*0\s*\)"), "medium", "success-exit", "Explicit success exit added"),
    (
        re.compile(r"eslint-disable|@ts-ignore|@ts-expect-error|type:\s*ignore|#\s*noqa\b"),
        "medium",
        "lint-suppression",
        "Lint/type suppression added",
    ),
    (re.compile(r"--no-verify\b"), "high", "guard-bypass", "'--no-verify' bypass added"),
    (
        re.compile(r"--(?:skip-checks?|skip-tests?|skip-verify|ignore-errors?)\b"),
        "medium",
        "bypass-flag",
        "Skip/ignore flag added",
    ),
    (
        re.compile(r"\b(?:TODO|FIXME|XXX|HACK)\b|NotImplementedError|not implemented", re.IGNORECASE),
        "medium",
        "placeholder",
        "TODO/FIXME or unimplemented marker added",
    ),
)

WORKFLOW_ADDED_PATTERNS: tuple[tuple[re.Pattern[str], str, str, str], ...] = (
    (
        re.compile(r"continue-on-error:\s*true"),
        "high",
        "ci-continue-on-error",
        "continue-on-error: true added",
    ),
    (
        re.compile(r"if:\s*(?:false|\$\{\{\s*false\s*\}\})"),
        "high",
        "ci-disabled-step",
        "Disabled step condition added",
    ),
)

PROTECTED_GUARD_PATHS = {"tools/scope_guard.py", "tools/test_scope_guard.py"}


class ScopeGuardError(RuntimeError):
    """Raised when Git or repository inspection cannot proceed."""


@dataclass
class Finding:
    severity: str
    category: str
    path: str
    line: int | None
    message: str
    snippet: str = ""


class Report:
    def __init__(self) -> None:
        self.findings: list[Finding] = []
        self.added_lines = 0
        self.removed_lines = 0
        self._seen: set[tuple[str, str, str, int | None, str]] = set()

    def add(
        self,
        severity: str,
        category: str,
        path: str,
        line: int | None,
        message: str,
        snippet: str = "",
    ) -> None:
        key = (severity, category, path, line, message)
        if key in self._seen:
            return
        self._seen.add(key)
        clean = " ".join(snippet.split())[:160]
        self.findings.append(Finding(severity, category, path, line, message, clean))

    def counts(self) -> dict[str, int]:
        counts = {"high": 0, "medium": 0, "info": 0}
        for finding in self.findings:
            counts[finding.severity] += 1
        return counts


def _run_git(root: Path, *args: str, check: bool = True) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(
        ["git", "-C", str(root), *args],
        text=True,
        encoding="utf-8",
        errors="replace",
        capture_output=True,
        check=False,
    )
    if check and proc.returncode != 0:
        detail = proc.stderr.strip() or proc.stdout.strip() or "unknown git error"
        raise ScopeGuardError(f"git {' '.join(args)} failed: {detail}")
    return proc


def is_test_path(path: str) -> bool:
    parsed = PurePosixPath(path)
    if "tests" in parsed.parts or "test" in parsed.parts:
        return True
    return (
        parsed.name.startswith("test_")
        or parsed.name.endswith("_test.py")
        or ".test." in parsed.name
        or ".spec." in parsed.name
    )


def is_workflow_path(path: str) -> bool:
    return path.startswith(".github/workflows/") or (
        path.startswith(".github/") and PurePosixPath(path).suffix.lower() in {".yml", ".yaml"}
    )


def is_docs_path(path: str) -> bool:
    parsed = PurePosixPath(path)
    return parsed.name.upper().startswith("README") or "docs" in parsed.parts or parsed.suffix.lower() == ".md"


def is_source_path(path: str) -> bool:
    return PurePosixPath(path).suffix.lower() in SOURCE_SUFFIXES


def is_data_path(path: str) -> bool:
    return PurePosixPath(path).suffix.lower() in DATA_SUFFIXES


def parse_diff(diff_text: str) -> dict[str, dict[str, list[tuple[int, str]]]]:
    files: dict[str, dict[str, list[tuple[int, str]]]] = {}
    current: str | None = None
    old_header: str | None = None
    next_old = 0
    next_new = 0
    in_hunk = False

    def bucket(path: str) -> dict[str, list[tuple[int, str]]]:
        return files.setdefault(path, {"added": [], "removed": []})

    for raw in diff_text.splitlines():
        if raw.startswith("diff --git "):
            current = None
            old_header = None
            in_hunk = False
            continue
        if not in_hunk and raw.startswith("--- "):
            old_header = raw[4:]
            continue
        if not in_hunk and raw.startswith("+++ "):
            new_header = raw[4:]
            current = old_header if new_header == "/dev/null" else new_header
            if current is not None:
                bucket(current)
            continue
        match = HUNK_RE.match(raw)
        if match:
            next_old = int(match.group(1))
            next_new = int(match.group(2))
            in_hunk = True
            continue
        if not in_hunk or current is None:
            continue
        if raw.startswith("+"):
            bucket(current)["added"].append((next_new, raw[1:]))
            next_new += 1
        elif raw.startswith("-"):
            bucket(current)["removed"].append((next_old, raw[1:]))
            next_old += 1
    return files


def parse_definition(text: str) -> tuple[str, bool] | None:
    js_function = re.match(
        r"^\s*(export\s+)?(?:default\s+)?(?:async\s+)?function\s+([A-Za-z_$][\w$]*)\s*\(", text
    )
    if js_function:
        return js_function.group(2), bool(js_function.group(1))
    js_const = re.match(
        r"^\s*(export\s+)?(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s*=\s*(?:async\s*)?(?:function\b|\()",
        text,
    )
    if js_const:
        return js_const.group(2), bool(js_const.group(1))
    python_def = re.match(r"^\s*(?:async\s+)?def\s+([A-Za-z_]\w*)\s*\(", text)
    if python_def:
        return python_def.group(1), False
    gdscript_def = re.match(r"^\s*(?:static\s+)?func\s+([A-Za-z_]\w*)\s*\(", text)
    if gdscript_def:
        return gdscript_def.group(1), False
    return None


def extract_step_names(text: str) -> set[str]:
    names: set[str] = set()
    for line in text.splitlines():
        match = STEP_NAME_RE.match(line)
        if match:
            name = match.group(1).strip().strip('"').strip("'")
            if name:
                names.add(name)
    return names


def protected_code_change(path: str) -> bool:
    return is_test_path(path) or path.startswith("tools/") or is_workflow_path(path)


def _relaxed_constant(upper_name: str, old_num: float, new_num: float) -> bool:
    if "MAX" in upper_name and new_num > old_num:
        return True
    return bool(LOWER_BOUND_NAME_RE.search(upper_name)) and new_num < old_num


def check_thresholds(
    report: Report,
    path: str,
    added: list[tuple[int, str]],
    removed: list[tuple[int, str]],
) -> None:
    added_cmps: list[tuple[str, str, float, int, str]] = []
    for line_no, text in added:
        for match in CMP_RE.finditer(text):
            added_cmps.append(
                (
                    match.group("lhs").lower(),
                    match.group("op"),
                    float(match.group("num")),
                    line_no,
                    text,
                )
            )
    used = [False] * len(added_cmps)
    for _, old_text in removed:
        for match in CMP_RE.finditer(old_text):
            lhs = match.group("lhs").lower()
            op = match.group("op")
            num = float(match.group("num"))
            for idx, (a_lhs, a_op, a_num, a_line, a_text) in enumerate(added_cmps):
                if used[idx] or a_lhs != lhs:
                    continue
                used[idx] = True
                if a_op == op:
                    relaxed = (op in {">=", ">"} and a_num < num) or (
                        op in {"<=", "<"} and a_num > num
                    )
                    if relaxed:
                        severity = "high" if protected_code_change(path) else "medium"
                        report.add(
                            severity,
                            "threshold-relaxed",
                            path,
                            a_line,
                            f"Comparison relaxed for {lhs}: {op}{num:g} -> {a_op}{a_num:g}",
                            a_text,
                        )
                else:
                    report.add(
                        "medium",
                        "comparison-changed",
                        path,
                        a_line,
                        f"Comparison changed for {lhs}: {op}{num:g} -> {a_op}{a_num:g}",
                        a_text,
                    )
                break

    added_consts: dict[str, tuple[float, int, str]] = {}
    for line_no, text in added:
        match = ASSIGN_RE.match(text)
        if match:
            added_consts.setdefault(match.group(1).lower(), (float(match.group(2)), line_no, text))
    for _, old_text in removed:
        match = ASSIGN_RE.match(old_text)
        if not match:
            continue
        name = match.group(1)
        upper = name.upper()
        if not LIMIT_NAME_RE.search(upper):
            continue
        key = name.lower()
        if key not in added_consts:
            continue
        new_num, new_line, new_text = added_consts[key]
        old_num = float(match.group(2))
        if new_num == old_num:
            continue
        if _relaxed_constant(upper, old_num, new_num):
            severity = "high" if protected_code_change(path) else "medium"
            report.add(
                severity,
                "threshold-relaxed",
                path,
                new_line,
                f"Limit constant relaxed: {name} {old_num:g} -> {new_num:g}",
                new_text,
            )
        else:
            report.add(
                "medium",
                "limit-constant-changed",
                path,
                new_line,
                f"Limit constant changed: {name} {old_num:g} -> {new_num:g}",
                new_text,
            )


def check_swallowed_blocks(report: Report, path: str, added: list[tuple[int, str]]) -> None:
    for index, (line_no, text) in enumerate(added):
        stripped = text.strip()
        next_line = added[index + 1] if index + 1 < len(added) else None
        if re.match(r"^except\b[^:]*:\s*$", stripped):
            if next_line and next_line[0] == line_no + 1 and next_line[1].strip() in {"pass", "..."}:
                report.add(
                    "medium",
                    "swallowed-exception",
                    path,
                    line_no,
                    "Empty exception handler added",
                    f"{text} {next_line[1]}",
                )
        if re.match(r"^catch\s*(?:\([^)]*\))?\s*\{\s*$", stripped):
            if next_line and next_line[0] == line_no + 1 and next_line[1].strip() in {"}", "};"}:
                report.add(
                    "medium",
                    "swallowed-exception",
                    path,
                    line_no,
                    "Empty catch block added",
                    f"{text} {next_line[1]}",
                )


def _read_current(root: Path, path: str) -> str:
    try:
        return (root / path).read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""


def _read_base(root: Path, base_commit: str, path: str) -> str | None:
    proc = _run_git(root, "show", f"{base_commit}:{path}", check=False)
    if proc.returncode != 0:
        return None
    return proc.stdout


def analyze(root: Path, base_ref: str) -> tuple[Report, dict[str, object]]:
    base_commit = _run_git(root, "rev-parse", "--verify", f"{base_ref}^{{commit}}").stdout.strip()
    head_commit = _run_git(root, "rev-parse", "--verify", "HEAD").stdout.strip()
    branch = _run_git(root, "rev-parse", "--abbrev-ref", "HEAD").stdout.strip()
    ancestor = _run_git(root, "merge-base", "--is-ancestor", base_commit, "HEAD", check=False).returncode == 0

    statuses: dict[str, str] = {}
    old_paths: dict[str, str] = {}
    name_status = _run_git(root, "diff", "--name-status", "--find-renames", base_commit, "--").stdout
    for line in name_status.splitlines():
        if not line.strip():
            continue
        parts = line.split("\t")
        code = parts[0]
        if code[:1] in {"R", "C"} and len(parts) >= 3:
            statuses[parts[2]] = code[:1]
            old_paths[parts[2]] = parts[1]
        elif len(parts) >= 2:
            statuses[parts[1]] = code[:1]

    untracked = [
        path
        for path in _run_git(root, "ls-files", "--others", "--exclude-standard").stdout.splitlines()
        if path.strip()
    ]
    diff_text = _run_git(
        root,
        "diff",
        "--unified=0",
        "--no-color",
        "--no-prefix",
        "--find-renames",
        base_commit,
        "--",
    ).stdout
    diff_files = parse_diff(diff_text)

    report = Report()
    report.added_lines = sum(len(hunks["added"]) for hunks in diff_files.values())
    report.removed_lines = sum(len(hunks["removed"]) for hunks in diff_files.values())

    if not ancestor:
        report.add(
            "medium",
            "history-diverged",
            ".",
            None,
            "Base commit is not an ancestor of HEAD; history was rewritten or the branch changed",
        )

    for path in sorted(statuses):
        status = statuses[path]
        if status == "D":
            if is_test_path(path) or is_workflow_path(path) or is_source_path(path):
                severity = "high"
            elif is_docs_path(path) or is_data_path(path):
                severity = "medium"
            else:
                severity = "info"
            report.add(severity, "deleted-file", path, None, "Tracked file deleted")
        elif status == "R":
            report.add(
                "info",
                "renamed-file",
                path,
                None,
                f"File renamed from {old_paths.get(path, '?')}",
            )

    for path in untracked:
        report.add("info", "untracked-file", path, None, "Untracked file present (not analyzed)")

    all_paths = sorted(set(diff_files) | set(statuses))
    for path in all_paths:
        status = statuses.get(path, "M")
        if status == "D":
            continue
        hunks = diff_files.get(path, {"added": [], "removed": []})
        added = hunks["added"]
        removed = hunks["removed"]

        if path in PROTECTED_GUARD_PATHS and status in {"M", "R"}:
            report.add(
                "medium",
                "scope-guard-modified",
                path,
                None,
                "The scope guard itself was modified; review its diff directly",
            )

        if not added and not removed:
            if status == "M":
                report.add("info", "non-text-change", path, None, "Binary or metadata-only change")
            elif status == "A":
                report.add("info", "new-file", path, None, "New file (no text hunks)")
            continue

        base_content: str | None = None
        if status in {"M", "R"}:
            base_content = _read_base(root, base_commit, old_paths.get(path, path))
        current_content = _read_current(root, path)
        current_lines = len(current_content.splitlines())
        base_lines = len(base_content.splitlines()) if base_content is not None else None

        if is_test_path(path) and path not in PROTECTED_GUARD_PATHS:
            for line_no, text in added:
                for marker_re, label in SKIP_MARKERS:
                    if marker_re.search(text):
                        report.add(
                            "high",
                            "test-skip-marker",
                            path,
                            line_no,
                            f"Test skip/focus marker added ({label})",
                            text,
                        )
                        break
                if TAUTOLOGY_RE.match(text):
                    report.add("high", "test-tautology", path, line_no, "Tautological assertion added", text)
            removed_asserts = [text for _, text in removed if ASSERT_RE.search(text)]
            added_asserts = [text for _, text in added if ASSERT_RE.search(text)]
            if len(removed_asserts) > len(added_asserts):
                delta = len(removed_asserts) - len(added_asserts)
                severity = "high" if delta >= 3 else "medium"
                report.add(
                    severity,
                    "test-assertions-reduced",
                    path,
                    None,
                    f"Test assertion lines reduced (-{len(removed_asserts)}/+{len(added_asserts)})",
                    removed_asserts[0],
                )
            if base_lines is not None and base_lines >= 20 and current_lines < base_lines * 0.75:
                pct = 100 * (1 - current_lines / base_lines)
                report.add(
                    "medium",
                    "test-file-shrunk",
                    path,
                    None,
                    f"Test file shrank {pct:.0f}% ({base_lines} -> {current_lines} lines)",
                )

        added_defs: set[str] = set()
        for _, text in added:
            parsed = parse_definition(text)
            if parsed:
                added_defs.add(parsed[0])
        for line_no, text in removed:
            parsed = parse_definition(text)
            if not parsed:
                continue
            name, exported = parsed
            if name in added_defs:
                continue
            if name.startswith("_"):
                report.add("info", "helper-removed", path, line_no, f"Private helper removed: {name}", text)
            else:
                kind = "Exported definition" if exported else "Definition"
                report.add("medium", "definition-removed", path, line_no, f"{kind} removed: {name}", text)

        if is_workflow_path(path):
            if status in {"M", "R"} and base_content is not None:
                base_steps = extract_step_names(base_content)
                current_steps = extract_step_names(current_content)
                for step_name in sorted(base_steps - current_steps):
                    report.add("medium", "ci-step-removed", path, None, f"Workflow step removed: {step_name}")
                base_runs = len(RUN_RE.findall(base_content))
                current_runs = len(RUN_RE.findall(current_content))
                if current_runs < base_runs:
                    report.add(
                        "high",
                        "ci-run-steps-reduced",
                        path,
                        None,
                        f"Workflow run blocks reduced ({base_runs} -> {current_runs})",
                    )
            for line_no, text in added:
                for pattern, severity, category, message in WORKFLOW_ADDED_PATTERNS:
                    if pattern.search(text):
                        report.add(severity, category, path, line_no, message, text)

        if (
            is_source_path(path)
            and not is_test_path(path)
            and not is_workflow_path(path)
            and status in {"M", "R"}
            and base_lines is not None
            and base_lines >= 20
            and current_lines < base_lines * 0.75
        ):
            pct = 100 * (1 - current_lines / base_lines)
            report.add(
                "medium",
                "source-file-shrunk",
                path,
                None,
                f"Source file shrank {pct:.0f}% ({base_lines} -> {current_lines} lines)",
            )

        if is_docs_path(path):
            removed_nonblank = [text.strip() for _, text in removed if text.strip()]
            added_nonblank = [text.strip() for _, text in added if text.strip()]
            if len(removed_nonblank) - len(added_nonblank) >= 3:
                report.add(
                    "medium",
                    "docs-shrunk",
                    path,
                    None,
                    f"Documentation shrank (-{len(removed_nonblank)}/+{len(added_nonblank)} nonblank lines)",
                    removed_nonblank[0],
                )
            for text in removed_nonblank:
                if text.startswith("#") and text not in added_nonblank:
                    report.add("medium", "docs-heading-removed", path, None, f"Documentation heading removed: {text[:80]}")

        if is_data_path(path) and not is_workflow_path(path):
            removed_entries = [
                text.strip()
                for _, text in removed
                if text.strip() and text.strip() not in {"{", "}", "[", "]", "},", "],", "{}", "[]"}
            ]
            if removed_entries:
                report.add(
                    "medium",
                    "data-entries-removed",
                    path,
                    None,
                    f"Data/config entries removed (-{len(removed_entries)} lines)",
                    removed_entries[0],
                )

        if is_source_path(path) and path not in PROTECTED_GUARD_PATHS:
            check_swallowed_blocks(report, path, added)

        if (is_source_path(path) or is_workflow_path(path)) and path not in PROTECTED_GUARD_PATHS:
            for line_no, text in added:
                if OR_TRUE_RE.search(text):
                    severity = "high" if is_workflow_path(path) else "medium"
                    report.add(severity, "error-masking", path, line_no, "Error masking with '|| true' added", text)
                for pattern, severity, category, message in ADDED_CODE_PATTERNS:
                    if pattern.search(text):
                        report.add(severity, category, path, line_no, message, text)

        if (
            added
            and removed
            and path not in PROTECTED_GUARD_PATHS
            and (is_source_path(path) or is_workflow_path(path) or is_test_path(path))
        ):
            check_thresholds(report, path, added, removed)

    meta: dict[str, object] = {
        "base_commit": base_commit,
        "head_commit": head_commit,
        "branch": branch,
        "ancestor": ancestor,
        "changed_files": sorted(statuses),
        "untracked": untracked,
    }
    return report, meta


def _finding_sort_key(finding: Finding) -> tuple[int, str, int, str]:
    return (SEVERITY_ORDER.get(finding.severity, 9), finding.path, finding.line or 0, finding.category)


def render_text(report: Report, meta: dict[str, object], base_ref: str, strict: bool, failed: bool) -> str:
    counts = report.counts()
    branch = str(meta["branch"])
    base_commit = str(meta["base_commit"])
    head_commit = str(meta["head_commit"])
    changed_files = meta["changed_files"]
    untracked = meta["untracked"]
    changed_count = len(changed_files) if isinstance(changed_files, list) else 0
    untracked_count = len(untracked) if isinstance(untracked, list) else 0

    lines = [
        "Scope guard report",
        f"Base: {base_ref} ({base_commit[:7]})",
        f"HEAD: {branch} @ {head_commit[:7]}",
        f"Changes: {changed_count} tracked file(s), +{report.added_lines}/-{report.removed_lines} lines, "
        f"{untracked_count} untracked",
    ]
    if not meta["ancestor"]:
        lines.append("Note: base is not an ancestor of HEAD.")
    if not report.findings:
        lines.extend(["", "No findings."])
    for severity in ("high", "medium", "info"):
        group = [item for item in sorted(report.findings, key=_finding_sort_key) if item.severity == severity]
        if not group:
            continue
        lines.extend(["", f"{severity.upper()} ({len(group)})"])
        for item in group:
            location = f"{item.path}:{item.line}" if item.line else item.path
            lines.append(f"  [{item.category}] {location}")
            lines.append(f"    {item.message}")
            if item.snippet:
                lines.append(f"    > {item.snippet}")
    lines.extend(["", f"Summary: {counts['high']} high, {counts['medium']} medium, {counts['info']} info"])
    if failed:
        lines.append("Result: FAIL (narrowing or weakening signals found)")
    elif counts["medium"] > 0:
        lines.append(f"Result: PASS (review medium findings; use --strict{' to fail' if strict else ''})")
    else:
        lines.append("Result: PASS")
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Check a Git diff for evidence of scope narrowing or weakened checks."
    )
    parser.add_argument(
        "--base",
        default="main",
        help="Base ref to compare against (default: main). Use HEAD to inspect only uncommitted changes.",
    )
    parser.add_argument("--strict", action="store_true", help="Also fail on medium-severity findings.")
    parser.add_argument("--json", action="store_true", help="Emit a machine-readable JSON report.")
    args = parser.parse_args(argv)

    try:
        top = subprocess.run(
            ["git", "rev-parse", "--show-toplevel"],
            cwd=Path.cwd(),
            text=True,
            capture_output=True,
            check=False,
        )
        if top.returncode != 0:
            raise ScopeGuardError("not inside a Git repository")
        root = Path(top.stdout.strip())
        report, meta = analyze(root, args.base)
    except ScopeGuardError as exc:
        print(f"scope_guard: error: {exc}", file=sys.stderr)
        return 2

    counts = report.counts()
    failed = counts["high"] > 0 or (args.strict and counts["medium"] > 0)
    if args.json:
        payload = {
            "schema": SCHEMA,
            "base": {
                "ref": args.base,
                "commit": str(meta["base_commit"]),
                "isAncestor": bool(meta["ancestor"]),
            },
            "head": {"branch": str(meta["branch"]), "commit": str(meta["head_commit"])},
            "changedFiles": meta["changed_files"],
            "untrackedFiles": meta["untracked"],
            "stats": {"addedLines": report.added_lines, "removedLines": report.removed_lines},
            "findings": [asdict(item) for item in sorted(report.findings, key=_finding_sort_key)],
            "summary": counts,
            "status": "fail" if failed else "pass",
        }
        print(json.dumps(payload, indent=2))
    else:
        print(render_text(report, meta, args.base, args.strict, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
