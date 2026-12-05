"""Unit tests verifying Windows native Local Settlement Hub launchers."""

from __future__ import annotations

import re
from pathlib import Path

import pytest

from hub.settlement_hub import build_arg_parser

REPO_ROOT = Path(__file__).resolve().parents[2]
HUB_DIR = REPO_ROOT / "hub"

START_HUB_PS1 = HUB_DIR / "start-hub.ps1"
START_HUB_BAT = HUB_DIR / "start-hub.bat"
INSTALL_TASK_PS1 = HUB_DIR / "install-task-scheduler.ps1"

ALL_LAUNCHERS = (START_HUB_PS1, START_HUB_BAT, INSTALL_TASK_PS1)
PS1_LAUNCHERS = (START_HUB_PS1, INSTALL_TASK_PS1)


def _strip_ps_comments_and_strings(text: str) -> str:
    """Return PowerShell code with block/line comments and string literals replaced by spaces.

    Useful for checking balanced delimiters and disallowing PowerShell 7+-only operators
    without false positives from help comments or quoted regex patterns.
    """
    out: list[str] = []
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        nxt = text[i + 1] if i + 1 < n else ""

        # Block comment <# ... #>
        if ch == "<" and nxt == "#":
            end = text.find("#>", i + 2)
            assert end != -1, "Unclosed PowerShell block comment <# ... #>"
            out.append(" " * (end + 2 - i))
            i = end + 2
            continue

        # Line comment # ...
        if ch == "#":
            end = text.find("\n", i)
            if end == -1:
                out.append(" " * (n - i))
                break
            out.append(" " * (end - i))
            i = end
            continue

        # Single-quoted string ('' escapes a literal single quote)
        if ch == "'":
            j = i + 1
            closed = False
            while j < n:
                if text[j] == "'":
                    if j + 1 < n and text[j + 1] == "'":
                        j += 2
                        continue
                    closed = True
                    j += 1
                    break
                j += 1
            assert closed, f"Unclosed single-quoted string at offset {i}"
            out.append("''")
            i = j
            continue

        # Double-quoted string (` escapes next character)
        if ch == '"':
            j = i + 1
            closed = False
            while j < n:
                if text[j] == "`" and j + 1 < n:
                    j += 2
                    continue
                if text[j] == '"':
                    closed = True
                    j += 1
                    break
                j += 1
            assert closed, f"Unclosed double-quoted string at offset {i}"
            out.append('""')
            i = j
            continue

        out.append(ch)
        i += 1
    return "".join(out)


def _assert_balanced_delimiters(code_only: str, label: str) -> None:
    pairs = {"(": ")", "{": "}", "[": "]"}
    closing = set(pairs.values())
    stack: list[str] = []
    for idx, ch in enumerate(code_only):
        if ch in pairs:
            stack.append(pairs[ch])
        elif ch in closing:
            assert stack, f"{label}: unmatched closing {ch!r} at offset {idx}"
            expected = stack.pop()
            assert ch == expected, f"{label}: expected {expected!r} but got {ch!r} at offset {idx}"
    assert not stack, f"{label}: unclosed delimiters remaining: {stack}"


def _hub_parser_long_flags() -> set[str]:
    parser = build_arg_parser()
    flags: set[str] = set()
    for action in parser._actions:  # noqa: SLF001
        for opt in action.option_strings:
            if opt.startswith("--"):
                flags.add(opt)
    return flags


@pytest.mark.parametrize("path", ALL_LAUNCHERS)
def test_launcher_exists_pure_ascii_no_host_paths_no_secrets(path: Path) -> None:
    assert path.is_file(), f"Missing Windows launcher: {path}"
    raw = path.read_bytes()
    assert raw.isascii(), f"{path.name} must be pure ASCII"
    text = raw.decode("ascii")

    # Zero hardcoded host or user paths
    forbidden_paths = (
        "/" + "workspace/",
        "/" + "home/",
        "/" + "Users/",
        "C:" + "\\Users\\",
        "c:" + "\\users\\",
    )
    for forbidden in forbidden_paths:
        assert forbidden not in text, f"{path.name} must not contain hardcoded path {forbidden!r}"

    # Zero hardcoded tokens / secret reads
    for forbidden_pat in (
        r"Get-Content[^\r\n]*(owner|spectator)\.token",
        r"ReadAllText[^\r\n]*(owner|spectator)\.token",
        r"type\s+[^\r\n]*(owner|spectator)\.token",
        r"sk-[A-Za-z0-9]{16,}",
        r"ghp_[A-Za-z0-9]{16,}",
        r"Bearer\s+[A-Za-z0-9._-]{16,}",
    ):
        assert re.search(forbidden_pat, text, re.IGNORECASE) is None, (
            f"{path.name} matched forbidden secret/token pattern: {forbidden_pat}"
        )


