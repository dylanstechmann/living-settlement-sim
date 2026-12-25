"""Tests for SQLite WAL versioned save store, runs, and sessions."""

from __future__ import annotations

import hashlib
import json
from pathlib import Path

import pytest

from hub.json_guard import (
    MAX_HUB_JSON_DEPTH,
    JsonDepthError,
    check_raw_json_nesting_depth,
    loads_bounded,
)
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


def _nested_dict_json(depth: int) -> str:
    return ('{"a":' * depth) + "1" + ("}" * depth)


def _nested_list_json(depth: int) -> str:
    return ("[" * depth) + ("]" * depth)


def test_json_guard_exact_boundaries_dicts_strings_and_unclosed() -> None:
    # Exact boundary: depth == 64 succeeds for lists, dicts, and alternating containers
    for raw in (
        _nested_list_json(MAX_HUB_JSON_DEPTH),
        _nested_dict_json(MAX_HUB_JSON_DEPTH),
        ('{"a":[' * (MAX_HUB_JSON_DEPTH // 2)) + "1" + ("]}" * (MAX_HUB_JSON_DEPTH // 2)),
    ):
        parsed = loads_bounded(raw)
        assert parsed is not None

    # Closing-delimiter decrement: many sequential containers (> max_depth total opens)
    # and repeated depth-64 subtrees MUST succeed without spuriously tripping the depth guard.
    wide_siblings = "[" + ",".join("{}" for _ in range(200)) + "]"
    assert len(loads_bounded(wide_siblings)) == 200
    subtree_63 = _nested_list_json(MAX_HUB_JSON_DEPTH - 1)
    repeated_depth64 = "[" + ",".join(subtree_63 for _ in range(5)) + "]"
    assert len(loads_bounded(repeated_depth64)) == 5

    # Unmatched leading closing delimiters MUST hit the zero-floor (never go negative)
    # so 65 subsequent opens still fail deterministically with JsonDepthError.
    for adversarial in (
        ("]" * 100) + ("[" * (MAX_HUB_JSON_DEPTH + 1)),
        ("}" * 100) + ("{" * (MAX_HUB_JSON_DEPTH + 1)),
        "[]" + ("]" * 100) + ("[" * (MAX_HUB_JSON_DEPTH + 1)),
        "{}" + ("}" * 100) + ("{" * (MAX_HUB_JSON_DEPTH + 1)),
    ):
        with pytest.raises(JsonDepthError, match=rf"exceeds maximum \({MAX_HUB_JSON_DEPTH}\)"):
            check_raw_json_nesting_depth(adversarial)
        with pytest.raises(JsonDepthError, match=rf"exceeds maximum \({MAX_HUB_JSON_DEPTH}\)"):
            loads_bounded(adversarial)

    # Exact boundary: depth == 65 fails deterministically with JsonDepthError
    for raw in (
        _nested_list_json(MAX_HUB_JSON_DEPTH + 1),
        _nested_dict_json(MAX_HUB_JSON_DEPTH + 1),
        ('{"a":[' * (MAX_HUB_JSON_DEPTH // 2)) + "[1]" + ("]}" * (MAX_HUB_JSON_DEPTH // 2)),
        '{"a":' + ("[" * 25000),  # unclosed deep payload: pre-parse rejects before json.loads
    ):
        with pytest.raises(JsonDepthError, match=rf"exceeds maximum \({MAX_HUB_JSON_DEPTH}\)"):
            loads_bounded(raw)

    # Container delimiters inside string literals do not count toward nesting depth
    str_with_brackets = '{"s":"' + ("[" * 200) + '\\"[[[\\\\"}'
    assert loads_bounded(str_with_brackets) == {"s": ("[" * 200) + '"[[[\\'}
    # Non-bracket tokens immediately preceding quoted brackets must NOT swallow the opening quote
    check_raw_json_nesting_depth('123 "' + ("[" * 200) + '"')
    # Escaped backslash immediately before closing quote properly ends string before deep nesting
    with pytest.raises(JsonDepthError):
        loads_bounded('{"s":"\\\\","x":' + _nested_dict_json(MAX_HUB_JSON_DEPTH) + "}")
    # max_depth=0 allows JSON scalars and rejects any container
    assert loads_bounded("42", max_depth=0) == 42
    with pytest.raises(JsonDepthError):
        loads_bounded("[]", max_depth=0)

    # Non-standard JSON constants and float64 overflow literals fail closed
    for bad in ('{"x": NaN}', '{"x": Infinity}', '{"x": -Infinity}'):
        with pytest.raises(ValueError, match="non-standard JSON constant"):
            loads_bounded(bad)
    for overflow in ('{"x": 1e309}', '{"x": -1e309}', "[1e9999]", "-1e500"):
        with pytest.raises(ValueError, match="non-finite JSON float"):
            loads_bounded(overflow)
    # Finite extreme floats and subnormal underflow to 0.0 remain valid
    assert loads_bounded('{"hi": 1e308, "lo": -1e308, "tiny": 1e-400}') == {
        "hi": 1e308,
        "lo": -1e308,
        "tiny": 0.0,
    }
    with pytest.raises(ValueError):
        check_raw_json_nesting_depth("{}", max_depth=-1)


def test_storage_rejects_deeply_nested_json_depth_and_recursion(tmp_path: Path) -> None:
    store = HubStorage(tmp_path / "hub.db")
    try:
        # Exact depth 64 succeeds for both list and dict payloads
        r_ok = store.put_save("slot_depth64", _nested_dict_json(MAX_HUB_JSON_DEPTH).encode("ascii"))
        assert r_ok["version"] == 1

        # Exact depth 65, 80, 25000 (both list & dict & unclosed) fail with deterministic detail
        expected_detail = f"JSON nesting depth exceeds maximum ({MAX_HUB_JSON_DEPTH})"
        bad_payloads = [
            _nested_list_json(MAX_HUB_JSON_DEPTH + 1).encode("ascii"),
            _nested_dict_json(MAX_HUB_JSON_DEPTH + 1).encode("ascii"),
            _nested_list_json(80).encode("ascii"),
            _nested_list_json(25000).encode("ascii"),
            (b'{"a":' + (b"[" * 25000)),
        ]
        for payload in bad_payloads:
            with pytest.raises(StorageValidationError) as exc_info:
                store.put_save("slot_nested", payload)
            assert str(exc_info.value) == expected_detail

        # Float64 overflow literals fail closed in HubStorage.put_save()
        for overflow_raw in (b'{"x": 1e309}', b'{"x": -1e309}'):
            with pytest.raises(StorageValidationError):
                store.put_save("slot_overflow", overflow_raw)
    finally:
        store.close()
