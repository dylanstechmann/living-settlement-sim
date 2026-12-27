#!/usr/bin/env python3
"""Read-only sync & verification tool for vendored Anthro-01 showcase motion clips.

Pulls the compact floating-base `robots/anthro-01/showcase/motion-clips.json`
bundle from the companion `humanoid-robotics` repository -- either via an
isolated temporary bare git fetch (`--remote`, zero sibling directory access)
or a committed git ref in an explicit `--source` repo -- validates strict
schema, <= 256,000-byte budget, pure-ASCII, zero host paths, simulation-only
safety markers, and base64 int16 qpos/prop decoding, and writes additively to:
  - `project/data/anthro/showcase-clips.json`
  - `project/data/anthro/showcase-clips-pin.json`

Leaves `project/data/anthro/anthro-model-pin.json` (6 pinned model files) and
`project/data/anthro/motion-clips.json` (procedural AnthroRig clips) untouched.

Usage:
  python3 -B tools/sync_anthro_showcase.py --remote [--remote-url URL] [--ref REF] [--require-green-ci] [--keep-pin-on-skip]
  python3 -B tools/sync_anthro_showcase.py [--source PATH] [--ref REF]
  python3 -B tools/sync_anthro_showcase.py --check [--source PATH] [--ref REF]
  python3 -B tools/sync_anthro_showcase.py --check --offline
"""

from __future__ import annotations

import argparse
import base64
import math
import struct
import sys
import tempfile
from pathlib import Path
from typing import Any, Callable

REPO_ROOT = Path(__file__).resolve().parents[1]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from hub.json_guard import loads_bounded  # noqa: E402
from tools import sync_humanoid_model as shm  # noqa: E402

SOURCE_REPO_NAME = shm.SOURCE_REPO_NAME
DEFAULT_SOURCE_DIR = shm.DEFAULT_SOURCE_DIR
DEFAULT_REMOTE_URL = shm.DEFAULT_REMOTE_URL
ZERO_GIT_SHA = shm.ZERO_GIT_SHA

SHOWCASE_SRC_REL = "robots/anthro-01/showcase/motion-clips.json"
SHOWCASE_DEST_REL = "project/data/anthro/showcase-clips.json"
SHOWCASE_PIN_REL = "project/data/anthro/showcase-clips-pin.json"

SHOWCASE_PIN_SCHEMA = "living-settlement-sim/anthro-showcase-pin/1"
SHOWCASE_BUNDLE_SCHEMA = "humanoid-robotics/anthro-showcase-clips/1"
MAX_BUNDLE_BYTES = 256_000
ANTHRO_NQ = 129
MAX_QPOS_QUANT_ERR = 2.0e-4

CiCheckerFn = Callable[[str, str], tuple[bool, str]]


def _decode_i16_b64_checked(b64_text: Any, expected_count: int, scale: float, label: str) -> list[float]:
    if not isinstance(b64_text, str):
        raise ValueError(f"{label}: expected base64 string")
    if not (math.isfinite(scale) and scale > 0.0):
        raise ValueError(f"{label}: invalid scale {scale!r}")
    try:
        raw = base64.b64decode(b64_text.encode("ascii"), validate=True)
    except Exception as exc:
        raise ValueError(f"{label}: invalid base64 payload: {exc}") from exc
    expected_bytes = int(expected_count) * 2
    if len(raw) != expected_bytes:
        raise ValueError(f"{label}: byte length {len(raw)} != expected {expected_bytes}")
    ints = struct.unpack(f"<{int(expected_count)}h", raw)
    return [float(v) * float(scale) for v in ints]


