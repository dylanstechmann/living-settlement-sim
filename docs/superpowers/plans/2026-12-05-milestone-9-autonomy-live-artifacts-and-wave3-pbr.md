# Milestone 9: Autonomous Multi-Humanoid Work & Experiments, Two-Way Live Repo Artifacts, Auto-Discovered RL Policies, Spectator Research Gallery & Wave-3 PBR Props

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to execute this plan task-by-task.

**Goal:** Elevate Living Settlement Sim into a living autonomous research settlement with station-walking multi-humanoid workers (`Anthro-01..06`), quantitative in-game humanoid experiments (`save/7`), iris & Anagen hair pigment customization, true two-way Game-to-Repo artifact persistence + auto-discovered RTX 3080 RL policies + opt-in read-only `/spectator` research gallery + client-side browser save slots, and Wave-3 `fal.ai` Tripo H3.1 PBR upgrades for the final 7 visible settlement props (~`$2.63` out of ~`$12.87` remaining credits, preserving `> $10.00`).

**Architecture:** Extends `RobotFleetSim` and `SettlementSim` (`save/7`) with autonomous work schedules, covering specialization physics, iris/hair pigments, and quantitative humanoid benchmark runs; animates 6-robot 3D station waypointing and expressive `AnthroRig` work/pigment visuals in `Main`/`RobotVisual3D`/`AnthroRig`; adds owner-only `POST /api/repos/<id>/artifacts`, `GET /api/anthro/policies`, opt-in read-only `/spectator` gallery, and browser `localStorage` 3-slot saves across `hub/` and `project/scripts/`; and normalizes the final 7 visible procedural props through `assets_pipeline/ingest_ai_glb.py` (bumping Tier-1 pack cap from `8.0 MiB` to `10.0 MiB`, with open-interior walkthrough carving on `animal_pen_shelter`).

**Tech Stack:** Godot 4.7.2-stable (GDScript + Jolt), MuJoCo 4.1.0 WASM, Python 3.11+ (`aiohttp`, `pytest`), Blender 4.0.2, `fal.ai` `tripo3d/h3.1/image-to-3d`, Playwright Chromium.

## Global Constraints
- Default robot covering stays `"none"` (uncovered Ti-6Al-4V / carbon / muscle / tendon endoskeleton) across starter and fabricated units; all 5 articulated fingers remain unobscured in every covering mode.
- Zero safety lockouts: unsafe experiment loads or bio runs produce honest thermal throttling, wear, or viability collapse alerts rather than blocking controls.
- Local Settlement Hub remains loopback-only (`127.0.0.1:8700`) and owner-only by default (`--lan`, `--spectators`, `--push` strictly opt-in). Artifact writes (`POST /api/repos/<id>/artifacts`) are owner-only, strictly confined to `<worktree>/experiments/settlement_runs/*.json|*.md` (`<= 1 MiB`, zero traversal), and NEVER touch the user's primary working tree outside explicit clean-tree guarded Merge.
- Static GitHub Pages mode (no local hub) remains 100% zero-404, zero-console-error, and zero-outbound-request even with `"Save Run to Live Repo"`, auto-policy discovery, and browser save slots present.
- `fal.ai` budget cap for Milestone 9: `<= $3.00` total (`7` assets via `tripo3d/h3.1/image-to-3d` at `$0.375/asset` = `$2.625`), preserving `> $10.00` in credits (`~$10.24`).
- Tier-1 `.glb` pack total budget: `<= 10.0 MiB` (`10,485,760` B), individual `.glb <= 450 KiB`, `512px` max textures, 3 monotonic LODs with `0.80x..1.15x` per-LOD AABB retention, 100% `COLOR_0` AO, `gltf/embedded_image_handling=2`, and open-interior raycast-verified walkthrough clearance on `animal_pen_shelter.glb` (plus `surface_hatch_house` & `offworld_airlock_collar`).
- Zero changes to any sibling repository (`humanoid-robotics` stays untouched at `7d862cc`, `regen-workbench` preserves all 3 Windows `checklist-worktrees`).
- Pure ASCII in all authored files, zero hardcoded host paths, zero secrets, personal hobby/learning + AI-assisted framing per `AGENTS.md`.

---

