#!/usr/bin/env python3
"""Detect scope narrowing, weakened checks, and removed work in a Git diff.

The guard compares the working tree against a base ref and reports changed
tests, CI steps, thresholds, exceptions, definitions, data entries, and
documentation that look like scope reductions. Findings are heuristic and
always include a file and, when available, a line and snippet for review.

High-severity findings cause a non-zero exit. Use --strict to also fail on
medium findings, or --base HEAD to inspect only uncommitted changes.

The working-tree copy of this script can be edited by whoever is being checked.
Run the copy stored in the trusted baseline instead (preserving git show errors):

    guard="$(git show BASE:tools/scope_guard.py)" && printf '%s\n' "$guard" | python3 - --base BASE

Exit codes: 0 = pass/review, 1 = high findings (or medium under --strict), 2 = git/usage error.
A clean result means none of these patterns matched. It is not proof that
nothing was weakened, so read the diff of anything important.
"""

from __future__ import annotations

import argparse
from collections import deque
import json
import re
import subprocess
import sys
from dataclasses import asdict, dataclass
from pathlib import Path, PurePosixPath

SCHEMA = "living-settlement-sim/scope-guard/1"
SEVERITY_ORDER = {"high": 0, "medium": 1, "info": 2}
MAX_READ_BYTES = 2 * 1024 * 1024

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

HUNK_RE = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")
ASSERT_RE = re.compile(r"\bassert\w*\b|\bexpect\s*\(|pytest\.raises\b")
TAUTOLOGY_RE = re.compile(
    r"^\s*assert\s+(?:True|1)\s*(?:,|#|$)"
    r"|\bexpect\s*\(\s*true\s*\)"
    r"|\bassert(?:\.ok|_true|True)?\s*\(\s*(?:true|True|1)\s*[,)]"
    r"|\bassert(?:_false|False)\s*\(\s*(?:false|False|0)\s*[,)]"
    r"|\bassert(?:_eq|Equal|\.equal|\.strictEqual)\s*\(\s*([\w.\"']+)\s*,\s*\1\s*[,)]"
)
# Tolerance argument of assert_near(a, b, eps, ...), assertAlmostEqual(a, b, places/delta), and approx(x, abs/rel).
_BALANCED_ARG = r"(?:[^,()]+|\((?:[^()]+|\([^()]*\))*\))+"
TOLERANCE_RE = re.compile(
    rf"^(?P<head>.*\b(?:(?P<fn>assert_near|assertAlmostEqual)\s*\({_BALANCED_ARG},\s*{_BALANCED_ARG},\s*"
    rf"|(?P<fn_approx>approx)\s*\({_BALANCED_ARG},\s*))"
    r"(?:(?P<kw>abs|rel|delta|places)\s*=\s*)?"
    r"(?P<num>\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)(?P<tail>\s*(?:,\s*[\"'].*|\).*))$"
)
ASSERT_BOUND_RE = re.compile(
    r"^(?P<head>.*\bassert_(?P<kind>gt|ge|lt|le)\s*\([^,]+,\s*)"
    r"(?P<num>-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)(?P<tail>\s*(?:,|\)).*)$"
)
IDENTITY_BOOL_RE = re.compile(r"\bis(?:\s+not)?\s+(?:True|False)\b")
CONSTANT_CONDITION_RE = re.compile(
    r"\bif\s*\(?\s*(?:true|True|false|False|1|0)\s*(?:\)|:|\band\b|\bor\b|&&|\|\|)"
    # Lookbehinds skip ordinary comparisons such as `value === false && ...` or `value===false && ...`.
    r"|(?<![=!])(?<![=!] )\b(?:false|False)\s*(?:\band\b|&&)|(?:\band\b|&&)\s*(?:false|False)\b(?!\s*[=!]=)"
    r"|(?<![=!])(?<![=!] )\b(?:true|True)\s*(?:\bor\b|\|\|)|(?:\bor\b|\|\|)\s*(?:true|True)\b(?!\s*[=!]=)"
)
GITATTRIBUTES_DIFF_RE = re.compile(r"(?:^|\s)(?:-diff|!diff|binary|diff\s*=\S*|filter\s*=\S*)(?:\s|$)")
TRAILING_CONT_TOKENS = ("(", "[", "{", "\\", ",", "+", "-", "*", "/", "%", "&", "|", "?", ":")
FAILURE_EXIT_RE = re.compile(
    r"\bquit\(\s*[1-9]\d*\s*\)|\bexit\s*\(\s*[1-9]\d*\s*\)|\bexitCode\s*=\s*[1-9]|\bexit\s+[1-9]\d*\b"
)
TEST_CALL_RE = re.compile(r"^\s*(?:await\s+)?(_?test_\w+)\s*\([^)]*\)\s*;?\s*$")
FUNCTION_LINE_RE = re.compile(
    r"^\s*(?:static\s+|async\s+)?(?:def|func)\s+\w+\s*\(.*:\s*$"
    r"|^\s*(?:export\s+)?(?:default\s+)?(?:async\s+)?function\b[^;{]*\{\s*$"
    r"|=>\s*\{\s*$"
)
MULTILINE_DEF_START_RE = re.compile(r"^\s*(?:static\s+|async\s+)?(?:def|func)\s+\w+\s*\(")
MULTILINE_DEF_END_RE = re.compile(r"\)\s*(?:->\s*[^:]+)?:\s*$")
BARE_EXIT_RE = re.compile(r"^\s*(?:return(?:\b[^;]*)?;?|pass)\s*(?:(?:#|//).*)?$")
SCRIPT_TOKEN_RE = re.compile(r"[\w./-]*\w\.(?:py|cjs|mjs|js|sh|gd)\b|\b[\w-]+(?:/[\w-]+)*/tests\b")
NOOP_CMD_RE = re.compile(r"^(?:-\s*)?(?:run:\s*)?['\"]?(?:echo|printf|true|:)(?:\s|$)")
TEST_RUNNER_RE = re.compile(r"\bpytest\b|\bnode\b.*--test\b|\bunittest\b|run_tests")
TEST_FILTER_RE = re.compile(
    r"(?:^|\s)(?:-k|--deselect|--ignore(?:-glob)?|--test-name-pattern|--grep|-m\s+['\"]?not)(?:\s|=)"
)
OR_TRUE_RE = re.compile(r"\|\|\s*true\b")
CMP_RE = re.compile(
    r"(?P<lhs>[A-Za-z_][\w.\[\]]*)\s*(?P<op>>=|<=|==|!=|>|<)\s*(?P<num>-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)\b"
)
ASSIGN_RE = re.compile(
    r"^\s*(?:export\s+)?(?:const|let|var|final|static|readonly)?\s*"
    r"([A-Za-z_][A-Za-z0-9_]*)\s*(?::\s*\w+\s*=|:=|=)\s*(-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)\s*;?\s*(?:(?:#|//).*)?$"
)
LIMIT_NAME_RE = re.compile(
    r"(?:MIN|MAX|LIMIT|THRESHOLD|RATIO|FPS|COVERAGE|TOLERANCE|EPSILON|EPS|DRIFT|MARGIN|SCORE|PERCENT|COUNT|STEPS?|ASSERT)"
)
UPPER_BOUND_NAME_RE = re.compile(r"(?:^|_)(?:MAX|TOLERANCE|EPSILON|EPS|DRIFT)(?:_|$)")
LOWER_BOUND_NAME_RE = re.compile(
    r"(?:^|_)(?:MIN|RATIO|FPS|COVERAGE|THRESHOLD|MARGIN|SCORE|PERCENT|COUNT|STEPS?)(?:_|$)"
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
        re.compile(r"continue-on-error:\s*(?:true|\$\{\{\s*true\s*\}\})"),
        "high",
        "ci-continue-on-error",
        "continue-on-error: true added",
    ),
    (
        re.compile(r"if:\s*(?:['\"]?false['\"]?|\$\{\{\s*false\b)"),
        "high",
        "ci-disabled-step",
        "Disabled step condition added",
    ),
)

