# Living Settlement Sim

`living-settlement-sim` is a personal hobby and learning project exploring an open-source, Fable-II-inspired 3D interactive settlement and humanoid-robotics simulator built with **Godot 4.7.2**, **Jolt Physics**, **Blender 4.0.2** procedural PBR assets, and **MuJoCo 4.1.0** soft-contact focus benches.

It models a hidden underground Bell Labs–style research settlement connected to a concealed surface parcel—combining walkable 1st/3rd-person exploration, freeform runtime building and resizing, 20 Tier-1 PBR `.glb` equipment & robot models with baked vertex AO and 3-tier LODs, coupled power/water/hydroponics/fabrication physics, bioprinting/regenerative/failover/care research benches, three verified MuJoCo `4.1.0` soft-contact manipulation benches running client-side in a lazy WebAssembly Worker, an underground galley, multi-day Florida weather sequences, surface animal/sports/gym stations, modular humanoid robots with Keyboard-Only-by-default text interaction plus optional client-side Web Speech STT/TTS, and a closed-loop research economy working toward zero external cash burn.

**Play in Browser (GitHub Pages):** https://dylanstechmann.github.io/living-settlement-sim/

> **Project Framing & Provenance Notice**
> - This is a **personal hobby and learning project** developed with **AI-assisted coding and analysis**.
> - Engineering anchors are imported read-only from companion personal learning repositories in the `settlement-007` portfolio (`rural-florida-agriculture`, `follow-me-drone-agent`, `open-construction-equipment`, `habitat-resource-sandbox`, `regeneration-virtual-cell-lab`, `artificial-womb-sim`, and `diaper-changing-machine`) and tagged explicitly alongside open-reference engineering estimates and illustrative biology models in `project/data/catalog.json` and `project/data/soft-contact-benches.json`.
> - Automated agent-run simulations, verification harnesses, and synthetic models are distinct from work personally fabricated, measured, or physically reviewed by the repository owner. Nothing in this simulator constitutes real-world clinical, medical, pediatric, electrical, structural, or flight certification.

## Milestone 3 Highlights (Tier-1 PBR `.glb` Assets & MuJoCo `4.1.0` Soft-Contact Benches)

- **20 Tier-1 PBR `.glb` Assets with Baked Vertex AO & 3-Tier LODs (`assets_pipeline/` & `AssetLibrary`):**
  - Headless **Blender 4.0.2** (`assets_pipeline/build_assets.py` / `tools/build_tier1_assets.sh`) procedurally authors 20 metric-scaled PBR `.glb` meshes under `project/assets/tier1/` (covering hydroponic racks, battery cabinets, solar arrays, water cisterns, R2 drone printers, workbenches, bioprinting/regen/womb/diaper/galley lab benches, modular humanoid robot chassis/arms/grippers/sensor heads, and surface utility modules) with metallic-roughness materials, baked vertex ambient occlusion, and 3 explicit LOD levels (`LOD0_High`, `LOD1_Medium`, `LOD2_Low`) driven by the Settings Quality Tier.
  - Jolt Physics collision shapes remain strictly invariant across Tier-1 PBR and Tier-0 procedural blockout modes, and players can live-toggle **Tier-1 PBR / Tier-0 Blockout** directly in Settings (`setVisualAssetTier`).
