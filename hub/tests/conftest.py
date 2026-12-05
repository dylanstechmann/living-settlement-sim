"""Shared pytest helpers creating isolated temporary git repositories in tmp_path."""

from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path
from typing import Any

# Ensure repository root is importable under `uv run --no-project ... pytest hub/tests`
_REPO_ROOT = Path(__file__).resolve().parents[2]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))


def git_run(repo_dir: Path, *args: str, check: bool = True, unset_user: bool = False) -> subprocess.CompletedProcess[str]:
    """Run git against a temporary repository in tmp_path."""
    env = {
        "PATH": os.environ.get("PATH", ""),
        "HOME": str(repo_dir.parent / ".fake-home"),
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_TERMINAL_PROMPT": "0",
        "LC_ALL": "C",
    }
    Path(env["HOME"]).mkdir(parents=True, exist_ok=True)
    cmd = ["git", "-C", str(repo_dir)]
    if not unset_user:
        cmd.extend(["-c", "user.name=Test User", "-c", "user.email=test@example.invalid"])
    cmd.extend(args)
    return subprocess.run(cmd, env=env, capture_output=True, text=True, check=check)


def init_temp_repo(
    workspace: Path,
    name: str,
    files: dict[str, str] | None = None,
    *,
    branch: str = "main",
    configure_user: bool = True,
) -> Path:
    """Create a fresh temporary git repository under `workspace / name`."""
    repo = workspace / name
    repo.mkdir(parents=True, exist_ok=True)
    git_run(repo, "init", "-b", branch)
    if configure_user:
        git_run(repo, "config", "user.name", "Test User")
        git_run(repo, "config", "user.email", "test@example.invalid")

    initial = files if files is not None else {"README.md": f"# {name}\n"}
    for rel, content in initial.items():
        fp = repo / rel
        fp.parent.mkdir(parents=True, exist_ok=True)
        fp.write_text(content, encoding="utf-8")

    git_run(repo, "add", ".")
    git_run(repo, "commit", "-m", "initial commit")
    return repo


def commit_file(repo: Path, rel_path: str, content: str, message: str = "update file") -> str:
    """Write and commit a file inside a temporary git repo, returning new HEAD SHA."""
    fp = repo / rel_path
    fp.parent.mkdir(parents=True, exist_ok=True)
    fp.write_text(content, encoding="utf-8")
    git_run(repo, "add", rel_path)
    git_run(repo, "commit", "-m", message)
    return git_run(repo, "rev-parse", "HEAD").stdout.strip()


def write_registry_file(path: Path, repos: list[dict[str, Any]]) -> Path:
    payload = {
        "schema": "living-settlement-hub/registry/1",
        "repos": repos,
    }
    path.write_text(json.dumps(payload, indent=2, ensure_ascii=True) + "\n", encoding="ascii")
    return path


def make_repo_spec(
    repo_id: str,
    *,
    hub_port: int = 8701,
    zone_id: str = "robot_workshop",
    feed_adapter: str = "generic",
    ui: dict[str, Any] | None = None,
    actions: list[dict[str, Any]] | None = None,
    rel_path: str | None = None,
) -> dict[str, Any]:
    return {
        "id": repo_id,
        "title": f"Test {repo_id}",
        "rel_path": rel_path if rel_path is not None else repo_id,
        "zone_id": zone_id,
        "description": f"Temporary test repository {repo_id}",
        "feed_adapter": feed_adapter,
        "ui": ui if ui is not None else {"kind": "cli", "hub_port": hub_port},
        "actions": actions if actions is not None else [],
    }
