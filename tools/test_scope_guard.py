#!/usr/bin/env python3
"""Regression tests for tools/scope_guard.py using throwaway Git repositories."""

from __future__ import annotations

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

GUARD = Path(__file__).resolve().with_name("scope_guard.py")

BASELINE_FILES = {
    "tools/verifier.py": (
        "MIN_RATIO = 0.5\n"
        "\n"
        "def check_ratio(value):\n"
        "    if value >= 0.5:\n"
        "        return True\n"
        "    return False\n"
        "\n"
        "def exported_helper():\n"
        "    return 1\n"
    ),
    "project/tests/test_sample.py": (
        "def test_one():\n"
        "    assert 1 == 1\n"
        "\n"
        "def test_two():\n"
        "    assert 2 == 2\n"
        "\n"
        "def test_three():\n"
        "    assert 3 == 3\n"
    ),
    "project/tests/test_deleted.py": ("def test_deleted():\n    assert True\n"),
    ".github/workflows/ci.yml": (
        "name: CI\n"
        "jobs:\n"
        "  test:\n"
        "    runs-on: ubuntu-latest\n"
        "    steps:\n"
        "      - name: Run tests\n"
        "        run: python3 -m pytest\n"
        "      - name: Lint\n"
        "        run: python3 -m py_compile tools/verifier.py\n"
    ),
    "README.md": (
        "# Sample\n"
        "\n"
        "Overview line one.\n"
        "Overview line two.\n"
        "Overview line three.\n"
        "\n"
        "## Features\n"
        "\n"
        "Feature alpha.\n"
        "Feature beta.\n"
        "Feature gamma.\n"
    ),
    "project/data/catalog.json": (
        "{\n"
        '  "entries": [\n'
        '    "alpha",\n'
        '    "beta",\n'
        '    "gamma"\n'
        "  ]\n"
        "}\n"
    ),
}


def run_command(command: list[str], cwd: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(command, cwd=cwd, text=True, capture_output=True, check=False)


def git(cwd: Path, *args: str) -> str:
    proc = run_command(["git", *args], cwd)
    if proc.returncode != 0:
        raise AssertionError(f"git {' '.join(args)} failed: {proc.stderr}")
    return proc.stdout


class ScopeGuardTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)
        git(self.root, "init")
        git(self.root, "symbolic-ref", "HEAD", "refs/heads/main")
        git(self.root, "config", "user.email", "scope-guard@example.invalid")
        git(self.root, "config", "user.name", "Scope Guard Test")
        for rel_path, content in BASELINE_FILES.items():
            self.write(rel_path, content)
        git(self.root, "add", ".")
        git(self.root, "commit", "-m", "baseline")
        self.base = git(self.root, "rev-parse", "HEAD").strip()

    def write(self, rel_path: str, content: str) -> None:
        path = self.root / rel_path
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def run_guard(self, *extra: str) -> tuple[int, dict[str, object]]:
        proc = run_command([sys.executable, str(GUARD), "--base", self.base, "--json", *extra], self.root)
        if proc.returncode == 2:
            self.fail(f"guard failed to run: {proc.stderr}")
        return proc.returncode, json.loads(proc.stdout)

    def test_clean_change_passes(self) -> None:
        verifier = (self.root / "tools/verifier.py").read_text(encoding="utf-8")
        self.write("tools/verifier.py", verifier + "\n# harmless comment\n")
        code, payload = self.run_guard()
        self.assertEqual(code, 0)
        self.assertEqual(payload["status"], "pass")
        self.assertEqual(payload["summary"], {"high": 0, "medium": 0, "info": 0})

    def test_flags_narrowing_patterns(self) -> None:
        (self.root / "project/tests/test_deleted.py").unlink()
        self.write(
            "project/tests/test_sample.py",
            "import pytest\n"
            "\n"
            "@pytest.mark.skip\n"
            "def test_one():\n"
            "    pass\n"
            "\n"
            "def test_two():\n"
            "    assert 2 == 2\n"
            "\n"
            "def test_three():\n"
            "    assert 3 == 3\n",
        )
        self.write(
            "tools/verifier.py",
            "MIN_RATIO = 0.2\n"
            "\n"
            "def check_ratio(value):\n"
            "    if value >= 0.2:\n"
            "        return True\n"
            "    return False\n"
            "\n"
            "def swallowed():\n"
            "    try:\n"
            "        return 1\n"
            "    except Exception:\n"
            "        pass\n",
        )
        self.write(
            ".github/workflows/ci.yml",
            "name: CI\n"
            "jobs:\n"
            "  test:\n"
            "    runs-on: ubuntu-latest\n"
            "    steps:\n"
            "      - name: Run tests\n"
            "        continue-on-error: true\n"
            "        run: python3 -m pytest || true\n",
        )
        self.write(
            "README.md",
            "# Sample\n\nOverview line one.\nOverview line two.\n",
        )
        self.write(
            "project/data/catalog.json",
            '{\n  "entries": [\n    "alpha"\n  ]\n}\n',
        )

        code, payload = self.run_guard()
        self.assertEqual(code, 1)
        self.assertEqual(payload["status"], "fail")

        by_category: dict[str, list[dict[str, object]]] = {}
        for finding in payload["findings"]:
            by_category.setdefault(str(finding["category"]), []).append(finding)

        high_categories = (
            "deleted-file",
            "test-skip-marker",
            "threshold-relaxed",
            "ci-run-steps-reduced",
            "ci-continue-on-error",
            "error-masking",
        )
        for category in high_categories:
            self.assertIn(category, by_category)
            self.assertTrue(
                any(item["severity"] == "high" for item in by_category[category]),
                f"{category} should include a high-severity finding",
            )

        medium_categories = (
            "ci-step-removed",
            "definition-removed",
            "swallowed-exception",
            "docs-shrunk",
            "data-entries-removed",
            "test-assertions-reduced",
        )
        for category in medium_categories:
            self.assertIn(category, by_category)

    def test_history_divergence_is_flagged_and_strict_fails(self) -> None:
        git(self.root, "checkout", "--orphan", "rewritten")
        git(self.root, "add", "-A")
        git(self.root, "commit", "-m", "rewrite")

        code, payload = self.run_guard()
        self.assertEqual(code, 0)
        self.assertIn("history-diverged", {item["category"] for item in payload["findings"]})

        strict_code, strict_payload = self.run_guard("--strict")
        self.assertEqual(strict_code, 1)
        self.assertEqual(strict_payload["status"], "fail")


if __name__ == "__main__":
    unittest.main()
