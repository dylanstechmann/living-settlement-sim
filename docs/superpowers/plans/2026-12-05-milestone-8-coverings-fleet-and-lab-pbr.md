# Milestone 8: Printable & Bioprinted Coverings, Multi-Humanoid Fleet, Windows Launchers, Live Policy Drop-In & Wave-2 Lab PBR Assets

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to execute this plan task-by-task.

**Goal:** Deliver the remaining Milestone 8 features: unlock fabricable `printed_polymer`, `printed_metal`, and vascularized `bioprinted_skin` + hair coverings (keeping uncovered `covering = "none"` default), support fabricating up to 6 customizable Anthro-01 humanoids (`save/6`), add Windows host Hub & RTX 3080 RL launchers plus Motor Lab client-side policy JSON drop-in and live lab-to-hub experiment dispatch, and upgrade 12 hero lab machines & settlement props via `fal.ai` `tripo3d/h3.1/image-to-3d` (~$3.60 out of ~$17.37 remaining credits).

**Architecture:** Extends `RobotFleetSim`, `BioLabsSim`, and `SettlementSim` (`save/6`) with fabricable covering inventory and dynamic multi-humanoid fleet spawning (`Anthro-03..06`); layers conformal anatomical coverings + vascular perfusion + scalp hair + cutaway opacity directly onto `AnthroRig`'s 104 articulated bodies; connects Motor Lab client-side JSON policy validation and in-game lab benches to the Local Settlement Hub; and normalizes 12 studio-concept Tripo H3.1 lab machines through `assets_pipeline/ingest_ai_glb.py` into `project/assets/tier1/` (bumping pack cap from `5.5 MiB` to `8.0 MiB`).

**Tech Stack:** Godot 4.7.2-stable (GDScript + Jolt), MuJoCo 4.1.0 WASM, Python 3.11+ (`aiohttp`, `pytest`), PowerShell 5.1/7+, Blender 4.0.2, `fal.ai` `tripo3d/h3.1/image-to-3d`, Playwright Chromium.

## Global Constraints
- Default robot covering remains `"none"` (uncovered Ti-6Al-4V / carbon / muscle / tendon endoskeleton) for both starter and newly fabricated humanoids.
- Maximum robot fleet size is `6` (`atlas-01`, `pocketpal-02`, plus up to 4 fabricated units `anthro-03..06`) to protect WebGL 2 and iOS Safari ST frame budgets.
- Live MuJoCo WASM exact tendon wrapping runs on at most the single closest uncovered robot within `8.0 m`; other robots use throttled kinematic `AnthroRig` LODs.
- Zero safety lockouts: unsafe bioprinting parameters produce failed/low-viability constructs and honest hazard alerts rather than blocking controls.
- `smoke_untrained.json` remains honestly labeled as a 2,000-step untrained pipeline check only; client-side uploaded policies are validated fail-closed (`humanoid-robotics/anthro-policy/1`, `1515 -> 416`, finite tensors) and never uploaded to any external server.
- Zero changes to `humanoid-robotics` `main` or `agy/settlement-007` (work strictly on `feat/anthro-01-endoskeleton`); zero changes to any other sibling repo.
- Pure ASCII in all authored files, zero hardcoded host paths, zero secrets, personal hobby/learning + AI-assisted framing per `AGENTS.md`.
- `fal.ai` budget cap for Milestone 8: `<= $4.50` total (`12` assets via `tripo3d/h3.1/image-to-3d` at ~$0.30/asset ~= `$3.60`), preserving `> $12.50` in credits.
- Tier-1 `.glb` pack total budget: `<= 8.0 MiB` (`8,388,608` bytes), individual `.glb <= 450 KiB`, `512px` max textures, 3 monotonic LODs, 100% `COLOR_0` AO, `gltf/embedded_image_handling=2`, and `hydro_rack_4tier` preserves live `PBR_foliage_green` and `PBR_led_grow_emissive` consequence slots.

