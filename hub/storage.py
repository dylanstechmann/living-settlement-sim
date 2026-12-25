"""SQLite WAL storage for versioned saves, action runs, and lab sessions."""

from __future__ import annotations

import hashlib
import json
import re
import sqlite3
import threading
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

SLOT_NAME_RE = re.compile(r"^[a-zA-Z0-9_-]{1,64}$")
MAX_SAVE_BYTES = 2 * 1024 * 1024  # 2 MiB
MAX_SQLITE_INT = (1 << 63) - 1
MAX_HUB_JSON_DEPTH = 64


def _reject_json_constant(token: str) -> Any:
    raise ValueError(f"non-standard JSON constant not allowed: {token}")


def check_json_nesting_depth(value: Any, max_depth: int = MAX_HUB_JSON_DEPTH) -> None:
    """Iteratively reject JSON payloads nested deeper than max_depth (Python 3.12 & 3.15+ safe)."""
    stack: list[tuple[Any, int]] = [(value, 0)]
    while stack:
        node, depth = stack.pop()
        if isinstance(node, dict):
            next_depth = depth + 1
            if next_depth > max_depth:
                raise ValueError(f"JSON nesting depth exceeds maximum ({max_depth})")
            for child in node.values():
                if isinstance(child, (dict, list)):
                    stack.append((child, next_depth))
        elif isinstance(node, list):
            next_depth = depth + 1
            if next_depth > max_depth:
                raise ValueError(f"JSON nesting depth exceeds maximum ({max_depth})")
            for child in node:
                if isinstance(child, (dict, list)):
                    stack.append((child, next_depth))


class StorageValidationError(ValueError):
    """Raised when save slot name or JSON payload fails validation."""


class PayloadTooLargeError(ValueError):
    """Raised when a save payload exceeds MAX_SAVE_BYTES."""


def utc_now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def validate_slot_name(slot: str) -> str:
    if not isinstance(slot, str) or not SLOT_NAME_RE.fullmatch(slot):
        raise StorageValidationError("slot must match ^[a-zA-Z0-9_-]{1,64}$")
    return slot


