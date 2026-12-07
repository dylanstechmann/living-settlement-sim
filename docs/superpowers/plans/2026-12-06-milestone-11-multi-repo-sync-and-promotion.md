# Milestone 11: Multi-Repo Pinned Sync, Decoupled Contribution Promotion & Sync Status Panel

> **Record Note:** Retrospective architecture and delivery record for Milestone 11 (`feat/milestone-11-multi-repo-sync-and-promotion`), added during the Milestone 11 close-out after rebasing onto `main` (`77fb31c`, including PR #4 Wave 1-6 `reversible-iris-color-change` updates).

**Goal:** Extend committed-ref SHA-256-pinned Outside->Inside sync beyond `humanoid-robotics` to five additional companion research labs (`reversible-iris-color-change`, `base-editing-hub`, `bioprinting-workbench`, `anagen`, `regen-workbench`), decouple raw telemetry artifacts from curated contribution promotions across all six labs, and surface live pin/drift/promotion state in the Hub API, SQLite ledger, Web Workbench overlay, Godot HUD, and read-only `/spectator` gallery.

**Architecture:** Adds `tools/sync_companion_labs.py` emitting pure-ASCII canonical summaries and `project/data/companions/companion-labs-pin.json`; upgrades `hub/feeds.py` and `hub/registry.default.json` with dedicated adapters and allowlisted `audit_settlement_run` actions; separates raw artifacts (`experiments/settlement_artifacts/`) from curated promotions (`experiments/settlement_runs/`) with repo-aware direction allowlists in `hub/worktrees.py`; persists promotions in `hub/storage.py` SQLite WAL tables exposed via `GET /api/sync-status`, `GET /api/promotions`, and `GET /api/saves`; and wires the **Sync & Promotion** UI across `web/index.html`, `hub/static/spectator.{html,js}`, `RobotFleetSim`, `HubClient`, `HudController`, and `Main`.

**Tech Stack:** Godot 4.7.2-stable (GDScript), Python 3.12 (`aiohttp`, `sqlite3`, `pytest`), Node.js / Playwright Chromium.

## Global Constraints
- Read companion lab artifacts strictly from committed Git blobs (`git show <sha>:<path>`); never leak dirty sibling working trees or host filesystem paths (`/workspace/`, `/home/`, `/Users/`, Windows drive paths).
- Enforce non-colliding storage: raw telemetry saves (`POST /api/repos/{repo_id}/artifacts`) write strictly to `experiments/settlement_artifacts/`, while curated `settlement-sim/contribution/1` promotions (`POST /api/repos/{repo_id}/promote`) write strictly to `experiments/settlement_runs/` with reserved-stem guards (`schema.*`, `example_*`, `readme`) and overwrite-different `409` protection.
- Enforce per-repo direction allowlists and per-repo pinned SHA resolution across all 6 synced companion labs (never falling back to `humanoid-robotics` Anthro-01's SHA for non-humanoid repositories).
- Keep `hub/registry.default.json`, companion summary JSONs, and manifests strictly pure ASCII, and preserve offline-safe zero-outbound-request behavior on static GitHub Pages.
- Preserve `origin/main` untouched during checkpointing per `AGENTS.md`; ship Milestone 11 on `feat/milestone-11-multi-repo-sync-and-promotion` via PR with full green CI and annotated tag `checkpoint/milestone-11-2026-12-07`.

---

### Task 1: Committed-Ref Multi-Repo Companion Sync & Hub Feed/Registry Upgrades
- **Files:** `tools/sync_companion_labs.py`, `tools/export_all.sh`, `.github/workflows/ci-and-pages.yml`, `project/data/companions/companion-labs-pin.json`, `project/data/companions/*.summary.json` (5 files), `hub/feeds.py`, `hub/registry.py`, `hub/registry.default.json`.
- **Interfaces:**
  - `tools/sync_companion_labs.py`: `--check`, `--check --offline`, `--repo`, `--ref ID=REF`; extracts canonical pure-ASCII `living-settlement-sim/companion-lab-summary/1` summaries and `living-settlement-sim/companion-labs-pin/1` manifest for `reversible-iris-color-change`, `base-editing-hub`, `bioprinting-workbench`, `anagen`, and `regen-workbench`.
  - `hub/feeds.py`: dedicated live feed adapters (`reversible_iris_color_change`, `base_editing_hub`, `anagen`) plus intake-contract and promotion/telemetry counting helpers.
  - `hub/registry.default.json`: wires `reversible_iris_color_change`, `base_editing_hub`, and `anagen` adapters; preserves Wave 1-6 `reversible-iris-color-change` description and `verify_wave_receipts` wording alongside `verify_artifacts` and `audit_settlement_run` (removing legacy `check_targets`); repairs `regen-workbench` actions (`compare_progress`, `validate_env`); adds `audit_settlement_run` across all 6 synced repos.
- **Verify:** `python3 -B tools/sync_companion_labs.py --check --offline`, `python3 -B tools/sync_companion_labs.py --check`, and `pytest hub/tests/test_registry.py hub/tests/test_feeds.py`.

### Task 2: Decoupled Artifact vs Promotion Paths, Repo-Aware Intake & SQLite Ledger
- **Files:** `hub/worktrees.py`, `hub/storage.py`, `hub/settlement_hub.py`, `hub/tests/test_m9_artifacts_policies_spectator.py`, `hub/tests/test_m11_multi_repo_sync_and_promotion.py`.
- **Interfaces:**
  - `hub/worktrees.py`: `REPO_PROMOTION_DIRECTIONS` across all 6 synced repos; raw telemetry saves directed to `experiments/settlement_artifacts/`; curated promotions validated by `validate_promotion_bundle()` and written to `experiments/settlement_runs/` with reserved-stem and overwrite-different `409` guards.
  - `hub/storage.py`: SQLite `promotions` ledger table (`record_promotion`, `list_promotions`, save listing helpers).
  - `hub/settlement_hub.py`: `GET /api/sync-status` (pinned SHA, live drift classification `pinned`/`dirty`/`ahead`/`behind`/`drifted`/`missing`, worktree state, intake readiness, promotion/artifact counts), `GET /api/promotions`, `GET /api/saves`.
- **Verify:** Full Hub pytest suite (`uv run --no-project --with aiohttp --with pytest --with pytest-aiohttp pytest hub/tests -v`).

### Task 3: Godot Sim/HUD, Web Workbench Sync & Promotion Tab, and Spectator Gallery
- **Files:** `project/sim_core/robot_fleet_sim.gd`, `project/scripts/hub_client.gd`, `project/scripts/hud_controller.gd`, `project/scripts/main.gd`, `web/index.html`, `hub/static/spectator.html`, `hub/static/spectator.js`, `project/tests/test_m11_multi_repo_sync_and_promotion.gd`, `tools/verify_hub.cjs`, `README.md`, `hub/README.md`.
- **Interfaces:**
  - `RobotFleetSim` & `HubClient`: multi-repo promotion bundle builders with per-repo pinned SHA resolution, `fetch_sync_status()`, and `fetch_promotions()`.
  - `HudController` & `Main`: multi-repo sync summary cards in `LabWorkbenchPanel` and Promote/Export controls in `BioLabsPanel` (Bioprinting + Regen).
  - `web/index.html`: **Sync & Promotion** tab inside the Workbench overlay with selective save-run / lab-direction picker (`single_user` and `external_contributor`), live JSON preview, Promote + Export controls, and promotion ledger.
  - `hub/static/spectator.{html,js}`: read-only pin/drift/promotion columns in the opt-in `/spectator` research gallery.
- **Verify:** All 38 Godot headless test suites (`res://tests/run_tests.gd`), `tools/test_policy_worker_parity.cjs` (54 assertions), `soft_contact/verify_mjcf.py --check`, `assets_pipeline/build_pbr_textures.py --check`, Dual MT/ST WebAssembly + Linux smoke export (`tools/export_all.sh`), Playwright E2E (`tools/verify_web.cjs`, `tools/verify_hub.cjs`), and full GitHub Actions CI green on the Milestone 11 PR.

### Task 4: Rebase, Verification, PR, Checkpoint Tag & Manifest
- Merge verified PR #4 (`update/iris-wave6-sync-2026-12-07`) into `main` (`77fb31c`), rebase `feat/milestone-11-multi-repo-sync-and-promotion` onto `origin/main`, resolve `README.md` and `hub/registry.default.json` preserving both Wave 1-6 iris wording and M11 6-lab sync entries.
- Run the full local verification matrix, push the wave branch, open the Milestone 11 PR targeting `main`, wait for CI (`Headless Tests, Dual WebAssembly & Desktop Exports, Playwright E2E`) to pass green, then create and push annotated tag `checkpoint/milestone-11-2026-12-07` and write the JSON checkpoint manifest via `python3 /workspace/.agent-tools/checkpoint_portfolio.py` while leaving `origin/main` untouched.
