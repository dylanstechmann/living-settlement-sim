#!/usr/bin/env python3
"""Read-only sync & verification tool for vendored Anthro-01 model artifacts.

Copies canonical Anthro-01 profile, rig manifest, build manifest, MuJoCo physics
XML, and RL smoke policy artifacts from the companion `humanoid-robotics`
repository and pins exact byte sizes and SHA-256 digests in
`project/data/anthro/anthro-model-pin.json` with zero host path leaks.

Usage:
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
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[1]
SOURCE_REPO_NAME = "-".join(("humanoid", "robotics"))
DEFAULT_SOURCE_DIR = REPO_ROOT.parent / SOURCE_REPO_NAME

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


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def is_hex(value: Any, length: int) -> bool:
    return isinstance(value, str) and bool(re.fullmatch(rf"[0-9a-f]{{{length}}}", value))


def render_json(payload: dict[str, Any]) -> str:
    return json.dumps(payload, indent=2, sort_keys=True, ensure_ascii=True) + "\n"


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
    if rel_label.endswith(".json"):
        parsed = json.loads(text)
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


def run_sync(source_dir: Path, ref: str = "HEAD", dest_root: Path | None = None) -> int:
    if not source_dir.is_dir():
        print(f"ERROR: source repository directory not found: {source_dir.name}", file=sys.stderr)
        return 1

    try:
        commit_sha = resolve_source_commit_sha(source_dir, ref)
    except (RuntimeError, ValueError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    dest = REPO_ROOT if dest_root is None else dest_root
    manifest_out = dest / MODEL_MANIFEST_REL
    staged: list[tuple[str, bytes, dict[str, Any]]] = []

    for dest_rel, src_rel in sorted(SYNC_FILES):
        try:
            raw = read_git_blob(source_dir, commit_sha, src_rel)
            validate_payload_hygiene(dest_rel, raw)
        except (RuntimeError, ValueError, ET.ParseError) as exc:
            print(f"ERROR: {exc}", file=sys.stderr)
            return 1
        meta = {
            "bytes": len(raw),
            "sha256": sha256_bytes(raw),
        }
        staged.append((dest_rel, raw, meta))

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
        return 1

    for dest_rel, raw, _meta in staged:
        write_bytes_atomic(dest / dest_rel, raw)
    write_bytes_atomic(manifest_out, pin_bytes)

    total_bytes = sum(len(raw) for _dest, raw, _meta in staged)
    print(
        f"SYNCED ({source_repo_label} @ {commit_sha[:12]}): {len(staged)} files "
        f"({total_bytes} bytes) + {MODEL_MANIFEST_REL}"
    )
    return 0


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
        pin = json.loads(pin_raw.decode("ascii"))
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
        help="Optional path to companion humanoid-robotics repository (default: ../humanoid-robotics).",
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
    if args.ref is not None:
        try:
            validate_git_ref(args.ref)
        except ValueError as exc:
            parser.error(str(exc))
    return args


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    explicit_source = args.source is not None
    source_dir = args.source.resolve() if explicit_source else DEFAULT_SOURCE_DIR
    if args.check:
        return run_check(source_dir, explicit_source=explicit_source, offline=args.offline, ref=args.ref)
    return run_sync(source_dir, ref=args.ref if args.ref is not None else "HEAD")


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