class HubStorage:
    """Thread-safe SQLite WAL store for saves, runs, and session commits."""

    def __init__(self, db_path: Path) -> None:
        self.db_path = db_path.resolve()
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = threading.Lock()
        self._conn = sqlite3.connect(
            str(self.db_path),
            check_same_thread=False,
            isolation_level=None,
        )
        self._conn.row_factory = sqlite3.Row
        self._init_schema()

    def _init_schema(self) -> None:
        with self._lock:
            self._conn.execute("PRAGMA journal_mode = WAL;")
            self._conn.execute("PRAGMA foreign_keys = ON;")
            self._conn.execute("PRAGMA busy_timeout = 5000;")
            self._conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS save_versions (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    slot TEXT NOT NULL,
                    version INTEGER NOT NULL,
                    sha256 TEXT NOT NULL,
                    size_bytes INTEGER NOT NULL,
                    payload_json TEXT NOT NULL,
                    note TEXT NOT NULL DEFAULT '',
                    created_at TEXT NOT NULL,
                    UNIQUE(slot, version)
                );
                CREATE INDEX IF NOT EXISTS idx_save_versions_slot_ver
                    ON save_versions(slot, version DESC);

                CREATE TABLE IF NOT EXISTS runs (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    run_id TEXT NOT NULL UNIQUE,
                    repo_id TEXT NOT NULL,
                    action_id TEXT NOT NULL,
                    status TEXT NOT NULL,
                    exit_code INTEGER,
                    started_at TEXT NOT NULL,
                    finished_at TEXT NOT NULL,
                    duration_ms INTEGER NOT NULL,
                    commit_sha TEXT,
                    artifact_rel_path TEXT,
                    params_json TEXT NOT NULL,
                    summary_json TEXT NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_runs_repo_started
                    ON runs(repo_id, started_at DESC);

                CREATE TABLE IF NOT EXISTS sessions (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    session_id TEXT NOT NULL UNIQUE,
                    repo_id TEXT NOT NULL,
                    summary TEXT NOT NULL,
                    commit_sha TEXT,
                    artifact_rel_path TEXT,
                    created_at TEXT NOT NULL,
                    payload_json TEXT NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_sessions_repo_created
                    ON sessions(repo_id, created_at DESC);

                CREATE TABLE IF NOT EXISTS promotions (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    contribution_id TEXT NOT NULL,
                    repo_id TEXT NOT NULL,
                    save_id TEXT NOT NULL,
                    save_version INTEGER,
                    sim_sha TEXT NOT NULL,
                    repo_sha TEXT NOT NULL,
                    direction TEXT NOT NULL,
                    author_mode TEXT NOT NULL,
                    author_handle TEXT NOT NULL,
                    relpath TEXT NOT NULL,
                    sha256 TEXT NOT NULL,
                    commit_sha TEXT,
                    created_at TEXT NOT NULL,
                    review_status TEXT NOT NULL DEFAULT 'pending_owner_review',
                    UNIQUE(repo_id, contribution_id)
                );
                CREATE INDEX IF NOT EXISTS idx_promotions_repo_id
                    ON promotions(repo_id, id DESC);
                """
            )

    def close(self) -> None:
        with self._lock:
            self._conn.close()

    def get_journal_mode(self) -> str:
        with self._lock:
            row = self._conn.execute("PRAGMA journal_mode;").fetchone()
            return str(row[0]).lower() if row else ""

    def put_save(self, slot: str, raw_bytes: bytes, *, note: str = "") -> dict[str, Any]:
        validate_slot_name(slot)
        if len(raw_bytes) > MAX_SAVE_BYTES:
            raise PayloadTooLargeError(f"save payload exceeds {MAX_SAVE_BYTES} bytes")
        if len(raw_bytes) == 0:
            raise StorageValidationError("save payload must not be empty")
        try:
            text = raw_bytes.decode("utf-8")
            parsed = json.loads(text, parse_constant=_reject_json_constant)
            check_json_nesting_depth(parsed)
        except (UnicodeDecodeError, ValueError, RecursionError) as exc:
            raise StorageValidationError(f"save payload must be valid UTF-8 JSON: {exc}") from exc

        try:
            canonical_text = json.dumps(
                parsed,
                sort_keys=True,
                separators=(",", ":"),
                ensure_ascii=True,
                allow_nan=False,
            )
        except ValueError as exc:
            raise StorageValidationError(f"save payload contains invalid JSON values: {exc}") from exc
        canonical_bytes = canonical_text.encode("ascii")
        if len(canonical_bytes) > MAX_SAVE_BYTES:
            raise PayloadTooLargeError(f"canonical save payload exceeds {MAX_SAVE_BYTES} bytes")

        digest = hashlib.sha256(canonical_bytes).hexdigest()
        clean_note = str(note or "")[:256]
        created_at = utc_now_iso()

        with self._lock:
            self._conn.execute("BEGIN IMMEDIATE;")
            try:
                row = self._conn.execute(
                    "SELECT COALESCE(MAX(version), 0) + 1 AS next_ver FROM save_versions WHERE slot = ?;",
                    (slot,),
                ).fetchone()
                next_version = int(row["next_ver"])
                self._conn.execute(
                    """
                    INSERT INTO save_versions (slot, version, sha256, size_bytes, payload_json, note, created_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?);
                    """,
                    (slot, next_version, digest, len(canonical_bytes), canonical_text, clean_note, created_at),
                )
                self._conn.execute("COMMIT;")
            except BaseException:
                self._conn.execute("ROLLBACK;")
                raise

        return {
            "slot": slot,
            "version": next_version,
            "sha256": digest,
            "size_bytes": len(canonical_bytes),
            "note": clean_note,
            "created_at": created_at,
            "data": parsed,
        }

    def get_save(self, slot: str, *, version: int | None = None) -> dict[str, Any] | None:
        validate_slot_name(slot)
        if version is not None:
            if not isinstance(version, int) or isinstance(version, bool) or not (1 <= version <= MAX_SQLITE_INT):
                raise StorageValidationError(f"version must be an integer between 1 and {MAX_SQLITE_INT}")
        with self._lock:
            if version is None:
                row = self._conn.execute(
                    """
                    SELECT slot, version, sha256, size_bytes, payload_json, note, created_at
                    FROM save_versions
                    WHERE slot = ?
                    ORDER BY version DESC
                    LIMIT 1;
                    """,
                    (slot,),
                ).fetchone()
            else:
                row = self._conn.execute(
                    """
                    SELECT slot, version, sha256, size_bytes, payload_json, note, created_at
                    FROM save_versions
                    WHERE slot = ? AND version = ?;
                    """,
                    (slot, int(version)),
                ).fetchone()

        if row is None:
            return None
        return {
            "slot": row["slot"],
            "version": int(row["version"]),
            "sha256": row["sha256"],
            "size_bytes": int(row["size_bytes"]),
            "note": row["note"],
            "created_at": row["created_at"],
            "data": json.loads(row["payload_json"]),
        }

    def get_save_history(self, slot: str, *, limit: int = 100) -> list[dict[str, Any]]:
        validate_slot_name(slot)
        with self._lock:
            rows = self._conn.execute(
                """
                SELECT version, sha256, size_bytes, note, created_at
                FROM save_versions
                WHERE slot = ?
                ORDER BY version DESC
                LIMIT ?;
                """,
                (slot, max(1, min(int(limit), 500))),
            ).fetchall()
        return [
            {
                "version": int(r["version"]),
                "sha256": r["sha256"],
                "size_bytes": int(r["size_bytes"]),
                "note": r["note"],
                "created_at": r["created_at"],
            }
            for r in rows
        ]

    def get_latest_save_meta(self) -> dict[str, Any] | None:
        """Return strictly non-sensitive metadata from the newest save version, or None."""
        with self._lock:
            row = self._conn.execute(
                """
                SELECT slot, version, size_bytes, payload_json, created_at
                FROM save_versions
                ORDER BY id DESC
                LIMIT 1;
                """
            ).fetchone()
        if row is None:
            return None

        try:
            doc = json.loads(row["payload_json"])
        except ValueError:
            doc = {}
        if not isinstance(doc, dict):
            doc = {}

        day_num = 1
        clock = doc.get("clock")
        if isinstance(clock, dict) and isinstance(clock.get("sim_hours"), (int, float)) and not isinstance(clock.get("sim_hours"), bool):
            sim_h = float(clock["sim_hours"])
            if sim_h >= 0.0:
                day_num = int(sim_h // 24.0) + 1
        elif isinstance(doc.get("sim_hours"), (int, float)) and not isinstance(doc.get("sim_hours"), bool):
            sim_h = float(doc["sim_hours"])
            if sim_h >= 0.0:
                day_num = int(sim_h // 24.0) + 1
        elif isinstance(doc.get("day"), int) and not isinstance(doc.get("day"), bool) and int(doc["day"]) >= 1:
            day_num = int(doc["day"])

        raw_biome = doc.get("biome_id")
        biome_id = str(raw_biome).strip()[:64] if isinstance(raw_biome, str) and raw_biome.strip() else "earth_underground_fl"

        fleet_count = 0
        experiment_count = 0
        robots_section = doc.get("robots")
        if isinstance(robots_section, dict):
            fleet_map = robots_section.get("robots")
            if isinstance(fleet_map, dict):
                fleet_count = len(fleet_map)
            exp_runs = robots_section.get("experiment_runs")
            if isinstance(exp_runs, list):
                experiment_count = len(exp_runs)

        raw_schema = doc.get("schema")
        schema_str = str(raw_schema).strip()[:64] if isinstance(raw_schema, str) and raw_schema.strip() else "unknown"

        return {
            "slot": str(row["slot"]),
            "version": int(row["version"]),
            "updated_at": str(row["created_at"]),
            "bytes": int(row["size_bytes"]),
            "schema": schema_str,
            "day": day_num,
            "biome_id": biome_id,
            "fleet_count": fleet_count,
            "experiment_count": experiment_count,
        }

    def record_run(self, record: dict[str, Any]) -> None:
        with self._lock:
            self._conn.execute("BEGIN IMMEDIATE;")
            try:
                self._conn.execute(
                    """
                    INSERT INTO runs (
                        run_id, repo_id, action_id, status, exit_code,
                        started_at, finished_at, duration_ms, commit_sha,
                        artifact_rel_path, params_json, summary_json
                    )
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """,
                    (
                        str(record["run_id"]),
                        str(record["repo_id"]),
                        str(record["action_id"]),
                        str(record["status"]),
                        record.get("exit_code"),
                        str(record["started_at"]),
                        str(record["finished_at"]),
                        int(record["duration_ms"]),
                        record.get("commit_sha"),
                        record.get("artifact_rel_path"),
                        json.dumps(record.get("params", {}), sort_keys=True, ensure_ascii=True, allow_nan=False),
                        json.dumps(record.get("summary", {}), sort_keys=True, ensure_ascii=True, allow_nan=False),
                    ),
                )
                self._conn.execute("COMMIT;")
            except BaseException:
                self._conn.execute("ROLLBACK;")
                raise

    def list_runs(self, repo_id: str, *, limit: int = 20) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute(
                """
                SELECT run_id, repo_id, action_id, status, exit_code,
                       started_at, finished_at, duration_ms, commit_sha,
                       artifact_rel_path, params_json, summary_json
                FROM runs
                WHERE repo_id = ?
                ORDER BY id DESC
                LIMIT ?;
                """,
                (repo_id, max(1, min(int(limit), 200))),
            ).fetchall()
        return [
            {
                "run_id": r["run_id"],
                "repo_id": r["repo_id"],
                "action_id": r["action_id"],
                "status": r["status"],
                "exit_code": r["exit_code"],
                "started_at": r["started_at"],
                "finished_at": r["finished_at"],
                "duration_ms": int(r["duration_ms"]),
                "commit_sha": r["commit_sha"],
                "artifact_rel_path": r["artifact_rel_path"],
                "params": json.loads(r["params_json"]),
                "summary": json.loads(r["summary_json"]),
            }
            for r in rows
        ]

    def record_session(self, record: dict[str, Any]) -> None:
        with self._lock:
            self._conn.execute("BEGIN IMMEDIATE;")
            try:
                self._conn.execute(
                    """
                    INSERT INTO sessions (
                        session_id, repo_id, summary, commit_sha,
                        artifact_rel_path, created_at, payload_json
                    )
                    VALUES (?, ?, ?, ?, ?, ?, ?);
                    """,
                    (
                        str(record["session_id"]),
                        str(record["repo_id"]),
                        str(record["summary"]),
                        record.get("commit_sha"),
                        record.get("artifact_rel_path"),
                        str(record["created_at"]),
                        json.dumps(record.get("payload", {}), sort_keys=True, ensure_ascii=True, allow_nan=False),
                    ),
                )
                self._conn.execute("COMMIT;")
            except BaseException:
                self._conn.execute("ROLLBACK;")
                raise

    def list_sessions(self, repo_id: str, *, limit: int = 20) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute(
                """
                SELECT session_id, repo_id, summary, commit_sha,
                       artifact_rel_path, created_at, payload_json
                FROM sessions
                WHERE repo_id = ?
                ORDER BY id DESC
                LIMIT ?;
                """,
                (repo_id, max(1, min(int(limit), 200))),
            ).fetchall()
        return [
            {
                "session_id": r["session_id"],
                "repo_id": r["repo_id"],
                "summary": r["summary"],
                "commit_sha": r["commit_sha"],
                "artifact_rel_path": r["artifact_rel_path"],
                "created_at": r["created_at"],
                "payload": json.loads(r["payload_json"]),
            }
            for r in rows
        ]

    def list_save_slots(self, *, limit: int = 50) -> list[dict[str, Any]]:
        """Return latest metadata for every saved slot stored in Hub SQLite."""
        lim = max(1, min(int(limit), 200))
        with self._lock:
            rows = self._conn.execute(
                """
                SELECT sv.slot, sv.version, sv.sha256, sv.size_bytes, sv.payload_json, sv.note, sv.created_at
                FROM save_versions sv
                INNER JOIN (
                    SELECT slot, MAX(version) AS max_ver
                    FROM save_versions
                    GROUP BY slot
                ) latest
                ON sv.slot = latest.slot AND sv.version = latest.max_ver
                ORDER BY sv.id DESC
                LIMIT ?;
                """,
                (lim,),
            ).fetchall()

        results: list[dict[str, Any]] = []
        for row in rows:
            try:
                doc = json.loads(row["payload_json"])
            except ValueError:
                doc = {}
            if not isinstance(doc, dict):
                doc = {}

            day_num = 1
            clock = doc.get("clock")
            if (
                isinstance(clock, dict)
                and isinstance(clock.get("sim_hours"), (int, float))
                and not isinstance(clock.get("sim_hours"), bool)
                and float(clock["sim_hours"]) >= 0.0
            ):
                day_num = int(float(clock["sim_hours"]) // 24.0) + 1
            elif (
                isinstance(doc.get("sim_hours"), (int, float))
                and not isinstance(doc.get("sim_hours"), bool)
                and float(doc["sim_hours"]) >= 0.0
            ):
                day_num = int(float(doc["sim_hours"]) // 24.0) + 1
            elif isinstance(doc.get("day"), int) and not isinstance(doc.get("day"), bool) and int(doc["day"]) >= 1:
                day_num = int(doc["day"])

            raw_biome = doc.get("biome_id")
            biome_id = str(raw_biome).strip()[:64] if isinstance(raw_biome, str) and raw_biome.strip() else "earth_underground_fl"
            robots_section = doc.get("robots")
            exp_count = 0
            fleet_count = 0
            if isinstance(robots_section, dict):
                if isinstance(robots_section.get("robots"), dict):
                    fleet_count = len(robots_section["robots"])
                if isinstance(robots_section.get("experiment_runs"), list):
                    exp_count = len(robots_section["experiment_runs"])

            results.append(
                {
                    "slot": str(row["slot"]),
                    "version": int(row["version"]),
                    "sha256": str(row["sha256"]),
                    "size_bytes": int(row["size_bytes"]),
                    "note": str(row["note"] or ""),
                    "created_at": str(row["created_at"]),
                    "schema": str(doc.get("schema") or "unknown")[:64],
                    "day": day_num,
                    "biome_id": biome_id,
                    "fleet_count": fleet_count,
                    "experiment_count": exp_count,
                }
            )
        return results

    def record_promotion(self, record: dict[str, Any]) -> dict[str, Any]:
        """Insert or update a promoted contribution ledger row in SQLite."""
        contribution_id = str(record["contribution_id"])
        repo_id = str(record["repo_id"])
        save_id = str(record["save_id"])
        raw_sv = record.get("save_version")
        save_version = int(raw_sv) if isinstance(raw_sv, int) and not isinstance(raw_sv, bool) and raw_sv >= 1 else None
        sim_sha = str(record["sim_sha"])
        repo_sha = str(record["repo_sha"])
        direction = str(record["direction"])
        author_mode = str(record["author_mode"])
        author_handle = str(record["author_handle"])
        relpath = str(record["relpath"])
        sha256 = str(record["sha256"])
        commit_sha = str(record.get("commit_sha") or "") or None
        created_at = str(record.get("created_at") or utc_now_iso())
        review_status = str(record.get("review_status") or "pending_owner_review")

        with self._lock:
            self._conn.execute("BEGIN IMMEDIATE;")
            try:
                self._conn.execute(
                    """
                    INSERT INTO promotions (
                        contribution_id, repo_id, save_id, save_version,
                        sim_sha, repo_sha, direction, author_mode, author_handle,
                        relpath, sha256, commit_sha, created_at, review_status
                    )
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(repo_id, contribution_id) DO UPDATE SET
                        save_version = COALESCE(excluded.save_version, promotions.save_version),
                        commit_sha = COALESCE(excluded.commit_sha, promotions.commit_sha),
                        review_status = CASE
                            WHEN excluded.commit_sha IS NOT NULL OR promotions.commit_sha IS NOT NULL THEN excluded.review_status
                            ELSE promotions.review_status
                        END;
                    """,
                    (
                        contribution_id,
                        repo_id,
                        save_id,
                        save_version,
                        sim_sha,
                        repo_sha,
                        direction,
                        author_mode,
                        author_handle,
                        relpath,
                        sha256,
                        commit_sha,
                        created_at,
                        review_status,
                    ),
                )
                self._conn.execute("COMMIT;")
            except BaseException:
                self._conn.execute("ROLLBACK;")
                raise

        return {
            "contribution_id": contribution_id,
            "repo_id": repo_id,
            "save_id": save_id,
            "save_version": save_version,
            "sim_sha": sim_sha,
            "repo_sha": repo_sha,
            "direction": direction,
            "author_mode": author_mode,
            "author_handle": author_handle,
            "relpath": relpath,
            "sha256": sha256,
            "commit_sha": commit_sha or "",
            "created_at": created_at,
            "review_status": review_status,
        }

    def list_promotions(
        self,
        *,
        repo_id: str | None = None,
        author_mode: str | None = None,
        limit: int = 50,
    ) -> list[dict[str, Any]]:
        lim = max(1, min(int(limit), 200))
        clauses: list[str] = []
        params: list[Any] = []
        if repo_id:
            clauses.append("repo_id = ?")
            params.append(str(repo_id))
        if author_mode:
            clauses.append("author_mode = ?")
            params.append(str(author_mode))
        where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        params.append(lim)

        with self._lock:
            rows = self._conn.execute(
                f"""
                SELECT contribution_id, repo_id, save_id, save_version,
                       sim_sha, repo_sha, direction, author_mode, author_handle,
                       relpath, sha256, commit_sha, created_at, review_status
                FROM promotions
                {where_sql}
                ORDER BY id DESC
                LIMIT ?;
                """,
                tuple(params),
            ).fetchall()

        return [
            {
                "contribution_id": r["contribution_id"],
                "repo_id": r["repo_id"],
                "save_id": r["save_id"],
                "save_version": r["save_version"],
                "sim_sha": r["sim_sha"],
                "repo_sha": r["repo_sha"],
                "direction": r["direction"],
                "author_mode": r["author_mode"],
                "author_handle": r["author_handle"],
                "relpath": r["relpath"],
                "sha256": r["sha256"],
                "commit_sha": r["commit_sha"] or "",
                "created_at": r["created_at"],
                "review_status": r["review_status"],
            }
            for r in rows
        ]

    def get_promotion_counts_by_repo(self) -> dict[str, int]:
        with self._lock:
            rows = self._conn.execute(
                """
                SELECT repo_id, COUNT(*) AS cnt
                FROM promotions
                GROUP BY repo_id;
                """
            ).fetchall()
        return {str(r["repo_id"]): int(r["cnt"]) for r in rows}