## Review Focus
1. Attempting to equip or load-save an unfabricated covering (`printed_polymer`, `printed_metal`, `bioprinted_skin`) must fail atomically (`requires_fabrication`) without mutating state.
2. Fabricating beyond the 6-robot cap, decommissioning core robots (`atlas-01`/`pocketpal-02`), or reloading `save/1..5` must leave fleet state, visuals, and HUD selectors consistent with zero orphan nodes.
3. Uploading a malformed, oversized, non-finite, or wrong-dimension policy JSON in Motor Lab must fail closed cleanly without breaking the active worker or M3 soft-contact benches.
4. Upgraded `hydro_rack_4tier.glb` must preserve live crop heat-stress/burn tinting (`PBR_foliage_green`) and grow-LED VFX (`PBR_led_grow_emissive`) across all 3 LODs.
5. Static GitHub Pages mode (no local hub) must remain 100% zero-404 and zero-error even with new live-experiment buttons and client-side policy drop-in present.

---

### Task 1: Covering Fabrication, Vascular Bioprinted Skin Growth, Multi-Humanoid Fleet (`Anthro-03..06`) & `save/6`
- **Files:** `project/sim_core/robot_fleet_sim.gd`, `project/sim_core/bio_labs_sim.gd`, `project/sim_core/settlement_sim.gd`, `project/tests/test_m8_fleet_and_coverings.gd`, update `project/tests/run_tests.gd` (31 suites) & affected save-schema expectations in prior tests.
- **Interfaces:**
  - `RobotFleetSim`: `MAX_ROBOT_FLEET = 6`, `covering_inventory`, `fabricate_covering(covering_id, econ, power_water)`, `grant_bioprinted_skin_construct(metrics)`, `fabricate_humanoid(display_name, archetype, role_focus, econ, power_water)`, `decommission_humanoid(robot_id)`, `get_fleet_summary()`.
  - `BioLabsSim`: `BIOPRINT_CONSTRUCT_ANTHRO_SKIN = "anthro_vascular_skin"` producing vascular perfusion / viability / Anagen follicle metrics that credit `RobotFleetSim` covering inventory on clean completion.
  - `SettlementSim`: `SAVE_SCHEMA = "living-settlement-sim/save/6"` with atomic `save/1..5 -> save/6` migration and unfabricated covering rejection.
- **Verify:** All 31 Godot headless suites pass with 0 warnings/errors.

### Task 2: Conformal 3D Coverings (Polymer, Metal, Vascularized Skin + Hair + Cutaway), Multi-Robot 3D Spawning & Workshop/Bio HUD
- **Files:** `project/scripts/anthro_rig.gd`, `project/scripts/robot_visual_3d.gd`, `project/scripts/anthro_bridge.gd`, `project/scripts/main.gd`, `project/scripts/hud_controller.gd`, `project/tests/test_m8_coverings_visual_and_ui.gd` (32 suites).
- **Interfaces:**
  - `AnthroRig`: `set_covering_layer(covering_id, opacity, skin_metrics)`, conformal meshes bound to body nodes (`printed_polymer`, `printed_metal`, `bioprinted_skin` with translucent dermis + arterial/venous vessel accent + Anagen scalp hair crown), leaving 5-finger articulated hands cleanly visible.
  - `RobotVisual3D`: `set_covering(covering_id)`, `set_covering_opacity(opacity)`, distinct fleet collar/accent tint per robot ID.
  - `AnthroBridge`: single closest uncovered robot `<= 8.0 m` cap for live WASM exact tendons across up to 6 robots.
  - `HudController` & `Main`: dynamic fleet selectors across Workshop/Chat/Motor Lab, Fabricate/Decommission Humanoid UI, Fabricate Covering UI + Skin Cutaway Opacity slider, Bioprinting `"Anthro-01 Vascular Skin + Hair"` preset, JS hooks (`fabricateHumanoid`, `decommissionHumanoid`, `fabricateCovering`, `setCoveringOpacity`, `getFleetSummary`).
