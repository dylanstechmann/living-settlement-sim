"""Tests for isolated git worktrees, 5-second watcher, actions, sessions, and guarded merge."""

from __future__ import annotations

import json
import os
import shutil
import sys
from pathlib import Path
from typing import Any

import pytest

from hub.registry import validate_registry_data
from hub.storage import HubStorage
from hub.tests.conftest import commit_file, git_run, init_temp_repo, make_repo_spec
from hub.worktrees import (
    OUTPUT_CAP_BYTES,
    SIM_BRANCH,
    HubOperationError,
    WorktreeManager,
    _is_windows_drive_or_unc_path,
)


def _make_manager(
    tmp_path: Path,
    workspace: Path,
    repo_specs: list[dict[str, Any]],
    *,
    data_dir: Path | None = None,
    push_enabled: bool = False,
) -> tuple[WorktreeManager, HubStorage, list[tuple[str, dict[str, Any]]]]:
    dd = data_dir if data_dir is not None else (tmp_path / "data")
    dd.mkdir(parents=True, exist_ok=True)
    reg = validate_registry_data(
        {"schema": "living-settlement-hub/registry/1", "repos": repo_specs},
        workspace_dir=workspace,
    )
    storage = HubStorage(dd / "hub.db")
    events: list[tuple[str, dict[str, Any]]] = []

    async def _emit(ev_type: str, payload: dict[str, Any]) -> None:
        events.append((ev_type, payload))

    mgr = WorktreeManager(
        workspace_dir=workspace,
        data_dir=dd,
        registry=reg,
        storage=storage,
        emit_event=_emit,
        push_enabled=push_enabled,
        watch_interval=0.1,
    )
    return mgr, storage, events


@pytest.mark.asyncio
async def test_worktree_isolation_preserves_user_checkout_and_prior_sim_commits(tmp_path: Path) -> None:
    ws = tmp_path / "ws"
    ws.mkdir()
    user_repo = init_temp_repo(ws, "alpha", {"README.md": "hello\n", "data.txt": "v1\n"})
    # Add an untracked user note to confirm hub NEVER touches user files/index/HEAD.
    (user_repo / "draft.txt").write_text("my uncommitted draft\n", encoding="utf-8")
    initial_head = git_run(user_repo, "rev-parse", "HEAD").stdout.strip()
    initial_status = git_run(user_repo, "status", "--porcelain").stdout

    spec = make_repo_spec(
        "alpha",
        actions=[
            {
                "id": "echo_ok",
                "argv": [sys.executable, "-c", "print('ran-ok')"],
                "params": {},
                "timeout_sec": 30,
            }
        ],
    )
    mgr, storage, _events = _make_manager(tmp_path, ws, [spec])
    try:
        await mgr.initialize()
        status = mgr.get_repo("alpha")
        assert status["sync_state"] == "synced"
        assert status["user_head"] == initial_head
        assert status["sim_head"] == initial_head
        assert status["user_dirty"] is True

        # Run an action to create a commit on settlement-sim/live
        res = await mgr.run_action("alpha", "echo_ok", {})
        sim_commit_1 = res["run"]["commit_sha"]
        assert sim_commit_1 != initial_head

        # User repo MUST remain 100% untouched (files, index, status, HEAD)
        assert git_run(user_repo, "rev-parse", "HEAD").stdout.strip() == initial_head
        assert git_run(user_repo, "status", "--porcelain").stdout == initial_status
        assert (user_repo / "draft.txt").read_text(encoding="utf-8") == "my uncommitted draft\n"
        assert not (user_repo / "settlement-sim").exists()

        # Delete the worktree directory and re-initialize a fresh manager -> must preserve sim_commit_1!
        wt_path = mgr.get_worktree_path("alpha")
        shutil.rmtree(wt_path)
    finally:
        storage.close()

    mgr2, storage2, _events2 = _make_manager(tmp_path, ws, [spec])
    try:
        await mgr2.initialize()
        status2 = mgr2.get_repo("alpha")
        assert status2["worktree_ready"] is True
        assert status2["sim_head"] == sim_commit_1
        assert status2["ahead"] == 1
        assert status2["sync_state"] == "ahead"
    finally:
        storage2.close()


@pytest.mark.asyncio
async def test_missing_sibling_repo_handled_gracefully(tmp_path: Path) -> None:
    ws = tmp_path / "ws"
    ws.mkdir()
    spec = make_repo_spec("nonexistent-repo")
    mgr, storage, _events = _make_manager(tmp_path, ws, [spec])
    try:
        await mgr.initialize()
        st = mgr.get_repo("nonexistent-repo")
        assert st["sync_state"] == "missing"
        assert st["worktree_ready"] is False
        assert st["user_head"] is None
    finally:
        storage.close()