- **3 Verified MuJoCo `4.1.0` Soft-Contact Focus Benches (`soft_contact/` & `MuJoCoBridge`):**
  - *Bioprint Soft-Silicone Gripper Bench (`bioprint_gripper_bench`)* — twin opposing soft-silicone gripper fingers grasping a `0.045 kg` compliant vascularized hydrogel construct (`12.0 N` rupture threshold -> `mujoco_bioprint_crush`).
  - *M01 Overhead Gantry Soft-Actuator Bench (`diaper_soft_actuator_bench`)* — `600 x 400 x 360 mm` linear gantry (`360 mm` X travel anchored to `m01.json`) pressing a compliant silicone pad onto a `2.8 kg` soft anthropometric foam test phantom (`35.0 N` pinch threshold -> `mujoco_diaper_pinch`).
  - *R2 Drone Tag-Enclosure Assembly Fixture Bench (`drone_fixture_assembly_bench`)* — 2-finger centering gripper and vertical seating press inserting the verified `0.01333 kg` (`13.33 g`, `91 x 51 x 16 mm`) PLA `tag_enclosure` into a machined alignment nest (`40.0 N` jam threshold -> `mujoco_fixture_jam`).
  - **Zero Artificial Safety Lockouts:** Operator force commands pass unclamped straight to MuJoCo `4.1.0` so unsafe commands produce realistic contact-force spikes and red Settlement Hazard alerts.
  - **Self-Hosted Lazy Browser WASM Worker + Desktop Backends:**
    - *Browser (GitHub Pages):* Uses pinned, SHA-256-verified Apache-2.0 `@mujoco/mujoco@4.1.0` WASM bundled locally under `dist/web/vendor/mujoco/` (zero external CDN calls) inside a dedicated ES-module Web Worker (`web/mujoco-worker.js`). The Worker starts **strictly on demand** when the player opens or steps the Soft-Contact Focus Bench (`window.__LIVING_SETTLEMENT_MUJOCO__.workerStarted === false` at boot).
    - *Calibrated Analytical Fallback:* `SoftContactSolverAdapter` provides an unconditionally stable Kelvin-Voigt soft-contact fallback calibrated directly to the MuJoCo `4.1.0` verification sweeps whenever WASM or a desktop sidecar is unavailable.
    - *Optional Desktop Backends:* Includes an opt-in loopback-only (`127.0.0.1` / `localhost` / `[::1]`) Python MuJoCo `4.1.0` HTTP JSON sidecar (`soft_contact/mujoco_sidecar.py`) and a native C++ `godot-cpp` + `libmujoco` GDExtension scaffold (`soft_contact/gdextension/`).
- **Backward-Compatible Atomic Saves (`save/1` & `save/2` -> `save/3`):** Exports `living-settlement-sim/save/3` JSON (persisting `visual_asset_tier` and `soft_contact` bench state), cleanly migrates legacy `save/1` and `save/2` payloads to safe defaults, and validates every section before mutating live state so corrupt payloads roll back atomically.

## Milestone 2 Highlights (Voice/Keyboard Controls, Research Labs, Weather & Surface Activities)

- **Keyboard-Only Default + Optional Client-Side Web Speech STT/TTS:** Robot Chat (`T`) and Settings boot strictly in **Keyboard Only** mode (`stt_enabled = false`, `tts_enabled = false`) with zero automatic microphone permission prompts and zero unsolicited speech. Both the Robot Chat drawer and Settings provide immediate toggles for **Keyboard Only**, **STT** (push-to-talk via browser `SpeechRecognition` / `webkitSpeechRecognition` in `web/index.html`, degrading cleanly to `"Browser STT unavailable - keyboard active"` when unsupported or denied), **TTS** (spoken robot replies via `window.speechSynthesis` on Web or `DisplayServer` TTS on native desktop, with `0.8x`–`1.5x` rate presets and **Stop Audio**), and an optional Settings-only **Local Loopback LLM** endpoint strictly limited to `127.0.0.1`, `localhost`, or `[::1]`.
- **Bioprinting, Regenerative Med, Artificial Womb Failover & Diaper Prototype Labs (`BioLabsSim`):** Four interactive benches inside the Bio Wing with zero artificial safety lockouts—extreme player settings produce realistic hazards and recoverable faults:
  - *Bioprinting Workbench* — nozzle pressure, printhead temperature, UV crosslink irradiance, sterile hood toggle, cell viability & sterility tracking.
  - *Regenerative Medicine / Virtual-Cell Bench* — 10 cataloged open-reference adapters (`cellgemma`, `tahoe-x1`, `arc-state-st`, `bionemo-nim`, etc.), incubator temperature/CO2, reagent-backed assays, and contamination recovery.
  - *Artificial Womb Failover & Hysteresis Bench* — explicitly non-clinical synthetic bus-availability & hysteresis model (no clinical claims).
  - *Diaper-Changing Machine Prototype Bench* — open-reference `M01_gantry` / `M02_changepod` / `M03_robonanny` / `M09_neopod` concepts, actuator force, dryer temperature, sensor calibration, cartridge stock, and pinch-force / thermal jam faults.
