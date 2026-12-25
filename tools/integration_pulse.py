#!/usr/bin/env python3
"""One-command zero-touch remote Integration Pulse CLI for Living Settlement Sim.

Orchestrates periodic `--remote --require-green-ci --keep-pin-on-skip` pin-pulls
for companion research labs (`tools/sync_companion_labs.py`) and optionally
`humanoid-robotics` (`--include-humanoid`, off by default), fetching committed
blobs exclusively into temporary bare caches and NEVER accessing any sibling
repository directory on disk.

Usage:
  python3 -B tools/integration_pulse.py [--remote-base URL_OR_PATH] [--repo ID] [--ref ID=REF] [--json]
  python3 -B tools/integration_pulse.py --include-humanoid [--humanoid-remote-url URL] [--humanoid-ref REF]
"""

from __future__ import annotations

import argparse
import contextlib
import json
import sys
import tempfile
from pathlib import Path
from typing import Any, Callable

REPO_ROOT = Path(__file__).resolve().parents[1]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from tools import sync_anthro_showcase, sync_companion_labs, sync_humanoid_model  # noqa: E402

PULSE_REPORT_SCHEMA = "living-settlement-sim/integration-pulse-report/1"
CiCheckerFn = Callable[[str, str], tuple[bool, str]]


def run_pulse(
    *,
    repo_filter: list[str] | None = None,
    ref_overrides: dict[str, str] | None = None,
    remote_base: str = sync_companion_labs.DEFAULT_REMOTE_BASE,
    require_green_ci: bool = True,
    keep_pin_on_skip: bool = True,
    include_humanoid: bool = False,
    humanoid_remote_url: str | None = None,
    humanoid_ref: str = "main",
    include_humanoid_showcase: bool = False,
    humanoid_showcase_remote_url: str | None = None,
    humanoid_showcase_ref: str = "main",
    dest_root: Path | None = None,
    ci_checker: CiCheckerFn | None = None,
) -> tuple[int, dict[str, Any]]:
    dest = REPO_ROOT if dest_root is None else dest_root

    # Pass an isolated empty temp directory as workspace_dir sentinel so even accidental fallback cannot see siblings.
    with tempfile.TemporaryDirectory(prefix="pulse-empty-ws-") as empty_ws_str:
        empty_ws = Path(empty_ws_str) / "unused-workspace"
        comp_rc, comp_outcomes = sync_companion_labs.run_sync_detailed(
            empty_ws,
            repo_filter=repo_filter,
            ref_overrides=ref_overrides,
            dest_root=dest,
            remote=True,
            remote_base=remote_base,
            require_green_ci=require_green_ci,
            keep_pin_on_skip=keep_pin_on_skip,
            ci_checker=ci_checker,
        )

        all_outcomes: dict[str, dict[str, Any]] = dict(comp_outcomes)
        humanoid_rc = 0
        showcase_rc = 0
        if include_humanoid:
            resolved_hr_url = (
                humanoid_remote_url
                if humanoid_remote_url is not None
                else sync_companion_labs.resolve_repo_remote_url(
                    remote_base, sync_humanoid_model.SOURCE_REPO_NAME
                )
            )
            humanoid_rc, hr_outcome = sync_humanoid_model.run_sync_detailed(
                empty_ws / sync_humanoid_model.SOURCE_REPO_NAME,
                ref=humanoid_ref,
                dest_root=dest,
                remote=True,
                remote_url=resolved_hr_url,
                require_green_ci=require_green_ci,
                keep_pin_on_skip=keep_pin_on_skip,
                ci_checker=ci_checker,
            )
            all_outcomes[sync_humanoid_model.SOURCE_REPO_NAME] = hr_outcome

        if include_humanoid_showcase:
            resolved_sc_url = (
                humanoid_showcase_remote_url
                if humanoid_showcase_remote_url is not None
                else (
                    humanoid_remote_url
                    if humanoid_remote_url is not None
                    else sync_companion_labs.resolve_repo_remote_url(
                        remote_base, sync_anthro_showcase.SOURCE_REPO_NAME
                    )
                )
            )
            showcase_rc, sc_outcome = sync_anthro_showcase.run_sync_detailed(
                empty_ws / sync_anthro_showcase.SOURCE_REPO_NAME,
                ref=humanoid_showcase_ref,
                dest_root=dest,
                remote=True,
                remote_url=resolved_sc_url,
                require_green_ci=require_green_ci,
                keep_pin_on_skip=keep_pin_on_skip,
                ci_checker=ci_checker,
            )
            all_outcomes[f"{sync_anthro_showcase.SOURCE_REPO_NAME}-showcase"] = sc_outcome

        offline_check_ok = False
        if comp_rc == 0 and humanoid_rc == 0 and showcase_rc == 0:
            chk_comp = sync_companion_labs.run_check(
                empty_ws,
                explicit_workspace=False,
                offline=True,
                repo_filter=repo_filter,
                dest_root=dest,
            )
            chk_hr = 0
            if include_humanoid:
                chk_hr = sync_humanoid_model.run_check(
                    empty_ws / sync_humanoid_model.SOURCE_REPO_NAME,
                    explicit_source=False,
                    offline=True,
                    dest_root=dest,
                )
            chk_sc = 0
            if include_humanoid_showcase:
                chk_sc = sync_anthro_showcase.run_check(
                    empty_ws / sync_anthro_showcase.SOURCE_REPO_NAME,
                    explicit_source=False,
                    offline=True,
                    dest_root=dest,
                )
            offline_check_ok = chk_comp == 0 and chk_hr == 0 and chk_sc == 0

    advanced = sorted(rid for rid, info in all_outcomes.items() if info.get("status") == "advanced")
    unchanged = sorted(rid for rid, info in all_outcomes.items() if info.get("status") == "unchanged")
    skipped = sorted(rid for rid, info in all_outcomes.items() if info.get("status") == "skipped")
    failed = sorted(rid for rid, info in all_outcomes.items() if info.get("status") == "failed")

    overall_rc = (
        0
        if (comp_rc == 0 and humanoid_rc == 0 and showcase_rc == 0 and offline_check_ok and not failed)
        else 1
    )
    report: dict[str, Any] = {
        "counts": {
            "advanced": len(advanced),
            "failed": len(failed),
            "skipped": len(skipped),
            "total": len(all_outcomes),
            "unchanged": len(unchanged),
        },
        "groups": {
            "advanced": advanced,
            "failed": failed,
            "skipped": skipped,
            "unchanged": unchanged,
        },
        "include_humanoid": include_humanoid,
        "include_humanoid_showcase": include_humanoid_showcase,
        "keep_pin_on_skip": keep_pin_on_skip,
        "offline_check_verified": offline_check_ok,
        "ok": overall_rc == 0,
        "repos": {rid: all_outcomes[rid] for rid in sorted(all_outcomes.keys())},
        "require_green_ci": require_green_ci,
        "schema": PULSE_REPORT_SCHEMA,
        "zero_sibling_access": True,
    }
    return overall_rc, report