def validate_showcase_bundle_bytes(raw: bytes, rel_label: str = SHOWCASE_DEST_REL) -> dict[str, Any]:
    """Fail-closed pure-stdlib validator for Anthro-01 showcase motion-clips.json."""
    if len(raw) == 0:
        raise ValueError(f"Empty showcase bundle: {rel_label}")
    if len(raw) > MAX_BUNDLE_BYTES:
        raise ValueError(
            f"{rel_label}: size {len(raw)} bytes exceeds strict <= {MAX_BUNDLE_BYTES} byte budget"
        )
    shm.validate_payload_hygiene(rel_label, raw)
    bundle = loads_bounded(raw.decode("ascii"))
    if not isinstance(bundle, dict):
        raise ValueError(f"{rel_label}: top-level JSON must be an object")

    if bundle.get("schema") != SHOWCASE_BUNDLE_SCHEMA:
        raise ValueError(
            f"{rel_label}: schema={bundle.get('schema')!r} != {SHOWCASE_BUNDLE_SCHEMA!r}"
        )
    if bundle.get("simulation_only") is not True:
        raise ValueError(f"{rel_label}: simulation_only must be True")
    for flag in (
        "physical_operation_authorized",
        "manufacturing_release",
        "protective_functions_qualified",
        "wood_used",
        "bioprinted_skin_used",
    ):
        if bundle.get(flag) is not False:
            raise ValueError(f"{rel_label}: {flag} must be False, got {bundle.get(flag)!r}")

    qpos_dim = bundle.get("qpos_dim")
    if isinstance(qpos_dim, bool) or qpos_dim != ANTHRO_NQ:
        raise ValueError(f"{rel_label}: qpos_dim must be {ANTHRO_NQ}, got {qpos_dim!r}")

    clips = bundle.get("clips")
    if not isinstance(clips, list) or not clips:
        raise ValueError(f"{rel_label}: clips must be a non-empty list")

    seen_ids: list[str] = []
    seen_set: set[str] = set()
    for idx, clip in enumerate(clips):
        if not isinstance(clip, dict):
            raise ValueError(f"{rel_label}: clip[{idx}] must be an object")
        cid = str(clip.get("clip_id", "")).strip()
        if not cid or cid in seen_set:
            raise ValueError(f"{rel_label}: empty or duplicate clip_id {cid!r}")
        seen_set.add(cid)
        seen_ids.append(cid)

        if clip.get("pelvis_weld_stand") is not False:
            raise ValueError(f"{rel_label}: clip {cid!r} must have pelvis_weld_stand=False")
        if not str(clip.get("venue_tag", "")).strip():
            raise ValueError(f"{rel_label}: clip {cid!r} missing venue_tag")
        if not str(clip.get("controller_type", "")).strip():
            raise ValueError(f"{rel_label}: clip {cid!r} missing controller_type")

        n_frames = clip.get("num_frames")
        c_nq = clip.get("qpos_dim")
        if isinstance(n_frames, bool) or not isinstance(n_frames, int) or n_frames < 2:
            raise ValueError(f"{rel_label}: clip {cid!r} invalid num_frames={n_frames!r}")
        if isinstance(c_nq, bool) or c_nq != ANTHRO_NQ:
            raise ValueError(f"{rel_label}: clip {cid!r} invalid qpos_dim={c_nq!r}")

        dur = float(clip.get("duration_s", 0.0))
        if not (math.isfinite(dur) and dur > 0.0):
            raise ValueError(f"{rel_label}: clip {cid!r} invalid duration_s={dur!r}")
        qerr = float(clip.get("max_qpos_quant_err", 1.0))
        if not (math.isfinite(qerr) and 0.0 <= qerr <= MAX_QPOS_QUANT_ERR):
            raise ValueError(
                f"{rel_label}: clip {cid!r} max_qpos_quant_err={qerr!r} exceeds {MAX_QPOS_QUANT_ERR}"
            )
        qscale = float(clip.get("qpos_scale", 0.0))
        qvals = _decode_i16_b64_checked(
            clip.get("qpos_i16_b64"),
            n_frames * ANTHRO_NQ,
            qscale,
            f"{rel_label}:{cid}:qpos",
        )
        if not all(math.isfinite(x) for x in qvals):
            raise ValueError(f"{rel_label}: clip {cid!r} has non-finite qpos")

        prop_names = clip.get("prop_names")
        if not isinstance(prop_names, list) or not all(isinstance(p, str) and p for p in prop_names):
            raise ValueError(f"{rel_label}: clip {cid!r} invalid prop_names")
        n_props = len(prop_names)
        if n_props > 0:
            pscale = float(clip.get("prop_pos_scale", 0.0))
            qtscale = float(clip.get("prop_quat_scale", 0.0))
            pvals = _decode_i16_b64_checked(
                clip.get("prop_pos_i16_b64"),
                n_frames * n_props * 3,
                pscale,
                f"{rel_label}:{cid}:prop_pos",
            )
            qtvals = _decode_i16_b64_checked(
                clip.get("prop_quat_i16_b64"),
                n_frames * n_props * 4,
                qtscale,
                f"{rel_label}:{cid}:prop_quat",
            )
            if not all(math.isfinite(x) for x in pvals):
                raise ValueError(f"{rel_label}: clip {cid!r} has non-finite prop positions")
            for k in range(0, len(qtvals), 4):
                qw, qx, qy, qz = qtvals[k : k + 4]
                qnorm = math.sqrt(qw * qw + qx * qx + qy * qy + qz * qz)
                if not (0.98 <= qnorm <= 1.02):
                    raise ValueError(
                        f"{rel_label}: clip {cid!r} prop quaternion norm {qnorm:.4f} outside [0.98, 1.02]"
                    )

    return {
        "bytes": len(raw),
        "clip_count": len(seen_ids),
        "clip_ids": seen_ids,
        "schema": SHOWCASE_BUNDLE_SCHEMA,
        "sha256": shm.sha256_bytes(raw),
    }


