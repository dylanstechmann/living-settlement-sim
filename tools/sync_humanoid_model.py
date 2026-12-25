#!/usr/bin/env python3
"""Read-only sync & verification tool for vendored Anthro-01 model artifacts.

Copies canonical Anthro-01 profile, rig manifest, build manifest, MuJoCo physics
XML, and RL smoke policy artifacts from the companion `humanoid-robotics`
repository -- either from an isolated temporary bare fetch (`--remote`,
never touching `../humanoid-robotics`) or a local committed ref -- and pins
exact byte sizes and SHA-256 digests in
`project/data/anthro/anthro-model-pin.json` with zero host path leaks.

Usage:
  python3 -B tools/sync_humanoid_model.py --remote [--remote-url URL] [--ref REF] [--require-green-ci] [--keep-pin-on-skip]
  python3 -B tools/sync_humanoid_model.py [--source PATH] [--ref REF]
  python3 -B tools/sync_humanoid_model.py --check [--source PATH] [--ref REF]
  python3 -B tools/sync_humanoid_model.py --check --offline
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any, Callable

REPO_ROOT = Path(__file__).resolve().parents[1]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from hub.json_guard import loads_bounded  # noqa: E402

SOURCE_REPO_NAME = "-".join(("humanoid", "robotics"))
DEFAULT_SOURCE_DIR = REPO_ROOT.parent / SOURCE_REPO_NAME
DEFAULT_REMOTE_URL = f"https://github.com/dylanstechmann/{SOURCE_REPO_NAME}.git"

MODEL_MANIFEST_OUT = REPO_ROOT / "project" / "data" / "anthro" / "anthro-model-pin.json"
MODEL_MANIFEST_REL = MODEL_MANIFEST_OUT.relative_to(REPO_ROOT).as_posix()
MODEL_MANIFEST_SCHEMA = "living-settlement-sim/anthro-model-pin/1"
ZERO_GIT_SHA = "0" * 40

# Canonical mapping of (destination_repo_rel_path, source_repo_rel_path)
SYNC_FILES: tuple[tuple[str, str], ...] = (
    ("project/data/anthro/build-manifest.json", "robots/anthro-01/model/build-manifest.json"),
    ("project/data/anthro/policies/smoke_untrained.json", "robots/anthro-01/policies/smoke_untrained.json"),
    (
        "project/data/anthro/policies/smoke_untrained_parity_fixture.json",
        "robots/anthro-01/policies/smoke_untrained_parity_fixture.json",
    ),
    ("project/data/anthro/profile.json", "robots/anthro-01/profile.json"),
    ("project/data/anthro/rig-manifest.json", "robots/anthro-01/model/rig-manifest.json"),
    ("web/anthro/anthro01_physics.xml", "robots/anthro-01/model/anthro01_physics.xml"),
)

FORBIDDEN_HOST_TOKENS: tuple[str, ...] = (
    "/" + "workspace/",
    "/" + "home/",
    "/" + "Users/",
    "C:" + "\\",
)
WINDOWS_HOST_DRIVE_RE = re.compile(r"(?:^|[^A-Za-z0-9_])[A-Za-z]:\\")
GITHUB_REPO_URL_RE = re.compile(
    r"^(?:https?://github\.com/|ssh://git@github\.com/|git@github\.com:)([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+?)(?:\.git)?/?$"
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


def validate_payload_hygiene(rel_label: str, raw: bytes) -> None:
    if len(raw) == 0:
        raise ValueError(f"Empty artifact: {rel_label}")
    if any(b >= 128 for b in raw):
        raise ValueError(f"Non-ASCII bytes found in {rel_label}")
    text = raw.decode("ascii")
    for token in FORBIDDEN_HOST_TOKENS:
        if token in text:
            raise ValueError(f"Forbidden host path token {token!r} found in {rel_label}")
    if WINDOWS_HOST_DRIVE_RE.search(text) is not None:
        raise ValueError(f"Forbidden Windows drive path token found in {rel_label}")
    if rel_label.endswith(".json"):
        parsed = loads_bounded(text)
        if not isinstance(parsed, dict):
            raise ValueError(f"Expected JSON object in {rel_label}")
    elif rel_label.endswith(".xml"):
        root = ET.fromstring(text)
        if root.tag != "mujoco":
            raise ValueError(f"Expected <mujoco> root element in {rel_label}, got <{root.tag}>")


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


def validate_remote_url(url: str) -> str:
    if not isinstance(url, str):
        raise ValueError("Invalid remote URL")
    cleaned = url.strip()
    if not cleaned or cleaned != url:
        raise ValueError(f"Invalid remote URL: {url!r}")
    if cleaned.startswith("-") or "\x00" in cleaned or "\r" in cleaned or "\n" in cleaned:
        raise ValueError(f"Invalid remote URL: {url!r}")
    return cleaned


def parse_github_owner_repo(remote_url: str) -> tuple[str, str] | None:
    m = GITHUB_REPO_URL_RE.fullmatch(remote_url.strip())
    if m is None:
        return None
    return m.group(1), m.group(2)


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


def fetch_remote_commit_into_bare(bare_dir: Path, remote_url: str, ref: str) -> str:
    validated_url = validate_remote_url(remote_url)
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
        raise RuntimeError(
            f"Failed to initialize temporary bare git cache for {SOURCE_REPO_NAME}: {init_proc.stderr.strip()}"
        )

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
            f"Failed to fetch remote ref {normalized_ref!r} for {SOURCE_REPO_NAME}: {fetch_proc.stderr.strip()}"
        )

    rev_proc = subprocess.run(
        ["git", "-C", str(bare_dir), "rev-parse", "--verify", "FETCH_HEAD^{commit}"],
        capture_output=True,
        text=True,
        check=False,
        env=git_env,
    )
    if rev_proc.returncode != 0:
        raise RuntimeError(f"Failed to resolve FETCH_HEAD commit for {SOURCE_REPO_NAME}: {rev_proc.stderr.strip()}")
    sha = rev_proc.stdout.strip().lower()
    if not is_hex(sha, 40) or sha == ZERO_GIT_SHA:
        raise RuntimeError(f"Unexpected fetched commit SHA for {SOURCE_REPO_NAME}: {sha!r}")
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


def resolve_source_commit_sha(source_dir: Path, ref: str = "HEAD") -> str:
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


def _existing_anthro_pin_valid(dest: Path) -> str | None:
    manifest_out = dest / MODEL_MANIFEST_REL
    if not manifest_out.is_file():
        return None
    try:
        pin_raw = manifest_out.read_bytes()
        validate_payload_hygiene(MODEL_MANIFEST_REL, pin_raw)
        pin = loads_bounded(pin_raw.decode("ascii"))
    except Exception:
        return None
    if pin.get("schema") != MODEL_MANIFEST_SCHEMA or pin.get("source_repo") != SOURCE_REPO_NAME:
        return None
    commit_sha = pin.get("source_commit_sha")
    if not is_hex(commit_sha, 40) or commit_sha == ZERO_GIT_SHA:
        return None
    if pin_raw != render_json(pin).encode("ascii"):
        return None
    files_map = pin.get("files")
    expected_keys = sorted(dest_rel for dest_rel, _src_rel in SYNC_FILES)
    if not isinstance(files_map, dict) or sorted(files_map.keys()) != expected_keys:
        return None
    for dest_rel, _src_rel in sorted(SYNC_FILES):
        entry = files_map.get(dest_rel)
        if not isinstance(entry, dict):
            return None
        p_bytes = entry.get("bytes")
        p_sha = entry.get("sha256")
        if isinstance(p_bytes, bool) or not isinstance(p_bytes, int) or p_bytes <= 0 or not is_hex(p_sha, 64):
            return None
        dest_path = dest / dest_rel
        if not dest_path.is_file():
            return None
        try:
            raw = dest_path.read_bytes()
            validate_payload_hygiene(dest_rel, raw)
        except Exception:
            return None
        if len(raw) != p_bytes or sha256_bytes(raw) != p_sha:
            return None
    return str(commit_sha)


def _stage_from_git_dir(git_dir: Path, commit_sha: str) -> list[tuple[str, bytes, dict[str, Any]]]:
    staged: list[tuple[str, bytes, dict[str, Any]]] = []
    for dest_rel, src_rel in sorted(SYNC_FILES):
        raw = read_git_blob(git_dir, commit_sha, src_rel)
        validate_payload_hygiene(dest_rel, raw)
        meta = {
            "bytes": len(raw),
            "sha256": sha256_bytes(raw),
        }
        staged.append((dest_rel, raw, meta))
    return staged


def run_sync_detailed(
    source_dir: Path,
    ref: str = "HEAD",
    dest_root: Path | None = None,
    *,
    remote: bool = False,
    remote_url: str = DEFAULT_REMOTE_URL,
    require_green_ci: bool = False,
    keep_pin_on_skip: bool = False,
    ci_checker: CiCheckerFn | None = None,
) -> tuple[int, dict[str, Any]]:
    dest = REPO_ROOT if dest_root is None else dest_root
    manifest_out = dest / MODEL_MANIFEST_REL
    old_sha = _existing_anthro_pin_valid(dest)

    try:
        if remote:
            with tempfile.TemporaryDirectory(prefix="anthro-remote-sync-") as tmp_bare:
                bare_dir = Path(tmp_bare)
                commit_sha = fetch_remote_commit_into_bare(bare_dir, remote_url, ref)
                if require_green_ci:
                    if ci_checker is not None:
                        ci_ok, ci_detail = ci_checker(SOURCE_REPO_NAME, commit_sha)
                    else:
                        owner_repo = parse_github_owner_repo(remote_url)
                        if owner_repo is None:
                            ci_ok, ci_detail = (
                                False,
                                "cannot resolve GitHub owner/repo from --remote-url for --require-green-ci",
                            )
                        else:
                            ci_ok, ci_detail = check_github_commit_ci(owner_repo[0], owner_repo[1], commit_sha)
                    if not ci_ok:
                        raise RuntimeError(f"upstream CI check failed: {ci_detail}")
                staged = _stage_from_git_dir(bare_dir, commit_sha)
        else:
            if not source_dir.is_dir():
                raise RuntimeError(f"source repository directory not found: {source_dir.name}")
            commit_sha = resolve_source_commit_sha(source_dir, ref)
            if require_green_ci:
                if ci_checker is not None:
                    ci_ok, ci_detail = ci_checker(SOURCE_REPO_NAME, commit_sha)
                else:
                    owner_repo = parse_github_owner_repo(remote_url)
                    if owner_repo is None:
                        ci_ok, ci_detail = (
                            False,
                            "cannot resolve GitHub owner/repo for --require-green-ci",
                        )
                    else:
                        ci_ok, ci_detail = check_github_commit_ci(owner_repo[0], owner_repo[1], commit_sha)
                if not ci_ok:
                    raise RuntimeError(f"upstream CI check failed: {ci_detail}")
            staged = _stage_from_git_dir(source_dir, commit_sha)
    except (RuntimeError, ValueError, ET.ParseError) as exc:
        reason = str(exc)
        if keep_pin_on_skip and old_sha is not None:
            print(f"SKIPPED ({SOURCE_REPO_NAME}): {reason} (kept existing pin {old_sha[:12]})")
            return 0, {
                "current_commit_sha": old_sha,
                "previous_commit_sha": old_sha,
                "reason": reason,
                "ref": ref,
                "status": "skipped",
            }
        print(f"ERROR: {reason}", file=sys.stderr)
        return 1, {
            "current_commit_sha": None,
            "previous_commit_sha": old_sha,
            "reason": reason,
            "ref": ref,
            "status": "failed",
        }

    source_repo_label = SOURCE_REPO_NAME
    pin_payload: dict[str, Any] = {
        "files": {dest_rel: meta for dest_rel, _raw, meta in staged},
        "schema": MODEL_MANIFEST_SCHEMA,
        "source_commit_sha": commit_sha,
        "source_repo": source_repo_label,
    }
    if ref != "HEAD":
        pin_payload["source_ref"] = ref
    pin_bytes = render_json(pin_payload).encode("ascii")
    try:
        validate_payload_hygiene(MODEL_MANIFEST_REL, pin_bytes)
    except (ValueError, ET.ParseError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1, {
            "current_commit_sha": None,
            "previous_commit_sha": old_sha,
            "reason": str(exc),
            "ref": ref,
            "status": "failed",
        }

    old_pin_raw = manifest_out.read_bytes() if manifest_out.is_file() else b""
    for dest_rel, raw, _meta in staged:
        write_bytes_atomic(dest / dest_rel, raw)
    write_bytes_atomic(manifest_out, pin_bytes)

    total_bytes = sum(len(raw) for _dest, raw, _meta in staged)
    print(
        f"SYNCED ({source_repo_label} @ {commit_sha[:12]}): {len(staged)} files "
        f"({total_bytes} bytes) + {MODEL_MANIFEST_REL}"
    )
    status = "unchanged" if (old_sha == commit_sha and old_pin_raw == pin_bytes) else "advanced"
    return 0, {
        "current_commit_sha": commit_sha,
        "previous_commit_sha": old_sha,
        "ref": ref,
        "status": status,
    }


def run_sync(
    source_dir: Path,
    ref: str = "HEAD",
    dest_root: Path | None = None,
    *,
    remote: bool = False,
    remote_url: str = DEFAULT_REMOTE_URL,
    require_green_ci: bool = False,
    keep_pin_on_skip: bool = False,
    ci_checker: CiCheckerFn | None = None,
) -> int:
    rc, _outcome = run_sync_detailed(
        source_dir,
        ref=ref,
        dest_root=dest_root,
        remote=remote,
        remote_url=remote_url,
        require_green_ci=require_green_ci,
        keep_pin_on_skip=keep_pin_on_skip,
        ci_checker=ci_checker,
    )
    return rc


def run_check(
    source_dir: Path,
    explicit_source: bool,
    offline: bool,
    ref: str | None = None,
    dest_root: Path | None = None,
) -> int:
    dest = REPO_ROOT if dest_root is None else dest_root
    manifest_out = dest / MODEL_MANIFEST_REL

    if not manifest_out.is_file():
        print(f"FAIL: missing pin file: {MODEL_MANIFEST_REL}", file=sys.stderr)
        return 1

    pin_raw = manifest_out.read_bytes()
    try:
        validate_payload_hygiene(MODEL_MANIFEST_REL, pin_raw)
        pin = loads_bounded(pin_raw.decode("ascii"))
    except Exception as exc:
        print(f"FAIL: invalid {MODEL_MANIFEST_REL}: {exc}", file=sys.stderr)
        return 1

    source_repo_label = SOURCE_REPO_NAME
    errors: list[str] = []
    if pin.get("schema") != MODEL_MANIFEST_SCHEMA:
        errors.append(f"{MODEL_MANIFEST_REL}: schema={pin.get('schema')!r} != {MODEL_MANIFEST_SCHEMA!r}")
    if pin.get("source_repo") != source_repo_label:
        errors.append(f"{MODEL_MANIFEST_REL}: source_repo={pin.get('source_repo')!r} != {source_repo_label!r}")
    commit_sha = pin.get("source_commit_sha")
    if not is_hex(commit_sha, 40) or commit_sha == ZERO_GIT_SHA:
        errors.append(f"{MODEL_MANIFEST_REL}: invalid 40-hex source_commit_sha={commit_sha!r}")

    files_map = pin.get("files")
    expected_keys = sorted(dest_rel for dest_rel, _src_rel in SYNC_FILES)
    if not isinstance(files_map, dict):
        errors.append(f"{MODEL_MANIFEST_REL}: 'files' must be a JSON object")
        files_map = {}
    elif sorted(files_map.keys()) != expected_keys:
        errors.append(
            f"{MODEL_MANIFEST_REL}: 'files' keys mismatch (expected {expected_keys}, got {sorted(files_map.keys())})"
        )

    # Ensure deterministic canonical formatting of pin JSON
    expected_pin_bytes = render_json(pin).encode("ascii")
    if pin_raw != expected_pin_bytes:
        errors.append(f"{MODEL_MANIFEST_REL}: formatting differs from canonical sorted JSON")

    use_source = False
    verify_sha: str | None = None
    if not offline:
        if ref is not None:
            if not source_dir.is_dir():
                print(f"ERROR: source repository directory not found: {source_dir.name}", file=sys.stderr)
                return 1
            try:
                target_sha = resolve_source_commit_sha(source_dir, ref)
            except (RuntimeError, ValueError) as exc:
                print(f"ERROR: {exc}", file=sys.stderr)
                return 1
            if commit_sha != target_sha:
                errors.append(
                    f"{MODEL_MANIFEST_REL}: source_commit_sha={commit_sha!r} != resolved --ref {ref!r} ({target_sha})"
                )
            verify_sha = target_sha
            use_source = True
        elif explicit_source:
            if not source_dir.is_dir():
                print(f"ERROR: explicit source repository directory not found: {source_dir.name}", file=sys.stderr)
                return 1
            if not is_git_repo(source_dir):
                print(f"ERROR: explicit source path is not a valid git repository: {source_dir.name}", file=sys.stderr)
                return 1
            if not isinstance(commit_sha, str) or not commit_exists_in_repo(source_dir, commit_sha):
                print(
                    f"ERROR: pinned commit {commit_sha!r} not found in explicit source repository {source_dir.name}",
                    file=sys.stderr,
                )
                return 1
            verify_sha = commit_sha
            use_source = True
        else:
            if (
                source_dir.is_dir()
                and is_git_repo(source_dir)
                and isinstance(commit_sha, str)
                and commit_exists_in_repo(source_dir, commit_sha)
            ):
                verify_sha = commit_sha
                use_source = True

    check_mode = "source-repo" if use_source else "pinned-offline"

    for dest_rel, src_rel in sorted(SYNC_FILES):
        dest_path = dest / dest_rel
        entry = files_map.get(dest_rel)
        if not isinstance(entry, dict):
            errors.append(f"{MODEL_MANIFEST_REL}: missing dict metadata for {dest_rel}")
            continue
        pinned_bytes = entry.get("bytes")
        pinned_sha = entry.get("sha256")
        if isinstance(pinned_bytes, bool) or not isinstance(pinned_bytes, int) or pinned_bytes <= 0:
            errors.append(f"{MODEL_MANIFEST_REL}: invalid byte count for {dest_rel}: {pinned_bytes!r}")
        if not is_hex(pinned_sha, 64):
            errors.append(f"{MODEL_MANIFEST_REL}: invalid sha256 for {dest_rel}: {pinned_sha!r}")

        if not dest_path.is_file():
            errors.append(f"missing vendored file: {dest_rel}")
            continue
        dest_raw = dest_path.read_bytes()
        try:
            validate_payload_hygiene(dest_rel, dest_raw)
        except Exception as exc:
            errors.append(str(exc))

        actual_bytes = len(dest_raw)
        actual_sha = sha256_bytes(dest_raw)
        if actual_bytes != pinned_bytes:
            errors.append(f"{dest_rel}: byte size {actual_bytes} != pinned {pinned_bytes}")
        if actual_sha != pinned_sha:
            errors.append(f"{dest_rel}: sha256 {actual_sha} != pinned {pinned_sha}")

        if use_source and verify_sha is not None:
            try:
                src_raw = read_git_blob(source_dir, verify_sha, src_rel)
            except RuntimeError as exc:
                errors.append(str(exc))
            else:
                if src_raw != dest_raw:
                    errors.append(
                        f"{dest_rel}: byte-for-byte drift vs {source_repo_label}@{verify_sha[:12]}:{src_rel} "
                        f"(dest={actual_sha[:12]}, src={sha256_bytes(src_raw)[:12]})"
                    )

    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1

    print(
        f"OK ({check_mode}): verified {len(SYNC_FILES)} vendored Anthro-01 files against "
        f"{MODEL_MANIFEST_REL} (source_commit_sha={str(commit_sha)[:12]})"
    )
    return 0


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Sync or verify vendored Anthro-01 model & policy artifacts from humanoid-robotics."
    )
    parser.add_argument(
        "--source",
        type=Path,
        default=None,
        help="Optional path to companion humanoid-robotics repository (default: ../humanoid-robotics; ignored with --remote).",
    )
    parser.add_argument(
        "--remote",
        action="store_true",
        help="Zero-touch remote mode: fetch committed objects into an isolated temporary bare repo without touching ../humanoid-robotics.",
    )
    parser.add_argument(
        "--remote-url",
        type=str,
        default=DEFAULT_REMOTE_URL,
        help=f"Remote Git URL or bare repo path for --remote (default: {DEFAULT_REMOTE_URL}).",
    )
    parser.add_argument(
        "--require-green-ci",
        action="store_true",
        help="Require upstream GitHub commit check-runs to be completed and green before updating pins.",
    )
    parser.add_argument(
        "--keep-pin-on-skip",
        action="store_true",
        help="Preserve existing valid vendored Anthro-01 pins if CI or ref/schema validation fails.",
    )
    parser.add_argument(
        "--ref",
        type=str,
        default=None,
        help="Git ref (branch, tag, or commit SHA) to read from the source repository (default: HEAD on sync).",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Verify vendored artifacts against project/data/anthro/anthro-model-pin.json (and sibling source if present).",
    )
    parser.add_argument(
        "--offline",
        action="store_true",
        help="Force pinned-offline verification mode (requires --check; ignores sibling humanoid-robotics).",
    )
    args = parser.parse_args(argv)
    if args.offline and not args.check:
        parser.error("--offline can only be used together with --check")
    if args.offline and args.ref is not None:
        parser.error("--offline cannot be used together with --ref")
    if args.check and (args.remote or args.require_green_ci or args.keep_pin_on_skip):
        parser.error("--remote, --require-green-ci, and --keep-pin-on-skip cannot be used with --check")
    try:
        validate_remote_url(args.remote_url)
        if args.ref is not None:
            validate_git_ref(args.ref)
    except ValueError as exc:
        parser.error(str(exc))
    return args


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    explicit_source = args.source is not None
    source_dir = (
        DEFAULT_SOURCE_DIR
        if args.remote
        else (args.source.resolve() if explicit_source else DEFAULT_SOURCE_DIR)
    )
    if args.check:
        return run_check(source_dir, explicit_source=explicit_source, offline=args.offline, ref=args.ref)
    return run_sync(
        source_dir,
        ref=args.ref if args.ref is not None else "HEAD",
        remote=args.remote,
        remote_url=args.remote_url,
        require_green_ci=args.require_green_ci,
        keep_pin_on_skip=args.keep_pin_on_skip,
    )


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
