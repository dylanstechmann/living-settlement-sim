"""Read-only live feed adapters reading structured data from repo worktrees."""

from __future__ import annotations

import hashlib
import json
import math
import os
import re
import stat
import threading
from datetime import date, datetime, timezone
from pathlib import Path
from typing import Any

from hub.json_guard import JsonDepthError, loads_bounded
from hub.registry import RepoEntry

ANTHRO_POLICY_SCHEMA = "humanoid-robotics/anthro-policy/1"
ANTHRO_POLICY_OBS_DIM = 1515
ANTHRO_POLICY_ACTION_DIM = 416
ANTHRO_POLICY_MIN_TRAINED_STEPS = 100000
MAX_ANTHRO_POLICY_BYTES = 16 * 1024 * 1024  # 16 MiB
MAX_FEED_JSON_BYTES = 4 * 1024 * 1024  # 4 MiB cap for regular domain feed JSON/XML files
MAX_FEED_META_BYTES = 512 * 1024  # 512 KiB cap for recent run/session/pin metadata files
MAX_FEED_META_SCAN_CANDIDATES = 256
MAX_DISCOVERED_ANTHRO_POLICIES = 32
MAX_ANTHRO_SCAN_CANDIDATES = 256
MAX_RL_RUNS_DEPTH = 3
MAX_POLICY_META_CACHE_ENTRIES = 256

_POLICY_META_CACHE_LOCK = threading.Lock()
_POLICY_META_CACHE: dict[tuple[str, int, int, int, int], dict[str, Any] | None] = {}
_FEED_POLICY_SUMMARY_CACHE_LOCK = threading.Lock()
_FEED_POLICY_SUMMARY_CACHE: dict[
    tuple[str, int, int, int, int],
    tuple[str | None, dict[str, Any] | None, bool, str | None],
] = {}

ANTHRO_POLICY_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$", re.ASCII)
SHA256_HEX_RE = re.compile(r"^[0-9a-fA-F]{64}$", re.ASCII)
FORBIDDEN_POLICY_IDS = frozenset({"__proto__", "constructor", "prototype"})
VALID_POLICY_ACTIVATIONS = frozenset({"tanh", "relu", "linear"})
GENERIC_POLICY_STEMS = frozenset({"policy", "exported_policy", "latest", "best", "checkpoint", "model"})


def _is_strict_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def _require_nonneg_int(value: Any, label: str) -> int:
    if not _is_strict_int(value) or value < 0:
        raise ValueError(f"{label} must be a non-negative integer")
    return value


def _require_finite_float(value: Any, label: str) -> float:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise ValueError(f"{label} must be a finite number")
    fval = float(value)
    if not math.isfinite(fval):
        raise ValueError(f"{label} must be finite")
    return fval


_FINITE_DECIMAL_STR_RE = re.compile(r"^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$", re.ASCII)


def _require_finite_decimal_float(value: Any, label: str) -> float:
    """Parse a finite JSON number or strict ASCII numeric string (rejecting bool/NaN/Inf)."""
    if isinstance(value, str):
        cleaned = value.strip()
        if not cleaned or len(cleaned) > 64 or _FINITE_DECIMAL_STR_RE.fullmatch(cleaned) is None:
            raise ValueError(f"{label} must be a finite number")
        fval = float(cleaned)
        if not math.isfinite(fval):
            raise ValueError(f"{label} must be finite")
        return fval
    return _require_finite_float(value, label)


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


def _is_printable_ascii(text: str) -> bool:
    return all(32 <= ord(ch) <= 126 for ch in text)


def is_valid_anthro_policy_id(policy_id: str) -> bool:
    """Validate an Anthro policy ID against ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ with zero traversal or prototype keys."""
    if not isinstance(policy_id, str) or not policy_id:
        return False
    if ".." in policy_id or "/" in policy_id or "\\" in policy_id:
        return False
    if policy_id.lower() in FORBIDDEN_POLICY_IDS:
        return False
    return ANTHRO_POLICY_ID_RE.fullmatch(policy_id) is not None


def _sanitize_policy_id_token(raw: str) -> str:
    cleaned = re.sub(r"[^A-Za-z0-9._-]+", "_", raw)
    cleaned = re.sub(r"\.{2,}", ".", cleaned)
    cleaned = cleaned.strip("._-")
    if not cleaned:
        return ""
    if not cleaned[0].isalnum():
        cleaned = "p_" + cleaned
    cleaned = cleaned[:64]
    if not is_valid_anthro_policy_id(cleaned):
        return ""
    return cleaned


def _read_regular_file_bounded(path: Path, root_real: Path, max_bytes: int) -> tuple[bytes, os.stat_result] | None:
    """Safely read a regular file strictly inside `root_real` without following symlinks."""
    try:
        st_l = os.lstat(path)
    except OSError:
        return None
    if stat.S_ISLNK(st_l.st_mode):
        return None
    try:
        resolved = path.resolve(strict=True)
    except (RuntimeError, OSError):
        return None
    if not resolved.is_relative_to(root_real):
        return None
    rel_parts = resolved.relative_to(root_real).parts
    if any(seg.lower() == ".git" for seg in rel_parts):
        return None

    nofollow = getattr(os, "O_NOFOLLOW", 0)
    nonblock = getattr(os, "O_NONBLOCK", 0)
    try:
        if os.name != "nt":
            fd = os.open(str(resolved), os.O_RDONLY | nofollow | nonblock)
            try:
                st = os.fstat(fd)
                if not stat.S_ISREG(st.st_mode):
                    return None
                if st.st_size <= 0 or st.st_size > max_bytes:
                    return None
                with os.fdopen(fd, "rb") as fh:
                    fd = -1
                    raw = fh.read(max_bytes + 1)
            finally:
                if fd >= 0:
                    os.close(fd)
        else:
            st = resolved.stat()
            if not stat.S_ISREG(st.st_mode):
                return None
            if st.st_size <= 0 or st.st_size > max_bytes:
                return None
            with resolved.open("rb") as fh:
                raw = fh.read(max_bytes + 1)
    except OSError:
        return None

    if not raw or len(raw) > max_bytes:
        return None
    return raw, st


def _has_forbidden_policy_key_recursive(root_obj: Any) -> bool:
    """Iteratively inspect all nested dicts/lists for prototype-polluting keys."""
    stack: list[Any] = [root_obj]
    while stack:
        cur = stack.pop()
        if isinstance(cur, dict):
            for k, v in cur.items():
                if isinstance(k, str) and k.lower() in FORBIDDEN_POLICY_IDS:
                    return True
                if isinstance(v, (dict, list)):
                    stack.append(v)
        elif isinstance(cur, list):
            for item in cur:
                if isinstance(item, (dict, list)):
                    stack.append(item)
    return False


def _get_cached_policy_meta(
    file_real: Path,
    st_mtime_ns: int,
    st_size: int,
    *,
    st_dev: int = 0,
    st_ino: int = 0,
) -> tuple[bool, dict[str, Any] | None]:
    cache_key = (str(file_real), int(st_dev), int(st_ino), int(st_mtime_ns), int(st_size))
    with _POLICY_META_CACHE_LOCK:
        if cache_key in _POLICY_META_CACHE:
            val = _POLICY_META_CACHE[cache_key]
            return True, (dict(val) if val is not None else None)
    return False, None


def _put_cached_policy_meta(
    file_real: Path,
    st_mtime_ns: int,
    st_size: int,
    meta: dict[str, Any] | None,
    *,
    st_dev: int = 0,
    st_ino: int = 0,
) -> None:
    cache_key = (str(file_real), int(st_dev), int(st_ino), int(st_mtime_ns), int(st_size))
    with _POLICY_META_CACHE_LOCK:
        if len(_POLICY_META_CACHE) >= MAX_POLICY_META_CACHE_ENTRIES and cache_key not in _POLICY_META_CACHE:
            oldest_key = next(iter(_POLICY_META_CACHE))
            _POLICY_META_CACHE.pop(oldest_key, None)
        _POLICY_META_CACHE[cache_key] = dict(meta) if meta is not None else None


def _get_cached_feed_policy_summary(
    file_real: Path,
    st_mtime_ns: int,
    st_size: int,
    *,
    st_dev: int = 0,
    st_ino: int = 0,
) -> tuple[bool, tuple[str | None, dict[str, Any] | None, bool, str | None]]:
    cache_key = (str(file_real), int(st_dev), int(st_ino), int(st_mtime_ns), int(st_size))
    with _FEED_POLICY_SUMMARY_CACHE_LOCK:
        if cache_key in _FEED_POLICY_SUMMARY_CACHE:
            psha, item, is_parity, perr = _FEED_POLICY_SUMMARY_CACHE[cache_key]
            return True, (psha, (dict(item) if item is not None else None), is_parity, perr)
    return False, (None, None, False, None)


def _put_cached_feed_policy_summary(
    file_real: Path,
    st_mtime_ns: int,
    st_size: int,
    entry: tuple[str | None, dict[str, Any] | None, bool, str | None],
    *,
    st_dev: int = 0,
    st_ino: int = 0,
) -> None:
    cache_key = (str(file_real), int(st_dev), int(st_ino), int(st_mtime_ns), int(st_size))
    psha, item, is_parity, perr = entry
    with _FEED_POLICY_SUMMARY_CACHE_LOCK:
        if (
            len(_FEED_POLICY_SUMMARY_CACHE) >= MAX_POLICY_META_CACHE_ENTRIES
            and cache_key not in _FEED_POLICY_SUMMARY_CACHE
        ):
            oldest_key = next(iter(_FEED_POLICY_SUMMARY_CACHE))
            _FEED_POLICY_SUMMARY_CACHE.pop(oldest_key, None)
        _FEED_POLICY_SUMMARY_CACHE[cache_key] = (
            psha,
            (dict(item) if item is not None else None),
            is_parity,
            perr,
        )


def validate_anthro_policy_bytes(raw: bytes) -> dict[str, Any] | None:
    """Validate raw policy JSON bytes fail-closed; return normalized metadata dict or None."""
    if not raw or len(raw) > MAX_ANTHRO_POLICY_BYTES:
        return None
    try:
        doc = loads_bounded(raw.decode("utf-8"))
    except (UnicodeDecodeError, ValueError, RecursionError):
        return None
    if not isinstance(doc, dict):
        return None
    if _has_forbidden_policy_key_recursive(doc):
        return None

    if doc.get("schema") != ANTHRO_POLICY_SCHEMA:
        return None

    robot_id = doc.get("robot_id")
    if robot_id is not None and robot_id != "":
        if not isinstance(robot_id, str) or robot_id.strip() != "anthro-01":
            return None

    if not _is_strict_int(doc.get("obs_dim")) or int(doc["obs_dim"]) != ANTHRO_POLICY_OBS_DIM:
        return None
    if not _is_strict_int(doc.get("action_dim")) or int(doc["action_dim"]) != ANTHRO_POLICY_ACTION_DIM:
        return None

    layers = doc.get("layers")
    if not isinstance(layers, list) or not (1 <= len(layers) <= 32):
        return None
    expected_in = ANTHRO_POLICY_OBS_DIM
    for layer in layers:
        if not isinstance(layer, dict):
            return None
        if any(k in layer for k in FORBIDDEN_POLICY_IDS):
            return None
        in_dim = layer.get("in_dim")
        out_dim = layer.get("out_dim")
        if not _is_strict_int(in_dim) or not _is_strict_int(out_dim):
            return None
        if in_dim != expected_in or in_dim <= 0 or out_dim <= 0 or out_dim > 16384:
            return None
        act = layer.get("activation")
        if not isinstance(act, str) or act.strip().lower() not in VALID_POLICY_ACTIVATIONS:
            return None
        w_b64 = layer.get("weight_f32_b64")
        b_b64 = layer.get("bias_f32_b64")
        if not isinstance(w_b64, str) or not w_b64.strip():
            return None
        if not isinstance(b_b64, str) or not b_b64.strip():
            return None
        expected_in = out_dim
    if expected_in != ANTHRO_POLICY_ACTION_DIM:
        return None

    raw_quality = doc.get("quality")
    if not isinstance(raw_quality, str):
        return None
    quality = raw_quality.strip()
    if not quality or len(quality) > 64 or not _is_printable_ascii(quality):
        return None

    raw_steps = doc.get("training_steps")
    if not _is_strict_int(raw_steps) or int(raw_steps) < 0:
        return None
    training_steps = int(raw_steps)

    task = "stand_balance"
    raw_task = doc.get("task")
    if raw_task is not None:
        if not isinstance(raw_task, str):
            return None
        clean_task = raw_task.strip()
        if clean_task:
            if len(clean_task) > 64 or not _is_printable_ascii(clean_task):
                return None
            task = clean_task

    physics_sha = ""
    raw_sha = doc.get("physics_xml_sha256")
    if raw_sha is not None and raw_sha != "":
        if not isinstance(raw_sha, str) or SHA256_HEX_RE.fullmatch(raw_sha.strip()) is None:
            return None
        physics_sha = raw_sha.strip().lower()

    q_low = quality.lower()
    is_untrained = ("untrained" in q_low) or ("smoke" in q_low) or (training_steps < ANTHRO_POLICY_MIN_TRAINED_STEPS)

    return {
        "quality": quality,
        "training_steps": training_steps,
        "task": task,
        "is_untrained": is_untrained,
        "physics_xml_sha256": physics_sha,
    }