### Task 1: Autonomous Fleet Scheduler, Covering Specialization, Experiment Runner, Iris/Hair Pigments & `save/7`
- **Files:** `project/sim_core/robot_fleet_sim.gd`, `project/sim_core/settlement_sim.gd`, `project/tests/test_m9_autonomy_and_experiments.gd`, update affected save-schema expectations in prior tests.
- **Interfaces:**
  - `RobotFleetSim`:
    - `VALID_ASSIGNED_TASKS = ["idle", "tend_crops", "maintain_power_water", "assist_bioprinting", "run_drone_fabrication", "patrol_surface_yard", "recharge_dock", "experiment_motor_lab"]`
    - `VALID_IRIS_PIGMENTS = ["cyan_sensor", "amber_hazel", "emerald_green", "sapphire_blue", "warm_brown"]`
    - `VALID_HAIR_PIGMENTS = ["obsidian_black", "chestnut_brown", "auburn_copper", "golden_blonde", "silver_platinum"]`
    - `set_robot_task(robot_id, task_id)`, `set_robot_auto_assign(robot_id, enabled)`, `set_robot_pigments(robot_id, iris_pigment, hair_pigment)`, `step_autonomous_fleet(dt_h, settlement_needs)` (auto-dispatching idle `auto_assign` robots by `role_focus` + battery `< 25%` auto-recharge + covering specialization bonuses: `printed_metal` `-45%` wear / heavy maintenance, `printed_polymer` `-25%` wear / grow+fab, `bioprinted_skin` `+15%` bio/animal care + passive perfusion healing, `"none"` `+10%` telemetry fidelity + coolest thermals).
    - `run_humanoid_experiment(robot_id, experiment_id, biome_id, gravity_g, now_h)` supporting `"locomotion_benchmark"`, `"dexterous_manipulation"`, `"thermal_wear_stress"`, `"vascular_skin_flex"` -> returns structured quantitative record (`run_id`, `robot_id`, `experiment_id`, `metrics`, `thermal_throttle`, `covering`, `biome_id`, `sim_hours`), appends to capped `experiment_runs` history (`<= 64`), and exports deterministic JSON/CSV (`export_experiment_runs_json()`, `export_experiment_runs_csv()`).
  - `SettlementSim`:
    - `SAVE_SCHEMA = "living-settlement-sim/save/7"` with atomic `save/1..6 -> save/7` migration and strict validation (rejecting invalid task/pigment/experiment payloads atomically without mutating live state).
    - Wires autonomous fleet bonuses cleanly into power/water repair, crop tending, bioprinting sterility/progress, and drone/covering fabrication during `step()`.
- **Verify:** All 34 Godot headless suites pass (`0` warnings/errors).

### Task 2: 3D Station Waypointing, Articulated Work Animations, Iris & Hair Pigments & Workshop/Experiments HUD
- **Files:** `project/scripts/anthro_rig.gd`, `project/scripts/robot_visual_3d.gd`, `project/scripts/main.gd`, `project/scripts/hud_controller.gd`, `project/tests/test_m9_station_walking_and_ui.gd` (35 suites).
- **Interfaces:**
  - `AnthroRig`: iris pigment material updates (`set_bioprinted_pigments(iris_pigment, hair_pigment)`) applying living iris color & sculpted Anagen hair pigment when wearing `bioprinted_skin` (preserving cyan optical sensors when `"none"`), plus expressive `"work_bench"` / `"tend_crops"` / `"inspect"` articulated arm/5-finger motion profiles.
  - `RobotVisual3D` & `Main`: 3D station waypointing table mapping every `VALID_ASSIGNED_TASKS` value to walkable settlement room coordinates (`Grow Room`, `Bio Wing`, `Drone Fab Lab`, `Utility Core`, `Robot Workshop`, `Surface Yard`, `Charger Pad`), smooth multi-robot walking & orientation toward target bench, floating status badge (`Name | Task | Battery%`).
  - `HudController` & `Main`: Workshop **"Fleet Schedule & Experiments"** controls (task dropdown, `Auto` toggle, iris/hair pigment pickers when `bioprinted_skin`, 4 experiment runner buttons, live scrollable run log, JSON/CSV copy/export, `"Save Run to Live Repo"` hook) + JS hooks (`setRobotTask`, `setRobotAutoAssign`, `setRobotPigments`, `runHumanoidExperiment`, `getExperimentRuns`).
- **Verify:** All 35 Godot headless suites pass (`0` warnings/errors).

