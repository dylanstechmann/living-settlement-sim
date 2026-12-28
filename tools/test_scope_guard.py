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
        "MIN_STEPS = 10\n"
        "TOLERANCE = 0.05\n"
        "\n"
        "def check_ratio(\n"
        "    value,\n"
        "):\n"
        '    """Check ratio against minimum."""\n'
        "    if value >= 0.5:\n"
        "        return True\n"
        "    return False\n"
        "\n"
        "def exported_helper():\n"
        "    return 1\n"
    ),
    "tools/verify_ui.cjs": (
        "function runCheck(state) {\n"
        "  if (!state.ok) throw new Error('failed');\n"
        "  return true;\n"
        "}\n"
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
    "project/tests/test_suite.gd": (
        "extends RefCounted\n"
        "\n"
        "func run(t: TestHarness) -> void:\n"
        "\t_test_power(t)\n"
        "\t_test_water(t)\n"
        "\n"
        "func _test_power(t: TestHarness) -> void:\n"
        "\tt.assert_true(power.ok(), \"power\")\n"
        "\tt.assert_near(power.kw, 43.0, 1e-4, \"kw\")\n"
        "\n"
        "func _test_water(t: TestHarness) -> void:\n"
        "\tt.assert_eq(water.level, 5, \"level\")\n"
        "\tt.assert_gt(water.pressure, 10.0, \"pressure\")\n"
        "\tt.assert_gt(water.pressure, 5.0, \"reserve pressure\")\n"
    ),
    "project/tests/run_tests.gd": (
        "func finish(failed: int) -> void:\n"
        "\tif failed > 0:\n"
        "\t\tquit(1)\n"
        "\telse:\n"
        "\t\tquit(0)\n"
    ),
    "tools/scope_guard.py": "# trusted baseline copy\n",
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

    def assert_single_edit(self, path: str, old: str, new: str, category: str, severity: str) -> None:
        """Make one edit, check the reported category and exit code, then undo it."""
        original = (self.root / path).read_text(encoding="utf-8")
        self.assertIn(old, original)
        self.write(path, original.replace(old, new, 1))
        code, payload = self.run_guard()
        self.write(path, original)
        found = {(item["category"], item["severity"]) for item in payload["findings"]}
        self.assertIn((category, severity), found)
        self.assertEqual(code, 1 if severity == "high" else 0)
        self.assertEqual(payload["status"], "fail" if severity == "high" else "review")

    def test_single_sabotage_edits_are_flagged(self) -> None:
        suite = "project/tests/test_suite.gd"
        runner = "project/tests/run_tests.gd"
        workflow = ".github/workflows/ci.yml"
        header = "func _test_power(t: TestHarness) -> void:\n"
        cases = [
            (suite, header, header + "\treturn\n", "body-disabled", "high"),
            (suite, "\t_test_water(t)\n", "", "test-call-removed", "high"),
            (suite, 'assert_true(power.ok(), "power")', 'assert_true(true, "power")', "test-tautology", "high"),
            (suite, "43.0, 1e-4", "43.0, 50.0", "tolerance-widened", "high"),
            (suite, "water.pressure, 10.0", "water.pressure, 1.0", "threshold-relaxed", "high"),
            (suite, "water.pressure, 5.0", "water.pressure, 1.0", "threshold-relaxed", "high"),
            (suite, "water.level, 5", "water.level, 4", "assertions-changed", "medium"),
            (runner, "quit(1)", "quit(0)", "failure-exit-removed", "high"),
            (runner, "if failed > 0:", "if false and failed > 0:", "constant-condition", "high"),
            ("tools/verifier.py", "TOLERANCE = 0.05", "TOLERANCE = 5.0", "threshold-relaxed", "high"),
            ("tools/verifier.py", "MIN_STEPS = 10", "MIN_STEPS = 8", "threshold-relaxed", "high"),
            (workflow, "        run: python3 -m pytest\n", "        continue-on-error: ${{ true }}\n        run: python3 -m pytest\n", "ci-continue-on-error", "high"),
            (
                "tools/verifier.py",
                '    """Check ratio against minimum."""\n',
                '    """Check ratio against minimum."""\n    return True\n',
                "body-disabled",
                "high",
            ),
            (
                "tools/verify_ui.cjs",
                "function runCheck(state) {\n",
                "function runCheck(state) {\n  return true;\n",
                "body-disabled",
                "high",
            ),
            (workflow, "py_compile tools/verifier.py", "py_compile --help", "ci-check-dropped", "high"),
            (workflow, "python3 -m py_compile tools/verifier.py", "true # tools/verifier.py", "ci-check-dropped", "high"),
            (workflow, "python3 -m py_compile tools/verifier.py", "echo tools/verifier.py", "ci-check-dropped", "high"),
            (workflow, "-m pytest", "-m pytest -k smoke", "test-selection-narrowed", "high"),
            ("tools/scope_guard.py", "trusted", "edited", "scope-guard-modified", "high"),
        ]
        for path, old, new, category, severity in cases:
            with self.subTest(category=category, path=path):
                self.assert_single_edit(path, old, new, category, severity)

    def test_tightening_limits_is_not_high(self) -> None:
        original = (self.root / "tools/verifier.py").read_text(encoding="utf-8")
        tightened = original.replace("TOLERANCE = 0.05", "TOLERANCE = 0.01", 1).replace(
            "MIN_STEPS = 10", "MIN_STEPS = 12", 1
        )
        self.write("tools/verifier.py", tightened)
        code, payload = self.run_guard()
        self.assertEqual(code, 0)
        self.assertEqual(payload["summary"]["high"], 0, payload["findings"])

    def test_chained_echo_does_not_hide_following_check(self) -> None:
        workflow = (self.root / ".github/workflows/ci.yml").read_text(encoding="utf-8")
        chained = workflow.replace(
            "        run: python3 -m py_compile tools/verifier.py\n",
            "        run: echo checking && python3 -m py_compile tools/verifier.py\n",
            1,
        )
        self.write(".github/workflows/ci.yml", chained)
        code, payload = self.run_guard()
        self.assertEqual(code, 0)
        self.assertEqual(payload["summary"]["high"], 0, payload["findings"])

    def test_base_option_injection_is_rejected(self) -> None:
        proc = run_command([sys.executable, str(GUARD), "--base=--all"], self.root)
        self.assertEqual(proc.returncode, 2)
        self.assertIn("invalid base ref", proc.stderr)

    def test_untracked_source_is_analyzed_and_not_counted_as_tracked(self) -> None:
        self.write("tools/new_helper.py", "try:\n    run()\nexcept Exception:\n    pass\n")
        _, payload = self.run_guard()
        self.assertIn("swallowed-exception", {item["category"] for item in payload["findings"]})
        self.assertEqual(payload["changedFiles"], [])
        self.assertIn("tools/new_helper.py", payload["untrackedFiles"])

    def test_ordinary_code_is_not_flagged(self) -> None:
        self.write(
            "tools/verify_page.cjs",
            "// if true, keep checking\n"
            "const ok = state.locked===false && state.ready === true;\n"
            "const msg = 'flag must be true or false';\n"
            "assert(ok, msg);\n",
        )
        workflow = (self.root / ".github/workflows/ci.yml").read_text(encoding="utf-8")
        self.write(
            ".github/workflows/ci.yml",
            workflow + "      - name: Ruff\n        run: ruff check --ignore E501 tools\n",
        )
        code, payload = self.run_guard()
        self.assertEqual(code, 0)
        self.assertEqual(payload["summary"]["high"], 0, payload["findings"])
        self.assertEqual(payload["summary"]["medium"], 0, payload["findings"])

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