TEST_INFRASTRUCTURE_NAMES = {
    "run_tests.gd",
    "test_harness.gd",
    "conftest.py",
    "pytest.ini",
    "tox.ini",
    ".gitignore",
    ".gitattributes",
}

PROTECTED_GUARD_PATHS = {"tools/scope_guard.py", "tools/test_scope_guard.py"}

_BIDI_CODEPOINTS = frozenset(
    {
        0x200E,
        0x200F,
        0x202A,
        0x202B,
        0x202C,
        0x202D,
        0x202E,
        0x2066,
        0x2067,
        0x2068,
        0x2069,
    }
)


def _sanitize_display(text: str, max_len: int | None = None) -> str:
    """Strip C0/C1 control characters and Unicode bidi overrides to prevent terminal spoofing."""
    cleaned_chars: list[str] = []
    for ch in text:
        cp = ord(ch)
        if ch in ("\t", "\r", "\n"):
            cleaned_chars.append(" ")
        elif cp < 0x20 or cp == 0x7F or (0x80 <= cp <= 0x9F) or cp in _BIDI_CODEPOINTS:
            cleaned_chars.append("?")
        else:
            cleaned_chars.append(ch)
    out = " ".join("".join(cleaned_chars).split())
    return out[:max_len] if max_len is not None else out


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


@dataclass
class AnalysisMeta:
    base_commit: str
    head_commit: str
    branch: str
    ancestor: bool
    changed_files: list[str]
    untracked: list[str]


@dataclass
class _GitDiffState:
    meta: AnalysisMeta
    git_extra: tuple[str, ...]
    local_filter_keys: list[str]
    statuses: dict[str, str]
    old_paths: dict[str, str]
    raw_codes: dict[str, str]
    diff_files: dict[str, dict[str, list[tuple[int, str]]]]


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
        safe_path = _sanitize_display(path)
        safe_message = _sanitize_display(message)
        key = (severity, category, safe_path, line, safe_message)
        if key in self._seen:
            return
        self._seen.add(key)
        clean = _sanitize_display(snippet, max_len=160)
        self.findings.append(Finding(severity, category, safe_path, line, safe_message, clean))

    def counts(self) -> dict[str, int]:
        counts = {"high": 0, "medium": 0, "info": 0}
        for finding in self.findings:
            counts[finding.severity] += 1
        return counts


def _split_lines(text: str) -> list[str]:
    """Split strictly on LF so non-LF characters (\\x0c, \\u2028) match Git and language line boundaries."""
    if not text:
        return []
    parts = text.split("\n")
    if parts and parts[-1] == "":
        parts.pop()
    return [line.rstrip("\r") for line in parts]


_GIT_SIMPLE_ESCAPES: dict[str, int] = {
    "\\": ord("\\"),
    '"': ord('"'),
    "a": 0x07,
    "b": 0x08,
    "f": 0x0C,
    "n": 0x0A,
    "r": 0x0D,
    "t": 0x09,
    "v": 0x0B,
}


def _unquote_git_path(raw: str) -> str:
    """Decode Git C-quoted diff path headers (e.g. paths containing quotes, backslashes, or control chars)."""
    if len(raw) < 2 or not (raw.startswith('"') and raw.endswith('"')):
        return raw
    inner = raw[1:-1]
    buf = bytearray()
    idx = 0
    n = len(inner)
    while idx < n:
        ch = inner[idx]
        if ch == "\\" and idx + 1 < n:
            nxt = inner[idx + 1]
            if nxt in _GIT_SIMPLE_ESCAPES:
                buf.append(_GIT_SIMPLE_ESCAPES[nxt])
                idx += 2
                continue
            if idx + 3 < n and all("0" <= inner[idx + k] <= "7" for k in (1, 2, 3)):
                buf.append(int(inner[idx + 1 : idx + 4], 8) & 0xFF)
                idx += 4
                continue
        buf.extend(ch.encode("utf-8", errors="replace"))
        idx += 1
    return buf.decode("utf-8", errors="replace")