- **Underground Galley / Kitchen (`KitchenSim`):** Cooks prepared meals from hydroponic harvests and pantry stock, tracks cold-chain refrigeration and warm-fridge spoilage hazards, and feeds crew nutrition, hydration, and stamina.
- **Multi-Day Florida Weather Sequences (`WeatherEngine`):** Top-bar weather selector supports both instant regimes (`Clear`, `Overcast`, `Convective Storm`, `Hurricane Squall`) and 72-hour scripted sequences (**3d FL Storm** `storm_3d_fl` and **3d Heatwave** `heatwave_3d`) affecting solar PV output, storm rainwater makeup, animal shelter exposure, and surface VFX.
- **Surface Activities (`RecreationAndAnimalsSim` & `ActivityEntities3D`):**
  - *Animal Pen* — articulated 3D companions (`Rover-01` border collie & `Clover-02` dwarf dairy goat) supporting `sit`, `heel`, `fetch`, and `agility` drills, feeding, and severe-weather sheltering.
  - *Sports Court* — Jolt Physics `RigidBody3D` soccer/tennis ball with court bounds & OOB recovery, player/robot rallies, and goal-mouth scoring.
  - *Weightlifting Rack* — interactive 3D squat rack and barbell whose visible bumper-plate pairs scale dynamically with load (up to 6 pairs at 200+ kg), vertical lift animations, strength progression, and unclamped overload strain hazards.

## Dual MT/ST WebAssembly & Native Desktop Architecture

Static GitHub Pages hosting serves two WebGL 2.0 (`gl_compatibility`) Godot WebAssembly builds alongside the self-hosted `@mujoco/mujoco@4.1.0` WASM Worker with zero backend server compute and zero third-party network calls:

- **Desktop Chrome / Edge / Firefox (`Web_MT`, Multi-Threaded WASM):** `web/index.html` registers a self-hosted Cross-Origin Isolation Service Worker (`web/coi-serviceworker.js`) once (protected by a `sessionStorage` 1-reload guard) so static hosting achieves `crossOriginIsolated === true` and runs multi-threaded Jolt Physics & navigation baking under `dist/web/mt/`.
- **iPhone 15 Pro Max / iOS & iPadOS Safari (`Web_ST`, Single-Threaded WASM-SIMD):** `web/index.html` detects iOS/iPadOS Safari (or `?mode=st`, or any browser where COI cannot activate) and boots `dist/web/st/` immediately with zero reload loops, synchronous navigation baking, and on-screen touch controls.
- **Lazy Soft-Contact Worker (`web/mujoco-worker.js` + `dist/web/vendor/mujoco/`):** Runs single-threaded Apache-2.0 `@mujoco/mujoco@4.1.0` WASM cleanly in both MT and ST browser contexts without adding boot latency or RAM overhead until the Soft-Contact Focus Bench is opened.
- **Native Desktop Vulkan Forward+ (`Linux`, `Windows`, `macOS`):** Exported via `project/export_presets.cfg` and `tools/export_all.sh` using the pinned Godot 4.7.2-stable release (`project/tools.lock.json`).

## Repository Layout