def _existing_showcase_pin_valid(dest: Path) -> str | None:
    pin_path = dest / SHOWCASE_PIN_REL
    if not pin_path.is_file():
        return None
    try:
        pin_raw = pin_path.read_bytes()
        shm.validate_payload_hygiene(SHOWCASE_PIN_REL, pin_raw)
        pin = loads_bounded(pin_raw.decode("ascii"))
    except Exception:
        return None
    if pin.get("schema") != SHOWCASE_PIN_SCHEMA or pin.get("source_repo") != SOURCE_REPO_NAME:
        return None
    commit_sha = pin.get("source_commit_sha")
    if not shm.is_hex(commit_sha, 40) or commit_sha == ZERO_GIT_SHA:
        return None
    if pin_raw != shm.render_json(pin).encode("ascii"):
        return None
    files_map = pin.get("files")
    if not isinstance(files_map, dict) or sorted(files_map.keys()) != [SHOWCASE_DEST_REL]:
        return None
    entry = files_map[SHOWCASE_DEST_REL]
    if not isinstance(entry, dict):
        return None
    p_bytes = entry.get("bytes")
    p_sha = entry.get("sha256")
    if isinstance(p_bytes, bool) or not isinstance(p_bytes, int) or p_bytes <= 0 or not shm.is_hex(p_sha, 64):
        return None
    dest_file = dest / SHOWCASE_DEST_REL
    if not dest_file.is_file():
        return None
    try:
        raw = dest_file.read_bytes()
        info = validate_showcase_bundle_bytes(raw, SHOWCASE_DEST_REL)
    except Exception:
        return None
    if info["bytes"] != p_bytes or info["sha256"] != p_sha:
        return None
    if pin.get("clip_ids") != info["clip_ids"] or pin.get("clip_count") != info["clip_count"]:
        return None
    return str(commit_sha)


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
    pin_out = dest / SHOWCASE_PIN_REL
    old_sha = _existing_showcase_pin_valid(dest)

    try:
        if remote:
            with tempfile.TemporaryDirectory(prefix="anthro-showcase-sync-") as tmp_bare:
                bare_dir = Path(tmp_bare)
                commit_sha = shm.fetch_remote_commit_into_bare(bare_dir, remote_url, ref, SOURCE_REPO_NAME)
                if require_green_ci:
                    if ci_checker is not None:
                        ci_ok, ci_detail = ci_checker(SOURCE_REPO_NAME, commit_sha)
                    else:
                        owner_repo = shm.parse_github_owner_repo(remote_url)
                        if owner_repo is None:
                            ci_ok, ci_detail = (
                                False,
                                "cannot resolve GitHub owner/repo from --remote-url for --require-green-ci",
                            )
                        else:
                            ci_ok, ci_detail = shm.check_github_commit_ci(owner_repo[0], owner_repo[1], commit_sha)
                    if not ci_ok:
                        raise RuntimeError(f"upstream CI check failed: {ci_detail}")
                raw = shm.read_git_blob(bare_dir, commit_sha, SHOWCASE_SRC_REL)
        else:
            if not source_dir.is_dir():
                raise RuntimeError(f"source repository directory not found: {source_dir.name}")
            commit_sha = shm.resolve_source_commit_sha(source_dir, ref)
            if require_green_ci:
                if ci_checker is not None:
                    ci_ok, ci_detail = ci_checker(SOURCE_REPO_NAME, commit_sha)
                else:
                    owner_repo = shm.parse_github_owner_repo(remote_url)
                    if owner_repo is None:
                        ci_ok, ci_detail = (
                            False,
                            "cannot resolve GitHub owner/repo for --require-green-ci",
                        )
                    else:
                        ci_ok, ci_detail = shm.check_github_commit_ci(owner_repo[0], owner_repo[1], commit_sha)
                if not ci_ok:
                    raise RuntimeError(f"upstream CI check failed: {ci_detail}")
            raw = shm.read_git_blob(source_dir, commit_sha, SHOWCASE_SRC_REL)

        info = validate_showcase_bundle_bytes(raw, SHOWCASE_DEST_REL)
    except (RuntimeError, ValueError) as exc:
        reason = str(exc)
        if keep_pin_on_skip and old_sha is not None:
            print(f"SKIPPED ({SOURCE_REPO_NAME} showcase): {reason} (kept existing pin {old_sha[:12]})")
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

    pin_payload: dict[str, Any] = {
        "bioprinted_skin_used": False,
        "bundle_schema": SHOWCASE_BUNDLE_SCHEMA,
        "clip_count": info["clip_count"],
        "clip_ids": info["clip_ids"],
        "files": {
            SHOWCASE_DEST_REL: {
                "bytes": info["bytes"],
                "sha256": info["sha256"],
            }
        },
        "manufacturing_release": False,
        "physical_operation_authorized": False,
        "protective_functions_qualified": False,
        "schema": SHOWCASE_PIN_SCHEMA,
        "simulation_only": True,
        "source_commit_sha": commit_sha,
        "source_path": SHOWCASE_SRC_REL,
        "source_repo": SOURCE_REPO_NAME,
        "wood_used": False,
    }
    if ref != "HEAD":
        pin_payload["source_ref"] = ref
    pin_bytes = shm.render_json(pin_payload).encode("ascii")
    try:
        shm.validate_payload_hygiene(SHOWCASE_PIN_REL, pin_bytes)
    except ValueError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1, {
            "current_commit_sha": None,
            "previous_commit_sha": old_sha,
            "reason": str(exc),
            "ref": ref,
            "status": "failed",
        }

    old_pin_raw = pin_out.read_bytes() if pin_out.is_file() else b""
    shm.write_bytes_atomic(dest / SHOWCASE_DEST_REL, raw)
    shm.write_bytes_atomic(pin_out, pin_bytes)

    print(
        f"SYNCED ({SOURCE_REPO_NAME} showcase @ {commit_sha[:12]}): "
        f"{info['clip_count']} clips ({info['bytes']} bytes) + {SHOWCASE_PIN_REL}"
    )
    status = "unchanged" if (old_sha == commit_sha and old_pin_raw == pin_bytes) else "advanced"
    return 0, {
        "clip_count": info["clip_count"],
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
    pin_path = dest / SHOWCASE_PIN_REL

    if not pin_path.is_file():
        print(f"FAIL: missing showcase pin file: {SHOWCASE_PIN_REL}", file=sys.stderr)
        return 1

    pin_raw = pin_path.read_bytes()
    try:
        shm.validate_payload_hygiene(SHOWCASE_PIN_REL, pin_raw)
        pin = loads_bounded(pin_raw.decode("ascii"))
    except Exception as exc:
        print(f"FAIL: invalid {SHOWCASE_PIN_REL}: {exc}", file=sys.stderr)
        return 1

    errors: list[str] = []
    if pin.get("schema") != SHOWCASE_PIN_SCHEMA:
        errors.append(f"{SHOWCASE_PIN_REL}: schema={pin.get('schema')!r} != {SHOWCASE_PIN_SCHEMA!r}")
    if pin.get("source_repo") != SOURCE_REPO_NAME:
        errors.append(f"{SHOWCASE_PIN_REL}: source_repo={pin.get('source_repo')!r} != {SOURCE_REPO_NAME!r}")
    if pin.get("simulation_only") is not True:
        errors.append(f"{SHOWCASE_PIN_REL}: simulation_only must be True")
    for flag in (
        "physical_operation_authorized",
        "manufacturing_release",
        "protective_functions_qualified",
        "wood_used",
        "bioprinted_skin_used",
    ):
        if pin.get(flag) is not False:
            errors.append(f"{SHOWCASE_PIN_REL}: {flag} must be False")

    commit_sha = pin.get("source_commit_sha")
    if not shm.is_hex(commit_sha, 40) or commit_sha == ZERO_GIT_SHA:
        errors.append(f"{SHOWCASE_PIN_REL}: invalid lowercase 40-hex source_commit_sha={commit_sha!r}")

    if pin_raw != shm.render_json(pin).encode("ascii"):
        errors.append(f"{SHOWCASE_PIN_REL}: non-canonical JSON formatting")

    files_map = pin.get("files")
    if not isinstance(files_map, dict) or sorted(files_map.keys()) != [SHOWCASE_DEST_REL]:
        errors.append(f"{SHOWCASE_PIN_REL}: files must pin exactly {[SHOWCASE_DEST_REL]}")
        files_map = {}

    dest_file = dest / SHOWCASE_DEST_REL
    if not dest_file.is_file():
        errors.append(f"Missing vendored showcase bundle: {SHOWCASE_DEST_REL}")
        raw = b""
        info: dict[str, Any] = {}
    else:
        raw = dest_file.read_bytes()
        try:
            info = validate_showcase_bundle_bytes(raw, SHOWCASE_DEST_REL)
        except Exception as exc:
            errors.append(str(exc))
            info = {}

    entry = files_map.get(SHOWCASE_DEST_REL)
    if isinstance(entry, dict) and info:
        if entry.get("bytes") != info["bytes"]:
            errors.append(f"{SHOWCASE_DEST_REL}: byte length {info['bytes']} != pin {entry.get('bytes')}")
        if entry.get("sha256") != info["sha256"]:
            errors.append(f"{SHOWCASE_DEST_REL}: sha256 {info['sha256']} != pin {entry.get('sha256')}")
        if pin.get("clip_count") != info["clip_count"]:
            errors.append(f"{SHOWCASE_PIN_REL}: clip_count mismatch")
        if pin.get("clip_ids") != info["clip_ids"]:
            errors.append(f"{SHOWCASE_PIN_REL}: clip_ids mismatch")

    check_source = False
    if not offline:
        if explicit_source or ref is not None:
            check_source = True
        elif source_dir.is_dir():
            check_source = True

    if check_source and not errors:
        try:
            target_ref = ref if ref is not None else str(commit_sha)
            resolved_sha = shm.resolve_source_commit_sha(source_dir, target_ref)
            if ref is not None and resolved_sha != commit_sha:
                errors.append(
                    f"{SHOWCASE_PIN_REL}: pinned commit {str(commit_sha)[:12]} != {ref} ({resolved_sha[:12]})"
                )
            elif not shm.commit_exists_in_repo(source_dir, str(commit_sha)):
                errors.append(
                    f"{SHOWCASE_PIN_REL}: pinned commit {str(commit_sha)[:12]} not found in {source_dir.name}"
                )
            else:
                src_raw = shm.read_git_blob(source_dir, resolved_sha, SHOWCASE_SRC_REL)
                if src_raw != raw:
                    errors.append(
                        f"{SHOWCASE_DEST_REL}: vendored bytes drift from {source_dir.name}@{resolved_sha[:12]}"
                    )
        except Exception as exc:
            errors.append(str(exc))

    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1

    print(
        f"OK: {SHOWCASE_DEST_REL} ({info['clip_count']} clips, {info['bytes']} bytes, "
        f"pin {str(commit_sha)[:12]}) verified cleanly"
    )
    return 0


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Sync or verify vendored Anthro-01 showcase motion clips from humanoid-robotics."
    )
    parser.add_argument("--source", type=Path, default=None, help="Explicit local source repo path (tests only).")
    parser.add_argument("--ref", type=str, default=None, help="Git ref/tag/commit in humanoid-robotics.")
    parser.add_argument(
        "--remote",
        action="store_true",
        default=False,
        help="Fetch committed showcase bundle via isolated temporary bare git cache (zero sibling access).",
    )
    parser.add_argument(
        "--remote-url",
        type=str,
        default=DEFAULT_REMOTE_URL,
        help=f"Remote URL or bare path when --remote is used (default: {DEFAULT_REMOTE_URL}).",
    )
    parser.add_argument(
        "--require-green-ci",
        action="store_true",
        default=False,
        help="Require upstream GitHub check-runs green before advancing pin.",
    )
    parser.add_argument(
        "--keep-pin-on-skip",
        action="store_true",
        default=False,
        help="Retain existing verified pin and exit 0 if remote fetch/CI/validation fails.",
    )
    parser.add_argument("--check", action="store_true", default=False, help="Verify vendored bundle & pin.")
    parser.add_argument("--offline", action="store_true", default=False, help="Offline check without sibling/network.")
    args = parser.parse_args(argv)
    if args.offline and not args.check:
        parser.error("--offline can only be used with --check")
    if args.offline and args.ref is not None:
        parser.error("--ref cannot be combined with --offline")
    if args.remote and args.check:
        parser.error("--remote cannot be combined with --check")
    if args.remote and args.source is not None:
        parser.error("--remote cannot be combined with --source")
    try:
        if args.ref is not None:
            shm.validate_git_ref(args.ref)
        if args.remote:
            shm.validate_remote_url(args.remote_url)
    except ValueError as exc:
        parser.error(str(exc))
    return args


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    source_dir = DEFAULT_SOURCE_DIR if args.source is None else args.source
    if args.check:
        return run_check(
            source_dir=source_dir,
            explicit_source=args.source is not None,
            offline=args.offline,
            ref=args.ref,
        )
    return run_sync(
        source_dir=source_dir,
        ref=(args.ref if args.ref is not None else ("main" if args.remote else "HEAD")),
        remote=args.remote,
        remote_url=args.remote_url,
        require_green_ci=args.require_green_ci,
        keep_pin_on_skip=args.keep_pin_on_skip,
    )


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