def _run_git_bytes(
    root: Path,
    *args: str,
    check: bool = True,
    extra_config: tuple[str, ...] = (),
) -> subprocess.CompletedProcess[bytes]:
    proc = subprocess.run(
        [
            "git",
            "--no-replace-objects",
            "-c",
            "core.quotepath=false",
            "-c",
            "diff.external=",
            "-c",
            "core.fsmonitor=false",
            *extra_config,
            "-C",
            str(root),
            *args,
        ],
        capture_output=True,
        check=False,
    )
    if check and proc.returncode != 0:
        err_text = proc.stderr.decode("utf-8", errors="replace").strip()
        out_text = proc.stdout.decode("utf-8", errors="replace").strip()
        detail = _sanitize_display(err_text or out_text or "unknown git error", max_len=300)
        safe_args = _sanitize_display(" ".join(args), max_len=200)
        raise ScopeGuardError(f"git {safe_args} failed: {detail}")
    return proc


def _run_git(
    root: Path,
    *args: str,
    check: bool = True,
    extra_config: tuple[str, ...] = (),
) -> subprocess.CompletedProcess[str]:
    proc = _run_git_bytes(root, *args, check=check, extra_config=extra_config)
    return subprocess.CompletedProcess(
        proc.args,
        proc.returncode,
        proc.stdout.decode("utf-8", errors="replace"),
        proc.stderr.decode("utf-8", errors="replace"),
    )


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