@pytest.mark.parametrize("path", PS1_LAUNCHERS)
def test_ps1_strict_mode_balanced_delimiters_and_ps51_compat(path: Path) -> None:
    text = path.read_text(encoding="ascii")
    assert "Set-StrictMode -Version Latest" in text
    assert '$ErrorActionPreference = "Stop"' in text

    code_only = _strip_ps_comments_and_strings(text)
    _assert_balanced_delimiters(code_only, path.name)

    # Reject PowerShell 7+-only operators (??, ??=, &&, ||)
    assert "??" not in code_only, f"{path.name} uses PowerShell 7-only null-coalescing operator ??"
    assert "&&" not in code_only, f"{path.name} uses PowerShell 7-only chain operator &&"
    assert "||" not in code_only, f"{path.name} uses PowerShell 7-only chain operator ||"
    assert "-AdditionalChildPath" not in code_only, (
        f"{path.name} uses PowerShell 7-only Join-Path -AdditionalChildPath"
    )

    # Every Join-Path call must be strictly 2-argument for PowerShell 5.1 compatibility
    for line_no, raw_line in enumerate(text.splitlines(), start=1):
        stripped = raw_line.strip()
        if stripped.startswith("#"):
            continue
        if re.search(r"\bJoin-Path\b", stripped):
            after = re.split(r"\bJoin-Path\b", stripped, maxsplit=1)[1]
            # Strip trailing closing parens/comments on that line
            after = after.split("#", 1)[0].strip()
            while after.endswith(")"):
                after = after[:-1].strip()
            # Tokenize quoted strings or bare words (ignoring -Path / -ChildPath parameter names)
            tokens = re.findall(r'"[^"]*"|\'[^\']*\'|\([^)]*\)|[^\s]+', after)
            arg_tokens = [tok for tok in tokens if tok not in ("-Path", "-ChildPath")]
            assert len(arg_tokens) == 2, (
                f"{path.name}:{line_no} Join-Path must have strictly 2 path arguments for PS 5.1, "
                f"got {len(arg_tokens)}: {arg_tokens!r}"
            )


def test_start_hub_ps1_cli_flags_match_settlement_hub_argparse() -> None:
    text = START_HUB_PS1.read_text(encoding="ascii")
    valid_flags = _hub_parser_long_flags()

    # Extract every '--flag' added to $HubArgs in start-hub.ps1
    added_flags = set(re.findall(r'\$HubArgs\.Add\(\s*"(--[a-z0-9-]+)"\s*\)', text))
    assert added_flags, "start-hub.ps1 must pass CLI flags to hub/settlement_hub.py"

    expected_flags = {"--workspace", "--host", "--port", "--open", "--lan", "--spectators", "--push", "--data-dir"}
    assert expected_flags.issubset(added_flags), (
        f"start-hub.ps1 missing expected flags: {expected_flags - added_flags}"
    )

    unknown = added_flags - valid_flags
    assert not unknown, f"start-hub.ps1 passes flags not in settlement_hub.py argparse: {sorted(unknown)}"


def test_start_hub_ps1_security_defaults_and_runners() -> None:
    text = START_HUB_PS1.read_text(encoding="ascii")

    # Loopback-only default 127.0.0.1:8700
    assert '[string]$HostAddress = "127.0.0.1"' in text
    assert "[int]$Port = 8700" in text
    assert "[switch]$NoBrowser" in text
    assert "[switch]$Lan" in text
    assert "[switch]$Spectators" in text
    assert '[string]$DataDir = ""' in text
    assert "[switch]$DryRun" in text

    # Runner fallback chain: uv -> .venv\Scripts\python.exe -> python -> py -3
    # Uses -CommandType Application and skips WindowsApps Store python.exe stub.
    assert 'Get-Command -Name "uv" -CommandType Application' in text
    assert '"python.exe"' in text
    assert 'Get-Command -Name "python" -CommandType Application' in text
    assert 'Get-Command -Name "py" -CommandType Application' in text
    assert r"*\Microsoft\WindowsApps\python.exe" in text

    # Native process invocation must isolate PS 5.1 stderr termination under ErrorActionPreference="Stop"
    assert '$ErrorActionPreference = "Continue"' in text
    assert "& $Runner.Executable @AllArgs" in text
    assert 'finally {' in text

    # CommandLineToArgvW trailing-backslash escaping & IPv6 host bracketing
    assert r"-replace '(\\+)$', '$1$1'" in text
    assert "Format-HostForUrl" in text

    # Prints expected owner.token path without reading contents
    assert 'Join-Path $ExpectedDataDir "owner.token"' in text
    assert "living-settlement-hub" in text


def test_start_hub_bat_invokes_ps1_and_preserves_exit_code() -> None:
    text = START_HUB_BAT.read_text(encoding="ascii")
    assert "@echo off" in text
    assert "%~dp0" in text
    assert "start-hub.ps1" in text
    assert "powershell.exe -NoProfile -ExecutionPolicy Bypass -File" in text
    assert "%*" in text
    assert "%ERRORLEVEL%" in text
    assert "exit /b %EXIT_CODE%" in text


def test_install_task_scheduler_ps1_contract() -> None:
    text = INSTALL_TASK_PS1.read_text(encoding="ascii")
    assert '[string]$TaskName = "LivingSettlementHub"' in text
    assert "[switch]$Uninstall" in text
    assert "[switch]$DryRun" in text
    assert "-WindowStyle" in text and "Hidden" in text
    assert "-NoBrowser" in text
    assert "New-ScheduledTaskAction" in text
    assert "New-ScheduledTaskTrigger -AtLogOn" in text
    assert "-RunLevel Limited" in text
    assert "Register-ScheduledTask" in text
    assert "Unregister-ScheduledTask" in text
    assert r"-replace '(\\+)$', '$1$1'" in text
    assert r"""-replace '(\\*)"', '$1$1\"'""" in text