- `project/` — Godot 4.7.2 + Jolt Physics project (`project.godot`, `export_presets.cfg`, `tools.lock.json`, `assets/tier1/`, `data/`, `sim_core/`, `scripts/`, `scenes/`, `tests/`).
- `project/sim_core/` — Pure, render-free deterministic GDScript simulation modules tested headlessly without a GPU (`settlement_sim.gd`, `power_water_thermal_sim.gd`, `hydroponic_crop_sim.gd`, `drone_fab_sim.gd`, `bio_labs_sim.gd`, `kitchen_sim.gd`, `recreation_animals_sim.gd`, `soft_contact_solver_adapter.gd`, `weather_engine.gd`, `robot_fleet_sim.gd`, `dialogue_router.gd`, `research_economy_sim.gd`, `campus_layout_model.gd`, `hazard_engine.gd`, `sim_clock.gd`).
- `project/data/` — Synced simulation registries: `catalog.json` (`living-settlement-sim/catalog/1`), `assets-manifest.json` (`living-settlement-sim/assets-manifest/1` referencing all 20 Tier-1 `.glb` models), and `soft-contact-benches.json` (`living-settlement-sim/soft-contact-benches/1` verified by MuJoCo `4.1.0`).
- `assets_pipeline/` — Headless Blender `4.0.2` generator (`build_assets.py`) producing the 20 Tier-1 PBR `.glb` models with baked vertex AO and 3-tier LODs.
- `soft_contact/` — Self-contained MuJoCo `4.1.0` MJCF benches (`benches/`), automated audit & sweep verifier (`verify_mjcf.py`), optional loopback-only Python HTTP sidecar (`mujoco_sidecar.py`), and native C++ `libmujoco` GDExtension scaffold (`gdextension/`).
- `web/` — Self-hosted dual MT/ST WebAssembly boot shell (`index.html`, exposing `window.__LIVING_SETTLEMENT_VOICE__` and lazy `window.__LIVING_SETTLEMENT_MUJOCO__`), Cross-Origin Isolation Service Worker (`coi-serviceworker.js`), and ES-module MuJoCo Worker (`mujoco-worker.js`).
- `tools/` — Reproducible portfolio data sync (`sync_portfolio_data.py`), Tier-1 Blender asset builder (`build_tier1_assets.sh`), SHA-256-verified Godot & `@mujoco/mujoco` installers (`install_godot.sh`, `install_mujoco_wasm.sh`), multi-target exporter (`export_all.sh`), and automated Playwright E2E verifier (`verify_web.cjs`).
- `.github/workflows/ci-and-pages.yml` — Automated MJCF verification, headless Godot test suites, dual WebAssembly + native desktop export pipeline, Playwright browser verification, and GitHub Pages deployment.
- `docs/superpowers/` — Design specifications and Milestone 1–3 implementation plans.

## Controls

| Action | Keys | Purpose |
| --- | --- | --- |
| Move | `W` `A` `S` `D` / Arrow Keys | Walk / strafe (`1x` real-time even when sim time is paused or accelerated) |
| Sprint | `Shift` | Sprint |
| Jump / Mantle | `Space` | Jump and ledge mantle |
| Interact / Climb | `E` | Open room consoles (Grow, Bio Labs, Soft-Contact Bench, Kitchen, Workshop, Surface Activities), climb ladders, talk to robots |
| Toggle Camera | `V` | Switch 3rd-person over-the-shoulder and 1st-person view |
| Build Mode | `B` | Freeform place, move, rotate, and resize structures and equipment |
| Pause Sim | `P` | Toggle tactical simulation pause |
| Robot Chat | `T` | Open Robot Dialogue & Quick-Command Drawer (Keyboard-Only default + optional STT/TTS toggles) |

On touchscreens and iOS Safari, an adaptive on-screen D-pad, Climb, Jump, Interact, Camera, and Build Mode HUD activates automatically.

## Running Tests, Exports & Verification Locally

### 1. Install Pinned Godot 4.7.2-stable & `@mujoco/mujoco@4.1.0` WASM

Downloads and SHA-256 verifies the pinned Godot binary/templates and Apache-2.0 `@mujoco/mujoco@4.1.0` WebAssembly runtime listed in `project/tools.lock.json`:

```bash
bash tools/install_godot.sh
bash tools/install_mujoco_wasm.sh
```

### 2. Verify Synced Data, MuJoCo MJCF Benches & Headless Test Suites

```bash
python3 -B tools/sync_portfolio_data.py --check --offline
uv run soft_contact/verify_mjcf.py --check
GODOT_BIN="$(bash tools/install_godot.sh --check)"
"$GODOT_BIN" --headless --path ./project --import --quit
"$GODOT_BIN" --headless --path ./project --script res://tests/run_tests.gd
```

The test runner discovers all **19** `project/tests/test_*.gd` suites (covering Milestone 1–2 physics/labs/voice/activities plus Milestone 3 Tier-1 PBR `.glb` loading, baked vertex AO, 3-tier LODs, `SoftContactSolverAdapter` & `MuJoCoBridge`, Soft-Contact Focus Bench UI, and backward-compatible `save/1` & `save/2` -> `save/3`), exits `0` when every assertion passes, and exits `1` on any failure.

To re-emit `project/data/catalog.json` and `project/data/assets-manifest.json` from a local sibling `portfolio-settlement-007-2026-12-02` bundle, or rebuild the 20 Tier-1 `.glb` assets with Blender `4.0.2`:

```bash
python3 -B tools/sync_portfolio_data.py emit
bash tools/build_tier1_assets.sh
uv run soft_contact/verify_mjcf.py emit
```