- **Verify:** All 32 Godot headless suites pass with 0 warnings/errors.

### Task 3: Windows Host Launchers, Motor Lab Client-Side Policy Drop-In & In-Game Live Repo Experiment Dispatch
- **Files:**
  - `humanoid-robotics` (`feat/anthro-01-endoskeleton`): `rl/train_rtx3080.ps1`, `rl/README.md`
  - `living-settlement-sim`: `hub/start-hub.ps1`, `hub/start-hub.bat`, `hub/install-task-scheduler.ps1`, `web/index.html`, `web/mujoco-worker.js`, `project/scripts/anthro_bridge.gd`, `project/scripts/hub_client.gd`, `project/scripts/hud_controller.gd`, `project/scripts/main.gd`, `project/tests/test_m8_policy_upload_and_dispatch.gd` (33 suites).
- **Interfaces:**
  - `AnthroBridge.register_uploaded_policy_json(policy_id, json_text)` / `window.__LIVING_SETTLEMENT_ANTHRO__.loadUploadedPolicyJson(...)`: fail-closed client-side schema/shape/finiteness validation, registers runnable policy in Motor Lab dropdown with honest `quality` & `training_steps` badge.
  - `HubClient.dispatch_lab_experiment(lab_key)` & `"Run Live Repo Experiment"` buttons in Bioprinting, Regen/Anagen, Grow Room, and Motor Lab drawers (inert offline on GitHub Pages).
- **Verify:** All 33 Godot suites + 57+ hub pytest + `humanoid-robotics` tests pass.

### Task 4: Wave-2 `fal.ai` Tripo H3.1 Hero Lab Machine Graphics Upgrade (12 Assets, ~$3.60)
- **Files:** `assets_pipeline/concepts/*.jpg` (12 new studio concepts), `assets_pipeline/concepts/prompts.json`, `assets_pipeline/ingest_ai_glb.py`, `assets_pipeline/build_assets.py`, `project/assets/tier1/*.glb` (12 upgraded GLBs + `.glb.import`), `project/data/assets-manifest.json`, `project/data/tier1-build-report.json`, `project/tests/test_tier1_pbr_assets.gd`.
- **Target 12 Assets:** `bioprinting_bench`, `regen_incubator_bench`, `artificial_womb_bench`, `diaper_machine_m01_gantry`, `drone_printer_r2`, `lab_workbench`, `hydro_rack_4tier` (preserving `PBR_foliage_green` + `PBR_led_grow_emissive`), `kitchen_galley`, `weightlifting_rack`, `surface_hatch_house`, `offworld_airlock_collar`, `air_scrubber_unit`.
- **Verify:** Visual inspection of every concept image and Blender Cycles turnaround render via `read_file`, `test_ingest_ai_glb.py` PASS, all 33 Godot suites PASS (`total_glb_bytes <= 8.0 MiB`).

### Task 5: Playwright E2E Expansion, Docs, All 5 Exports, Final `pro` Review & Live Deploy
- **Files:** `tools/verify_web.cjs` (Pass C M8 covering/fleet/policy-upload/save/6 assertions + `passC-16-anthro-bioprinted-skin.png` + `passC-17-upgraded-bio-wing.png`), `.github/workflows/ci-and-pages.yml` (`33 suites`), `README.md`, `hub/README.md`, `../dylanstechmann/README.md`.
- **Verify:** All 33 Godot suites, 57+ hub pytest, all checkers, `humanoid-robotics` tests, `export_all.sh --target all` + Linux smoke, `verify_web.cjs` + `verify_hub.cjs` (including CI Chrome 159), visual screenshot inspection, final whole-branch `pro` review on both repos, merge, annotated tag `checkpoint/milestone-8-2026-12-05`, CI green, live Pages HTTP `200`, `checkpoint_portfolio.py`, and morning `walkthrough.md`.