def _collect_json_candidates(root_real: Path) -> list[tuple[Path, str]]:
    """Collect candidate policy JSON files strictly inside robots/anthro-01/policies/ and rl/runs/ (depth <= 3)."""
    candidates: list[tuple[Path, str]] = []

    # 1. robots/anthro-01/policies/*.json
    policies_dir = root_real / "robots" / "anthro-01" / "policies"
    try:
        if policies_dir.exists() and not policies_dir.is_symlink():
            pdir_real = policies_dir.resolve(strict=True)
            if pdir_real.is_relative_to(root_real) and pdir_real.is_dir():
                for child in sorted(pdir_real.iterdir(), key=lambda p: p.name):
                    if child.is_symlink() or child.suffix.lower() != ".json":
                        continue
                    try:
                        creal = child.resolve(strict=True)
                    except (RuntimeError, OSError):
                        continue
                    if not creal.is_relative_to(pdir_real) or not creal.is_relative_to(root_real) or not creal.is_file():
                        continue
                    rel = creal.relative_to(root_real).as_posix()
                    candidates.append((creal, rel))
    except (RuntimeError, OSError):
        pass

    # 2. rl/runs/**/*.json up to depth 3 inside rl/runs
    runs_dir = root_real / "rl" / "runs"
    try:
        if runs_dir.exists() and not runs_dir.is_symlink():
            runs_real = runs_dir.resolve(strict=True)
            if runs_real.is_relative_to(root_real) and runs_real.is_dir():
                visited_dirs: set[tuple[int, int]] = set()

                def _walk(cur_dir: Path, depth: int) -> None:
                    if len(candidates) >= MAX_ANTHRO_SCAN_CANDIDATES:
                        return
                    try:
                        st = cur_dir.stat()
                    except OSError:
                        return
                    key = (st.st_dev, st.st_ino)
                    if key in visited_dirs:
                        return
                    visited_dirs.add(key)

                    try:
                        children = sorted(cur_dir.iterdir(), key=lambda p: p.name)
                    except OSError:
                        return

                    for child in children:
                        if len(candidates) >= MAX_ANTHRO_SCAN_CANDIDATES:
                            return
                        if child.is_symlink() or child.name.lower() == ".git" or child.name.startswith("."):
                            continue
                        try:
                            creal = child.resolve(strict=True)
                        except (RuntimeError, OSError):
                            continue
                        if not creal.is_relative_to(runs_real) or not creal.is_relative_to(root_real):
                            continue
                        if creal.is_dir():
                            if depth < MAX_RL_RUNS_DEPTH:
                                _walk(creal, depth + 1)
                        elif creal.is_file() and child.suffix.lower() == ".json":
                            rel = creal.relative_to(root_real).as_posix()
                            candidates.append((creal, rel))

                _walk(runs_real, 0)
    except (RuntimeError, OSError):
        pass

    return candidates


def _derive_unique_policy_id(relpath: str, file_real: Path, seen_policy_ids: set[str]) -> str:
    """Derive a clean, deterministic policy_id including rl/runs path segments and hash disambiguation on collision."""
    stem = file_real.stem
    if relpath.startswith("rl/runs/"):
        sub_rel = relpath[len("rl/runs/") :]
        if sub_rel.lower().endswith(".json"):
            sub_rel = sub_rel[:-5]
        parts = [p for p in sub_rel.split("/") if p]
        raw_token = "_".join(parts) if parts else stem
        candidate_id = _sanitize_policy_id_token(raw_token)
    else:
        candidate_id = _sanitize_policy_id_token(stem)

    if candidate_id and candidate_id not in seen_policy_ids:
        return candidate_id

    rel_hash = hashlib.sha256(relpath.encode("utf-8")).hexdigest()[:8]
    base = candidate_id or _sanitize_policy_id_token(stem) or "policy"
    suffix = f"_{rel_hash}"
    disambig = _sanitize_policy_id_token(f"{base[: 64 - len(suffix)]}{suffix}")
    if disambig and disambig not in seen_policy_ids:
        return disambig

    for seq in range(1, 100):
        seq_suffix = f"_{rel_hash[:5]}_{seq}"
        fallback = _sanitize_policy_id_token(f"{base[: 64 - len(seq_suffix)]}{seq_suffix}")
        if fallback and fallback not in seen_policy_ids:
            return fallback
    return ""