def format_pulse_text(report: dict[str, Any]) -> str:
    counts = report["counts"]
    lines = [
        (
            f"INTEGRATION PULSE ({'OK' if report['ok'] else 'FAILED'}): "
            f"advanced={counts['advanced']} unchanged={counts['unchanged']} "
            f"skipped={counts['skipped']} failed={counts['failed']} "
            f"offline_verified={report['offline_check_verified']}"
        )
    ]
    for rid, info in sorted(report["repos"].items()):
        st = str(info.get("status") or "unknown").upper()
        prev_sha = (str(info.get("previous_commit_sha") or "")[:12]) or "none"
        cur_sha = (str(info.get("current_commit_sha") or "")[:12]) or "none"
        if st == "ADVANCED":
            note = " (summary refreshed)" if prev_sha == cur_sha and info.get("summary_updated") else ""
            lines.append(f"  [ADVANCED]  {rid}: {prev_sha} -> {cur_sha}{note}")
        elif st == "UNCHANGED":
            lines.append(f"  [UNCHANGED] {rid}: {cur_sha}")
        elif st == "SKIPPED":
            lines.append(f"  [SKIPPED]   {rid}: kept {cur_sha} ({info.get('reason', '')})")
        else:
            lines.append(f"  [FAILED]    {rid}: {info.get('reason', '')}")
    return "\n".join(lines)


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Run a zero-touch remote Integration Pulse across companion labs (and optional humanoid-robotics)."
    )
    parser.add_argument(
        "--remote-base",
        type=str,
        default=sync_companion_labs.DEFAULT_REMOTE_BASE,
        help=f"Remote base URL or bare-repo parent directory (default: {sync_companion_labs.DEFAULT_REMOTE_BASE}).",
    )
    parser.add_argument(
        "--repo",
        action="append",
        choices=sorted(sync_companion_labs.COMPANION_SPECS.keys()),
        default=None,
        help="Optional companion repo ID filter (repeatable; defaults to all configured companions).",
    )
    parser.add_argument(
        "--ref",
        action="append",
        default=[],
        help="Override git ref for a companion repo as REPO_ID=REF (repeatable).",
    )
    parser.add_argument(
        "--include-humanoid",
        action="store_true",
        default=False,
        help="Opt-in: also include humanoid-robotics in the remote pulse (off by default).",
    )
    parser.add_argument(
        "--humanoid-remote-url",
        type=str,
        default=None,
        help="Optional explicit remote URL/path for humanoid-robotics when --include-humanoid is set.",
    )
    parser.add_argument(
        "--humanoid-ref",
        type=str,
        default="main",
        help="Git ref for humanoid-robotics when --include-humanoid is set (default: main).",
    )
    parser.add_argument(
        "--include-humanoid-showcase",
        action="store_true",
        default=False,
        help="Opt-in: also pull humanoid-robotics showcase motion-clips bundle additively.",
    )
    parser.add_argument(
        "--humanoid-showcase-remote-url",
        type=str,
        default=None,
        help="Optional explicit remote URL/path for humanoid-robotics showcase bundle.",
    )
    parser.add_argument(
        "--humanoid-showcase-ref",
        type=str,
        default="main",
        help="Git ref/tag for humanoid-robotics showcase bundle when --include-humanoid-showcase is set.",
    )
    parser.add_argument(
        "--no-require-green-ci",
        dest="require_green_ci",
        action="store_false",
        default=True,
        help="Disable the upstream green CI gate (enabled by default).",
    )
    parser.add_argument(
        "--no-keep-pin-on-skip",
        dest="keep_pin_on_skip",
        action="store_false",
        default=True,
        help="Fail closed instead of keeping existing verified pins when a repo fails CI/validation.",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Emit canonical sorted ASCII JSON pulse report.",
    )
    args = parser.parse_args(argv)
    try:
        sync_companion_labs.validate_remote_target(args.remote_base)
        args.ref_overrides = sync_companion_labs._parse_ref_overrides(args.ref)
        if args.humanoid_remote_url is not None:
            sync_humanoid_model.validate_remote_url(args.humanoid_remote_url)
        sync_humanoid_model.validate_git_ref(args.humanoid_ref)
        if args.humanoid_showcase_remote_url is not None:
            sync_humanoid_model.validate_remote_url(args.humanoid_showcase_remote_url)
        sync_humanoid_model.validate_git_ref(args.humanoid_showcase_ref)
    except ValueError as exc:
        parser.error(str(exc))
    return args


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    out_ctx = contextlib.redirect_stdout(sys.stderr) if args.json else contextlib.nullcontext()
    with out_ctx:
        rc, report = run_pulse(
            repo_filter=args.repo,
            ref_overrides=args.ref_overrides,
            remote_base=args.remote_base,
            require_green_ci=args.require_green_ci,
            keep_pin_on_skip=args.keep_pin_on_skip,
            include_humanoid=args.include_humanoid,
            humanoid_remote_url=args.humanoid_remote_url,
            humanoid_ref=args.humanoid_ref,
            include_humanoid_showcase=args.include_humanoid_showcase,
            humanoid_showcase_remote_url=args.humanoid_showcase_remote_url,
            humanoid_showcase_ref=args.humanoid_showcase_ref,
        )
    if args.json:
        print(json.dumps(report, indent=2, sort_keys=True, ensure_ascii=True), end="\n")
    else:
        print(format_pulse_text(report))
    return rc


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