Optional local desktop MuJoCo `4.1.0` loopback sidecar (strictly bound to `127.0.0.1` / `localhost` / `::1`):

```bash
uv run soft_contact/mujoco_sidecar.py --host 127.0.0.1 --port 8765
```

### 3. Export Dual WebAssembly & Native Desktop Builds

```bash
# Dual WebAssembly bundle (dist/web/ with st/, mt/, vendor/mujoco/, mujoco-worker.js, index.html, coi-serviceworker.js)
bash tools/export_all.sh --target web

# Native desktop Vulkan builds (dist/linux/, dist/windows/, dist/macos/)
bash tools/export_all.sh --target linux
bash tools/export_all.sh --target desktop
bash tools/export_all.sh --target all
```

### 4. Run Automated Playwright WebAssembly Verification

Verifies three browser passes against `dist/web/` with zero console/page/HTTP/external errors:
1. **Plain HTTP + iPhone 15 Pro Max / iOS Safari UA:** direct `Web_ST` boot, zero reloads, mobile touch HUD active, lazy MuJoCo worker idle (`workerStarted === false`), non-blank WebGL 2 frames.
2. **Plain HTTP Desktop Chromium:** Cross-Origin Isolation Service Worker upgrade, `sessionStorage` 1-reload fallback guard, and hardened blocked-`sessionStorage` ST fallback.
3. **COOP/COEP Isolated Desktop Chromium:** `Web_MT` boot (`crossOriginIsolated === true`), lazy MuJoCo WASM worker idle at boot, default Tier-1 PBR (`tier1LoadedCount >= 12`) and live `tier0` <-> `tier1` toggle, client-side `window.__LIVING_SETTLEMENT_VOICE__` & Keyboard-Only boot defaults, STT/TTS toggle & simulated voice command -> silent Keyboard-Only fallback, camera toggle, extreme Grow Console heat-stress consequence, zero-lockout Bioprinting + Diaper Machine hazards, Kitchen cooking, Animal Pen fetch training, Jolt Sports Court ball kick, 220 kg Weightlifting overload & 6-pair plate sync, 3-day Florida tropical storm sequence (`storm_3d_fl`), lazy real `@mujoco/mujoco@4.1.0` WASM Web Worker nominal (`6 N`) + unsafe overload (`90 N` -> `mujoco_bioprint_crush` red hazard) + bench reset, robot dialogue & live fabrication telemetry, Build Mode placement, and backward-compatible `save/1` & `save/2` -> `save/3` migration + atomic `save/3` rollback.

```bash
node tools/verify_web.cjs --dist dist/web
```

Optional query-parameter overrides for local browser inspection: `?mode=st` forces Single-Threaded WASM-SIMD; `?mode=mt` requests Multi-Threaded WASM.

## Open-Source Credits & Acknowledgements

- **Godot Engine 4.7.2** (MIT License) — 3D engine, GDScript runtime, Vulkan Forward+ desktop backend, and WebGL 2.0 (`gl_compatibility`) web export pipeline.
- **Jolt Physics** (MIT License) — Built-in 3D rigid-body and character physics backend.
- **MuJoCo `4.1.0` & `@mujoco/mujoco` WASM** (Apache-2.0 License, Google DeepMind) — Soft-contact physics engine for the verified MJCF benches, Python verification/sidecar scripts, optional C++ GDExtension scaffold, and client-side WebAssembly Worker.
- **Blender `4.0.2`** (GPL License) — Headless procedural modeling, PBR material setup, vertex AO baking, and 3-tier LOD `.glb` export pipeline (`assets_pipeline/build_assets.py`).
- **Cross-Origin Isolation Service Worker** (MIT License, inspired by `coi-serviceworker`) — Enables `SharedArrayBuffer` on static hosts like GitHub Pages while preserving single-threaded fallback on iOS Safari.
- **Web Speech API (Browser Native)** — Optional, 100% client-side `SpeechRecognition` and `speechSynthesis` integration with zero external servers or API keys.
- **Companion `settlement-007` Hobby Repositories** — Read-only engineering data anchors and CAD references from `rural-florida-agriculture`, `follow-me-drone-agent`, `open-construction-equipment`, `habitat-resource-sandbox`, `regeneration-virtual-cell-lab`, `artificial-womb-sim`, and `diaper-changing-machine`.

## License

Released under the [MIT License](LICENSE).