def discover_anthro_policies(roots: list[Path]) -> list[tuple[dict[str, Any], Path, Path]]:
    """Scan ordered humanoid-robotics roots read-only with stat-keyed metadata caching."""
    discovered: list[tuple[dict[str, Any], Path, Path]] = []
    seen_relpaths: set[str] = set()
    seen_policy_ids: set[str] = set()
    scanned = 0

    for raw_root in roots:
        if raw_root is None or not raw_root.is_dir():
            continue
        try:
            root_real = raw_root.resolve(strict=True)
        except (RuntimeError, OSError):
            continue

        for file_real, relpath in _collect_json_candidates(root_real):
            if len(discovered) >= MAX_DISCOVERED_ANTHRO_POLICIES:
                break
            if scanned >= MAX_ANTHRO_SCAN_CANDIDATES:
                break
            if relpath in seen_relpaths:
                continue
            scanned += 1

            try:
                st = os.lstat(file_real)
            except OSError:
                continue
            if not stat.S_ISREG(st.st_mode) or st.st_size <= 0 or st.st_size > MAX_ANTHRO_POLICY_BYTES:
                continue

            cache_hit, meta = _get_cached_policy_meta(
                file_real, st.st_mtime_ns, st.st_size, st_dev=st.st_dev, st_ino=st.st_ino
            )
            byte_len = int(st.st_size)
            if not cache_hit:
                read_res = _read_regular_file_bounded(file_real, root_real, MAX_ANTHRO_POLICY_BYTES)
                if read_res is None:
                    continue
                raw_bytes, st = read_res
                byte_len = len(raw_bytes)
                meta = validate_anthro_policy_bytes(raw_bytes)
                _put_cached_policy_meta(
                    file_real, st.st_mtime_ns, st.st_size, meta, st_dev=st.st_dev, st_ino=st.st_ino
                )

            if meta is None:
                continue

            candidate_id = _derive_unique_policy_id(relpath, file_real, seen_policy_ids)
            if not candidate_id or candidate_id in seen_policy_ids:
                continue

            seen_relpaths.add(relpath)
            seen_policy_ids.add(candidate_id)

            mtime_utc = datetime.fromtimestamp(st.st_mtime, tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
            summary = {
                "policy_id": candidate_id,
                "filename": file_real.name,
                "quality": meta["quality"],
                "training_steps": meta["training_steps"],
                "task": meta["task"],
                "is_untrained": meta["is_untrained"],
                "physics_xml_sha256": meta["physics_xml_sha256"],
                "source_relpath": relpath,
                "bytes": byte_len,
                "mtime_utc": mtime_utc,
            }
            discovered.append((summary, file_real, root_real))

        if len(discovered) >= MAX_DISCOVERED_ANTHRO_POLICIES:
            break

    return discovered


def _is_reserved_intake_filename(filename: str) -> bool:
    low = filename.strip().lower()
    if not low:
        return True
    if low == "readme.md" or low.startswith("schema.") or low.startswith("schema_") or low.startswith("example_"):
        return True
    return False


def count_repo_promotions(worktree_path: Path | None) -> int:
    """Count real promoted .json contributions strictly inside <worktree>/experiments/settlement_runs/."""
    if worktree_path is None or not worktree_path.is_dir():
        return 0
    try:
        wt_real = worktree_path.resolve(strict=True)
        runs_dir = wt_real / "experiments" / "settlement_runs"
        if not runs_dir.exists() or runs_dir.is_symlink():
            return 0
        runs_real = runs_dir.resolve(strict=True)
        if not runs_real.is_relative_to(wt_real) or not runs_real.is_dir():
            return 0
        count = 0
        for child in runs_real.iterdir():
            if child.is_symlink() or child.suffix.lower() != ".json":
                continue
            if _is_reserved_intake_filename(child.name):
                continue
            try:
                creal = child.resolve(strict=True)
            except (RuntimeError, OSError):
                continue
            if creal.is_relative_to(runs_real) and creal.is_file():
                count += 1
        return count
    except (RuntimeError, OSError):
        return 0


def count_repo_telemetry_artifacts(worktree_path: Path | None) -> int:
    """Count regular .json/.md telemetry files strictly inside <worktree>/experiments/settlement_artifacts/."""
    if worktree_path is None or not worktree_path.is_dir():
        return 0
    try:
        wt_real = worktree_path.resolve(strict=True)
        art_dir = wt_real / "experiments" / "settlement_artifacts"
        if not art_dir.exists() or art_dir.is_symlink():
            return 0
        art_real = art_dir.resolve(strict=True)
        if not art_real.is_relative_to(wt_real) or not art_real.is_dir():
            return 0
        count = 0
        for child in art_real.iterdir():
            if child.is_symlink():
                continue
            if child.suffix.lower() not in (".json", ".md"):
                continue
            try:
                creal = child.resolve(strict=True)
            except (RuntimeError, OSError):
                continue
            if creal.is_relative_to(art_real) and creal.is_file():
                count += 1
        return count
    except (RuntimeError, OSError):
        return 0


def has_repo_intake_contract(worktree_path: Path | None) -> bool:
    """Return True when experiments/settlement_runs/schema.contribution-v1.json exists strictly inside worktree."""
    if worktree_path is None or not worktree_path.is_dir():
        return False
    try:
        wt_real = worktree_path.resolve(strict=True)
        schema_path = wt_real / "experiments" / "settlement_runs" / "schema.contribution-v1.json"
        if schema_path.is_symlink() or not schema_path.exists():
            return False
        sreal = schema_path.resolve(strict=True)
        return sreal.is_relative_to(wt_real) and sreal.is_file()
    except (RuntimeError, OSError):
        return False


def count_repo_artifacts(worktree_path: Path | None) -> int:
    """Count telemetry artifacts (settlement_artifacts/) plus real promoted contributions (settlement_runs/)."""
    return count_repo_telemetry_artifacts(worktree_path) + count_repo_promotions(worktree_path)


def _sha256_bytes(raw: bytes) -> str:
    return hashlib.sha256(raw).hexdigest()


def _read_json_file_stat(
    worktree: Path,
    rel_path: str,
    *,
    max_bytes: int = MAX_FEED_JSON_BYTES,
) -> tuple[dict[str, Any] | None, str | None, os.stat_result | None, str | None]:
    """Read a bounded regular JSON object strictly inside `worktree`, returning (data, sha256, fstat, error)."""
    try:
        root_real = worktree.resolve(strict=True)
    except (RuntimeError, OSError):
        return None, None, None, f"unreadable worktree for {rel_path}"

    candidate = root_real / rel_path
    try:
        lexical_resolved = candidate.resolve()
    except (RuntimeError, OSError):
        return None, None, None, f"unreadable file: {rel_path}"
    if not lexical_resolved.is_relative_to(root_real):
        return None, None, None, f"path escapes worktree: {rel_path}"
    if any(seg.lower() == ".git" for seg in lexical_resolved.relative_to(root_real).parts):
        return None, None, None, f"path escapes worktree: {rel_path}"

    try:
        st_l = os.lstat(candidate)
    except FileNotFoundError:
        return None, None, None, f"missing file: {rel_path}"
    except OSError:
        return None, None, None, f"unreadable file: {rel_path}"

    if stat.S_ISLNK(st_l.st_mode):
        return None, None, None, f"symlink not allowed: {rel_path}"

    try:
        target = candidate.resolve(strict=True)
    except FileNotFoundError:
        return None, None, None, f"missing file: {rel_path}"
    except (RuntimeError, OSError):
        return None, None, None, f"unreadable file: {rel_path}"

    if not target.is_relative_to(root_real):
        return None, None, None, f"path escapes worktree: {rel_path}"
    if any(seg.lower() == ".git" for seg in target.relative_to(root_real).parts):
        return None, None, None, f"path escapes worktree: {rel_path}"

    nofollow = getattr(os, "O_NOFOLLOW", 0)
    nonblock = getattr(os, "O_NONBLOCK", 0)
    st: os.stat_result | None = None
    try:
        if os.name != "nt":
            fd = os.open(str(target), os.O_RDONLY | nofollow | nonblock)
            try:
                st = os.fstat(fd)
                if not stat.S_ISREG(st.st_mode):
                    return None, None, None, f"not a regular file: {rel_path}"
                if st.st_size > max_bytes:
                    return None, None, st, f"file exceeds size limit ({max_bytes} bytes): {rel_path}"
                if st.st_size <= 0:
                    return None, None, st, f"empty JSON file: {rel_path}"
                with os.fdopen(fd, "rb") as fh:
                    fd = -1
                    raw = fh.read(max_bytes + 1)
            finally:
                if fd >= 0:
                    os.close(fd)
        else:
            st = target.stat()
            if not stat.S_ISREG(st.st_mode):
                return None, None, None, f"not a regular file: {rel_path}"
            if st.st_size > max_bytes:
                return None, None, st, f"file exceeds size limit ({max_bytes} bytes): {rel_path}"
            if st.st_size <= 0:
                return None, None, st, f"empty JSON file: {rel_path}"
            with target.open("rb") as fh:
                raw = fh.read(max_bytes + 1)
    except OSError:
        return None, None, None, f"unreadable file: {rel_path}"

    if not raw:
        return None, None, st, f"empty JSON file: {rel_path}"
    if len(raw) > max_bytes:
        return None, None, st, f"file exceeds size limit ({max_bytes} bytes): {rel_path}"

    try:
        data = loads_bounded(raw.decode("utf-8"))
    except JsonDepthError as exc:
        return None, None, st, f"unreadable JSON in {rel_path}: {exc}"
    except (UnicodeDecodeError, json.JSONDecodeError, ValueError, RecursionError):
        return None, None, st, f"invalid JSON in {rel_path}"

    if not isinstance(data, dict):
        return None, None, st, f"expected JSON object in {rel_path}"
    return data, _sha256_bytes(raw), st, None


def _read_json_file(
    worktree: Path,
    rel_path: str,
    *,
    max_bytes: int = MAX_FEED_JSON_BYTES,
) -> tuple[dict[str, Any] | None, str | None, str | None]:
    """Read a bounded regular JSON object strictly inside `worktree`, returning (data, sha256, error)."""
    data, sha, _st, err = _read_json_file_stat(worktree, rel_path, max_bytes=max_bytes)
    return data, sha, err


def _read_recent_runs(worktree: Path, *, limit: int = 20) -> list[dict[str, Any]]:
    try:
        worktree_real = worktree.resolve(strict=True)
    except (RuntimeError, OSError):
        return []
    runs_dir = worktree_real / "settlement-sim" / "runs"
    if runs_dir.is_symlink():
        return []
    try:
        runs_real = runs_dir.resolve(strict=True)
    except (RuntimeError, OSError):
        return []
    if not runs_real.is_relative_to(worktree_real) or not runs_real.is_dir():
        return []
    try:
        children = sorted(runs_real.iterdir(), key=lambda p: p.name, reverse=True)
    except OSError:
        return []

    entries: list[dict[str, Any]] = []
    for child in children[:MAX_FEED_META_SCAN_CANDIDATES]:
        if child.is_symlink():
            continue
        try:
            child_real = child.resolve(strict=True)
        except (RuntimeError, OSError):
            continue
        if not child_real.is_relative_to(worktree_real) or not child_real.is_dir():
            continue
        meta_path = child_real / "meta.json"
        if meta_path.is_symlink():
            continue
        read_res = _read_regular_file_bounded(meta_path, worktree_real, MAX_FEED_META_BYTES)
        if read_res is None:
            continue
        raw_bytes, _st = read_res
        try:
            meta = loads_bounded(raw_bytes.decode("utf-8"))
        except (UnicodeDecodeError, ValueError, RecursionError):
            continue
        if isinstance(meta, dict):
            entries.append(
                {
                    "run_id": meta.get("run_id", child.name),
                    "action_id": meta.get("action_id", ""),
                    "status": meta.get("status", ""),
                    "exit_code": meta.get("exit_code"),
                    "started_at": meta.get("started_at", ""),
                    "finished_at": meta.get("finished_at", ""),
                    "duration_ms": meta.get("duration_ms", 0),
                    "artifact_rel_path": f"settlement-sim/runs/{child.name}",
                }
            )
        if len(entries) >= limit:
            break
    return entries


def _read_recent_sessions(worktree: Path, *, limit: int = 20) -> list[dict[str, Any]]:
    try:
        worktree_real = worktree.resolve(strict=True)
    except (RuntimeError, OSError):
        return []
    sessions_dir = worktree_real / "settlement-sim" / "sessions"
    if sessions_dir.is_symlink():
        return []
    try:
        sessions_real = sessions_dir.resolve(strict=True)
    except (RuntimeError, OSError):
        return []
    if not sessions_real.is_relative_to(worktree_real) or not sessions_real.is_dir():
        return []
    try:
        children = sorted(sessions_real.iterdir(), key=lambda p: p.name, reverse=True)
    except OSError:
        return []

    entries: list[dict[str, Any]] = []
    for child in children[:MAX_FEED_META_SCAN_CANDIDATES]:
        if child.is_symlink() or child.suffix != ".json":
            continue
        read_res = _read_regular_file_bounded(child, worktree_real, MAX_FEED_META_BYTES)
        if read_res is None:
            continue
        raw_bytes, _st = read_res
        try:
            payload = loads_bounded(raw_bytes.decode("utf-8"))
        except (UnicodeDecodeError, ValueError, RecursionError):
            continue
        if isinstance(payload, dict):
            entries.append(
                {
                    "session_id": payload.get("session_id", child.stem),
                    "summary": payload.get("summary", ""),
                    "created_at": payload.get("created_at", ""),
                    "artifact_rel_path": f"settlement-sim/sessions/{child.name}",
                }
            )
        if len(entries) >= limit:
            break
    return entries


def _adapt_rural_florida(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    rel = "examples/settlement-007/multiday-storm-and-30d-nutrient-ledger.json"
    doc, sha, err = _read_json_file(worktree, rel)
    if doc is None or sha is None:
        return {}, {}, [], [err or f"missing {rel}"]

    sources = [{"rel_path": rel, "sha256": sha}]
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {}

    try:
        multiday = doc["multiday_storm_sequence_analysis"]
        gov_summary = multiday["governing_day2_c_min_summary"]
        seq_days_raw = multiday["sequence_days"]
        hyb = doc["hybrid_generator_and_water_prefill_comparison"]
        water_targets = hyb["water_prefill_3day_governing_targets"]
        water_tank = hyb["water_tank_parameters"]
        squall = hyb["hurricane_squall_day2_sensitivity"]

        storm_days_by_idx = {int(d["day_index"]): d for d in seq_days_raw}
        storm_sequence_days: list[dict[str, Any]] = []
        for day_entry in seq_days_raw:
            day_idx = int(day_entry["day_index"])
            storm_sequence_days.append(
                {
                    "day_index": day_idx,
                    "label": str(day_entry["label"]),
                    "base_regime": "cloudy",
                    "outage_regime": "hurricane_squall" if day_idx == 2 else "convective_storm",
                    "outage_intervals": [int(h) for h in day_entry["outage_intervals"]],
                    "makeup_outage_minutes": (
                        [int(m) for m in day_entry["makeup_outage_minutes"]]
                        if day_entry.get("makeup_outage_minutes") is not None
                        else None
                    ),
                }
            )

        anchors = {
            "fl_day2_c_min_kwh": _require_finite_decimal_float(
                gov_summary["governing_day2_c_min_kwh"], "governing_day2_c_min_kwh"
            ),
            "fl_recommended_battery_kwh": (
                140.0 if gov_summary.get("pack_140kwh_survives_all_6_cases_day2_7h") else 136.0
            ),
            "fl_generator_kw": _require_finite_decimal_float(hyb["generator_rating_kw"], "generator_rating_kw"),
            "fl_generator_fuel_l_per_kwh": _require_finite_decimal_float(
                hyb["declared_assumption_fuel_rate_l_per_kwh"], "declared_assumption_fuel_rate_l_per_kwh"
            ),
            "fl_water_prefill_zero_shortfall_l": _require_finite_decimal_float(
                water_targets["zero_shed_140kwh_or_hybrid_zero_shortfall_l"],
                "zero_shed_140kwh_or_hybrid_zero_shortfall_l",
            ),
            "fl_water_prefill_reserve_protected_l": _require_finite_decimal_float(
                water_targets["zero_shed_140kwh_or_hybrid_reserve_protected_l"],
                "zero_shed_140kwh_or_hybrid_reserve_protected_l",
            ),
            "fl_water_reserve_floor_l": _require_finite_decimal_float(
                water_tank["reserve_floor_l"], "reserve_floor_l"
            ),
            "fl_water_tank_capacity_l": _require_finite_decimal_float(
                water_tank["tank_capacity_l"], "tank_capacity_l"
            ),
            "fl_squall_solar_mult": _require_finite_decimal_float(
                squall["day2_outage_solar_multiplier"], "day2_outage_solar_multiplier"
            ),
            "fl_storm_day1_outage_hours": len(storm_days_by_idx[1]["outage_intervals"]),
            "fl_storm_day2_outage_hours": len(storm_days_by_idx[2]["outage_intervals"]),
        }
        extra = {
            "schema": str(doc.get("schema") or "floridafarm-multiday-storm-and-30d-nutrient-ledger/1"),
            "scenario_id": str(doc.get("scenario_id") or "settlement-007"),
            "storm_sequence_days": storm_sequence_days,
        }
    except (KeyError, TypeError, ValueError) as exc:
        errors.append(f"parse error in {rel}: {exc}")

    return anchors, extra, sources, errors


def _adapt_follow_me_drone(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    spc_rel = "examples/settlement-007/r3-spc-batch-and-lip-trade.json"
    ops_rel = "examples/settlement-007/operations-contribution.json"
    sources: list[dict[str, str]] = []
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {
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

    spc_valid = False
    spc_doc, spc_sha, spc_err = _read_json_file(worktree, spc_rel)
    if spc_doc is not None and spc_sha is not None:
        sources.append({"rel_path": spc_rel, "sha256": spc_sha})
        try:
            if spc_doc.get("schema") != "follow-me-drone-r3-spc-batch-and-lip-trade/1":
                raise ValueError(f"unexpected spc schema {spc_doc.get('schema')!r}")
            for flag in ("all_cad_parts_unprinted", "nothing_has_flown", "owner_measurement_pending", "synthetic"):
                if spc_doc.get(flag) is not True:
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
                if spc_doc.get(flag) is not False:
                    raise ValueError(f"{flag} must be False")

            raw_readiness = spc_doc.get("hardware_readiness")
            if (
                not isinstance(raw_readiness, str)
                or not raw_readiness.strip()
                or not _is_printable_ascii(raw_readiness.strip())
            ):
                raise ValueError("hardware_readiness must be a non-empty printable ASCII string")
            hardware_readiness = raw_readiness.strip()[:32]

            harness = spc_doc.get("spc_batch_harness")
            if not isinstance(harness, dict):
                raise TypeError("spc_batch_harness must be an object")
            if harness.get("mutates_repository_state") is not False:
                raise ValueError("spc_batch_harness.mutates_repository_state must be False")
            h_summary = harness.get("summary")
            if not isinstance(h_summary, dict):
                raise TypeError("spc_batch_harness.summary must be an object")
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

            lip = spc_doc.get("tag_enclosure_lip_trade_table")
            if not isinstance(lip, dict):
                raise TypeError("tag_enclosure_lip_trade_table must be an object")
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
                    raise TypeError("tag_enclosure_lip_trade_table.baseline_geometry must be an object")
                if "baseline_r2_slicer_pla_grams" in base_geom:
                    pla_grams = _require_finite_decimal_float(
                        base_geom.get("baseline_r2_slicer_pla_grams"),
                        "baseline_r2_slicer_pla_grams",
                    )
                    if pla_grams <= 0.0:
                        raise ValueError("baseline_r2_slicer_pla_grams must be > 0")

            raw_scenario = spc_doc.get("scenario_id")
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

            anchors.update(
                {
                    "fmd_lip_clearing_rows": lip_clearing,
                    "fmd_lip_trade_rows": lip_rows,
                    "fmd_spc_adversarial_accepted": adv_accepted,
                    "fmd_spc_adversarial_classes": len(adv_classes),
                    "fmd_spc_evaluated_parts": len(evaluated_parts),
                    "fmd_spc_total_batches": total_batches,
                }
            )
            if pla_grams is not None:
                anchors["drone_tag_enclosure_pla_g"] = pla_grams
                extra["baseline_geometry"] = {"baseline_r2_slicer_pla_grams": pla_grams}
            extra["schema"] = str(spc_doc["schema"])
            extra["spc_schema"] = str(spc_doc["schema"])
            extra["scenario_id"] = scenario_id
            extra["hardware_readiness"] = hardware_readiness
            spc_valid = True
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {spc_rel}: {exc}")
    else:
        errors.append(spc_err or f"missing {spc_rel}")

    ops_doc, ops_sha, ops_err = _read_json_file(worktree, ops_rel)
    if ops_doc is not None and ops_sha is not None:
        sources.append({"rel_path": ops_rel, "sha256": ops_sha})
        try:
            if ops_doc.get("schema") != "operations-contribution/5":
                raise ValueError(f"unexpected ops schema {ops_doc.get('schema')!r}")
            gates = ops_doc.get("gates")
            tasks = ops_doc.get("tasks")
            capabilities = ops_doc.get("capabilities")
            if not (isinstance(gates, list) and isinstance(tasks, list) and isinstance(capabilities, list)):
                raise TypeError("operations-contribution requires gates, tasks, and capabilities lists")
            # operations-contribution.json does not repeat the flight/hardware safety flags;
            # emit fmd_ops_* anchors only when the SPC safety-boundary file also verified clean.
            if spc_valid:
                anchors.update(
                    {
                        "fmd_ops_capability_count": len(capabilities),
                        "fmd_ops_gate_count": len(gates),
                        "fmd_ops_task_count": len(tasks),
                    }
                )
                extra["ops_schema"] = str(ops_doc["schema"])
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {ops_rel}: {exc}")
    elif ops_err and not ops_err.startswith("missing file:"):
        errors.append(ops_err)

    return anchors, extra, sources, errors


def _adapt_habitat_sandbox(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    o2_rel = "examples/settlement-007/deep-space-o2-pyrolysis-bosch-trade.json"
    bus_rel = "examples/settlement-007/transient-bus-storage-study.json"
    sources: list[dict[str, str]] = []
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {}

    o2_doc, o2_sha, o2_err = _read_json_file(worktree, o2_rel)
    if o2_doc is not None and o2_sha is not None:
        sources.append({"rel_path": o2_rel, "sha256": o2_sha})
        try:
            o2_ceiling = next(
                (r for r in o2_doc["regimes"] if r["regime_id"] == "regime_c2_co2_stoich_ceiling_83p10pct"),
                None,
            )
            if o2_ceiling is None:
                raise KeyError("regime_c2_co2_stoich_ceiling_83p10pct")
            o2_base = o2_doc["baseline_inputs"]
            o2_fluxes = o2_base["passive_290k_fluxes_w_per_m2"]
            anchors.update(
                {
                    "o2_co2_ceiling_pct": _require_finite_decimal_float(
                        o2_ceiling["o2_recovery_pct"], "o2_recovery_pct"
                    ),
                    "deep_space_stoichiometric_co2_ceiling_pct": _require_finite_decimal_float(
                        o2_base["pure_chemical_co2_stoichiometric_ceiling_pct"],
                        "pure_chemical_co2_stoichiometric_ceiling_pct",
                    ),
                    "deep_space_molar_rq": _require_finite_decimal_float(o2_base["molar_rq_8dp"], "molar_rq_8dp"),
                    "deep_space_radiator_flux_50k_w_m2": _require_finite_decimal_float(
                        o2_fluxes["50K"], "passive_290k_fluxes_w_per_m2.50K"
                    ),
                    "deep_space_radiator_flux_200k_w_m2": _require_finite_decimal_float(
                        o2_fluxes["200K"], "passive_290k_fluxes_w_per_m2.200K"
                    ),
                    "deep_space_radiator_flux_240k_w_m2": _require_finite_decimal_float(
                        o2_fluxes["240K"], "passive_290k_fluxes_w_per_m2.240K"
                    ),
                    "deep_space_carbon_cartridge_tare_kg_per_kg_c": _require_finite_decimal_float(
                        o2_doc["declared_assumptions"]["carbon_cartridge_hardware_tare_kg_per_kg_c"],
                        "carbon_cartridge_hardware_tare_kg_per_kg_c",
                    ),
                }
            )
            extra["deep_space_o2_schema"] = str(o2_doc.get("schema") or "deep-space-o2-pyrolysis-bosch-trade/1")
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {o2_rel}: {exc}")
    else:
        errors.append(o2_err or f"missing {o2_rel}")

    bus_doc, bus_sha, bus_err = _read_json_file(worktree, bus_rel)
    if bus_doc is not None and bus_sha is not None:
        sources.append({"rel_path": bus_rel, "sha256": bus_sha})
        try:
            sites = {s["site_id"]: s for s in bus_doc["sites"]}

            def _case(site_id: str, case_id: str) -> dict[str, Any]:
                for c in sites[site_id]["cases"]:
                    if c["case_id"] == case_id:
                        return c
                raise KeyError(f"{site_id}/{case_id}")

            moon_n1 = _case("moon-subsurface", "fission_43kwe_n_plus_1")
            moon_scram = _case("moon-subsurface", "fission_43kwe_scram_48h_24h_batt")
            mars_n1 = _case("mars-subsurface", "fission_43kwe_n_plus_1")
            mars_scram = _case("mars-subsurface", "fission_43kwe_scram_48h_24h_batt")

            anchors.update(
                {
                    "moon_subsurface_fission_kwe": _require_finite_decimal_float(
                        moon_n1["base_fission_kwe"], "moon_n1.base_fission_kwe"
                    ),
                    "moon_subsurface_24h_battery_kwh": _require_finite_decimal_float(
                        moon_n1["storage_sizing"]["nameplate_capacity_kwh"], "moon_n1.nameplate_capacity_kwh"
                    ),
                    "moon_subsurface_horizon_hours": int(moon_n1["horizon_hours"]),
                    "moon_subsurface_48h_scram_shortfall_ratio": _require_finite_decimal_float(
                        moon_scram["dispatch_totals"]["shortfall_ratio"], "moon_scram.shortfall_ratio"
                    ),
                    "mars_subsurface_fission_kwe": _require_finite_decimal_float(
                        mars_n1["base_fission_kwe"], "mars_n1.base_fission_kwe"
                    ),
                    "mars_subsurface_24h_battery_kwh": _require_finite_decimal_float(
                        mars_n1["storage_sizing"]["nameplate_capacity_kwh"], "mars_n1.nameplate_capacity_kwh"
                    ),
                    "mars_subsurface_horizon_hours": int(mars_n1["horizon_hours"]),
                    "mars_subsurface_48h_scram_shortfall_ratio": _require_finite_decimal_float(
                        mars_scram["dispatch_totals"]["shortfall_ratio"], "mars_scram.shortfall_ratio"
                    ),
                }
            )
            extra["transient_bus_schema"] = str(bus_doc.get("schema") or "transient-bus-storage-study/1")
            extra["site_ids"] = sorted(sites.keys())
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {bus_rel}: {exc}")
    else:
        errors.append(bus_err or f"missing {bus_rel}")

    return anchors, extra, sources, errors


def _adapt_oce(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    rel = "examples/settlement-007/workshop-campaign-energy-and-bom-rollup.json"
    doc, sha, err = _read_json_file(worktree, rel)
    if doc is None or sha is None:
        return {}, {}, [], [err or f"missing {rel}"]

    sources = [{"rel_path": rel, "sha256": sha}]
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {}
    try:
        parts = {
            p["part_id"]: p
            for p in doc["honest_two_tier_bom"]["tier_1_quantified_r2_drone_filament_bom"]["parts"]
        }
        fab_hours = _require_finite_decimal_float(
            doc["phase3_hub_reconciliation"]["phase3_recurring_fab_bay_study_totals"][
                "total_allocated_fab_bay_hours_per_week"
            ],
            "total_allocated_fab_bay_hours_per_week",
        )
        anchors = {
            "oce_fab_hours_per_week": fab_hours,
            "drone_tag_enclosure_pla_g": _require_finite_decimal_float(
                parts["tag_enclosure"]["per_print_r2_slicer"]["nominal_grams"],
                "tag_enclosure.nominal_grams",
            ),
            "drone_tag_enclosure_print_s": int(parts["tag_enclosure"]["per_print_r2_slicer"]["estimated_seconds"]),
            "drone_thrust_stand_petg_g": _require_finite_decimal_float(
                parts["thrust_stand"]["per_print_r2_slicer"]["nominal_grams"],
                "thrust_stand.nominal_grams",
            ),
            "drone_thrust_stand_print_s": int(parts["thrust_stand"]["per_print_r2_slicer"]["estimated_seconds"]),
            "drone_flex_test_bars_pla_g": _require_finite_decimal_float(
                parts["flex_test_bars"]["per_print_r2_slicer"]["nominal_grams"],
                "flex_test_bars.nominal_grams",
            ),
            "drone_fit_gauge_pla_g": _require_finite_decimal_float(
                parts["fit_gauge"]["per_print_r2_slicer"]["nominal_grams"],
                "fit_gauge.nominal_grams",
            ),
        }
        extra = {
            "schema": str(
                doc.get("schema") or "open-construction-equipment/workshop-campaign-energy-and-bom-rollup/1"
            ),
            "part_ids": sorted(parts.keys()),
        }
    except (KeyError, TypeError, ValueError) as exc:
        errors.append(f"parse error in {rel}: {exc}")
    return anchors, extra, sources, errors


def _adapt_artificial_womb(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    rel = "examples/settlement-007/transient-bus-failover-hysteresis-audit.json"
    ev_rel = "config/evidence.json"
    doc, sha, err = _read_json_file(worktree, rel)
    sources: list[dict[str, str]] = []
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {
        "clinical_or_therapeutic_authorized": False,
        "complete_human_ectogenesis_established": False,
        "simulation_only": True,
    }
    if doc is not None and sha is not None:
        sources.append({"rel_path": rel, "sha256": sha})
        try:
            evaluators = doc.get("evaluators")
            hab = evaluators.get("habitat_interface") if isinstance(evaluators, dict) else None
            agg = hab.get("aggregate") if isinstance(hab, dict) else None
            if not isinstance(agg, dict):
                raise TypeError("evaluators.habitat_interface.aggregate must be an object")
            mean_sf = _require_finite_float(agg.get("mean_service_fraction"), "mean_service_fraction")
            min_sf = _require_finite_float(agg.get("min_service_fraction"), "min_service_fraction")
            max_sr = _require_finite_float(agg.get("max_shortfall_ratio"), "max_shortfall_ratio")
            anchors.update(
                {
                    "womb_mean_service_fraction": round(mean_sf, 6),
                    "womb_min_service_fraction": min_sf,
                    "womb_max_shortfall_ratio": max_sr,
                }
            )
            extra["schema"] = str(doc.get("schema") or "dimensionless-transient-bus-failover-hysteresis-audit/1")
            extra["disclaimer"] = str(doc.get("disclaimer") or "")
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {rel}: {exc}")
    else:
        errors.append(err or f"missing {rel}")

    ev_doc, ev_sha, ev_err = _read_json_file(worktree, ev_rel)
    if ev_doc is not None and ev_sha is not None:
        sources.append({"rel_path": ev_rel, "sha256": ev_sha})
        try:
            for key, anchor_key in (
                ("sources", "awm_source_count"),
                ("stages", "awm_stage_count"),
                ("transitions", "awm_transition_count"),
                ("claims", "awm_claim_count"),
                ("requirements", "awm_requirement_count"),
            ):
                if isinstance(ev_doc.get(key), list):
                    anchors[anchor_key] = len(ev_doc[key])
            if ev_doc.get("reviewed_on"):
                extra["reviewed_on"] = str(ev_doc["reviewed_on"])
            if ev_doc.get("review_tier"):
                extra["review_tier"] = str(ev_doc["review_tier"])
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {ev_rel}: {exc}")
    elif ev_err and not ev_err.startswith("missing file:"):
        errors.append(ev_err)

    return anchors, extra, sources, errors


def _adapt_bioprinting(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    candidates = (
        "examples/settlement-007/virtual-cell-exchange/bundle.json",
        "examples/settlement-007/bioprinting-virtual-cell-exchange-bundle.json",
    )
    doc = None
    sha = None
    used_rel = candidates[0]
    last_err = None
    for rel in candidates:
        doc, sha, last_err = _read_json_file(worktree, rel)
        if doc is not None and sha is not None:
            used_rel = rel
            break
    if doc is None or sha is None:
        return {}, {}, [], [last_err or f"missing {used_rel}"]

    sources = [{"rel_path": used_rel, "sha256": sha}]
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {}
    try:
        hypotheses = doc["hypotheses"]
        if not isinstance(hypotheses, list):
            raise TypeError("hypotheses must be a list")
        anchors["bioprint_hypothesis_count"] = len(hypotheses)
        extra = {
            "schema": str(doc.get("schema") or "bioprinting-workbench/research-exchange/1"),
            "bundle_id": str(doc.get("bundleId") or ""),
            "hypotheses": [
                {
                    "id": str(h.get("id", f"hyp_{idx}")),
                    "title": str(h.get("title") or h.get("statement") or ""),
                }
                for idx, h in enumerate(hypotheses)
                if isinstance(h, dict)
            ],
        }
    except (KeyError, TypeError, ValueError) as exc:
        errors.append(f"parse error in {used_rel}: {exc}")
    return anchors, extra, sources, errors


def _adapt_regen_workbench(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    candidates = (
        "config/virtual-cell-adapters.json",
        "examples/settlement-007/regen-virtual-cell-adapters.json",
    )
    doc = None
    sha = None
    used_rel = candidates[0]
    last_err = None
    for rel in candidates:
        doc, sha, last_err = _read_json_file(worktree, rel)
        if doc is not None and sha is not None:
            used_rel = rel
            break
    if doc is None or sha is None:
        return {}, {}, [], [last_err or f"missing {used_rel}"]

    sources = [{"rel_path": used_rel, "sha256": sha}]
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {}
    try:
        raw_adapters = doc["adapters"]
        if not isinstance(raw_adapters, list):
            raise TypeError("adapters must be a list")
        anchors["regen_virtual_cell_adapter_count"] = len(raw_adapters)

        grouped: dict[str, dict[str, Any]] = {}
        for entry in raw_adapters:
            aid = str(entry["adapter_id"])
            model_id = str(entry["foundation_model_id"])
            if aid not in grouped:
                grouped[aid] = {
                    "id": aid,
                    "foundation_models": [model_id],
                    "request_schema": str(entry["request_schema"]),
                    "providers": list(entry["providers"]),
                    "loopback_http_allowed": bool(entry["loopback_http_allowed"]),
                    "evidence_tier_ceiling": str(entry["evidence_tier_ceiling"]),
                    "confirmatory_claim_allowed": bool(entry["confirmatory_claim_allowed"]),
                    "clinical_or_cosmetic_intervention_authorized": bool(
                        entry["clinical_or_cosmetic_intervention_authorized"]
                    ),
                    "remote_execution_allowed": bool(doc.get("remote_execution_via_desk_allowed", False)),
                    "provenance": "verified_settlement_007",
                }
            elif model_id not in grouped[aid]["foundation_models"]:
                grouped[aid]["foundation_models"].append(model_id)

        extra = {
            "schema": str(doc.get("schema_version") or doc.get("schema") or "regen-virtual-cell-adapters/1"),
            "regen_adapters": list(grouped.values()),
        }
    except (KeyError, TypeError, ValueError) as exc:
        errors.append(f"parse error in {used_rel}: {exc}")
    return anchors, extra, sources, errors


def _adapt_humanoid_robotics(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    sources: list[dict[str, str]] = []
    errors: list[str] = []
    file_digests: dict[str, str] = {}

    profile_rel = "robots/anthro-01/profile.json"
    manifest_rel = "robots/anthro-01/model/build-manifest.json"

    profile_doc, profile_sha, profile_err = _read_json_file(worktree, profile_rel)
    if profile_doc is not None and profile_sha is not None:
        sources.append({"rel_path": profile_rel, "sha256": profile_sha})
        file_digests[profile_rel] = profile_sha
    else:
        errors.append(profile_err or f"missing {profile_rel}")

    manifest_doc, manifest_sha, manifest_err = _read_json_file(worktree, manifest_rel)
    if manifest_doc is not None and manifest_sha is not None:
        sources.append({"rel_path": manifest_rel, "sha256": manifest_sha})
        file_digests[manifest_rel] = manifest_sha
    else:
        errors.append(manifest_err or f"missing {manifest_rel}")

    # Also track physics XML & rig-manifest hashes if present for comprehensive model change detection.
    try:
        wt_real = worktree.resolve(strict=True)
    except (RuntimeError, OSError):
        wt_real = None

    if wt_real is not None:
        for opt_rel in ("robots/anthro-01/model/anthro01_physics.xml", "robots/anthro-01/model/rig-manifest.json"):
            opt_candidate = wt_real / opt_rel
            try:
                st_opt = os.lstat(opt_candidate)
            except FileNotFoundError:
                continue
            except OSError:
                errors.append(f"unreadable {opt_rel}")
                continue
            if stat.S_ISLNK(st_opt.st_mode):
                errors.append(f"symlink not allowed: {opt_rel}")
                continue
            read_opt = _read_regular_file_bounded(opt_candidate, wt_real, MAX_FEED_JSON_BYTES)
            if read_opt is None:
                errors.append(f"unreadable {opt_rel}")
                continue
            opt_bytes, _st = read_opt
            sha = _sha256_bytes(opt_bytes)
            sources.append({"rel_path": opt_rel, "sha256": sha})
            file_digests[opt_rel] = sha

    policies: list[dict[str, Any]] = []
    parity_fixtures: list[dict[str, Any]] = []
    if wt_real is not None:
        policies_candidate = wt_real / "robots" / "anthro-01" / "policies"
        if not policies_candidate.is_symlink():
            try:
                policies_dir = policies_candidate.resolve(strict=True)
            except (RuntimeError, OSError):
                policies_dir = None
            if policies_dir is not None and policies_dir.is_relative_to(wt_real) and policies_dir.is_dir():
                try:
                    policy_files = sorted(policies_dir.glob("*.json"), key=lambda p: p.name)
                except OSError:
                    policy_files = []
                for pf in policy_files[:MAX_ANTHRO_SCAN_CANDIDATES]:
                    rel = f"robots/anthro-01/policies/{pf.name}"
                    try:
                        st_l = os.lstat(pf)
                    except OSError:
                        errors.append(f"unreadable file: {rel}")
                        continue
                    if stat.S_ISLNK(st_l.st_mode):
                        errors.append(f"symlink not allowed: {rel}")
                        continue
                    if not stat.S_ISREG(st_l.st_mode):
                        continue
                    try:
                        pf_real = pf.resolve(strict=True)
                    except (RuntimeError, OSError):
                        errors.append(f"unreadable file: {rel}")
                        continue
                    if not pf_real.is_relative_to(wt_real):
                        errors.append(f"path escapes worktree: {rel}")
                        continue

                    cache_hit, cached = _get_cached_feed_policy_summary(
                        pf_real,
                        st_l.st_mtime_ns,
                        st_l.st_size,
                        st_dev=st_l.st_dev,
                        st_ino=st_l.st_ino,
                    )
                    if cache_hit:
                        psha, item, is_parity, perr = cached
                    else:
                        pdoc, psha, st_fd, perr = _read_json_file_stat(
                            worktree, rel, max_bytes=MAX_ANTHRO_POLICY_BYTES
                        )
                        item = None
                        is_parity = False
                        if pdoc is not None and psha is not None:
                            schema_str = str(pdoc.get("schema", ""))
                            is_parity = (
                                schema_str == "humanoid-robotics/anthro-policy-parity/1"
                                or "policy-parity" in schema_str
                            )
                            item = {
                                "name": pf.stem,
                                "kind": "parity_fixture" if is_parity else "policy",
                                "rel_path": rel,
                                "sha256": psha,
                                "schema": schema_str,
                                "task": str(pdoc.get("task", "")),
                                "quality": str(pdoc.get("quality", "")),
                                "obs_dim": pdoc.get("obs_dim"),
                                "action_dim": pdoc.get("action_dim"),
                            }
                        # Cache only when an open regular file descriptor produced an authoritative fstat
                        # (avoids pre-open stat TOCTOU and prevents sticky caching of transient I/O errors).
                        if st_fd is not None:
                            _put_cached_feed_policy_summary(
                                pf_real,
                                st_fd.st_mtime_ns,
                                st_fd.st_size,
                                (psha, item, is_parity, perr),
                                st_dev=st_fd.st_dev,
                                st_ino=st_fd.st_ino,
                            )

                    if item is not None and psha is not None:
                        sources.append({"rel_path": rel, "sha256": psha})
                        file_digests[rel] = psha
                        if is_parity:
                            parity_fixtures.append(item)
                        else:
                            policies.append(item)
                    elif perr:
                        errors.append(perr)

    anthro_digest: str | None = None
    if file_digests:
        canonical = json.dumps(sorted(file_digests.items()), separators=(",", ":"), ensure_ascii=True)
        anthro_digest = _sha256_bytes(canonical.encode("ascii"))

    profile_summary: dict[str, Any] = {}
    if profile_doc is not None:
        profile_summary = {
            "id": str(profile_doc.get("id", "anthro-01")),
            "name": str(profile_doc.get("name", "")),
            "schema": str(profile_doc.get("schema", "")),
            "stage": str(profile_doc.get("stage", "")),
            "covering_default": str(profile_doc.get("covering_default", "none")),
            "anatomical_inventory": profile_doc.get("anatomical_inventory", {}),
        }

    manifest_summary: dict[str, Any] = {}
    if manifest_doc is not None:
        manifest_summary = {
            "schema": str(manifest_doc.get("schema", "")),
            "total_bytes": manifest_doc.get("total_bytes"),
            "budget_bytes": manifest_doc.get("budget_bytes"),
            "lod_total_tris": manifest_doc.get("lod_total_tris", {}),
            "file_count": len(manifest_doc.get("files", {}))
            if isinstance(manifest_doc.get("files"), (dict, list))
            else 0,
        }

    extra: dict[str, Any] = {
        "anthro_digest": anthro_digest,
        "profile": profile_summary,
        "build_manifest": manifest_summary,
        "policies": policies,
        "parity_fixtures": parity_fixtures,
        "file_digests": file_digests,
    }
    return {}, extra, sources, errors


def _adapt_reversible_iris(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    coupled_rel = "analysis/coupled-pk-optics-run-2026-12-06/summary.json"
    uncert_rel = "analysis/pk-optics-uncertainty-run-2026-12-06/summary.json"
    gates_rel = "analysis/gate_criteria.json"

    sources: list[dict[str, str]] = []
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {
        "human_intervention_authorized": False,
        "confirmatory_claim_allowed": False,
        "pooled_across_scenarios": False,
    }

    coupled_doc, coupled_sha, coupled_err = _read_json_file(worktree, coupled_rel)
    if coupled_doc is not None and coupled_sha is not None:
        sources.append({"rel_path": coupled_rel, "sha256": coupled_sha})
        try:
            scenarios = coupled_doc["scenarios"]
            if not isinstance(scenarios, list):
                raise TypeError("scenarios must be a list")
            peak_deltas = [
                float(s["peak_delta_E00"])
                for s in scenarios
                if isinstance(s, dict)
                and isinstance(s.get("peak_delta_E00"), (int, float))
                and not isinstance(s.get("peak_delta_E00"), bool)
            ]
            clear_shift = sum(1 for s in scenarios if isinstance(s, dict) and s.get("crosses_clear_shift_de00_ge_5") is True)
            anchors["iris_coupled_scenario_count"] = int(coupled_doc.get("scenario_count", len(scenarios)))
            anchors["iris_clear_shift_scenario_count"] = clear_shift
            anchors["iris_max_peak_delta_e00"] = round(max(peak_deltas), 4) if peak_deltas else 0.0
            extra["coupled_schema"] = str(coupled_doc.get("schema") or "reversible-iris-color-change/coupled-pk-optics/1")
            extra["scenario_ids"] = sorted(
                {str(s["scenario_id"]) for s in scenarios if isinstance(s, dict) and s.get("scenario_id")}
            )
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {coupled_rel}: {exc}")
    else:
        errors.append(coupled_err or f"missing {coupled_rel}")

    uncert_doc, uncert_sha, uncert_err = _read_json_file(worktree, uncert_rel)
    if uncert_doc is not None and uncert_sha is not None:
        sources.append({"rel_path": uncert_rel, "sha256": uncert_sha})
        try:
            anchors["iris_lhs_samples_per_regimen"] = int(uncert_doc["sample_count_per_regimen"])
            anchors["iris_ode_integrations"] = int(uncert_doc["ode_integration_count"])
            anchors["iris_uncertainty_eval_rows"] = int(uncert_doc["evaluation_row_count"])
            extra["uncertainty_schema"] = str(
                uncert_doc.get("schema") or "reversible-iris-color-change/pk-optics-uncertainty/1"
            )
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {uncert_rel}: {exc}")
    else:
        errors.append(uncert_err or f"missing {uncert_rel}")

    gates_doc, gates_sha, gates_err = _read_json_file(worktree, gates_rel)
    if gates_doc is not None and gates_sha is not None:
        sources.append({"rel_path": gates_rel, "sha256": gates_sha})
        try:
            gates_obj = gates_doc.get("gates", {})
            if not isinstance(gates_obj, dict):
                raise TypeError("gates must be an object")
            anchors["iris_gate_count"] = len(gates_obj)
            extra["gate_ids"] = sorted(str(k) for k in gates_obj.keys())
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {gates_rel}: {exc}")
    else:
        errors.append(gates_err or f"missing {gates_rel}")

    stress_rel = "analysis/structural-regimen-stress-run-2026-12-07/summary.json"
    stress_doc, stress_sha, stress_err = _read_json_file(worktree, stress_rel)
    if stress_doc is not None and stress_sha is not None:
        sources.append({"rel_path": stress_rel, "sha256": stress_sha})
        try:
            stress_schema = stress_doc.get("schema")
            if (
                not isinstance(stress_schema, str)
                or not stress_schema.strip()
                or not _is_printable_ascii(stress_schema.strip())
            ):
                raise ValueError("schema must be a non-empty printable ASCII string")
            pulsed = _require_nonneg_int(stress_doc.get("pulsed_dosing_row_count"), "pulsed_dosing_row_count")
            recycling = _require_nonneg_int(stress_doc.get("recycling_q_row_count"), "recycling_q_row_count")
            optical = _require_nonneg_int(stress_doc.get("optical_pathway_row_count"), "optical_pathway_row_count")
            anchors["iris_stress_pulsed_rows"] = pulsed
            anchors["iris_stress_recycling_rows"] = recycling
            anchors["iris_stress_optical_rows"] = optical
            extra["iris_stress_schema"] = stress_schema.strip()[:120]
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {stress_rel}: {exc}")
    elif stress_err and not stress_err.startswith("missing file:"):
        errors.append(stress_err)

    mst_rel = "analysis/mst-cross-source-run-2026-12-11/summary.json"
    mst_doc, mst_sha, mst_err = _read_json_file(worktree, mst_rel)
    if mst_doc is not None and mst_sha is not None:
        sources.append({"rel_path": mst_rel, "sha256": mst_sha})
        try:
            mst_counts = mst_doc.get("counts")
            if not isinstance(mst_counts, dict):
                raise TypeError("counts must be an object")
            probes = _require_nonneg_int(mst_counts.get("probes"), "counts.probes")
            t2_rows = _require_nonneg_int(mst_counts.get("table_2_rows"), "counts.table_2_rows")
            t3_rows = _require_nonneg_int(mst_counts.get("table_3_rows"), "counts.table_3_rows")
            anchors["iris_mst_probe_count"] = probes
            anchors["iris_mst_table2_rows"] = t2_rows
            anchors["iris_mst_table3_rows"] = t3_rows
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {mst_rel}: {exc}")
    elif mst_err and not mst_err.startswith("missing file:"):
        errors.append(mst_err)

    wash_rel = "analysis/washout-identifiability-sweep-run-2026-12-15/receipt.json"
    wash_doc, wash_sha, wash_err = _read_json_file(worktree, wash_rel)
    if wash_doc is not None and wash_sha is not None:
        sources.append({"rel_path": wash_rel, "sha256": wash_sha})
        try:
            wash_schema = wash_doc.get("schema")
            if not isinstance(wash_schema, str) or not wash_schema.strip():
                raise ValueError("schema must be a non-empty string")
            for flag in ("wet_lab_work", "ocular_or_clinical_claims", "biological_or_clinical_validation"):
                if wash_doc.get(flag) is not False:
                    raise ValueError(f"{flag} must be False")
            extra["iris_washout_sweep_schema"] = wash_schema.strip()
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {wash_rel}: {exc}")
    elif wash_err and not wash_err.startswith("missing file:"):
        errors.append(wash_err)

    triage_rel = "analysis/bace-compound-triage-run-2026-12-22/receipt.json"
    triage_doc, triage_sha, triage_err = _read_json_file(worktree, triage_rel)
    if triage_doc is not None and triage_sha is not None:
        sources.append({"rel_path": triage_rel, "sha256": triage_sha})
        try:
            triage_schema = triage_doc.get("schema")
            if not isinstance(triage_schema, str) or not triage_schema.strip():
                raise ValueError("schema must be a non-empty string")
            if triage_doc.get("candidate_promotion_allowed") is not False:
                raise ValueError("candidate_promotion_allowed must be False")
            if triage_doc.get("decision_grade") is not False:
                raise ValueError("decision_grade must be False")
            t_counts = triage_doc.get("counts")
            if not isinstance(t_counts, dict):
                raise TypeError("counts must be an object")
            lib_rows = _require_nonneg_int(t_counts.get("candidate_library_rows"), "counts.candidate_library_rows")
            dock_elig = _require_nonneg_int(
                t_counts.get("docking_eligible_structures"), "counts.docking_eligible_structures"
            )
            dock_excl = _require_nonneg_int(
                t_counts.get("docking_excluded_structures"), "counts.docking_excluded_structures"
            )
            anchors["iris_bace_triage_library_rows"] = lib_rows
            anchors["iris_bace_triage_docking_eligible"] = dock_elig
            anchors["iris_bace_triage_docking_excluded"] = dock_excl
            extra["iris_bace_triage_schema"] = triage_schema.strip()
            extra["candidate_promotion_allowed"] = False
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {triage_rel}: {exc}")
    elif triage_err and not triage_err.startswith("missing file:"):
        errors.append(triage_err)

    assay_rel = "analysis/bace-assay-readiness-run-2026-12-22/receipt.json"
    assay_doc, assay_sha, assay_err = _read_json_file(worktree, assay_rel)
    if assay_doc is not None and assay_sha is not None:
        sources.append({"rel_path": assay_rel, "sha256": assay_sha})
        try:
            assay_schema = assay_doc.get("schema")
            if not isinstance(assay_schema, str) or not assay_schema.strip():
                raise ValueError("schema must be a non-empty string")
            for flag in ("assay_executed", "wet_lab_executed", "animal_ready", "candidate_promotion_allowed"):
                if assay_doc.get(flag) is not False:
                    raise ValueError(f"{flag} must be False")
            activity_status = assay_doc.get("activity_status")
            if not isinstance(activity_status, str) or not activity_status.strip():
                raise ValueError("activity_status must be a non-empty string")
            a_counts = assay_doc.get("counts")
            if not isinstance(a_counts, dict):
                raise TypeError("counts must be an object")
            sourcing_rows = _require_nonneg_int(
                a_counts.get("compound_sourcing_rows"), "counts.compound_sourcing_rows"
            )
            anchors["iris_bace_assay_sourcing_rows"] = sourcing_rows
            extra["iris_bace_assay_schema"] = assay_schema.strip()
            extra["iris_bace_assay_status"] = activity_status.strip()
            extra["assay_executed"] = False
            extra["animal_ready"] = False
            extra["candidate_promotion_allowed"] = False
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {assay_rel}: {exc}")
    elif assay_err and not assay_err.startswith("missing file:"):
        errors.append(assay_err)

    return anchors, extra, sources, errors


def _adapt_base_editing_hub(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    bundle_rel = "docs/data/hub-bundle.json"
    manifest_rel = "examples/settlement-007/perturbation-pack/manifest.json"
    sources: list[dict[str, str]] = []
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {
        "guide_design_or_protocol_provided": False,
        "personal_genome_accepted": False,
        "clinical_or_therapeutic_authorized": False,
    }

    bundle_doc, bundle_sha, bundle_err = _read_json_file(worktree, bundle_rel)
    if bundle_doc is not None and bundle_sha is not None:
        sources.append({"rel_path": bundle_rel, "sha256": bundle_sha})
        try:
            counts = bundle_doc["counts"]
            if not isinstance(counts, dict):
                raise TypeError("counts must be an object")
            anchors.update(
                {
                    "beh_loci_count": int(counts["loci"]),
                    "beh_study_count": int(counts["studies"]),
                    "beh_observation_count": int(counts["observations"]),
                    "beh_modality_supplement_studies": int(counts["modality_supplement_studies"]),
                    "beh_recorded_denominators": int(counts["recorded_denominators"]),
                    "beh_undocumented_denominators": int(counts["undocumented_denominators"]),
                    "beh_ensembl_release": int(bundle_doc["ensembl_release"]),
                }
            )
            extra["schema_id"] = str(bundle_doc.get("schema_id") or "baseevidence-web-bundle/1")
            extra["assembly"] = str(bundle_doc.get("assembly") or "GRCh38")
            extra["in_silico_and_literature_only"] = bool(bundle_doc.get("in_silico_and_literature_only", True))
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {bundle_rel}: {exc}")
    else:
        errors.append(bundle_err or f"missing {bundle_rel}")

    manifest_doc, manifest_sha, manifest_err = _read_json_file(worktree, manifest_rel)
    if manifest_doc is not None and manifest_sha is not None:
        sources.append({"rel_path": manifest_rel, "sha256": manifest_sha})
        try:
            fixtures = manifest_doc.get("fixtures", [])
            if not isinstance(fixtures, list):
                raise TypeError("fixtures must be a list")
            anchors["beh_perturbation_fixture_count"] = len(fixtures)
            extra["manifest_schema"] = str(manifest_doc.get("schema") or "baseevidence-perturbation-request-pack/1")
            extra["evidence_tier"] = str(manifest_doc.get("evidence_tier") or "in_silico_or_synthetic_only")
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {manifest_rel}: {exc}")
    elif manifest_err and not sources:
        errors.append(manifest_err)

    return anchors, extra, sources, errors


_FORBIDDEN_ANAGEN_ATLAS_SLUG = "-".join(("geroscience", "compound", "atlas"))
_GCA_HOST_PATH_TOKENS: tuple[str, ...] = (
    "/" + "workspace/",
    "/" + "home/",
    "/" + "Users/",
    "C:" + "\\",
)
_GCA_WINDOWS_DRIVE_RE = re.compile(r"(?:^|[^A-Za-z0-9_])[A-Za-z]:\\")


def _contains_forbidden_slug(node: Any, slug: str) -> bool:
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


def _adapt_anagen(worktree: Path) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    vdphl_rel = "docs/data/vdphl01.json"
    checklist_rel = "examples/settlement-007/owner-review-refresh-checklist.json"
    sources: list[dict[str, str]] = []
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {
        "authorizing": False,
        "human_owner_approval_required": True,
    }

    vdphl_doc, vdphl_sha, vdphl_err = _read_json_file(worktree, vdphl_rel)
    if vdphl_doc is not None and vdphl_sha is not None:
        sources.append({"rel_path": vdphl_rel, "sha256": vdphl_sha})
        try:
            if _contains_forbidden_slug(vdphl_doc, _FORBIDDEN_ANAGEN_ATLAS_SLUG):
                raise ValueError("anagen strictly forbids cross-atlas references")
            reg_ids = vdphl_doc.get("registryIds", [])
            review = vdphl_doc.get("review", {})
            rev_sources = review.get("sources", []) if isinstance(review, dict) else []
            anchors["anagen_vdphl01_registry_study_count"] = len(reg_ids) if isinstance(reg_ids, list) else 0
            anchors["anagen_vdphl01_source_count"] = len(rev_sources) if isinstance(rev_sources, list) else 0
            extra["vdphl01_id"] = str(vdphl_doc.get("id") or "vdphl01")
            extra["vdphl01_status"] = str(vdphl_doc.get("status") or "")
            extra["vdphl01_review_date"] = str(review.get("date") or "") if isinstance(review, dict) else ""
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {vdphl_rel}: {exc}")
    else:
        errors.append(vdphl_err or f"missing {vdphl_rel}")

    chk_doc, chk_sha, _chk_err = _read_json_file(worktree, checklist_rel)
    if chk_doc is not None and chk_sha is not None:
        sources.append({"rel_path": checklist_rel, "sha256": chk_sha})
        try:
            if _contains_forbidden_slug(chk_doc, _FORBIDDEN_ANAGEN_ATLAS_SLUG):
                raise ValueError("anagen strictly forbids cross-atlas references")
            summary = chk_doc["summary"]
            if not isinstance(summary, dict):
                raise TypeError("summary must be an object")
            anchors["anagen_atlas_2026_09_28_entries"] = int(summary["atlas_2026_09_28_entry_count"])
            anchors["anagen_atlas_2026_11_12_entries"] = int(summary["atlas_2026_11_12_entry_count"])
            anchors["anagen_earliest_days_remaining"] = int(summary["earliest_days_remaining"])
            anchors["anagen_imminent_deadlines_30d"] = int(summary["imminent_deadlines_within_30_days"])
            extra["checklist_schema"] = str(chk_doc.get("schema") or "anagen-owner-review-refresh-checklist/1")
            extra["as_of_date"] = str(chk_doc.get("as_of_date") or "")
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {checklist_rel}: {exc}")

    return anchors, extra, sources, errors


def _adapt_dog_walk_potty_machines(
    worktree: Path,
) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    hf_rel = "machines/home-fit-summary.json"
    hil_rel = "machines/safety-hil-report.json"
    ctp_rel = "machines/ctp-test-rig-summary.json"
    sources: list[dict[str, str]] = []
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {
        "simulation_only": True,
        "physical_operation_authorized": False,
        "manufacturing_release": False,
        "human_review_required": True,
        "veterinary_or_animal_tested": False,
        "hardware_status": "unmeasured",
    }

    hf_doc, hf_sha, hf_err = _read_json_file(worktree, hf_rel)
    if hf_doc is not None and hf_sha is not None:
        sources.append({"rel_path": hf_rel, "sha256": hf_sha})
        try:
            _require_dwpm_status_boundary(hf_doc, hf_rel)
            machines = hf_doc["machines"]
            if not isinstance(machines, list):
                raise TypeError("machines must be a list")
            tier_summary = hf_doc.get("tier_summary")
            if not isinstance(tier_summary, dict):
                raise TypeError("tier_summary must be an object")
            tier_a = tier_summary.get("Tier A", [])
            tier_b = tier_summary.get("Tier B", [])
            tier_c = tier_summary.get("Tier C", [])
            if not (isinstance(tier_a, list) and isinstance(tier_b, list) and isinstance(tier_c, list)):
                raise TypeError("tier_summary entries must be lists")
            anchors["dwpm_machine_count"] = len(machines)
            anchors["dwpm_tier_a_count"] = len(tier_a)
            anchors["dwpm_tier_b_count"] = len(tier_b)
            anchors["dwpm_tier_c_count"] = len(tier_c)
            extra["home_fit_schema"] = str(hf_doc.get("schema") or "dog-walk-potty-machines/home-fit/1")
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {hf_rel}: {exc}")
    else:
        errors.append(hf_err or f"missing {hf_rel}")

    hil_doc, hil_sha, hil_err = _read_json_file(worktree, hil_rel)
    if hil_doc is not None and hil_sha is not None:
        sources.append({"rel_path": hil_rel, "sha256": hil_sha})
        try:
            _require_dwpm_status_boundary(hil_doc, hil_rel)
            if hil_doc.get("hardware_status") != "unmeasured":
                raise ValueError("hardware_status must be 'unmeasured'")
            meas = hil_doc.get("bench_measurements")
            if not isinstance(meas, list) or len(meas) != 0:
                raise ValueError("bench_measurements must be an empty list while hardware_status is 'unmeasured'")
            scenarios = _require_nonneg_int(hil_doc.get("scenario_count"), "scenario_count")
            passed = _require_nonneg_int(hil_doc.get("passed_count"), "passed_count")
            tick_ms = _require_nonneg_int(hil_doc.get("tick_resolution_ms"), "tick_resolution_ms")
            if passed > scenarios:
                raise ValueError("passed_count cannot exceed scenario_count")
            if tick_ms <= 0:
                raise ValueError("tick_resolution_ms must be > 0")
            anchors["dwpm_hil_scenario_count"] = scenarios
            anchors["dwpm_hil_passed_count"] = passed
            anchors["dwpm_hil_tick_resolution_ms"] = tick_ms
            anchors["dwpm_bench_measurement_count"] = len(meas)
            extra["safety_hil_schema"] = str(hil_doc.get("schema") or "dog-walk-potty-machines/safety-hil/1")
            extra["overall_simulation_verdict"] = str(hil_doc.get("overall_simulation_verdict") or "")
            extra["hardware_status"] = "unmeasured"
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {hil_rel}: {exc}")
    else:
        errors.append(hil_err or f"missing {hil_rel}")

    ctp_doc, ctp_sha, ctp_err = _read_json_file(worktree, ctp_rel)
    if ctp_doc is not None and ctp_sha is not None:
        sources.append({"rel_path": ctp_rel, "sha256": ctp_sha})
        try:
            _require_dwpm_status_boundary(ctp_doc, ctp_rel)
            if ctp_doc.get("hardware_status") != "unmeasured":
                raise ValueError("hardware_status must be 'unmeasured'")
            if ctp_doc.get("simulation_rehearsal_only") is not True:
                raise ValueError("simulation_rehearsal_only must be True")
            if "bench_measurements" in ctp_doc:
                ctp_meas = ctp_doc.get("bench_measurements")
                if not isinstance(ctp_meas, list) or len(ctp_meas) != 0:
                    raise ValueError("bench_measurements must be empty while hardware_status is 'unmeasured'")
            fixtures = ctp_doc.get("fixtures")
            protocols = ctp_doc.get("ctp_protocol_matrix")
            if not isinstance(fixtures, list) or not isinstance(protocols, list):
                raise TypeError("fixtures and ctp_protocol_matrix must be lists")
            anchors["dwpm_ctp_fixture_count"] = len(fixtures)
            anchors["dwpm_ctp_protocol_count"] = len(protocols)
            extra["ctp_rig_schema"] = str(ctp_doc.get("schema") or "dog-walk-potty-machines/ctp-test-rig/1")
            extra["simulation_rehearsal_only"] = True
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {ctp_rel}: {exc}")
    elif ctp_err and not ctp_err.startswith("missing file:"):
        errors.append(ctp_err)

    return anchors, extra, sources, errors


def _adapt_unistem_course_simulators(
    worktree: Path,
) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    rel = "content/curriculum-map.json"
    doc, sha, err = _read_json_file(worktree, rel)
    sources: list[dict[str, str]] = []
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {
        "non_credential_planning_only": True,
        "academic_credit_or_equivalency_claimed": False,
    }
    if doc is None or sha is None:
        return anchors, extra, sources, [err or f"missing {rel}"]

    sources.append({"rel_path": rel, "sha256": sha})
    try:
        if doc.get("schema_version") != "1.0":
            raise ValueError(f"unexpected schema_version {doc.get('schema_version')!r}")
        pathways = doc.get("pathways")
        degree_tracks = doc.get("degree_tracks")
        alignment_maps = doc.get("alignment_maps")
        if not isinstance(pathways, list) or not pathways:
            raise TypeError("pathways must be a non-empty list")
        if not isinstance(degree_tracks, list) or not degree_tracks:
            raise TypeError("degree_tracks must be a non-empty list")
        if not isinstance(alignment_maps, list):
            raise TypeError("alignment_maps must be a list")

        mapped_courses: set[str] = set()
        pathway_ids: list[str] = []
        for pw in pathways:
            if not isinstance(pw, dict) or not isinstance(pw.get("id"), str) or not pw["id"].strip():
                raise ValueError("pathway entry requires non-empty id")
            pathway_ids.append(pw["id"].strip())
            cids = pw.get("course_ids", [])
            if not isinstance(cids, list):
                raise TypeError("pathway course_ids must be a list")
            for cid in cids:
                if isinstance(cid, str) and cid.strip():
                    mapped_courses.add(cid.strip())

        degree_track_ids: list[str] = []
        for dt in degree_tracks:
            if not isinstance(dt, dict) or not isinstance(dt.get("id"), str) or not dt["id"].strip():
                raise ValueError("degree_track entry requires non-empty id")
            disc = dt.get("non_credential_disclaimer")
            if not isinstance(disc, str) or not disc.strip():
                raise ValueError("degree_track requires non-empty non_credential_disclaimer")
            degree_track_ids.append(dt["id"].strip())
            for key in ("foundation_course_ids", "core_course_ids", "advanced_or_queued_course_ids"):
                cids = dt.get(key, [])
                if not isinstance(cids, list):
                    raise TypeError(f"degree_track {key} must be a list")
                for cid in cids:
                    if isinstance(cid, str) and cid.strip():
                        mapped_courses.add(cid.strip())

        anchors["unistem_degree_track_count"] = len(degree_tracks)
        anchors["unistem_pathway_count"] = len(pathways)
        anchors["unistem_alignment_map_count"] = len(alignment_maps)
        anchors["unistem_mapped_course_count"] = len(mapped_courses)
        extra["curriculum_schema_version"] = "1.0"
        extra["degree_track_ids"] = sorted(degree_track_ids)
        extra["pathway_ids"] = sorted(pathway_ids)
    except (KeyError, TypeError, ValueError) as exc:
        errors.append(f"parse error in {rel}: {exc}")

    return anchors, extra, sources, errors


def _adapt_aerial_workload_study(
    worktree: Path,
) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    audit_rel = "examples/settlement-007/multiday-recovery-and-16orbit-leo-audit.json"
    pre_rel = "examples/settlement-preflight/settlement-007.json"
    sources: list[dict[str, str]] = []
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {
        "construction_authorized": False,
        "controls_flight": False,
        "controls_robot": False,
        "habitability_assessed": False,
        "human_review_still_required": True,
        "physical_flight_ready": False,
        "physical_operation_authorized": False,
        "simulation_only": True,
    }

    audit_doc, audit_sha, audit_err = _read_json_file(worktree, audit_rel)
    if audit_doc is not None and audit_sha is not None:
        sources.append({"rel_path": audit_rel, "sha256": audit_sha})
        try:
            if audit_doc.get("schema") != "aerial-multiday-recovery-and-16orbit-leo-audit/1":
                raise ValueError(f"unexpected audit schema {audit_doc.get('schema')!r}")
            for flag in (
                "construction_authorized",
                "controls_flight",
                "controls_robot",
                "habitability_assessed",
                "physical_flight_ready",
                "physical_operation_authorized",
            ):
                if audit_doc.get(flag) is not False:
                    raise ValueError(f"{flag} must be False")
            if audit_doc.get("human_review_still_required") is not True:
                raise ValueError("human_review_still_required must be True")
            summary = audit_doc.get("summary")
            if not isinstance(summary, dict):
                raise TypeError("summary must be an object")
            if summary.get("software_auto_clears_unconfirmed_or_overdue") is not False:
                raise ValueError("software_auto_clears_unconfirmed_or_overdue must be False")
            leo_coll = _require_nonneg_int(
                summary.get("leo_16orbit_eclipse_collisions"), "leo_16orbit_eclipse_collisions"
            )
            leo_dl = _require_nonneg_int(
                summary.get("leo_16orbit_s0_downlink_count_per_day"), "leo_16orbit_s0_downlink_count_per_day"
            )
            day2_drain = _require_nonneg_int(
                summary.get("day2_full_backlog_drain_minutes"), "day2_full_backlog_drain_minutes"
            )
            peak_rev = _require_nonneg_int(
                summary.get("peak_crew_review_minutes_per_day"), "peak_crew_review_minutes_per_day"
            )
            unmit = _require_nonneg_int(summary.get("total_unmitigated_collisions"), "total_unmitigated_collisions")
            anchors["aws_leo_16orbit_eclipse_collisions"] = leo_coll
            anchors["aws_leo_16orbit_downlinks_per_day"] = leo_dl
            anchors["aws_day2_backlog_drain_minutes"] = day2_drain
            anchors["aws_peak_crew_review_minutes_per_day"] = peak_rev
            anchors["aws_total_unmitigated_collisions"] = unmit
            extra["audit_schema"] = str(audit_doc["schema"])
            if isinstance(summary.get("peak_crew_review_day"), str):
                extra["peak_crew_review_day"] = summary["peak_crew_review_day"]
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {audit_rel}: {exc}")
    else:
        errors.append(audit_err or f"missing {audit_rel}")

    pre_doc, pre_sha, pre_err = _read_json_file(worktree, pre_rel)
    if pre_doc is not None and pre_sha is not None:
        sources.append({"rel_path": pre_rel, "sha256": pre_sha})
        try:
            if pre_doc.get("schema") != "synthetic-aerial-settlement-preflight/2":
                raise ValueError(f"unexpected preflight schema {pre_doc.get('schema')!r}")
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
                if pre_doc.get(flag) is not False:
                    raise ValueError(f"{flag} must be False")
            for flag in ("valid", "synthetic", "human_review_still_required"):
                if pre_doc.get(flag) is not True:
                    raise ValueError(f"{flag} must be True")
            err_cnt = _require_nonneg_int(pre_doc.get("error_count"), "error_count")
            pin_cnt = _require_nonneg_int(pre_doc.get("pin_count"), "pin_count")
            pin_fail = _require_nonneg_int(pre_doc.get("pin_failures"), "pin_failures")
            if err_cnt != 0 or pin_fail != 0:
                raise ValueError("error_count and pin_failures must be 0")
            checks = pre_doc.get("checks")
            if not isinstance(checks, dict) or not checks:
                raise TypeError("checks must be a non-empty object")
            if not all(isinstance(k, str) and v == "pass" for k, v in checks.items()):
                raise ValueError("all preflight checks must be 'pass'")
            anchors["aws_preflight_check_count"] = len(checks)
            anchors["aws_preflight_pin_count"] = pin_cnt
            anchors["aws_preflight_error_count"] = err_cnt
            extra["preflight_schema"] = str(pre_doc["schema"])
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"parse error in {pre_rel}: {exc}")
    elif pre_err and not pre_err.startswith("missing file:"):
        errors.append(pre_err)

    return anchors, extra, sources, errors


_GCA_REQUIRED_STATUS = "review_navigation_and_decision_branches_not_drug_or_evidence_ranking"
_GCA_ISO_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$", re.ASCII)
_GCA_CLAUSE_SPLIT_RE = re.compile(r"[.;]+")
_GCA_PROHIBIT_PATTERNS: tuple[re.Pattern[str], ...] = (
    re.compile(
        r"\b(?:no|none\s+of(?:\s+(?:the|these))?)\s+(?:[a-z0-9_-]+(?:\s+or\s+|\s+)){1,5}"
        r"(?:is|are)\s+(?:selected|approved|authorized|intended|recommended|permitted)\s+for\s+human\s+administration\b",
        re.ASCII,
    ),
    re.compile(
        r"\bnot\s+(?:selected|approved|authorized|intended|recommended|cleared|permitted|allowed|for)\s+"
        r"(?:for\s+)?human\s+administration\b",
        re.ASCII,
    ),
    re.compile(r"\b(?:no|prohibits?|forbids?|excludes?|bars?)\s+human\s+administration\b", re.ASCII),
    re.compile(
        r"\bhuman\s+administration\s+(?:is|remains)\s+(?:prohibited|forbidden|excluded|disallowed|barred|"
        r"not\s+(?:selected|approved|authorized|permitted|intended|recommended|allowed))\b",
        re.ASCII,
    ),
)
_GCA_AFFIRMATIVE_ADMIN_RE = re.compile(
    r"\b(?:selected|approved|authorized|intended|recommended|cleared|permitted|allowed)\s+for\s+human\s+administration\b|"
    r"\bhuman\s+administration\s+(?:is|remains)\s+(?:selected|approved|authorized|permitted|allowed|recommended)\b",
    re.ASCII,
)


def _gca_limits_prohibit_human_admin(clean_limits: list[str]) -> bool:
    has_prohibition = False
    for lim in clean_limits:
        for raw_clause in _GCA_CLAUSE_SPLIT_RE.split(lim.lower()):
            clause = raw_clause.strip()
            if not clause:
                continue
            if any(pat.search(clause) for pat in _GCA_PROHIBIT_PATTERNS):
                has_prohibition = True
            elif _GCA_AFFIRMATIVE_ADMIN_RE.search(clause):
                return False
    return has_prohibition


def _gca_valid_rel_path(raw_path: Any) -> str:
    if (
        not isinstance(raw_path, str)
        or not raw_path
        or raw_path != raw_path.strip()
        or len(raw_path) > 240
        or not _is_printable_ascii(raw_path)
    ):
        raise ValueError("input_provenance entry requires trimmed printable ASCII path")
    if raw_path.startswith("/") or "\\" in raw_path or ".." in raw_path.split("/"):
        raise ValueError("input_provenance path must be a safe repo-relative POSIX path")
    if any(tok in raw_path for tok in _GCA_HOST_PATH_TOKENS) or _GCA_WINDOWS_DRIVE_RE.search(raw_path):
        raise ValueError("input_provenance path must not contain host path tokens")
    return raw_path


def _adapt_geroscience_compound_atlas(
    worktree: Path,
) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, str]], list[str]]:
    rel = "site/research-catalog.json"
    sources: list[dict[str, str]] = []
    errors: list[str] = []
    anchors: dict[str, Any] = {}
    extra: dict[str, Any] = {
        "clinical_or_therapeutic_authorized": False,
        "drug_or_evidence_ranking": False,
        "human_administration_selected": False,
        "simulation_only": True,
    }

    doc, sha, err = _read_json_file(worktree, rel)
    if doc is None or sha is None:
        return anchors, extra, sources, [err or f"missing {rel}"]

    sources.append({"rel_path": rel, "sha256": sha})
    try:
        sv = doc.get("schema_version")
        if not _is_strict_int(sv) or sv != 1:
            raise ValueError(f"schema_version must be 1, got {sv!r}")
        if doc.get("status") != _GCA_REQUIRED_STATUS:
            raise ValueError(f"unexpected status {doc.get('status')!r}")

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
            raise TypeError("programs must be a non-empty list")
        program_ids: list[str] = []
        seen_programs: set[str] = set()
        for pr in programs:
            if not isinstance(pr, dict):
                raise TypeError("program entry must be an object")
            raw_pid = pr.get("id")
            if (
                not isinstance(raw_pid, str)
                or not raw_pid
                or raw_pid != raw_pid.strip()
                or len(raw_pid) > 80
                or not _is_printable_ascii(raw_pid)
            ):
                raise ValueError("program entry requires trimmed printable ASCII string id")
            if raw_pid in seen_programs:
                raise ValueError(f"duplicate program id {raw_pid!r}")
            seen_programs.add(raw_pid)
            program_ids.append(raw_pid)

        records = doc.get("records")
        if not isinstance(records, list) or not records:
            raise TypeError("records must be a non-empty list")
        seen_record_ids: set[str] = set()
        dataset_ids_set: set[str] = set()
        observed_roles: dict[str, int] = {}
        for rec in records:
            if not isinstance(rec, dict):
                raise TypeError("record entry must be an object")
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
                    raise ValueError(f"record entry requires trimmed printable ASCII string {label}")
            if raw_rid in seen_record_ids:
                raise ValueError(f"duplicate record id {raw_rid!r}")
            seen_record_ids.add(raw_rid)
            dataset_ids_set.add(raw_ds)
            observed_roles[raw_role] = observed_roles.get(raw_role, 0) + 1

        raw_role_counts = doc.get("role_counts")
        if not isinstance(raw_role_counts, dict) or not raw_role_counts:
            raise TypeError("role_counts must be a non-empty object")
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
            if rk in parsed_role_counts:
                raise ValueError(f"duplicate role_counts key {rk!r}")
            parsed_role_counts[rk] = _require_nonneg_int(rv, f"role_counts.{rk}")
        if parsed_role_counts != observed_roles:
            raise ValueError("role_counts must match observed record graph_role tally")

        role_defs = doc.get("role_definitions")
        if not isinstance(role_defs, dict) or not role_defs:
            raise TypeError("role_definitions must be a non-empty object")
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
                raise ValueError("role_definitions values must be non-empty printable ASCII strings")
        if not set(parsed_role_counts.keys()).issubset(set(role_defs.keys())):
            raise ValueError("role_definitions must cover all role_counts keys")

        input_prov = doc.get("input_provenance")
        if not isinstance(input_prov, list) or not input_prov:
            raise TypeError("input_provenance must be a non-empty list")
        seen_prov_paths: set[str] = set()
        for ip in input_prov:
            if not isinstance(ip, dict):
                raise TypeError("input_provenance entry must be an object")
            prov_path = _gca_valid_rel_path(ip.get("path"))
            if prov_path in seen_prov_paths:
                raise ValueError(f"duplicate input_provenance path {prov_path!r}")
            seen_prov_paths.add(prov_path)
            raw_sha = ip.get("sha256")
            if (
                not isinstance(raw_sha, str)
                or SHA256_HEX_RE.fullmatch(raw_sha) is None
                or raw_sha != raw_sha.lower()
            ):
                raise ValueError("input_provenance entry requires lowercase 64-hex sha256")
            arc_limits = ip.get("archive_limits")
            if not isinstance(arc_limits, list) or not arc_limits:
                raise TypeError("input_provenance entry requires non-empty archive_limits list")
            for al in arc_limits:
                if not isinstance(al, str) or not al.strip() or not _is_printable_ascii(al.strip()):
                    raise ValueError("archive_limits entries must be printable ASCII strings")

        limits = doc.get("limits")
        if not isinstance(limits, list) or not limits:
            raise TypeError("limits must be a non-empty list")
        clean_limits: list[str] = []
        for lim in limits:
            if not isinstance(lim, str) or not lim.strip() or not _is_printable_ascii(lim.strip()):
                raise ValueError("limits entries must be printable ASCII strings")
            clean_limits.append(lim.strip())
        if not _gca_limits_prohibit_human_admin(clean_limits):
            raise ValueError("limits must explicitly prohibit human administration")

        dataset_ids = sorted(dataset_ids_set)
        anchors.update(
            {
                "gca_dataset_count": len(dataset_ids),
                "gca_input_provenance_count": len(input_prov),
                "gca_limit_count": len(clean_limits),
                "gca_program_count": len(program_ids),
                "gca_record_count": len(records),
                "gca_role_category_count": len(parsed_role_counts),
            }
        )
        extra["catalog_schema_version"] = 1
        extra["snapshot_date"] = snapshot_date
        extra["status"] = _GCA_REQUIRED_STATUS
        extra["dataset_ids"] = dataset_ids
        extra["program_ids"] = sorted(program_ids)
        extra["role_counts"] = {k: parsed_role_counts[k] for k in sorted(parsed_role_counts.keys())}
    except (KeyError, TypeError, ValueError) as exc:
        errors.append(f"parse error in {rel}: {exc}")

    return anchors, extra, sources, errors


_ADAPTER_DISPATCH = {
    "rural_florida_agriculture": _adapt_rural_florida,
    "follow_me_drone_agent": _adapt_follow_me_drone,
    "habitat_resource_sandbox": _adapt_habitat_sandbox,
    "open_construction_equipment": _adapt_oce,
    "artificial_womb_models": _adapt_artificial_womb,
    "bioprinting_workbench": _adapt_bioprinting,
    "regen_workbench": _adapt_regen_workbench,
    "humanoid_robotics": _adapt_humanoid_robotics,
    "reversible_iris_color_change": _adapt_reversible_iris,
    "base_editing_hub": _adapt_base_editing_hub,
    "anagen": _adapt_anagen,
    "dog_walk_potty_machines": _adapt_dog_walk_potty_machines,
    "unistem_course_simulators": _adapt_unistem_course_simulators,
    "aerial_workload_study": _adapt_aerial_workload_study,
    "geroscience_compound_atlas": _adapt_geroscience_compound_atlas,
}


def compute_repo_feed(
    repo: RepoEntry,
    worktree_path: Path | None,
    *,
    repo_status: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Compute a read-only structured live feed for a repository worktree."""
    if worktree_path is None or not worktree_path.is_dir():
        return {
            "repo_id": repo.id,
            "zone_id": repo.zone_id,
            "adapter": repo.feed_adapter,
            "available": False,
            "digest": None,
            "verified_anchors": {},
            "data": {"status": repo_status or {}},
            "recent_runs": [],
            "recent_sessions": [],
            "sources": [],
            "errors": ["worktree_unavailable"],
        }

    adapter_fn = _ADAPTER_DISPATCH.get(repo.feed_adapter)
    anchors: dict[str, Any] = {}
    data: dict[str, Any] = {}
    sources: list[dict[str, str]] = []
    errors: list[str] = []

    if adapter_fn is not None:
        anchors, data, sources, errors = adapter_fn(worktree_path)

    recent_runs = _read_recent_runs(worktree_path)
    recent_sessions = _read_recent_sessions(worktree_path)
    if repo_status is not None:
        data = {
            **data,
            "git_status": {
                "sync_state": repo_status.get("sync_state"),
                "sim_head": repo_status.get("sim_head"),
                "user_head": repo_status.get("user_head"),
                "ahead": repo_status.get("ahead", 0),
                "behind": repo_status.get("behind", 0),
            },
        }

    digest_payload = json.dumps(
        {
            "anchors": anchors,
            "data": data,
            "sources": sources,
            "recent_runs": [r["run_id"] for r in recent_runs],
            "recent_sessions": [s["session_id"] for s in recent_sessions],
        },
        sort_keys=True,
        separators=(",", ":"),
        ensure_ascii=True,
        allow_nan=False,
    )
    available = (len(sources) > 0) if adapter_fn is not None else True
    return {
        "repo_id": repo.id,
        "zone_id": repo.zone_id,
        "adapter": repo.feed_adapter,
        "available": available,
        "digest": _sha256_bytes(digest_payload.encode("ascii")),
        "verified_anchors": anchors,
        "data": data,
        "recent_runs": recent_runs,
        "recent_sessions": recent_sessions,
        "sources": sources,
        "errors": errors,
    }
