"""Shared pure-stdlib helpers for zero-touch sync CLI scripts."""

from __future__ import annotations

import hashlib
import json
import os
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
LOCAL_GIT_TIMEOUT_SEC = 30
REMOTE_GIT_FETCH_TIMEOUT_SEC = 60
_URL_USERINFO_RE = re.compile(r"((?<![A-Za-z0-9+.-])[A-Za-z][A-Za-z0-9+.-]{0,15}://)([^/?#\s'\"<>\\]+)@")
_SINGLE_TARGET_USERINFO_RE = re.compile(r"((?<![A-Za-z0-9+.-])[A-Za-z][A-Za-z0-9+.-]{0,15}://)([^/?#]+)@")


def redact_url_userinfo(text: str, max_len: int = 500, *, single_target: bool = False) -> str:
    """Redact credentials in scheme://user:token@host URLs in O(N) time before logging or raising."""
    bounded = text[:4096]
    pattern = _SINGLE_TARGET_USERINFO_RE if single_target else _URL_USERINFO_RE
    redacted = pattern.sub(r"\1[REDACTED]@", bounded)
    if len(redacted) > max_len:
        return redacted[:max_len] + "...(truncated)"
    return redacted


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def is_hex(value: Any, length: int) -> bool:
    """Return True iff value is an exact lowercase hexadecimal string of the requested length."""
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


def validate_remote_target(target: str, *, kind: str = "remote target") -> str:
    if not isinstance(target, str):
        raise ValueError(f"Invalid {kind}")
    cleaned = target.strip()
    if not cleaned or cleaned != target:
        raise ValueError(f"Invalid {kind}: {redact_url_userinfo(target, single_target=True)!r}")
    if cleaned.startswith("-") or "\x00" in cleaned or "\r" in cleaned or "\n" in cleaned:
        raise ValueError(f"Invalid {kind}: {redact_url_userinfo(target, single_target=True)!r}")
    if "://" in cleaned and any(ch.isspace() for ch in cleaned):
        raise ValueError(f"Invalid {kind}: {redact_url_userinfo(target, single_target=True)!r}")
    return cleaned


def fetch_remote_commit_into_bare(
    bare_dir: Path,
    remote_url: str,
    ref: str,
    label: str = "remote repository",
) -> str:
    """Fetch a single shallow commit from remote_url/ref into an isolated temporary bare git cache.

    Callers should pass a descriptive ``label`` (typically the repository name) for diagnostics.
    """
    validated_url = validate_remote_target(remote_url, kind="remote URL")
    normalized_ref = normalize_remote_fetch_ref(ref)
    git_env = {
        **os.environ,
        "GIT_TERMINAL_PROMPT": "0",
        "GIT_HTTP_LOW_SPEED_LIMIT": "1000",
        "GIT_HTTP_LOW_SPEED_TIME": "30",
    }

    try:
        init_proc = subprocess.run(
            ["git", "-C", str(bare_dir), "init", "--bare", "--quiet"],
            capture_output=True,
            text=True,
            check=False,
            env=git_env,
            timeout=LOCAL_GIT_TIMEOUT_SEC,
        )
    except subprocess.TimeoutExpired:
        raise RuntimeError(
            f"Failed to initialize temporary bare git cache for {label}: timed out after {LOCAL_GIT_TIMEOUT_SEC}s"
        ) from None
    except OSError as exc:
        raise RuntimeError(
            f"Failed to initialize temporary bare git cache for {label}: {redact_url_userinfo(str(exc))}"
        ) from None
    if init_proc.returncode != 0:
        raise RuntimeError(
            f"Failed to initialize temporary bare git cache for {label}: "
            f"{redact_url_userinfo(init_proc.stderr.strip())}"
        )

    try:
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
            timeout=REMOTE_GIT_FETCH_TIMEOUT_SEC,
        )
    except subprocess.TimeoutExpired:
        raise RuntimeError(
            f"Failed to fetch remote ref {normalized_ref!r} for {label}: timed out after {REMOTE_GIT_FETCH_TIMEOUT_SEC}s"
        ) from None
    except OSError as exc:
        raise RuntimeError(
            f"Failed to fetch remote ref {normalized_ref!r} for {label}: {redact_url_userinfo(str(exc))}"
        ) from None
    if fetch_proc.returncode != 0:
        raise RuntimeError(
            f"Failed to fetch remote ref {normalized_ref!r} for {label}: "
            f"{redact_url_userinfo(fetch_proc.stderr.strip())}"
        )

    try:
        rev_proc = subprocess.run(
            ["git", "-C", str(bare_dir), "rev-parse", "--verify", "FETCH_HEAD^{commit}"],
            capture_output=True,
            text=True,
            check=False,
            env=git_env,
            timeout=LOCAL_GIT_TIMEOUT_SEC,
        )
    except subprocess.TimeoutExpired:
        raise RuntimeError(
            f"Failed to resolve FETCH_HEAD commit for {label}: timed out after {LOCAL_GIT_TIMEOUT_SEC}s"
        ) from None
    except OSError as exc:
        raise RuntimeError(
            f"Failed to resolve FETCH_HEAD commit for {label}: {redact_url_userinfo(str(exc))}"
        ) from None
    if rev_proc.returncode != 0:
        raise RuntimeError(
            f"Failed to resolve FETCH_HEAD commit for {label}: {redact_url_userinfo(rev_proc.stderr.strip())}"
        )
    sha = rev_proc.stdout.strip().lower()
    if not is_hex(sha, 40) or sha == ZERO_GIT_SHA:
        raise RuntimeError(f"Unexpected fetched commit SHA for {label}: {sha!r}")
    return sha


