# Milestone 10: Committed-Ref Upstream Sync & Three-Layer Save-Aware Promotion

> **Record Note:** Retrospective architecture and delivery record for Milestone 10 (merged to `main` in PR #2 / `646481a`, tagged `checkpoint/milestone-10-2026-12-06`), added during the Milestone 11 close-out so `docs/superpowers/plans/` has continuous milestone coverage.

**Goal:** Harden the Outside->Inside sync pipeline so `living-settlement-sim` pins exact committed Git SHAs rather than reading uncommitted sibling working trees, and add a three-layer save-aware contribution promotion workflow (`settlement-sim/contribution/1`) for safely exporting or promoting validated humanoid experiment runs into `humanoid-robotics`.

**Architecture:** Upgrades `tools/sync_humanoid_model.py` and `tools/sync_portfolio_data.py` to read from committed Git refs (`git show <sha>:<path>`) with exact SHA-256 verification (`project/data/anthro/anthro-model-pin.json`) and fail-closed checks during `tools/export_all.sh`; adds `settlement-sim/contribution/1` bundle synthesis and validation across `RobotFleetSim`, `HubClient`, `HudController`, `Main`, `web/index.html`, and `hub/worktrees.py` (`POST /api/repos/{repo_id}/promote`); and aligns intake parity checks with `humanoid-robotics`.

**Tech Stack:** Godot 4.7.2-stable (GDScript), Python 3.12 (`aiohttp`, `pytest`), Node.js / Playwright Chromium.

## Global Constraints
- Never read dirty sibling working trees during sync; read committed Git blobs and record exact `source_commit_sha` and per-file SHA-256 checksums.
- Keep `POST /api/repos/{repo_id}/promote` owner-only, CSRF/Origin checked, confined to the repo's isolated Hub worktree (`experiments/settlement_runs/`), and strict against host path leaks, raw save dumps, and schema/parity mismatches.
- Keep static GitHub Pages mode 100% offline-safe: users without a local Hub can still generate and download a validated `settlement-sim/contribution/1` JSON bundle locally with zero outbound network calls.
- Pure ASCII in generated manifests and authored files, zero secrets, personal hobby/learning + AI-assisted framing per `AGENTS.md`.

---

### Task 1: Committed-Ref Outside->Inside Sync (`humanoid-robotics` & Portfolio)
- **Files:** `tools/sync_humanoid_model.py`, `tools/sync_portfolio_data.py`, `tools/export_all.sh`, `project/data/anthro/anthro-model-pin.json`, `project/data/anthro/profile.json`, `hub/tests/test_sync_tools.py`.
- **Key Changes:**
  - Read Anthro-01 model/manifest/physics/policy files from committed Git refs (`--ref`, default `main`) in `humanoid-robotics`, recording `source_commit_sha`, `source_ref`, and per-file byte size + SHA-256 in `project/data/anthro/anthro-model-pin.json`.
  - Add `--check` and `--check --offline` modes to both `sync_humanoid_model.py` and `sync_portfolio_data.py`, wired into `tools/export_all.sh` and CI.
  - Re-pin `humanoid-robotics` to merged `main` (`de5433b`, later refreshed to `c04795f` in `87af7ee`).
- **Verify:** `python3 -B tools/sync_humanoid_model.py --check --offline`, `python3 -B tools/sync_portfolio_data.py --check --offline`, and `pytest hub/tests/test_sync_tools.py`.

### Task 2: Three-Layer Save-Aware Promotion Bundle & Hub Intake Route
- **Files:** `hub/worktrees.py`, `hub/settlement_hub.py`, `project/sim_core/robot_fleet_sim.gd`, `project/scripts/hub_client.gd`, `project/scripts/hud_controller.gd`, `project/scripts/main.gd`, `web/index.html`, `hub/tests/test_promotion.py`, `project/tests/test_m10_promotion_bundle.gd`.
- **Key Changes:**
  - Define the three-layer `settlement-sim/contribution/1` bundle structure (simulation summary/evidence, reproducible parameters, and provenance metadata including `single_user` vs `external_contributor` modes and source commit pin).
  - Add `POST /api/repos/{repo_id}/promote` in `hub/settlement_hub.py` backed by `validate_promotion_bundle()` and worktree write/optional `auto_commit` helpers in `hub/worktrees.py`, aligned with intake validation rules.
  - Wire promotion preview, export, and Hub submit controls through `RobotFleetSim`, `HubClient`, `HudController`, `Main`, and `web/index.html`.
- **Verify:** `pytest hub/tests/test_promotion.py`, headless Godot suite `test_m10_promotion_bundle.gd` (37 suites total), and Playwright E2E checks in `tools/verify_web.cjs` and `tools/verify_hub.cjs`.

### Task 3: Verification, Merge & Checkpoint
- **Verify:** Full CI workflow (`Headless Tests, Dual WebAssembly & Desktop Exports, Playwright E2E`) green on PR #2; merged to `main` (`646481a`) and tagged `checkpoint/milestone-10-2026-12-06`.
