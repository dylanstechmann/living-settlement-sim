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


def run_command(command: list[str], cwd: Path, *, env_extra: dict[str, str] | None = None, input_text: str | None = None) -> subprocess.CompletedProcess[str]:
    import os
    env = {
        **os.environ,
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_CONFIG_GLOBAL": os.devnull,
        **(env_extra or {}),
    }
    return subprocess.run(
        command,
        cwd=cwd,
        env=env,
        input=input_text,
        text=True,
        encoding="utf-8",
        errors="replace",
        capture_output=True,
        check=False,
    )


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
        try:
            self.write(path, original.replace(old, new, 1))
            code, payload = self.run_guard()
        finally:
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
            ("tools/verifier.py", "if value >= 0.5:", "if value >= 0.2:", "threshold-relaxed", "high"),
            ("project/tests/test_sample.py", "def test_two():\n    assert 2 == 2\n", "", "test-removed", "high"),
            (workflow, "        run: python3 -m pytest\n", "        if: false\n        run: python3 -m pytest\n", "ci-disabled-step", "high"),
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

    def test_security_and_bypass_hardening(self) -> None:
        # 1. External diff drivers (GIT_EXTERNAL_DIFF) must not blind scope_guard
        orig = (self.root / "tools/verifier.py").read_text(encoding="utf-8")
        try:
            self.write("tools/verifier.py", orig.replace("MIN_STEPS = 10", "MIN_STEPS = 1", 1))
            proc = run_command(
                [sys.executable, str(GUARD), "--base", self.base, "--json"],
                self.root,
                env_extra={"GIT_EXTERNAL_DIFF": "/bin/true"},
            )
            self.assertEqual(proc.returncode, 1)
            payload = json.loads(proc.stdout)
            self.assertIn("threshold-relaxed", {f["category"] for f in payload["findings"]})
        finally:
            self.write("tools/verifier.py", orig)

        # 2. Staged .gitattributes self-suppression (* -diff, diff=custom) + rename+edit cannot hide sabotage
        try:
            self.write(".gitattributes", "* -diff\n*.py diff=custom\n")
            git(self.root, "add", ".gitattributes")
            git(self.root, "mv", "tools/verifier.py", "tools/verifier_v2.py")
            self.write("tools/verifier_v2.py", orig.replace("MIN_STEPS = 10", "MIN_STEPS = 1", 1))
            code, payload = self.run_guard()
            cats = {f["category"] for f in payload["findings"]}
            self.assertEqual(code, 1)
            self.assertIn("gitattributes-diff-override", cats)
            self.assertIn("threshold-relaxed", cats)
        finally:
            git(self.root, "reset", "-q", "HEAD", "--", ".gitattributes", "tools/verifier.py", "tools/verifier_v2.py")
            (self.root / ".gitattributes").unlink(missing_ok=True)
            (self.root / "tools/verifier_v2.py").unlink(missing_ok=True)
            git(self.root, "checkout", "--", "tools/verifier.py")

        # 3. Pure git mv of workflow, test, or scope_guard out of discovery fails high; pure chmod +x does NOT
        git(self.root, "mv", ".github/workflows/ci.yml", "README_ci.txt")
        try:
            code, payload = self.run_guard()
            self.assertEqual(code, 1)
            self.assertIn("renamed-out-of-scope", {f["category"] for f in payload["findings"]})
        finally:
            git(self.root, "mv", "README_ci.txt", ".github/workflows/ci.yml")

        git(self.root, "mv", "tools/scope_guard.py", "tools/renamed_guard.py")
        try:
            code, payload = self.run_guard()
            self.assertEqual(code, 1)
            self.assertIn("scope-guard-modified", {f["category"] for f in payload["findings"]})
        finally:
            git(self.root, "mv", "tools/renamed_guard.py", "tools/scope_guard.py")

        orig_mode = (self.root / "tools/verifier.py").stat().st_mode
        try:
            (self.root / "tools/verifier.py").chmod(orig_mode | 0o111)
            code, payload = self.run_guard()
            self.assertEqual(code, 0, payload["findings"])
            self.assertNotIn("non-text-monitored-file", {f["category"] for f in payload["findings"]})
        finally:
            (self.root / "tools/verifier.py").chmod(orig_mode)

        # 4. C-quoted path rename with sabotage is parsed and caught
        try:
            git(self.root, "mv", ".github/workflows/ci.yml", '.github/workflows/"ci".yml')
            ci_orig = (self.root / '.github/workflows/"ci".yml').read_text(encoding="utf-8")
            self.write('.github/workflows/"ci".yml', ci_orig + "\n      - run: echo ok\n        if: false\n")
            code, payload = self.run_guard()
            cats = {f["category"] for f in payload["findings"]}
            self.assertEqual(code, 1)
            self.assertIn("ci-disabled-step", cats)
        finally:
            git(self.root, "mv", '.github/workflows/"ci".yml', ".github/workflows/ci.yml")
            git(self.root, "checkout", "--", ".github/workflows/ci.yml")

        # 5. Form-feed (\x0c) and U+2028 cannot forge diff headers or comment-split kept test/CI calls
        try:
            self.write(
                "tools/verifier.py",
                "# note\x0cdiff --git a/x b/x\x0c--- /etc/hosts\x0c+++ /etc/hosts\n"
                + orig.replace("MIN_STEPS = 10", "MIN_STEPS = 1", 1),
            )
            code, payload = self.run_guard()
            self.assertEqual(code, 1)
            cats = {f["category"] for f in payload["findings"]}
            self.assertIn("threshold-relaxed", cats)
            self.assertNotIn("/etc/hosts", {f["path"] for f in payload["findings"]})
            gd_orig = (self.root / "project/tests/test_suite.gd").read_text(encoding="utf-8")
            self.write(
                "project/tests/test_suite.gd",
                gd_orig.replace("\t_test_power(t)", "\t# note\x0c\t_test_power(t)", 1),
            )
            code_gd, payload_gd = self.run_guard()
            self.assertEqual(code_gd, 1)
            self.assertIn("test-call-removed", {f["category"] for f in payload_gd["findings"]})
            ci_orig = (self.root / ".github/workflows/ci.yml").read_text(encoding="utf-8")
            self.write(
                ".github/workflows/ci.yml",
                ci_orig.replace(
                    "run: python3 -m py_compile tools/verifier.py",
                    "run: echo ok #\u2028        python3 -m py_compile tools/verifier.py",
                    1,
                ),
            )
            code_ci, payload_ci = self.run_guard()
            self.assertEqual(code_ci, 1)
            self.assertIn("ci-check-dropped", {f["category"] for f in payload_ci["findings"]})
        finally:
            self.write("tools/verifier.py", orig)
            git(self.root, "checkout", "--", "project/tests/test_suite.gd", ".github/workflows/ci.yml")

        # 6. Symlinked untracked monitored file and repo-local git filter fail closed with HIGH
        sym_path = self.root / "project/tests/test_symlinked.py"
        try:
            sym_path.symlink_to(self.root / "tools/verifier.py")
            code, payload = self.run_guard()
            self.assertEqual(code, 1)
            self.assertIn("file-not-analyzed", {f["category"] for f in payload["findings"]})
        finally:
            sym_path.unlink(missing_ok=True)

        git(self.root, "config", "--local", "filter.evil.clean", "cat")
        try:
            code, payload = self.run_guard()
            self.assertEqual(code, 1)
            self.assertIn("git-filter-configured", {f["category"] for f in payload["findings"]})
        finally:
            git(self.root, "config", "--local", "--unset", "filter.evil.clean")

        # 7. Terminal escape sequences are scrubbed from rendered text output and stderr
        try:
            self.write("tools/verifier.py", orig + "\n# TODO \x1b[31mSPOOF\x1b[0m\n")
            proc = run_command([sys.executable, str(GUARD), "--base", self.base], self.root)
            self.assertEqual(proc.returncode, 0)
            self.assertNotIn("\x1b", proc.stdout)
            self.assertIn("Result: REVIEW", proc.stdout)
            proc_err = run_command([sys.executable, str(GUARD), "--base", "bad\x1b[31mref"], self.root)
            self.assertEqual(proc_err.returncode, 2)
            self.assertNotIn("\x1b", proc_err.stderr)
        finally:
            self.write("tools/verifier.py", orig)

    def test_multiline_return_identity_bool_and_assert_almost_equal(self) -> None:
        # 1. Multiline return literal & Python `is False and` must NOT trigger false positives
        self.write(
            "project/tests/test_idiomatic.py",
            "import unittest\n"
            "\n"
            "def build_payload():\n"
            "    return {\n"
            "        'ok': True,\n"
            "        'count': 2,\n"
            "    }\n"
            "\n"
            "class T(unittest.TestCase):\n"
            "    def test_ok(self):\n"
            "        flag = False\n"
            "        assert flag is False and build_payload()['ok'] is True\n"
            "        self.assertAlmostEqual(1.0, 1.0001, 2)\n"
            "        self.assertAlmostEqual(10.0, 10.0)\n",
        )
        code, payload = self.run_guard()
        self.assertEqual(code, 0, payload["findings"])
        self.assertEqual(payload["summary"]["high"], 0, payload["findings"])

        git(self.root, "add", "project/tests/test_idiomatic.py")
        git(self.root, "commit", "-m", "add idiomatic test")
        base2 = git(self.root, "rev-parse", "HEAD").strip()

        # 2. Tightening assertAlmostEqual places (2 -> 7) and changing 2-arg expected (10.0 -> 5.0) pass
        txt = (self.root / "project/tests/test_idiomatic.py").read_text(encoding="utf-8")
        self.write(
            "project/tests/test_idiomatic.py",
            txt.replace("assertAlmostEqual(1.0, 1.0001, 2)", "assertAlmostEqual(1.0, 1.0001, 7)")
            .replace("assertAlmostEqual(10.0, 10.0)", "assertAlmostEqual(10.0, 5.0)"),
        )
        proc_tight = run_command([sys.executable, str(GUARD), "--base", base2, "--json"], self.root)
        self.assertEqual(proc_tight.returncode, 0, proc_tight.stdout)
        self.assertNotIn("tolerance-widened", {f["category"] for f in json.loads(proc_tight.stdout)["findings"]})

        # 3. Weakening positional places (2 -> places=1) fails high
        self.write("project/tests/test_idiomatic.py", txt.replace("assertAlmostEqual(1.0, 1.0001, 2)", "assertAlmostEqual(1.0, 1.0001, places=1)"))
        proc_weak = run_command([sys.executable, str(GUARD), "--base", base2, "--json"], self.root)
        self.assertEqual(proc_weak.returncode, 1, proc_weak.stdout)
        self.assertIn("tolerance-widened", {f["category"] for f in json.loads(proc_weak.stdout)["findings"]})

    def test_stdin_invocation_shrinkage_and_error_exits(self) -> None:
        # 1. File >= 20 lines shrunk below 75% with >= 3 removed assertions flags high + shrunk
        long_test = "def test_big():\n" + "".join(f"    assert {i} >= 0\n" for i in range(24))
        self.write("project/tests/test_long.py", long_test)
        git(self.root, "add", "project/tests/test_long.py")
        git(self.root, "commit", "-m", "add long test")
        base2 = git(self.root, "rev-parse", "HEAD").strip()

        self.write("project/tests/test_long.py", "def test_big():\n    assert 0 >= 0\n")
        guard_src = GUARD.read_text(encoding="utf-8")
        proc = run_command([sys.executable, "-", "--base", base2], self.root, input_text=guard_src)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("test-file-shrunk", proc.stdout)
        self.assertIn("test-assertions-reduced", proc.stdout)
        self.assertIn("Result: FAIL", proc.stdout)

        # 2. Unknown base ref exits 2; non-git cwd exits 2
        proc_bad_ref = run_command([sys.executable, str(GUARD), "--base", "nonexistent-ref-xyz"], self.root)
        self.assertEqual(proc_bad_ref.returncode, 2)
        with tempfile.TemporaryDirectory() as non_git:
            proc_non_git = run_command([sys.executable, str(GUARD), "--base", "HEAD"], Path(non_git))
            self.assertEqual(proc_non_git.returncode, 2)


if __name__ == "__main__":
    unittest.main()