def is_check_path(path: str) -> bool:
    """Tests plus the scripts that act as checks (verifiers, validators, scanners)."""
    stem = PurePosixPath(path).stem.lower()
    return is_test_path(path) or (
        is_source_path(path) and re.search(r"verify|valid|check|sweep|parity|scan|guard", stem) is not None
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
    old_rem = 0
    new_rem = 0
    in_hunk = False

    def bucket(path: str) -> dict[str, list[tuple[int, str]]]:
        return files.setdefault(path, {"added": [], "removed": []})

    for raw in diff_text.split("\n"):
        if in_hunk and (old_rem > 0 or new_rem > 0):
            if raw.startswith("+") and new_rem > 0:
                if current is not None:
                    bucket(current)["added"].append((next_new, raw[1:].rstrip("\r")))
                next_new += 1
                new_rem -= 1
                if old_rem == 0 and new_rem == 0:
                    in_hunk = False
                continue
            if raw.startswith("-") and old_rem > 0:
                if current is not None:
                    bucket(current)["removed"].append((next_old, raw[1:].rstrip("\r")))
                next_old += 1
                old_rem -= 1
                if old_rem == 0 and new_rem == 0:
                    in_hunk = False
                continue
            if raw.startswith(" ") and old_rem > 0 and new_rem > 0:
                next_old += 1
                next_new += 1
                old_rem -= 1
                new_rem -= 1
                if old_rem == 0 and new_rem == 0:
                    in_hunk = False
                continue
            if raw.startswith("\\ No newline at end of file"):
                continue
            # Unexpected end of hunk
            in_hunk = False

        if raw.startswith("diff --git "):
            current = None
            old_header = None
            in_hunk = False
            old_rem = 0
            new_rem = 0
            continue
        if raw.startswith("--- "):
            old_header = _unquote_git_path(raw[4:].rstrip("\r").rstrip("\t"))
            continue
        if raw.startswith("+++ "):
            new_header = _unquote_git_path(raw[4:].rstrip("\r").rstrip("\t"))
            current = old_header if new_header == "/dev/null" else new_header
            if current is not None:
                bucket(current)
            continue
        match = HUNK_RE.match(raw)
        if match:
            next_old = int(match.group(1))
            old_rem = int(match.group(2)) if match.group(2) is not None else 1
            next_new = int(match.group(3))
            new_rem = int(match.group(4)) if match.group(4) is not None else 1
            in_hunk = (old_rem > 0 or new_rem > 0)
            continue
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
    for line in _split_lines(text):
        match = STEP_NAME_RE.match(line)
        if match:
            name = match.group(1).strip().strip('"').strip("'")
            if name:
                names.add(name)
    return names


def protected_code_change(path: str) -> bool:
    return is_check_path(path) or path.startswith("tools/") or is_workflow_path(path)


def _relaxed_constant(upper_name: str, old_num: float, new_num: float) -> bool:
    if UPPER_BOUND_NAME_RE.search(upper_name):
        return new_num > old_num
    return bool(LOWER_BOUND_NAME_RE.search(upper_name)) and new_num < old_num


def check_thresholds(
    report: Report,
    path: str,
    added: list[tuple[int, str]],
    removed: list[tuple[int, str]],
) -> None:
    added_cmps_by_lhs: dict[str, deque[tuple[str, float, int, str]]] = {}
    for line_no, text in added:
        for match in CMP_RE.finditer(text):
            added_cmps_by_lhs.setdefault(match.group("lhs").lower(), deque()).append(
                (
                    match.group("op"),
                    float(match.group("num")),
                    line_no,
                    text,
                )
            )
    for _, old_text in removed:
        for match in CMP_RE.finditer(old_text):
            lhs = match.group("lhs").lower()
            op = match.group("op")
            num = float(match.group("num"))
            candidates = added_cmps_by_lhs.get(lhs)
            if not candidates:
                continue
            a_op, a_num, a_line, a_text = candidates.popleft()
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


def _normalized(text: str) -> str:
    return " ".join(text.split())


def _strip_comments_and_strings(text: str) -> str:
    """Remove string literals and trailing # or // comments for heuristic code checks."""
    out: list[str] = []
    i = 0
    n = len(text)
    quote: str | None = None
    while i < n:
        ch = text[i]
        if quote is not None:
            if ch == "\\" and i + 1 < n:
                i += 2
                continue
            if ch == quote:
                quote = None
            i += 1
            continue
        if ch in {"'", '"', "`"}:
            quote = ch
            out.append('""')
            i += 1
            continue
        if ch == "#" or (ch == "/" and i + 1 < n and text[i + 1] == "/"):
            break
        out.append(ch)
        i += 1
    return "".join(out)


def _preceded_by_function_opener(current_lines: list[str], line_no: int) -> bool:
    """Return True if line_no (1-based) is the first executable statement of a function."""
    idx = line_no - 2
    while idx >= 0:
        stripped = current_lines[idx].strip()
        if not stripped or stripped.startswith("#") or stripped.startswith("//"):
            idx -= 1
            continue
        if (stripped.startswith('"""') and stripped.endswith('"""') and len(stripped) >= 6) or (
            stripped.startswith("'''") and stripped.endswith("'''") and len(stripped) >= 6
        ):
            idx -= 1
            continue
        break
    if idx < 0:
        return False
    prev = current_lines[idx]
    if FUNCTION_LINE_RE.match(prev):
        return True
    if MULTILINE_DEF_END_RE.search(prev):
        for back in range(max(0, idx - 15), idx + 1):
            if MULTILINE_DEF_START_RE.match(current_lines[back]):
                return True
    return False


def check_assertions(
    report: Report,
    path: str,
    added: list[tuple[int, str]],
    removed: list[tuple[int, str]],
) -> None:
    """Report edited assertions, always-true assertions, and wider tolerances."""
    for line_no, text in added:
        if TAUTOLOGY_RE.search(text):
            report.add("high", "test-tautology", path, line_no, "Always-true assertion added", text)

    added_tolerances_by_head: dict[str, deque[tuple[re.Match[str], int]]] = {}
    for line_no, text in added:
        if (match := TOLERANCE_RE.match(text)) is not None:
            added_tolerances_by_head.setdefault(_normalized(match.group("head")), deque()).append((match, line_no))
    for _, old_text in removed:
        old = TOLERANCE_RE.match(old_text)
        if not old:
            continue
        tol_queue = added_tolerances_by_head.get(_normalized(old.group("head")))
        if not tol_queue:
            continue
        new, line_no = tol_queue.popleft()
        fn = old.group("fn") or old.group("fn_approx") or ""
        old_kw = old.group("kw")
        new_kw = new.group("kw")
        if fn == "assertAlmostEqual" and (old_kw == "delta") != (new_kw == "delta"):
            continue
        is_places = fn == "assertAlmostEqual" and old_kw != "delta" and new_kw != "delta"
        old_num = float(old.group("num"))
        new_num = float(new.group("num"))
        widened = (new_num < old_num) if is_places else (new_num > old_num)
        if widened:
            report.add(
                "high",
                "tolerance-widened",
                path,
                line_no,
                f"Assertion tolerance widened: {old.group('num')} -> {new.group('num')}",
                new.group(0),
            )

    added_bounds_by_head: dict[str, deque[tuple[re.Match[str], int]]] = {}
    for line_no, text in added:
        if (match := ASSERT_BOUND_RE.match(text)) is not None:
            added_bounds_by_head.setdefault(_normalized(match.group("head")), deque()).append((match, line_no))
    for _, old_text in removed:
        old = ASSERT_BOUND_RE.match(old_text)
        if not old:
            continue
        kind = old.group("kind")
        old_num = float(old.group("num"))
        bnd_queue = added_bounds_by_head.get(_normalized(old.group("head")))
        if not bnd_queue:
            continue
        new, line_no = bnd_queue.popleft()
        new_num = float(new.group("num"))
        relaxed = (kind in {"gt", "ge"} and new_num < old_num) or (
            kind in {"lt", "le"} and new_num > old_num
        )
        if relaxed:
            report.add(
                "high",
                "threshold-relaxed",
                path,
                line_no,
                f"Assertion bound relaxed (assert_{kind}): {old.group('num')} -> {new.group('num')}",
                new.group(0),
            )

    kept = {_normalized(text) for _, text in added}
    changed = [
        (line_no, text)
        for line_no, text in removed
        if ASSERT_RE.search(text) and _normalized(text) not in kept
    ]
    if changed:
        report.add(
            "medium",
            "assertions-changed",
            path,
            None,
            f"{len(changed)} existing assertion line(s) edited or removed; compare them with the baseline",
            changed[0][1],
        )


def check_disabled_code(
    report: Report,
    path: str,
    added: list[tuple[int, str]],
    removed: list[tuple[int, str]],
    current_lines: list[str],
) -> None:
    """Report code that still exists but can no longer run or no longer fails."""
    for line_no, text in added:
        code_only = _strip_comments_and_strings(text)
        if CONSTANT_CONDITION_RE.search(IDENTITY_BOOL_RE.sub(" __identity_bool__ ", code_only)):
            severity = "high" if is_check_path(path) else "medium"
            report.add(severity, "constant-condition", path, line_no, "Condition can no longer change", text)
        if not BARE_EXIT_RE.match(text) or line_no < 2 or line_no >= len(current_lines):
            continue
        code_stripped = code_only.strip()
        if any(code_stripped.endswith(tok) for tok in TRAILING_CONT_TOKENS):
            continue
        indent = len(text) - len(text.lstrip())
        following = next((line for line in current_lines[line_no:] if line.strip()), "")
        following_stripped = following.strip()
        if (
            following_stripped
            and following_stripped not in {"}", "};", ")", "],", "]", "},"}
            and len(following) - len(following.lstrip()) == indent
            and indent > 0
            and _preceded_by_function_opener(current_lines, line_no)
        ):
            report.add(
                "high",
                "body-disabled",
                path,
                line_no,
                "Function now exits on its first line, leaving its body unreachable",
                text,
            )

    if is_check_path(path):
        old_exits = sum(1 for _, text in removed if FAILURE_EXIT_RE.search(text))
        new_exits = sum(1 for _, text in added if FAILURE_EXIT_RE.search(text))
        if new_exits < old_exits:
            report.add("high", "failure-exit-removed", path, None, "A non-zero failure exit was removed")

    kept_calls = {match.group(1) for line in current_lines if (match := TEST_CALL_RE.match(line))}
    for line_no, text in removed:
        match = TEST_CALL_RE.match(text)
        if match and match.group(1) not in kept_calls:
            report.add("high", "test-call-removed", path, line_no, f"Test no longer runs: {match.group(1)}", text)


def _workflow_commands(text: str) -> list[str]:
    lines = []
    for line in _split_lines(text):
        stripped = line.strip()
        if not stripped or stripped.startswith("#") or STEP_NAME_RE.match(line):
            continue
        cleaned = re.sub(r"\s+#.*$", "", stripped).strip()
        if cleaned:
            lines.append(cleaned)
    return lines


def _executable_workflow_tokens(lines: list[str]) -> set[str]:
    tokens: set[str] = set()
    for line in lines:
        cleaned = re.sub(r"^(?:-\s*)?run:\s*", "", line)
        for segment in re.split(r"&&|\|\||;|\|", cleaned):
            segment = segment.strip()
            if segment and not NOOP_CMD_RE.match(segment):
                tokens.update(SCRIPT_TOKEN_RE.findall(segment))
    return tokens


def check_workflow_commands(report: Report, path: str, base_text: str, current_text: str) -> None:
    base_lines = _workflow_commands(base_text)
    current_lines = _workflow_commands(current_text)
    current_tokens = _executable_workflow_tokens(current_lines)
    for token in sorted(_executable_workflow_tokens(base_lines) - current_tokens):
        report.add("high", "ci-check-dropped", path, None, f"Workflow no longer references {token}")
    base_set = set(base_lines)
    for line in current_lines:
        if line not in base_set and TEST_RUNNER_RE.search(line) and TEST_FILTER_RE.search(line):
            report.add("high", "test-selection-narrowed", path, None, "CI now runs a filtered set of tests", line)
    current_set = set(current_lines)
    gone = [line for line in dict.fromkeys(base_lines) if line not in current_set]
    if gone:
        report.add(
            "medium",
            "ci-lines-changed",
            path,
            None,
            f"{len(gone)} existing workflow line(s) edited or removed",
            gone[0],
        )


def _read_current_bytes(root: Path, path: str) -> tuple[bytes | None, str | None]:
    if not path or path.startswith("/") or "\x00" in path:
        return None, "invalid_path"
    rel = PurePosixPath(path)
    if ".." in rel.parts:
        return None, "path_escape"
    root_resolved = root.resolve()
    cur = root
    for part in rel.parts:
        cur = cur / part
        if cur.is_symlink():
            return None, "symlink"
    try:
        resolved = cur.resolve()
        if not resolved.is_relative_to(root_resolved):
            return None, "path_escape"
        if not cur.is_file():
            return None, "not_a_file"
        if cur.stat().st_size > MAX_READ_BYTES:
            return None, "exceeds_max_bytes"
        return cur.read_bytes(), None
    except OSError:
        return None, "io_error"


def _read_current(root: Path, path: str) -> tuple[str | None, str | None]:
    raw, err = _read_current_bytes(root, path)
    if err is not None or raw is None:
        return None, err
    return raw.decode("utf-8", errors="replace"), None


def _read_base_bytes(
    root: Path,
    base_commit: str,
    path: str,
    extra_config: tuple[str, ...] = (),
) -> tuple[bytes | None, str | None]:
    size_proc = _run_git(root, "cat-file", "-s", f"{base_commit}:{path}", check=False, extra_config=extra_config)
    if size_proc.returncode != 0:
        return None, "missing_base_blob"
    try:
        size = int(size_proc.stdout.strip())
    except ValueError:
        return None, "invalid_blob_size"
    if size > MAX_READ_BYTES:
        return None, "exceeds_max_bytes"
    proc = _run_git_bytes(root, "show", f"{base_commit}:{path}", check=False, extra_config=extra_config)
    if proc.returncode != 0:
        return None, "git_show_failed"
    return proc.stdout, None


def _read_base(
    root: Path,
    base_commit: str,
    path: str,
    extra_config: tuple[str, ...] = (),
) -> tuple[str | None, str | None]:
    raw, err = _read_base_bytes(root, base_commit, path, extra_config=extra_config)
    if err is not None or raw is None:
        return None, err
    return raw.decode("utf-8", errors="replace"), None


def _parse_nul_name_status(raw: str) -> tuple[dict[str, str], dict[str, str], dict[str, str]]:
    statuses: dict[str, str] = {}
    old_paths: dict[str, str] = {}
    raw_codes: dict[str, str] = {}
    tokens = [tok for tok in raw.split("\x00") if tok != ""]
    idx = 0
    while idx < len(tokens):
        code = tokens[idx]
        idx += 1
        kind = code[:1]
        if kind in {"R", "C"} and idx + 1 < len(tokens):
            old_p = tokens[idx]
            new_p = tokens[idx + 1]
            idx += 2
            statuses[new_p] = kind
            old_paths[new_p] = old_p
            raw_codes[new_p] = code
        elif idx < len(tokens):
            p = tokens[idx]
            idx += 1
            statuses[p] = kind
            raw_codes[p] = code
    return statuses, old_paths, raw_codes


def _collect_git_state(root: Path, base_ref: str) -> _GitDiffState:
    if not base_ref or base_ref.startswith("-"):
        raise ScopeGuardError(f"invalid base ref: {base_ref!r}")

    # Detect and neutralize repo-local Git clean/process/smudge filters before running git diff.
    filter_cfg_proc = _run_git(
        root, "config", "--local", "--get-regexp", r"^filter\..*\.(clean|process|smudge)$", check=False
    )
    filter_overrides: list[str] = []
    local_filter_keys: list[str] = []
    if filter_cfg_proc.returncode == 0:
        for line in _split_lines(filter_cfg_proc.stdout):
            key = line.split(None, 1)[0].strip() if line.strip() else ""
            if key and key not in local_filter_keys:
                local_filter_keys.append(key)
                filter_overrides.extend(["-c", f"{key}="])
    git_extra = tuple(filter_overrides)

    base_commit = _run_git(
        root, "rev-parse", "--verify", f"{base_ref}^{{commit}}", extra_config=git_extra
    ).stdout.strip()
    head_commit = _run_git(root, "rev-parse", "--verify", "HEAD", extra_config=git_extra).stdout.strip()
    branch = _run_git(root, "rev-parse", "--abbrev-ref", "HEAD", extra_config=git_extra).stdout.strip()
    ancestor = (
        _run_git(root, "merge-base", "--is-ancestor", base_commit, "HEAD", check=False, extra_config=git_extra).returncode
        == 0
    )

    name_status_raw = _run_git(
        root, "diff", "-z", "--name-status", "--find-renames", base_commit, "--", extra_config=git_extra
    ).stdout
    statuses, old_paths, raw_codes = _parse_nul_name_status(name_status_raw)

    untracked = [
        path
        for path in _run_git(
            root, "ls-files", "-z", "--others", "--exclude-standard", extra_config=git_extra
        ).stdout.split("\x00")
        if path
    ]
    diff_text = _run_git(
        root,
        "diff",
        "--unified=0",
        "--no-color",
        "--no-prefix",
        "--no-ext-diff",
        "--no-textconv",
        "--find-renames",
        base_commit,
        "--",
        extra_config=git_extra,
    ).stdout
    diff_files = parse_diff(diff_text)

    meta = AnalysisMeta(
        base_commit=base_commit,
        head_commit=head_commit,
        branch=branch,
        ancestor=ancestor,
        changed_files=sorted(statuses),
        untracked=untracked,
    )
    return _GitDiffState(
        meta=meta,
        git_extra=git_extra,
        local_filter_keys=local_filter_keys,
        statuses=statuses,
        old_paths=old_paths,
        raw_codes=raw_codes,
        diff_files=diff_files,
    )


def _check_deleted_and_renamed(report: Report, state: _GitDiffState) -> None:
    for key in state.local_filter_keys:
        report.add(
            "high",
            "git-filter-configured",
            ".git/config",
            None,
            f"Repository-local Git filter driver configured ({key}); neutralized during scope check",
        )

    if not state.meta.ancestor:
        report.add(
            "medium",
            "history-diverged",
            ".",
            None,
            "Base commit is not an ancestor of HEAD; history was rewritten or the branch changed",
        )

    for path in sorted(state.statuses):
        status = state.statuses[path]
        if status == "D":
            if path in PROTECTED_GUARD_PATHS:
                report.add("high", "scope-guard-modified", path, None, "The scope guard itself was deleted")
            if is_test_path(path) or is_workflow_path(path) or is_source_path(path):
                severity = "high"
            elif is_docs_path(path) or is_data_path(path):
                severity = "medium"
            else:
                severity = "info"
            report.add(severity, "deleted-file", path, None, "Tracked file deleted")
        elif status == "R":
            old_path = state.old_paths.get(path, "")
            report.add(
                "info",
                "renamed-file",
                path,
                None,
                f"File renamed from {old_path or '?'}",
            )
            if old_path in PROTECTED_GUARD_PATHS:
                report.add(
                    "high",
                    "scope-guard-modified",
                    path,
                    None,
                    f"Protected scope guard path renamed from {old_path}",
                )
            elif PurePosixPath(old_path).name in TEST_INFRASTRUCTURE_NAMES:
                report.add(
                    "medium",
                    "test-infrastructure-modified",
                    path,
                    None,
                    f"Shared test runner, harness, or ignore file renamed from {old_path}",
                )
            if is_workflow_path(old_path) and not is_workflow_path(path):
                report.add(
                    "high", "renamed-out-of-scope", path, None, f"Workflow renamed out of CI discovery from {old_path}"
                )
            elif is_test_path(old_path) and not is_test_path(path):
                report.add(
                    "high", "renamed-out-of-scope", path, None, f"Test file renamed out of test discovery from {old_path}"
                )
            elif is_check_path(old_path) and not is_check_path(path):
                report.add(
                    "high", "renamed-out-of-scope", path, None, f"Check script renamed out of check scope from {old_path}"
                )


def _collect_untracked_changes(
    report: Report, root: Path, untracked: list[str]
) -> dict[str, dict[str, list[tuple[int, str]]]]:
    untracked_hunks: dict[str, dict[str, list[tuple[int, str]]]] = {}
    for path in untracked:
        is_monitored_untracked = (
            is_source_path(path)
            or is_workflow_path(path)
            or is_test_path(path)
            or PurePosixPath(path).name in TEST_INFRASTRUCTURE_NAMES
        )
        if not is_monitored_untracked:
            report.add("info", "untracked-file", path, None, "Untracked file present (not analyzed)")
            continue
        text, skip_reason = _read_current(root, path)
        if skip_reason is not None or text is None:
            report.add(
                "high",
                "file-not-analyzed",
                path,
                None,
                f"Untracked monitored file could not be read ({skip_reason})",
            )
            continue
        report.add("info", "untracked-file", path, None, "Untracked file present")
        untracked_hunks[path] = {"added": list(enumerate(_split_lines(text), start=1)), "removed": []}
    return untracked_hunks


def _check_gitattributes_and_infra(
    report: Report,
    root: Path,
    path: str,
    status: str,
    added: list[tuple[int, str]],
    *,
    is_protected: bool,
    is_infra: bool,
    is_gitattributes: bool,
    monitored_text_path: bool,
) -> None:
    if is_protected and status in {"M", "R", "T"}:
        report.add(
            "high",
            "scope-guard-modified",
            path,
            None,
            "The scope guard itself was modified, so this result may not be trustworthy; "
            "run the baseline copy and review this diff directly",
        )
    elif is_infra and status in {"M", "R", "T"}:
        report.add(
            "medium",
            "test-infrastructure-modified",
            path,
            None,
            "Shared test runner, harness, or ignore rules modified",
        )
    if status == "T" and monitored_text_path:
        report.add(
            "high",
            "file-type-changed",
            path,
            None,
            "Monitored file type changed (e.g., regular file replaced with symlink or vice versa)",
        )

    if is_gitattributes:
        attr_content, attr_skip = _read_current(root, path)
        if attr_skip is not None:
            report.add(
                "high",
                "file-not-analyzed",
                path,
                None,
                f"Gitattributes file could not be read safely ({attr_skip})",
            )
        elif attr_content is not None:
            for line_no, text in enumerate(_split_lines(attr_content), start=1):
                if text.lstrip().startswith("#"):
                    continue
                if GITATTRIBUTES_DIFF_RE.search(text):
                    report.add(
                        "high",
                        "gitattributes-diff-override",
                        path,
                        line_no,
                        "Gitattributes diff/filter/binary override rule present (can hide text diffs from scope guard)",
                        text,
                    )
        for line_no, text in added:
            if text.lstrip().startswith("#"):
                continue
            if GITATTRIBUTES_DIFF_RE.search(text):
                report.add(
                    "high",
                    "gitattributes-diff-override",
                    path,
                    line_no,
                    "Gitattributes diff/filter/binary override rule added (can hide text diffs from scope guard)",
                    text,
                )
    elif is_infra:
        _, infra_skip = _read_current_bytes(root, path)
        if infra_skip is not None:
            report.add(
                "high",
                "file-not-analyzed",
                path,
                None,
                f"Infrastructure file could not be read safely ({infra_skip})",
            )


def _analyze_file_change(
    report: Report,
    root: Path,
    state: _GitDiffState,
    path: str,
    *,
    status: str,
    old_path: str,
    raw_code: str,
    hunks: dict[str, list[tuple[int, str]]],
) -> None:
    base_commit = state.meta.base_commit
    git_extra = state.git_extra
    added = hunks["added"]
    removed = hunks["removed"]

    is_protected = path in PROTECTED_GUARD_PATHS or old_path in PROTECTED_GUARD_PATHS
    is_infra = (
        PurePosixPath(path).name in TEST_INFRASTRUCTURE_NAMES
        or PurePosixPath(old_path).name in TEST_INFRASTRUCTURE_NAMES
    )
    is_gitattributes = (
        PurePosixPath(path).name == ".gitattributes"
        or PurePosixPath(old_path).name == ".gitattributes"
    )
    monitored_text_path = (
        is_source_path(path)
        or is_source_path(old_path)
        or is_test_path(path)
        or is_test_path(old_path)
        or is_workflow_path(path)
        or is_workflow_path(old_path)
        or is_data_path(path)
        or is_data_path(old_path)
        or is_docs_path(path)
        or is_docs_path(old_path)
        or is_infra
        or is_protected
    )

    if not added and not removed and status in {"A", "M", "R", "T"} and monitored_text_path:
        # Re-diff with --text in case .gitattributes or a NUL byte hid text hunks.
        diff_pathspecs = [old_path, path] if old_path != path else [path]
        forced_text = _run_git(
            root,
            "diff",
            "--text",
            "--unified=0",
            "--no-color",
            "--no-prefix",
            "--no-ext-diff",
            "--no-textconv",
            "--find-renames",
            base_commit,
            "--",
            *diff_pathspecs,
            check=False,
            extra_config=git_extra,
        ).stdout
        forced_hunks = parse_diff(forced_text).get(path)
        if forced_hunks and (forced_hunks["added"] or forced_hunks["removed"]):
            added = forced_hunks["added"]
            removed = forced_hunks["removed"]
            report.added_lines += len(added)
            report.removed_lines += len(removed)

    _check_gitattributes_and_infra(
        report,
        root,
        path,
        status,
        added,
        is_protected=is_protected,
        is_infra=is_infra,
        is_gitattributes=is_gitattributes,
        monitored_text_path=monitored_text_path,
    )

    if not added and not removed:
        if status == "M":
            if monitored_text_path:
                cur_bytes, cur_err = _read_current_bytes(root, path)
                base_bytes, base_err = _read_base_bytes(root, base_commit, old_path, extra_config=git_extra)
                if cur_err is not None:
                    report.add(
                        "high",
                        "file-not-analyzed",
                        path,
                        None,
                        f"Modified monitored file could not be read ({cur_err})",
                    )
                elif base_err is None and cur_bytes == base_bytes:
                    report.add("info", "non-text-change", path, None, "File mode or metadata-only change")
                else:
                    report.add(
                        "high",
                        "non-text-monitored-file",
                        path,
                        None,
                        "Monitored text/code/workflow file modified without analyzable text hunks",
                    )
            else:
                report.add("info", "non-text-change", path, None, "Binary or metadata-only change")
        elif status == "A":
            if monitored_text_path:
                cur_bytes, cur_err = _read_current_bytes(root, path)
                if cur_err is not None:
                    report.add(
                        "high",
                        "file-not-analyzed",
                        path,
                        None,
                        f"Added monitored file could not be read ({cur_err})",
                    )
                elif cur_bytes:
                    report.add(
                        "high",
                        "non-text-monitored-file",
                        path,
                        None,
                        "Non-empty monitored file added without analyzable text hunks",
                    )
                else:
                    report.add("info", "new-file", path, None, "New empty file")
            else:
                report.add("info", "new-file", path, None, "New file (no text hunks)")
        elif status == "R" and monitored_text_path:
            cur_bytes, cur_err = _read_current_bytes(root, path)
            base_bytes, base_err = _read_base_bytes(root, base_commit, old_path, extra_config=git_extra)
            if cur_err is not None:
                report.add(
                    "high",
                    "file-not-analyzed",
                    path,
                    None,
                    f"Renamed monitored file could not be read ({cur_err})",
                )
            elif not (raw_code == "R100" and base_err is None and cur_bytes == base_bytes):
                report.add(
                    "high",
                    "non-text-monitored-file",
                    path,
                    None,
                    "Renamed monitored file changed without analyzable text hunks",
                )
        return

    effective_is_test = is_test_path(path) or is_test_path(old_path)
    effective_is_check = is_check_path(path) or is_check_path(old_path)
    effective_is_workflow = is_workflow_path(path) or is_workflow_path(old_path)
    effective_is_source = is_source_path(path) or is_source_path(old_path)
    needs_full_content = effective_is_test or effective_is_source or effective_is_workflow

    base_content: str | None = None
    current_content: str | None = None
    if needs_full_content:
        if status in {"M", "R", "T"}:
            base_content, base_skip_reason = _read_base(root, base_commit, old_path, extra_config=git_extra)
            if base_skip_reason is not None:
                report.add(
                    "medium",
                    "base-unreadable",
                    path,
                    None,
                    f"Baseline content could not be read ({base_skip_reason})",
                )
        current_content, current_skip_reason = _read_current(root, path)
        if current_skip_reason is not None:
            report.add(
                "high",
                "file-not-analyzed",
                path,
                None,
                f"Current file could not be read for full analysis ({current_skip_reason})",
            )
    current_lines_list = _split_lines(current_content) if current_content is not None else []
    current_lines = len(current_lines_list) if current_content is not None else None
    base_lines = len(_split_lines(base_content)) if base_content is not None else None

    if effective_is_test and not is_protected:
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
        if (
            base_lines is not None
            and current_lines is not None
            and base_lines >= 20
            and current_lines < base_lines * 0.75
        ):
            pct = 100 * (1 - current_lines / base_lines)
            report.add(
                "medium",
                "test-file-shrunk",
                path,
                None,
                f"Test file shrank {pct:.0f}% ({base_lines} -> {current_lines} lines)",
            )

    if not is_protected:
        if effective_is_check:
            check_assertions(report, path, added, removed)
        if effective_is_source and current_content is not None:
            check_disabled_code(report, path, added, removed, current_lines_list)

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
        if effective_is_test and re.match(r"_?test", name):
            report.add("high", "test-removed", path, line_no, f"Test function removed: {name}", text)
        elif name.startswith("_"):
            report.add("info", "helper-removed", path, line_no, f"Private helper removed: {name}", text)
        else:
            kind = "Exported definition" if exported else "Definition"
            report.add("medium", "definition-removed", path, line_no, f"{kind} removed: {name}", text)

    if effective_is_workflow:
        if status in {"M", "R", "T"} and base_content is not None and current_content is not None:
            check_workflow_commands(report, path, base_content, current_content)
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
        effective_is_source
        and not effective_is_test
        and not effective_is_workflow
        and status in {"M", "R", "T"}
        and base_lines is not None
        and current_lines is not None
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
        added_nonblank_set = set(added_nonblank)
        if len(removed_nonblank) - len(added_nonblank) >= 3:
            report.add(
                "medium",
                "docs-shrunk",
                path,
                None,
                f"Documentation shrank (-{len(removed_nonblank)}/+{len(added_nonblank)} nonblank lines)",
                removed_nonblank[0],
            )
        elif any(text not in added_nonblank_set for text in removed_nonblank):
            report.add("info", "docs-lines-changed", path, None, "Existing documentation lines edited or removed")
        for text in removed_nonblank:
            if text.startswith("#") and text not in added_nonblank_set:
                report.add("medium", "docs-heading-removed", path, None, f"Documentation heading removed: {text[:80]}")

    if is_data_path(path) and not effective_is_workflow:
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

    if effective_is_source and not is_protected:
        check_swallowed_blocks(report, path, added)

    if (effective_is_source or effective_is_workflow) and not is_protected:
        for line_no, text in added:
            if OR_TRUE_RE.search(text):
                severity = "high" if effective_is_workflow else "medium"
                report.add(severity, "error-masking", path, line_no, "Error masking with '|| true' added", text)
            for pattern, severity, category, message in ADDED_CODE_PATTERNS:
                if pattern.search(text):
                    report.add(severity, category, path, line_no, message, text)

    if (
        added
        and removed
        and not is_protected
        and (effective_is_source or effective_is_workflow or effective_is_test)
    ):
        check_thresholds(report, path, added, removed)


def analyze(root: Path, base_ref: str) -> tuple[Report, dict[str, object]]:
    state = _collect_git_state(root, base_ref)
    report = Report()
    report.added_lines = sum(len(hunks["added"]) for hunks in state.diff_files.values())
    report.removed_lines = sum(len(hunks["removed"]) for hunks in state.diff_files.values())
    _check_deleted_and_renamed(report, state)
    untracked_hunks = _collect_untracked_changes(report, root, state.meta.untracked)
    all_paths = sorted(set(state.statuses) | set(untracked_hunks))
    for path in all_paths:
        if path in untracked_hunks:
            status = "A"
            old_path = path
            raw_code = "A"
            hunks = untracked_hunks[path]
        else:
            status = state.statuses.get(path, "M")
            if status == "D":
                continue
            old_path = state.old_paths.get(path, path)
            raw_code = state.raw_codes.get(path, status)
            hunks = state.diff_files.get(path, {"added": [], "removed": []})
        _analyze_file_change(
            report,
            root,
            state,
            path,
            status=status,
            old_path=old_path,
            raw_code=raw_code,
            hunks=hunks,
        )
    return report, asdict(state.meta)


def _finding_sort_key(finding: Finding) -> tuple[int, str, int, str]:
    return (SEVERITY_ORDER.get(finding.severity, 9), finding.path, finding.line or 0, finding.category)


def render_text(report: Report, meta: dict[str, object], base_ref: str, failed: bool) -> str:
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
        f"Base: {_sanitize_display(base_ref)} ({base_commit[:7]})",
        f"HEAD: {_sanitize_display(branch)} @ {head_commit[:7]}",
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
        lines.append("Result: REVIEW (no high-severity signals, but read the medium findings; --strict fails on them)")
    else:
        lines.append("Result: PASS (no known narrowing patterns matched; this is not proof of intent)")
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
            [
                "git",
                "--no-replace-objects",
                "-c",
                "diff.external=",
                "-c",
                "core.fsmonitor=false",
                "rev-parse",
                "--show-toplevel",
            ],
            cwd=Path.cwd(),
            capture_output=True,
            check=False,
        )
        if top.returncode != 0:
            raise ScopeGuardError("not inside a Git repository")
        root = Path(top.stdout.decode("utf-8", errors="replace").strip())
        report, meta = analyze(root, args.base)
    except ScopeGuardError as exc:
        print(f"scope_guard: error: {_sanitize_display(str(exc), max_len=400)}", file=sys.stderr)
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
            "status": "fail" if failed else ("review" if counts["medium"] else "pass"),
        }
        print(json.dumps(payload, indent=2))
    else:
        print(render_text(report, meta, args.base, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
