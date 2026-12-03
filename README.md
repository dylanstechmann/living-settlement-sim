# Living Settlement Sim

`living-settlement-sim` is a personal hobby and learning project exploring an open-source, Fable-II-inspired 3D interactive settlement and humanoid-robotics simulator built with **Godot 4.7.2** and **Jolt Physics**.

It models a hidden underground Bell Labs–style research settlement connected to a concealed surface parcel—combining walkable 1st/3rd-person exploration, freeform runtime building and resizing, coupled power/water/hydroponics/fabrication physics, bioprinting/regenerative/failover/care research benches, an underground galley, multi-day Florida weather sequences, surface animal/sports/gym stations, modular humanoid robots with Keyboard-Only-by-default text interaction plus optional client-side Web Speech STT/TTS, and a closed-loop research economy working toward zero external cash burn.

**Play in Browser (GitHub Pages):** https://dylanstechmann.github.io/living-settlement-sim/

> **Project Framing & Provenance Notice**
> - This is a **personal hobby and learning project** developed with **AI-assisted coding and analysis**.
> - Engineering anchors are imported read-only from companion personal learning repositories in the `settlement-007` portfolio (`rural-florida-agriculture`, `follow-me-drone-agent`, `open-construction-equipment`, `habitat-resource-sandbox`, `regeneration-virtual-cell-lab`, `artificial-womb-sim`, and `diaper-changing-machine`) and tagged explicitly alongside open-reference engineering estimates and illustrative biology models in `project/data/catalog.json`.
> - Automated agent-run simulations, verification harnesses, and synthetic models are distinct from work personally fabricated, measured, or physically reviewed by the repository owner. Nothing in this simulator constitutes real-world clinical, medical, electrical, structural, or flight certification.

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
- **Backward-Compatible Atomic Saves (`save/1` -> `save/2`):** Exports `living-settlement-sim/save/2` JSON, cleanly migrates legacy Milestone 1 `living-settlement-sim/save/1` saves (defaulting voice settings to Keyboard-Only), and validates every section before mutating live state so corrupt payloads roll back atomically.

## Dual MT/ST WebAssembly & Native Desktop Architecture

Static GitHub Pages hosting serves two WebGL 2.0 (`gl_compatibility`) WebAssembly builds side by side with zero backend server compute and zero third-party network calls:

- **Desktop Chrome / Edge / Firefox (`Web_MT`, Multi-Threaded WASM):** `web/index.html` registers a self-hosted Cross-Origin Isolation Service Worker (`web/coi-serviceworker.js`) once (protected by a `sessionStorage` 1-reload guard) so static hosting achieves `crossOriginIsolated === true` and runs multi-threaded Jolt Physics & navigation baking under `dist/web/mt/`.
- **iPhone 15 Pro Max / iOS & iPadOS Safari (`Web_ST`, Single-Threaded WASM-SIMD):** `web/index.html` detects iOS/iPadOS Safari (or `?mode=st`, or any browser where COI cannot activate) and boots `dist/web/st/` immediately with zero reload loops, synchronous navigation baking, and on-screen touch controls.
- **Native Desktop Vulkan Forward+ (`Linux`, `Windows`, `macOS`):** Exported via `project/export_presets.cfg` and `tools/export_all.sh` using the pinned Godot 4.7.2-stable release (`project/tools.lock.json`).

## Repository Layout

- `project/` — Godot 4.7.2 + Jolt Physics project (`project.godot`, `export_presets.cfg`, `tools.lock.json`, `data/`, `sim_core/`, `scripts/`, `scenes/`, `tests/`).
- `project/sim_core/` — Pure, render-free deterministic GDScript simulation modules tested headlessly without a GPU (`settlement_sim.gd`, `power_water_thermal_sim.gd`, `hydroponic_crop_sim.gd`, `drone_fab_sim.gd`, `bio_labs_sim.gd`, `kitchen_sim.gd`, `recreation_animals_sim.gd`, `weather_engine.gd`, `robot_fleet_sim.gd`, `dialogue_router.gd`, `research_economy_sim.gd`, `campus_layout_model.gd`, `hazard_engine.gd`, `sim_clock.gd`).
- `project/data/catalog.json` — Hybrid anchored simulation catalog (`living-settlement-sim/catalog/1`) carrying verified `settlement-007` constants alongside transparently tagged open-reference estimates and illustrative biology tables.
- `project/data/assets-manifest.json` — Tier-0 metric procedural geometry registry (`living-settlement-sim/assets-manifest/1`) prepared for drop-in Blender/OpenSCAD `.glb` PBR replacements.
- `web/` — Self-hosted dual MT/ST WebAssembly boot shell (`index.html`, including the client-side `window.__LIVING_SETTLEMENT_VOICE__` Web Speech bridge) and Cross-Origin Isolation Service Worker (`coi-serviceworker.js`).
- `tools/` — Reproducible portfolio data sync (`sync_portfolio_data.py`), SHA-256-verified Godot installer (`install_godot.sh`), multi-target exporter (`export_all.sh`), and automated Playwright E2E verifier (`verify_web.cjs`).
- `.github/workflows/ci-and-pages.yml` — Automated headless test suite, dual WebAssembly + native desktop export pipeline, Playwright browser verification, and GitHub Pages deployment.
- `docs/superpowers/` — Design specifications and Milestone 1–2 implementation plans.

## Controls

