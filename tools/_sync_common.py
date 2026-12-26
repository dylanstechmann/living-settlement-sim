"""Shared pure-stdlib helpers for zero-touch sync CLI scripts."""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[1]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from hub.json_guard import loads_bounded  # noqa: E402

ZERO_GIT_SHA = "0" * 40


def is_hex(value: Any, length: int) -> bool:
    return isinstance(value, str) and len(value) == length and all(c in "0123456789abcdefABCDEF" for c in value)


def _resolve_latest_suite_check_runs(all_runs: list[dict[str, Any]]) -> list[dict[str, Any]]:
    by_suite_and_name: dict[tuple[Any, str], dict[str, Any]] = {}
    passthrough: list[dict[str, Any]] = []
    for run in all_runs:
        name = str(run.get("name") or "unnamed")
        run_id = run.get("id")
        if isinstance(run_id, int) and not isinstance(run_id, bool):
            suite = run.get("check_suite")
            suite_id = suite.get("id") if isinstance(suite, dict) else None
            key = (suite_id, name)
            prev = by_suite_and_name.get(key)
            if prev is None or run_id > int(prev["id"]):
                by_suite_and_name[key] = run
        else:
            passthrough.append(run)
    return list(by_suite_and_name.values()) + passthrough


def check_github_commit_ci(owner: str, repo: str, commit_sha: str) -> tuple[bool, str]:
    if not re.fullmatch(r"[A-Za-z0-9_.-]+", owner) or not re.fullmatch(r"[A-Za-z0-9_.-]+", repo):
        return False, f"invalid GitHub owner/repo identifier: {owner}/{repo}"
    if not is_hex(commit_sha, 40) or commit_sha == ZERO_GIT_SHA:
        return False, f"invalid 40-hex commit SHA for CI check: {commit_sha!r}"

    all_runs: list[dict[str, Any]] = []
    last_total_count: int | None = None
    max_pages = 10
    page = 1
    while page <= max_pages:
        endpoint = f"repos/{owner}/{repo}/commits/{commit_sha}/check-runs?filter=all&per_page=100&page={page}"
        try:
            proc = subprocess.run(
                ["gh", "api", endpoint],
                capture_output=True,
                text=True,
                check=False,
                timeout=30,
            )
        except (OSError, subprocess.TimeoutExpired) as exc:
            return False, f"gh api check-runs invocation failed for {owner}/{repo}@{commit_sha[:12]}: {exc}"
        if proc.returncode != 0:
            return (
                False,
                f"gh api check-runs error for {owner}/{repo}@{commit_sha[:12]}: {proc.stderr.strip() or 'exit ' + str(proc.returncode)}",
            )
        try:
            payload = loads_bounded(proc.stdout)
        except ValueError as exc:
            return False, f"invalid JSON from gh api check-runs for {owner}/{repo}@{commit_sha[:12]}: {exc}"
        if not isinstance(payload, dict) or not isinstance(payload.get("check_runs"), list):
            return False, f"unexpected check-runs payload shape for {owner}/{repo}@{commit_sha[:12]}"
        batch = [r for r in payload["check_runs"] if isinstance(r, dict)]
        all_runs.extend(batch)
        total_count = payload.get("total_count")
        if isinstance(total_count, int) and not isinstance(total_count, bool):
            last_total_count = total_count
        if last_total_count is None or len(all_runs) >= last_total_count or not batch:
            break
        page += 1

    if last_total_count is not None and len(all_runs) < last_total_count:
        return (
            False,
            f"CI check-runs truncated ({len(all_runs)}/{last_total_count}) on {commit_sha[:12]}",
        )

    effective_runs = _resolve_latest_suite_check_runs(all_runs)
    pending: list[str] = []
    failed: list[str] = []
    bad_conclusions = {"failure", "cancelled", "timed_out", "action_required", "startup_failure", "stale"}
    allowed_conclusions = {"success", "neutral", "skipped"}

    for run in effective_runs:
        name = str(run.get("name") or "unnamed")
        status = str(run.get("status") or "").strip().lower()
        conclusion = str(run.get("conclusion") or "").strip().lower()
        if status in {"queued", "in_progress", "waiting", "pending", "requested"} or status != "completed":
            pending.append(f"{name} ({status or 'unknown'})")
        elif conclusion in bad_conclusions or conclusion not in allowed_conclusions:
            failed.append(f"{name} ({conclusion or 'none'})")

    if pending:
        return (
            False,
            f"CI check-runs pending/in_progress on {commit_sha[:12]}: {', '.join(sorted(set(pending))[:6])}",
        )
    if failed:
        return (
            False,
            f"CI check-runs not green on {commit_sha[:12]}: {', '.join(sorted(set(failed))[:6])}",
        )
    return True, f"green ({len(effective_runs)} check-runs)"