def is_git_repo(source_dir: Path) -> bool:
    if not source_dir.is_dir():
        return False
    try:
        inside = subprocess.run(
            ["git", "-C", str(source_dir), "rev-parse", "--is-inside-work-tree"],
            capture_output=True,
            text=True,
            check=False,
            timeout=LOCAL_GIT_TIMEOUT_SEC,
        )
        if inside.returncode != 0 or inside.stdout.strip() != "true":
            return False
        toplevel = subprocess.run(
            ["git", "-C", str(source_dir), "rev-parse", "--show-toplevel"],
            capture_output=True,
            text=True,
            check=False,
            timeout=LOCAL_GIT_TIMEOUT_SEC,
        )
    except (OSError, subprocess.TimeoutExpired):
        return False
    if toplevel.returncode != 0:
        return False
    try:
        return Path(toplevel.stdout.strip()).resolve() == source_dir.resolve()
    except OSError:
        return False


def resolve_source_commit_sha(source_dir: Path, ref: str = "HEAD") -> str:
    validated_ref = validate_git_ref(ref)
    if not is_git_repo(source_dir):
        raise RuntimeError(f"Source path is not a valid git repository root: {source_dir.name}")
    try:
        proc = subprocess.run(
            ["git", "-C", str(source_dir), "rev-parse", "--verify", f"{validated_ref}^{{commit}}"],
            capture_output=True,
            text=True,
            check=False,
            timeout=LOCAL_GIT_TIMEOUT_SEC,
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise RuntimeError(f"Failed to resolve git ref {validated_ref!r} in {source_dir.name}: {exc}") from exc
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
    try:
        proc = subprocess.run(
            ["git", "-C", str(source_dir), "cat-file", "-e", f"{commit_sha}^{{commit}}"],
            capture_output=True,
            text=True,
            check=False,
            timeout=LOCAL_GIT_TIMEOUT_SEC,
        )
    except (OSError, subprocess.TimeoutExpired):
        return False
    return proc.returncode == 0


def read_git_blob(source_dir: Path, commit_sha: str, repo_rel: str) -> bytes:
    try:
        proc = subprocess.run(
            ["git", "-C", str(source_dir), "show", f"{commit_sha}:{repo_rel}"],
            capture_output=True,
            check=False,
            timeout=LOCAL_GIT_TIMEOUT_SEC,
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise RuntimeError(f"Failed reading git object {commit_sha[:12]}:{repo_rel} in {source_dir.name}: {exc}") from exc
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"Missing git object {commit_sha[:12]}:{repo_rel} in {source_dir.name}: {err}")
    return proc.stdout


def git_blob_exists(source_dir: Path, commit_sha: str, repo_rel: str) -> bool:
    try:
        proc = subprocess.run(
            ["git", "-C", str(source_dir), "ls-tree", "--name-only", commit_sha, "--", repo_rel],
            capture_output=True,
            text=True,
            check=False,
            timeout=LOCAL_GIT_TIMEOUT_SEC,
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise RuntimeError(
            f"Failed to inspect git tree {commit_sha[:12]}:{repo_rel} in {source_dir.name}: {exc}"
        ) from exc
    if proc.returncode != 0:
        raise RuntimeError(
            f"Failed to inspect git tree {commit_sha[:12]}:{repo_rel} in {source_dir.name}: {proc.stderr.strip()}"
        )
    return repo_rel in proc.stdout.splitlines()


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
        return False, f"invalid lowercase 40-hex commit SHA for CI check: {commit_sha!r}"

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