### Task 3: Two-Way Game-to-Repo Artifacts, Auto-Discovered RL Policies, Opt-In Spectator Research Gallery & Browser Multi-Slot Saves
- **Files:** `hub/worktrees.py`, `hub/settlement_hub.py`, `hub/static/spectator.html`, `hub/tests/test_m9_artifacts_policies_spectator.py`, `web/index.html`, `project/scripts/hub_client.gd`, `project/scripts/anthro_bridge.gd`, `project/scripts/hud_controller.gd`, `project/scripts/main.gd`, `project/tests/test_m9_hub_artifacts_and_slots.gd` (36 suites).
- **Interfaces:**
  - Hub backend:
    - `POST /api/repos/<id>/artifacts` (owner-only, CSRF/Origin checked, writes strictly under `<worktree>/experiments/settlement_runs/<safe_name>.(json|md)`, `<= 1 MiB`, optional commit on `settlement-sim/live`, zero user-checkout edits!).
    - `GET /api/anthro/policies` & `GET /api/anthro/policies/<name>` (discovers valid `humanoid-robotics/anthro-policy/1` JSON files from `humanoid-robotics` worktree/repo `robots/anthro-01/policies/` and `rl/runs/`, validates schema/dims/`<= 16 MiB`, serves with `CORP: cross-origin`!).
    - `GET /spectator` & `GET /api/spectator/summary` (strictly read-only opt-in `--spectators` gallery; returns `403` when `--spectators` is OFF; zero write endpoints, zero terminal access, zero secrets/tokens).
  - Client & Godot:
    - `HubClient.save_experiment_artifact(lab_key, filename, content_text, auto_commit)` and `HubClient.fetch_hub_anthro_policies()` (100% inert offline on GitHub Pages with ZERO outbound requests!).
    - `"Save Run to Live Repo"` buttons in Workshop Experiments, Bioprinting, and Grow Room drawers (owner-gated online, disabled offline tooltip on GitHub Pages).
    - Motor Lab auto-lists Hub-discovered RL policies when connected (`Refresh Hub Policies`) alongside client-side `"Load Policy JSON..."`.
    - Client-side browser 3-slot `localStorage` save manager (`Slot 1`, `Slot 2`, `Slot 3`, `Autosave` + one-click `.json` download/upload) in `web/index.html` + `hud_controller.gd` (`Save / Load` panel).
- **Verify:** All 36 Godot suites + `85+` hub pytest (system Git & Git `2.56.1` with empty `HOME`) + `54+` Node parity assertions PASS.

### Task 4: Wave-3 `fal.ai` Tripo H3.1 Final 7 Settlement Props Upgrade (~`$2.63`)
- **Target 7 Assets:** `water_cistern_200l`, `solar_panel_row_5kw`, `battery_cabinet_20kwh`, `robot_charger_pad`, `storage_shelf`, `animal_pen_shelter` (open-interior walkthrough cutout raycast-verified `0` hits across all 3 LODs!), `surface_shed_module`.
- **Files:** `assets_pipeline/concepts/*.jpg` (7 new concepts -> 26 total), `assets_pipeline/concepts/prompts.json`, `assets_pipeline/ingest_ai_glb.py`, `assets_pipeline/build_assets.py`, `assets_pipeline/test_ingest_ai_glb.py`, `assets_pipeline/README.md`, `project/assets/tier1/*.glb` + `.glb.import`, `project/data/assets-manifest.json`, `project/data/tier1-build-report.json`, `project/scripts/world_builder.gd`, `project/tests/test_tier1_pbr_assets.gd`, `tools/sync_portfolio_data.py`.
- **Verify:** Pack `<= 10.0 MiB` (`10,485,760` B), every GLB `<= 450 KiB`, `29/29` GLBs pass `verify_exported_glb()` (`0.80x..1.15x` per-LOD AABB retention), `animal_pen_shelter` raycast `0` hits across all 3 LODs, visual inspection of all 7 concepts + 7 Cycles turnarounds, `test_ingest_ai_glb.py` PASS, `36/36` Godot suites PASS.

### Task 5: Playwright E2E Expansion, Docs, All 5 Exports, Final `pro` Review & Live Deploy
- **Files:** `tools/verify_web.cjs` (Pass C M9 autonomy/experiments/pigments/save/7/local-slots + `passC-20-m9-fleet-work-and-experiments.png` + `passC-21-m9-upgraded-surface-yard.png`), `tools/verify_hub.cjs` (M9 artifact save + auto-policy discovery + `/spectator` gallery checks), `.github/workflows/ci-and-pages.yml` (`36 suites`, `85+` hub tests), `README.md`, `hub/README.md`, `../dylanstechmann/README.md`.
- **Verify:** All 36 Godot suites, `85+` hub pytest (both Git versions + empty `HOME`), `54+` Node parity assertions, `test_ingest_ai_glb.py`, all 5 offline checkers, `export_all.sh --target all` + Linux smoke, `verify_web.cjs` + `verify_hub.cjs` on exact CI Chrome `159.0.8154.6` (`0` errors), visual screenshot inspection, final whole-branch `pro` review, `checkpoint/milestone-9-2026-12-05`, merge to `main`, CI green, all 6 live Pages URLs HTTP `200`, profile README updated, and morning `walkthrough.md`!