| Action | Keys | Purpose |
| --- | --- | --- |
| Move | `W` `A` `S` `D` / Arrow Keys | Walk / strafe (`1x` real-time even when sim time is paused or accelerated) |
| Sprint | `Shift` | Sprint |
| Jump / Mantle | `Space` | Jump and ledge mantle |
| Interact / Climb | `E` | Open room consoles (Grow, Bio Labs, Kitchen, Workshop, Surface Activities), climb ladders, talk to robots |
| Toggle Camera | `V` | Switch 3rd-person over-the-shoulder and 1st-person view |
| Build Mode | `B` | Freeform place, move, rotate, and resize structures and equipment |
| Pause Sim | `P` | Toggle tactical simulation pause |
| Robot Chat | `T` | Open Robot Dialogue & Quick-Command Drawer (Keyboard-Only default + optional STT/TTS toggles) |

On touchscreens and iOS Safari, an adaptive on-screen D-pad, Climb, Jump, Interact, Camera, and Build Mode HUD activates automatically.

## Running Tests, Exports & Verification Locally

### 1. Install Pinned Godot 4.7.2-stable Binary & Templates

Downloads and SHA-256 verifies the pinned Linux binary and Web (ST + MT) + Desktop export templates listed in `project/tools.lock.json`:

```bash
bash tools/install_godot.sh
```

### 2. Verify Synced Portfolio Data & Run Headless Test Suites

```bash
python3 -B tools/sync_portfolio_data.py --check
GODOT_BIN="$(bash tools/install_godot.sh --check)"
"$GODOT_BIN" --headless --path ./project --import --quit
"$GODOT_BIN" --headless --path ./project --script res://tests/run_tests.gd
```

The test runner discovers all **15** `project/tests/test_*.gd` suites (covering Milestone 1 core physics/robots/UI/saves plus Milestone 2 weather sequences, Bio/Care labs, Kitchen, Recreation/Animals, VoiceBridge/M2 dialogue, 3D activity entities, M2 HUD/JS bridge, and backward-compatible `save/1` -> `save/2`), exits `0` when every assertion passes, and exits `1` on any failure.

To re-emit `project/data/catalog.json` and `project/data/assets-manifest.json` from a local sibling `portfolio-settlement-007-2026-12-02` bundle:

```bash
python3 -B tools/sync_portfolio_data.py emit
```

### 3. Export Dual WebAssembly & Native Desktop Builds

```bash
# Dual WebAssembly bundle (dist/web/ with st/, mt/, index.html, coi-serviceworker.js)
bash tools/export_all.sh --target web

# Native desktop Vulkan builds (dist/linux/, dist/windows/, dist/macos/)
bash tools/export_all.sh --target linux
bash tools/export_all.sh --target desktop
bash tools/export_all.sh --target all
```

### 4. Run Automated Playwright WebAssembly Verification

Verifies three browser passes against `dist/web/` with zero console/page/HTTP/external errors:
1. **Plain HTTP + iPhone 15 Pro Max / iOS Safari UA:** direct `Web_ST` boot, zero reloads, mobile touch HUD active, non-blank WebGL 2 frames.
2. **Plain HTTP Desktop Chromium:** Cross-Origin Isolation Service Worker upgrade, `sessionStorage` 1-reload fallback guard, and hardened blocked-`sessionStorage` ST fallback.
3. **COOP/COEP Isolated Desktop Chromium:** `Web_MT` boot (`crossOriginIsolated === true`), client-side `window.__LIVING_SETTLEMENT_VOICE__` & Keyboard-Only boot defaults, STT/TTS toggle & simulated voice command -> silent Keyboard-Only fallback, camera toggle, extreme Grow Console heat-stress consequence, zero-lockout Bioprinting + Diaper Machine hazards, Kitchen cooking, Animal Pen fetch training, Jolt Sports Court ball kick, 220 kg Weightlifting overload & 6-pair plate sync, 3-day Florida tropical storm sequence (`storm_3d_fl`), robot dialogue & live fabrication telemetry, Build Mode placement, and backward-compatible `save/1` migration + atomic `save/2` rollback.

```bash
node tools/verify_web.cjs --dist dist/web
```

Optional query-parameter overrides for local browser inspection: `?mode=st` forces Single-Threaded WASM-SIMD; `?mode=mt` requests Multi-Threaded WASM.

## Open-Source Credits & Acknowledgements

- **Godot Engine 4.7.2** (MIT License) — 3D engine, GDScript runtime, Vulkan Forward+ desktop backend, and WebGL 2.0 (`gl_compatibility`) web export pipeline.
- **Jolt Physics** (MIT License) — Built-in 3D rigid-body and character physics backend.
- **Cross-Origin Isolation Service Worker** (MIT License, inspired by `coi-serviceworker`) — Enables `SharedArrayBuffer` on static hosts like GitHub Pages while preserving single-threaded fallback on iOS Safari.
- **Web Speech API (Browser Native)** — Optional, 100% client-side `SpeechRecognition` and `speechSynthesis` integration with zero external servers or API keys.
- **Companion `settlement-007` Hobby Repositories** — Read-only engineering data anchors from `rural-florida-agriculture`, `follow-me-drone-agent`, `open-construction-equipment`, `habitat-resource-sandbox`, `regeneration-virtual-cell-lab`, `artificial-womb-sim`, and `diaper-changing-machine`.
- **Planned Open-Source Integrations (Milestones 3–4)** — Blender (GPL) & OpenSCAD (GPL) `.glb` asset pipelines and MuJoCo (Apache-2.0) soft-contact benches.

## License

Released under the [MIT License](LICENSE).
