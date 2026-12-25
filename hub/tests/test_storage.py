"""Tests for SQLite WAL versioned save store, runs, and sessions."""

from __future__ import annotations

import hashlib
import json
from pathlib import Path

import pytest

from hub.storage import (
    MAX_SAVE_BYTES,
    HubStorage,
    PayloadTooLargeError,
    StorageValidationError,
    validate_slot_name,
)


def test_storage_wal_mode_and_versioned_saves(tmp_path: Path) -> None:
    db_path = tmp_path / "hub.db"
    store = HubStorage(db_path)
    try:
        assert store.get_journal_mode() == "wal"
        assert store.get_save("autosave") is None
        assert store.get_save_history("autosave") == []

        p1 = json.dumps({"day": 1, "schema": "living-settlement-sim/save/5"}).encode("utf-8")
        r1 = store.put_save("autosave", p1, note="initial")
        assert r1["version"] == 1
        assert r1["slot"] == "autosave"
        assert r1["data"] == {"day": 1, "schema": "living-settlement-sim/save/5"}
        canonical1 = json.dumps(r1["data"], sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode("ascii")
        assert r1["sha256"] == hashlib.sha256(canonical1).hexdigest()

        p2 = json.dumps({"day": 2, "schema": "living-settlement-sim/save/5"}).encode("utf-8")
        r2 = store.put_save("autosave", p2, note="day two")
        assert r2["version"] == 2
        assert r2["sha256"] != r1["sha256"]

        latest = store.get_save("autosave")
        assert latest is not None and latest["version"] == 2 and latest["data"]["day"] == 2

        v1 = store.get_save("autosave", version=1)
        assert v1 is not None and v1["version"] == 1 and v1["data"]["day"] == 1
        assert store.get_save("autosave", version=99) is None

        history = store.get_save_history("autosave")
        assert [h["version"] for h in history] == [2, 1]
    finally:
        store.close()


@pytest.mark.parametrize(
    "bad_slot",
    ["", "../escape", "slot/sub", "slot.json", "bad space", "a" * 65, "s' OR 1=1--"],
)
def test_storage_rejects_invalid_slot_names(tmp_path: Path, bad_slot: str) -> None:
    with pytest.raises(StorageValidationError):
        validate_slot_name(bad_slot)
    store = HubStorage(tmp_path / "hub.db")
    try:
        with pytest.raises(StorageValidationError):
            store.put_save(bad_slot, b'{"ok":true}')
    finally:
        store.close()


def test_storage_rejects_invalid_json_and_oversized_payloads(tmp_path: Path) -> None:
    store = HubStorage(tmp_path / "hub.db")
    try:
        with pytest.raises(StorageValidationError):
            store.put_save("slot1", b"")
        with pytest.raises(StorageValidationError):
            store.put_save("slot1", b"{not valid json")
        with pytest.raises(PayloadTooLargeError):
            store.put_save("slot1", b"x" * (MAX_SAVE_BYTES + 1))
    finally:
        store.close()


def test_storage_records_runs_and_sessions(tmp_path: Path) -> None:
    store = HubStorage(tmp_path / "hub.db")
    try:
        store.record_run(
            {
                "run_id": "20261205T000000Z-check",
                "repo_id": "demo-repo",
                "action_id": "check",
                "status": "succeeded",
                "exit_code": 0,
                "started_at": "2026-12-05T00:00:00Z",
                "finished_at": "2026-12-05T00:00:01Z",
                "duration_ms": 1000,
                "commit_sha": "a" * 40,
                "artifact_rel_path": "settlement-sim/runs/20261205T000000Z-check",
                "params": {"n": 3},
                "summary": {"stdout_preview": "ok"},
            }
        )
        runs = store.list_runs("demo-repo")
        assert len(runs) == 1
        assert runs[0]["action_id"] == "check"
        assert runs[0]["params"] == {"n": 3}

        store.record_session(
            {
                "session_id": "20261205T000002Z-session",
                "repo_id": "demo-repo",
                "summary": "Verified run",
                "commit_sha": "b" * 40,
                "artifact_rel_path": "settlement-sim/sessions/20261205T000002Z-session.json",
                "created_at": "2026-12-05T00:00:02Z",
                "payload": {"summary": "Verified run"},
            }
        )
        sessions = store.list_sessions("demo-repo")
        assert len(sessions) == 1
        assert sessions[0]["summary"] == "Verified run"
    finally:
        store.close()


def test_storage_rejects_deeply_nested_json_depth_and_recursion(tmp_path: Path) -> None:
    store = HubStorage(tmp_path / "hub.db")
    try:
        for depth in (80, 25000):
            nested = (("[" * depth) + ("]" * depth)).encode("ascii")
            with pytest.raises(StorageValidationError):
                store.put_save("slot_nested", nested)
    finally:
        store.close()