@pytest.mark.asyncio
async def test_action_execution_env_allowlist_artifacts_timeout_and_output_cap(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("HUB_TEST_SECRET_ENV", "super-secret-value")
    ws = tmp_path / "ws"
    ws.mkdir()
    # Intentionally init WITHOUT git user.name/user.email to verify fallback author works.
    user_repo = init_temp_repo(
        ws,
        "runner",
        {
            "check.py": (
                "import os, sys\n"
                "print('ARG=' + sys.argv[1])\n"
                "print('SECRET_PRESENT=' + str('HUB_TEST_SECRET_ENV' in os.environ))\n"
                "print('NO_BYTECODE=' + os.environ.get('PYTHONDONTWRITEBYTECODE', ''))\n"
            ),
            "big.py": "import sys; sys.stdout.write('A' * 400000)\n",
            "slow.py": (
                "import subprocess, sys, time\n"
                "subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(30)'])\n"
                "time.sleep(30)\n"
            ),
        },
        configure_user=False,
    )
    spec = make_repo_spec(
        "runner",
        actions=[
            {
                "id": "run_check",
                "argv": [sys.executable, "check.py", "{tag}"],
                "params": {
                    "tag": {"type": "string", "required": True, "pattern": "^[a-z0-9_-]{1,32}$"},
                },
                "timeout_sec": 30,
            },
            {
                "id": "run_big",
                "argv": [sys.executable, "big.py"],
                "params": {},
                "timeout_sec": 30,
            },
            {
                "id": "run_slow",
                "argv": [sys.executable, "slow.py"],
                "params": {},
                "timeout_sec": 1,
            },
        ],
    )
    mgr, storage, events = _make_manager(tmp_path, ws, [spec])
    try:
        await mgr.initialize()
        wt_path = mgr.get_worktree_path("runner")
        # Place an unrelated untracked file in worktree to confirm ONLY settlement-sim/runs/... is staged.
        (wt_path / "unrelated.tmp").write_text("do not stage\n", encoding="utf-8")

        res = await mgr.run_action("runner", "run_check", {"tag": "exp_7"})
        assert res["run"]["status"] == "succeeded"
        assert res["run"]["exit_code"] == 0
        assert "ARG=exp_7" in res["stdout"]
        assert "SECRET_PRESENT=False" in res["stdout"]
        assert "NO_BYTECODE=1" in res["stdout"]

        rel_dir = res["run"]["artifact_rel_path"]
        assert rel_dir.startswith("settlement-sim/runs/")
        meta_path = wt_path / rel_dir / "meta.json"
        meta_raw = meta_path.read_text(encoding="ascii")
        meta = json.loads(meta_raw)
        assert meta["action_id"] == "run_check"
        assert meta["params"] == {"tag": "exp_7"}
        # Zero host paths leaked into meta.json
        assert str(tmp_path) not in meta_raw
        assert "/" + "workspace/" not in meta_raw
        assert "/" + "home/" not in meta_raw
        # Ensure unrelated.tmp was NOT committed
        committed_files = git_run(wt_path, "show", "--name-only", "--pretty=format:", "HEAD").stdout.splitlines()
        assert all(f.startswith(rel_dir) for f in committed_files if f)
        assert "unrelated.tmp" not in committed_files
        (wt_path / "unrelated.tmp").unlink()

        # Verify action events emitted
        ev_types = [e[0] for e in events]
        assert "repo.action_completed" in ev_types
        assert "repo.updated" in ev_types

        # Verify SQLite recorded run
        db_runs = storage.list_runs("runner")
        assert len(db_runs) == 1 and db_runs[0]["run_id"] == res["run"]["run_id"]

        # Verify invalid param / shell injection rejected cleanly
        with pytest.raises(HubOperationError) as exc_info:
            await mgr.run_action("runner", "run_check", {"tag": "bad;echo pwn"})
        assert exc_info.value.status == 400

        # Verify output size cap (256 KiB)
        big_res = await mgr.run_action("runner", "run_big", {})
        assert len(big_res["stdout"].encode("utf-8")) == OUTPUT_CAP_BYTES
        assert big_res["run"]["summary"]["stdout_truncated"] is True

        # Verify timeout handling
        slow_res = await mgr.run_action("runner", "run_slow", {})
        assert slow_res["run"]["status"] == "timeout"
        assert slow_res["run"]["exit_code"] is None

        # User checkout STILL has zero commits added
        assert git_run(user_repo, "rev-list", "--count", "HEAD").stdout.strip() == "1"
    finally:
        storage.close()


@pytest.mark.asyncio
async def test_watcher_fast_reset_clean_rebase_and_conflict_abort(tmp_path: Path) -> None:
    ws = tmp_path / "ws"
    ws.mkdir()
    user_repo = init_temp_repo(ws, "syncer", {"shared.txt": "line1\n", "other.txt": "a\n"})
    spec = make_repo_spec(
        "syncer",
        actions=[
            {
                "id": "ping",
                "argv": [sys.executable, "-c", "print('pong')"],
                "params": {},
                "timeout_sec": 30,
            }
        ],
    )
    mgr, storage, events = _make_manager(tmp_path, ws, [spec])
    try:
        await mgr.initialize()
        events.clear()

        # 1) Fast-reset when ahead == 0 and user_head advances
        new_user_head = commit_file(user_repo, "other.txt", "b\n", "user advance 1")
        st = await mgr.sync_repo_once("syncer", emit_events=True)
        assert st["sync_state"] == "synced"
        assert st["user_head"] == new_user_head
        assert st["sim_head"] == new_user_head
        assert st["ahead"] == 0 and st["behind"] == 0
        assert (mgr.get_worktree_path("syncer") / "other.txt").read_text(encoding="utf-8") == "b\n"
        assert any(e[0] == "repo.updated" for e in events)

        # 2) Clean rebase when ahead > 0 and user commits non-conflicting change
        events.clear()
        await mgr.run_action("syncer", "ping", {})
        assert mgr.get_repo("syncer")["ahead"] == 1
        events.clear()

        user_head_2 = commit_file(user_repo, "other.txt", "c\n", "user non-conflicting change")
        st2 = await mgr.sync_repo_once("syncer", emit_events=True)
        assert st2["sync_state"] == "ahead"
        assert st2["user_head"] == user_head_2
        assert st2["ahead"] == 1 and st2["behind"] == 0
        assert (mgr.get_worktree_path("syncer") / "other.txt").read_text(encoding="utf-8") == "c\n"
        assert any(e[0] == "repo.updated" for e in events)

        # 3) Conflicting rebase -> immediate abort, clean worktree, needs_attention + events
        wt_path = mgr.get_worktree_path("syncer")
        commit_file(wt_path, "shared.txt", "sim version\n", "sim edit on shared")
        commit_file(user_repo, "shared.txt", "user conflicting version\n", "user edit on shared")
        events.clear()

        st3 = await mgr.sync_repo_once("syncer", emit_events=True)
        assert st3["sync_state"] == "needs_attention"
        assert st3["last_error"] is not None and "conflict" in st3["last_error"].lower()
        # Worktree MUST be clean with no half-applied rebase left behind (resolve linked worktree git-dir!)
        assert git_run(wt_path, "status", "--porcelain", "--untracked-files=normal").stdout.strip() == ""
        for rebase_marker in ("rebase-merge", "rebase-apply"):
            marker_raw = git_run(wt_path, "rev-parse", "--git-path", rebase_marker).stdout.strip()
            marker_path = Path(marker_raw) if Path(marker_raw).is_absolute() else (wt_path / marker_raw)
            assert not marker_path.exists(), f"stale {rebase_marker} left behind at {marker_path}"
        ev_names = [e[0] for e in events]
        assert "repo.needs_attention" in ev_names
        assert "repo.updated" in ev_names

        # Second poll with unchanged conflict pair must remain needs_attention without event spam
        events.clear()
        st4 = await mgr.sync_repo_once("syncer", emit_events=True)
        assert st4["sync_state"] == "needs_attention"
        assert events == []
    finally:
        storage.close()


@pytest.mark.asyncio
async def test_dirty_worktree_watcher_surfaces_needs_attention_and_nonblocking_poll(tmp_path: Path) -> None:
    ws = tmp_path / "ws"
    ws.mkdir()
    repo_dirty = init_temp_repo(ws, "dirty-repo", {"a.txt": "v1\n"})
    repo_fast = init_temp_repo(ws, "fast-repo", {"b.txt": "v1\n"})
    specs = [
        make_repo_spec("dirty-repo", hub_port=8701),
        make_repo_spec("fast-repo", hub_port=8702),
    ]
    mgr, storage, events = _make_manager(tmp_path, ws, specs)
    try:
        await mgr.initialize()
        events.clear()

        # Dirty the worktree, then advance user repo -> watcher must surface needs_attention cleanly!
        wt_dirty = mgr.get_worktree_path("dirty-repo")
        untracked = wt_dirty / "stray_cache.tmp"
        untracked.write_text("dirty\n", encoding="utf-8")
        commit_file(repo_dirty, "a.txt", "v2\n", "user update while worktree dirty")

        st = await mgr.sync_repo_once("dirty-repo", emit_events=True)
        assert st["sync_state"] == "needs_attention"
        assert st["last_error"] is not None and "uncommitted" in st["last_error"].lower()
        attn = [p for t, p in events if t == "repo.needs_attention"]
        assert len(attn) == 1 and attn[0]["reason"] == "dirty_worktree"

        # Repeated poll while still dirty does not spam duplicate needs_attention events
        events.clear()
        st_repeat = await mgr.sync_repo_once("dirty-repo", emit_events=True)
        assert st_repeat["sync_state"] == "needs_attention"
        assert [t for t, _ in events if t == "repo.needs_attention"] == []

        # Cleaning the worktree allows watcher to recover and fast-reset cleanly
        untracked.unlink()
        st_recovered = await mgr.sync_repo_once("dirty-repo", emit_events=True)
        assert st_recovered["sync_state"] == "synced"
        assert st_recovered["last_error"] is None

        # Non-blocking poll_once skips a locked repo while still syncing unlocked sibling repos
        new_fast_head = commit_file(repo_fast, "b.txt", "v2\n", "fast repo update")
        async with mgr._locks["dirty-repo"]:
            await mgr.poll_once(emit_events=False)
        assert mgr.get_repo("fast-repo")["sim_head"] == new_fast_head
        assert mgr.get_repo("fast-repo")["sync_state"] == "synced"
    finally:
        storage.close()


@pytest.mark.asyncio
async def test_guarded_merge_guards_clean_merge_and_push_flag(tmp_path: Path) -> None:
    ws = tmp_path / "ws"
    ws.mkdir()
    bare_remote = tmp_path / "remote.git"
    bare_remote.mkdir()
    git_run(bare_remote, "init", "--bare")

    user_repo = init_temp_repo(ws, "mergeable", {"shared.txt": "base\n"})
    git_run(user_repo, "remote", "add", "origin", str(bare_remote))
    git_run(user_repo, "push", "-u", "origin", "main")
    remote_head_before = git_run(bare_remote, "rev-parse", "refs/heads/main").stdout.strip()

    spec = make_repo_spec("mergeable")
    mgr, storage, events = _make_manager(tmp_path, ws, [spec], push_enabled=False)
    try:
        await mgr.initialize()

        # Ahead == 0 -> up_to_date
        up = await mgr.merge_to_user("mergeable")
        assert up["merged"] is False and up["reason"] == "up_to_date"

        # Commit a session on settlement-sim/live
        sess = await mgr.commit_session(
            "mergeable",
            json.dumps({"summary": "Lab run notes", "notes": "All checks green", "metrics": {"score": 1.0}}).encode(),
        )
        session_rel = sess["session"]["artifact_rel_path"]
        assert (mgr.get_worktree_path("mergeable") / session_rel).is_file()
        assert not (user_repo / session_rel).exists()

        # Guard 1: push=True refused when --push disabled (403)
        with pytest.raises(HubOperationError) as exc_push:
            await mgr.merge_to_user("mergeable", push=True)
        assert exc_push.value.status == 403

        # Guard 2: dirty user checkout refused (409) even when status.showUntrackedFiles=no
        git_run(user_repo, "config", "status.showUntrackedFiles", "no")
        dirty_file = user_repo / "dirty.txt"
        dirty_file.write_text("uncommitted\n", encoding="utf-8")
        with pytest.raises(HubOperationError) as exc_dirty:
            await mgr.merge_to_user("mergeable")
        assert exc_dirty.value.status == 409
        assert exc_dirty.value.reason == "user_checkout_dirty"
        dirty_file.unlink()
        git_run(user_repo, "config", "--unset", "status.showUntrackedFiles")

        # Guard 3: detached HEAD refused (409)
        cur_sha = git_run(user_repo, "rev-parse", "HEAD").stdout.strip()
        git_run(user_repo, "checkout", "--detach", cur_sha)
        with pytest.raises(HubOperationError) as exc_det:
            await mgr.merge_to_user("mergeable")
        assert exc_det.value.status == 409
        assert exc_det.value.reason == "detached_head"
        git_run(user_repo, "checkout", "main")

        # Guard 3b: ongoing merge/rebase marker refused (409)
        merge_head = user_repo / ".git" / "MERGE_HEAD"
        merge_head.write_text(cur_sha + "\n", encoding="ascii")
        try:
            with pytest.raises(HubOperationError) as exc_op:
                await mgr.merge_to_user("mergeable")
            assert exc_op.value.status == 409
            assert exc_op.value.reason == "operation_in_progress"
        finally:
            merge_head.unlink()

        # Guard 4: conflict refused (409) without modifying user checkout
        wt_path = mgr.get_worktree_path("mergeable")
        sim_conflict_sha = commit_file(wt_path, "shared.txt", "sim branch edit\n", "sim conflict")
        user_conflict_sha = commit_file(user_repo, "shared.txt", "user branch edit\n", "user conflict")
        with pytest.raises(HubOperationError) as exc_conf:
            await mgr.merge_to_user("mergeable")
        assert exc_conf.value.status == 409
        assert exc_conf.value.reason == "merge_conflict"
        assert git_run(user_repo, "rev-parse", "HEAD").stdout.strip() == user_conflict_sha
        assert git_run(user_repo, "status", "--porcelain").stdout.strip() == ""

        # Reset sim branch back to the clean session commit (ahead of original base, non-conflicting with user)
        git_run(wt_path, "reset", "--hard", sess["session"]["commit_sha"])
        assert sim_conflict_sha != sess["session"]["commit_sha"]

        # Clean, conflict-free merge succeeds and does NOT push by default
        events.clear()
        merged = await mgr.merge_to_user("mergeable")
        assert merged["merged"] is True
        assert merged["pushed"] is False
        assert (user_repo / session_rel).is_file()
        assert git_run(bare_remote, "rev-parse", "refs/heads/main").stdout.strip() == remote_head_before
        ev_names = [e[0] for e in events]
        assert "repo.merged" in ev_names
        assert "repo.updated" in ev_names
    finally:
        storage.close()

    # Now test with push_enabled=True
    mgr_push, storage_push, _ = _make_manager(tmp_path, ws, [spec], data_dir=tmp_path / "data", push_enabled=True)
    try:
        await mgr_push.initialize()
        await mgr_push.commit_session("mergeable", json.dumps({"summary": "Pushable session"}).encode())
        res = await mgr_push.merge_to_user("mergeable", push=True)
        assert res["merged"] is True
        assert res["pushed"] is True
        assert git_run(bare_remote, "rev-parse", "refs/heads/main").stdout.strip() == res["merge_commit"]
    finally:
        storage_push.close()


@pytest.mark.asyncio
async def test_ensure_worktree_lock_free_fast_path(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    import asyncio
    import hub.worktrees as wt_mod

    ws = tmp_path / "ws"
    ws.mkdir()
    init_temp_repo(ws, "fast-repo", {"README.md": "# Fast\n"})

    mgr, storage, _events = _make_manager(tmp_path, ws, [make_repo_spec("fast-repo")])
    try:
        await mgr.initialize()
        expected_wt = mgr.get_worktree_path("fast-repo")
        assert mgr.get_repo("fast-repo")["worktree_ready"] is True

        async def _fail_git(*_args: Any, **_kwargs: Any) -> Any:
            raise AssertionError("ensure_worktree fast path must not invoke git")

        monkeypatch.setattr(wt_mod, "_run_git", _fail_git)

        # Even while the per-repo lock is held, ensure_worktree returns immediately via the lock-free fast path
        async with mgr._locks["fast-repo"]:
            resolved = await asyncio.wait_for(mgr.ensure_worktree("fast-repo"), timeout=1.0)
        assert resolved == expected_wt
    finally:
        storage.close()


@pytest.mark.asyncio
async def test_scoped_stale_worktree_recovery_preserves_foreign_prunable_worktrees(tmp_path: Path) -> None:
    """Unlocked foreign stale worktrees refuse init; locked foreign stale worktrees allow init and scoped re-attach."""
    ws = tmp_path / "ws"
    ws.mkdir()
    user_repo = init_temp_repo(ws, "shared-repo", {"README.md": "# Shared\n"})

    # Keep one LIVE unlocked foreign worktree (must never trigger a false-positive refusal)
    live_foreign_wt = tmp_path / "live-foreign-worktree"
    git_run(user_repo, "worktree", "add", "-b", "live-foreign-branch", str(live_foreign_wt), "HEAD")

    # (a) Create a foreign worktree on a different branch and delete its directory so git marks it `prunable`.
    foreign_wt = tmp_path / "foreign-host-worktree"
    git_run(user_repo, "worktree", "add", "-b", "foreign-feature", str(foreign_wt), "HEAD")
    shutil.rmtree(foreign_wt)

    wt_list_before = git_run(user_repo, "worktree", "list", "--porcelain").stdout
    assert str(foreign_wt.resolve()) in wt_list_before
    assert "prunable" in wt_list_before

    spec = make_repo_spec(
        "shared-repo",
        actions=[
            {
                "id": "sim_step",
                "argv": [sys.executable, "-c", "print('sim-ok')"],
                "params": {},
                "timeout_sec": 30,
            }
        ],
    )
    mgr, storage, _events = _make_manager(tmp_path, ws, [spec])
    try:
        # Phase 1: UNLOCKED foreign deleted-dir worktree must refuse hub init with needs_attention.
        await mgr.initialize()
        st_unlocked = mgr.get_repo("shared-repo")
        assert st_unlocked["sync_state"] == "needs_attention"
        assert st_unlocked["worktree_ready"] is False
        assert st_unlocked["last_error"] is not None
        assert "foreign-host-worktree" in st_unlocked["last_error"]
        assert "lock" in st_unlocked["last_error"].lower()
        assert "other os" in st_unlocked["last_error"].lower()
        assert await mgr.ensure_worktree("shared-repo") is None

        hub_wt = mgr.get_worktree_path("shared-repo")
        assert not hub_wt.exists()
        assert git_run(user_repo, "show-ref", "--verify", "--quiet", f"refs/heads/{SIM_BRANCH}", check=False).returncode != 0

        # Foreign unlocked entry MUST remain registered untouched in git worktree list.
        wt_list_after_refusal = git_run(user_repo, "worktree", "list", "--porcelain").stdout
        assert str(foreign_wt.resolve()) in wt_list_after_refusal
        assert "branch refs/heads/foreign-feature" in wt_list_after_refusal

        # Phase 2: LOCK the foreign deleted-dir worktree -> hub initializes, commits, and recovers cleanly.
        git_run(user_repo, "worktree", "lock", str(foreign_wt))
        await mgr.initialize()
        st_locked = mgr.get_repo("shared-repo")
        assert st_locked["worktree_ready"] is True
        assert st_locked["sync_state"] == "synced"
        assert st_locked["last_error"] is None

        wt_list_after_init = git_run(user_repo, "worktree", "list", "--porcelain").stdout
        assert str(foreign_wt.resolve()) in wt_list_after_init
        assert "branch refs/heads/foreign-feature" in wt_list_after_init

        # Create a commit on settlement-sim/live via an action.
        res = await mgr.run_action("shared-repo", "sim_step", {})
        sim_commit = res["run"]["commit_sha"]
        assert sim_commit is not None

        # (b) Delete ONLY the hub's own worktree dir under worktrees_root, then re-attach via ensure_worktree().
        shutil.rmtree(hub_wt)
        assert not hub_wt.exists()

        reattached = await mgr.ensure_worktree("shared-repo")
        assert reattached == hub_wt
        assert hub_wt.is_dir() and (hub_wt / ".git").exists()
        # Prior sim commit on settlement-sim/live MUST be preserved!
        assert git_run(hub_wt, "rev-parse", "HEAD").stdout.strip() == sim_commit

        # Foreign locked worktree (and live foreign worktree) MUST STILL be registered in git worktree list!
        wt_list_after_reattach = git_run(user_repo, "worktree", "list", "--porcelain").stdout
        assert str(foreign_wt.resolve()) in wt_list_after_reattach
        assert "branch refs/heads/foreign-feature" in wt_list_after_reattach
        assert str(live_foreign_wt.resolve()) in wt_list_after_reattach
        assert str(hub_wt.resolve()) in wt_list_after_reattach
        assert f"branch refs/heads/{SIM_BRANCH}" in wt_list_after_reattach
    finally:
        storage.close()


@pytest.mark.asyncio
async def test_stale_sim_branch_worktree_outside_hub_root_is_never_deleted(tmp_path: Path) -> None:
    """Test (c): if settlement-sim/live points to a stale worktree outside worktrees_root, refuse without pruning."""
    ws = tmp_path / "ws"
    ws.mkdir()
    user_repo = init_temp_repo(ws, "external-sim-repo", {"README.md": "# Ext\n"})

    # Register settlement-sim/live at an external path OUTSIDE the hub's worktrees_root, then delete that dir.
    external_wt = tmp_path / "user-external-sim-wt"
    git_run(user_repo, "worktree", "add", "-b", SIM_BRANCH, str(external_wt), "HEAD")
    shutil.rmtree(external_wt)

    wt_list_before = git_run(user_repo, "worktree", "list", "--porcelain").stdout
    assert str(external_wt.resolve()) in wt_list_before
    assert "prunable" in wt_list_before

    spec = make_repo_spec("external-sim-repo")
    mgr, storage, _events = _make_manager(tmp_path, ws, [spec])
    try:
        result = await mgr.ensure_worktree("external-sim-repo")
        assert result is None
        status = mgr.get_repo("external-sim-repo")
        assert status["sync_state"] == "needs_attention"
        assert status["worktree_ready"] is False
        assert status["last_error"] is not None
        assert "outside hub data dir" in status["last_error"]

        # The external stale worktree entry MUST remain untouched in git worktree list!
        wt_list_after = git_run(user_repo, "worktree", "list", "--porcelain").stdout
        assert str(external_wt.resolve()) in wt_list_after
        assert f"branch refs/heads/{SIM_BRANCH}" in wt_list_after
    finally:
        storage.close()


@pytest.mark.asyncio
async def test_windows_style_foreign_worktree_gitdir_preserved_during_hub_reattach(tmp_path: Path) -> None:
    """Unlocked Windows-host drive-letter/UNC and empty/missing gitdir entries refuse hub init without pruning."""
    assert _is_windows_drive_or_unc_path("D:/SharedProjects/host-wt/win-host-wt/.git") is True
    assert _is_windows_drive_or_unc_path("C:\\SharedProjects\\win-bs-wt\\.git") is True
    assert _is_windows_drive_or_unc_path("//fileserver/share/unc-host-wt/.git") is True
    assert _is_windows_drive_or_unc_path("\\\\fileserver\\share\\unc-host-wt\\.git") is True
    assert _is_windows_drive_or_unc_path("/tmp/posix-wt/.git") is False
    assert _is_windows_drive_or_unc_path("../relative-wt/.git") is False
    assert _is_windows_drive_or_unc_path("///triple-slash/.git") is False

    ws = tmp_path / "ws"
    ws.mkdir()
    user_repo = init_temp_repo(ws, "cross-os-repo", {"README.md": "# Cross OS\n"})
    head_sha = git_run(user_repo, "rev-parse", "HEAD").stdout.strip()

    # Synthesize unlocked Windows-host drive-letter, backslash, UNC, and empty/missing gitdir admin entries.
    win_admin = user_repo / ".git" / "worktrees" / "win-host-wt"
    win_admin.mkdir(parents=True, exist_ok=True)
    (win_admin / "commondir").write_text("../..\n", encoding="ascii")
    (win_admin / "HEAD").write_text(head_sha + "\n", encoding="ascii")
    (win_admin / "gitdir").write_text("D:/SharedProjects/host-wt/win-host-wt/.git\n", encoding="ascii")

    win_bs_admin = user_repo / ".git" / "worktrees" / "win-bs-wt"
    win_bs_admin.mkdir(parents=True, exist_ok=True)
    (win_bs_admin / "commondir").write_text("../..\n", encoding="ascii")
    (win_bs_admin / "HEAD").write_text(head_sha + "\n", encoding="ascii")
    (win_bs_admin / "gitdir").write_text("C:\\SharedProjects\\win-bs-wt\\.git\n", encoding="ascii")

    unc_admin = user_repo / ".git" / "worktrees" / "unc-host-wt"
    unc_admin.mkdir(parents=True, exist_ok=True)
    (unc_admin / "commondir").write_text("../..\n", encoding="ascii")
    (unc_admin / "HEAD").write_text(head_sha + "\n", encoding="ascii")
    (unc_admin / "gitdir").write_text("//fileserver/share/unc-host-wt/.git\n", encoding="ascii")

    empty_admin = user_repo / ".git" / "worktrees" / "empty-gitdir-wt"
    empty_admin.mkdir(parents=True, exist_ok=True)
    (empty_admin / "commondir").write_text("../..\n", encoding="ascii")
    (empty_admin / "HEAD").write_text(head_sha + "\n", encoding="ascii")
    (empty_admin / "gitdir").write_text("\n", encoding="ascii")

    missing_admin = user_repo / ".git" / "worktrees" / "missing-gitdir-wt"
    missing_admin.mkdir(parents=True, exist_ok=True)
    (missing_admin / "commondir").write_text("../..\n", encoding="ascii")
    (missing_admin / "HEAD").write_text(head_sha + "\n", encoding="ascii")

    assert "win-host-wt" in git_run(user_repo, "worktree", "list", "--porcelain").stdout

    spec = make_repo_spec("cross-os-repo")
    mgr, storage, _events = _make_manager(tmp_path, ws, [spec])
    try:
        await mgr.initialize()
        status = mgr.get_repo("cross-os-repo")
        assert status["sync_state"] == "needs_attention"
        assert status["worktree_ready"] is False
        assert status["last_error"] is not None
        for expected_name in ("empty-gitdir-wt", "missing-gitdir-wt", "unc-host-wt", "win-bs-wt", "win-host-wt"):
            assert expected_name in status["last_error"]
        assert "lock" in status["last_error"].lower()
        assert "other os" in status["last_error"].lower()
        assert await mgr.ensure_worktree("cross-os-repo") is None

        # No hub worktree or SIM_BRANCH should be created when unlocked foreign entries are present.
        hub_wt = mgr.get_worktree_path("cross-os-repo")
        assert not hub_wt.exists()
        assert git_run(user_repo, "show-ref", "--verify", "--quiet", f"refs/heads/{SIM_BRANCH}", check=False).returncode != 0

        # Simulated Windows-host admin dirs and gitdir files MUST remain 100% intact!
        assert win_admin.is_dir()
        assert (win_admin / "gitdir").read_text(encoding="ascii").strip() == "D:/SharedProjects/host-wt/win-host-wt/.git"
        assert win_bs_admin.is_dir()
        assert (win_bs_admin / "gitdir").read_text(encoding="ascii").strip() == "C:\\SharedProjects\\win-bs-wt\\.git"
        assert unc_admin.is_dir()
        assert (unc_admin / "gitdir").read_text(encoding="ascii").strip() == "//fileserver/share/unc-host-wt/.git"
        assert empty_admin.is_dir()
        assert missing_admin.is_dir()
        wt_list = git_run(user_repo, "worktree", "list", "--porcelain").stdout
        assert "win-host-wt" in wt_list
        assert "unc-host-wt" in wt_list
    finally:
        storage.close()


@pytest.mark.asyncio
async def test_locked_windows_style_foreign_worktree_allows_hub_init_and_reattach(tmp_path: Path) -> None:
    """Locked Windows-host admin entry lets hub init, commit, and re-attach cleanly while staying 100% intact."""
    ws = tmp_path / "ws"
    ws.mkdir()
    user_repo = init_temp_repo(ws, "cross-os-locked-repo", {"README.md": "# Cross OS Locked\n"})
    head_sha = git_run(user_repo, "rev-parse", "HEAD").stdout.strip()

    win_admin = user_repo / ".git" / "worktrees" / "win-host-wt"
    win_admin.mkdir(parents=True, exist_ok=True)
    (win_admin / "commondir").write_text("../..\n", encoding="ascii")
    (win_admin / "HEAD").write_text(head_sha + "\n", encoding="ascii")
    (win_admin / "gitdir").write_text("D:/SharedProjects/host-wt/win-host-wt/.git\n", encoding="ascii")
    (win_admin / "locked").write_text("Owned by Windows host\n", encoding="ascii")

    spec = make_repo_spec("cross-os-locked-repo")
    mgr, storage, _events = _make_manager(tmp_path, ws, [spec])
    try:
        await mgr.initialize()
        status = mgr.get_repo("cross-os-locked-repo")
        assert status["worktree_ready"] is True
        assert status["sync_state"] == "synced"
        assert status["last_error"] is None

        hub_wt = mgr.get_worktree_path("cross-os-locked-repo")
        # Bare git commit on settlement-sim/live (without maintenance.auto=false) still preserves locked entry!
        sim_sha = commit_file(hub_wt, "sim_note.txt", "kept\n", "sim note")

        # Delete hub worktree dir and recover via scoped cleanup -> prior sim commit preserved!
        shutil.rmtree(hub_wt)
        recovered = await mgr.ensure_worktree("cross-os-locked-repo")
        assert recovered == hub_wt
        assert git_run(hub_wt, "rev-parse", "HEAD").stdout.strip() == sim_sha

        assert win_admin.is_dir()
        assert (win_admin / "locked").is_file()
        assert (win_admin / "gitdir").read_text(encoding="ascii").strip() == "D:/SharedProjects/host-wt/win-host-wt/.git"
        assert "win-host-wt" in git_run(user_repo, "worktree", "list", "--porcelain").stdout

        # If the foreign entry later becomes unlocked before a hub re-attach, re-attach MUST refuse!
        shutil.rmtree(hub_wt)
        (win_admin / "locked").unlink()
        assert await mgr.ensure_worktree("cross-os-locked-repo") is None
        blocked = mgr.get_repo("cross-os-locked-repo")
        assert blocked["sync_state"] == "needs_attention"
        assert blocked["worktree_ready"] is False
        assert blocked["last_error"] is not None and "win-host-wt" in blocked["last_error"]
        assert not hub_wt.exists()
        assert win_admin.is_dir()

        # Re-locking allows scoped re-attach to proceed and still preserves prior sim_sha!
        (win_admin / "locked").write_text("Re-locked on host\n", encoding="ascii")
        recovered2 = await mgr.ensure_worktree("cross-os-locked-repo")
        assert recovered2 == hub_wt
        assert git_run(hub_wt, "rev-parse", "HEAD").stdout.strip() == sim_sha
        assert win_admin.is_dir()
    finally:
        storage.close()
