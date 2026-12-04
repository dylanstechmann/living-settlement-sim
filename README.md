# Living Settlement Sim

`living-settlement-sim` is a personal hobby and learning project exploring an open-source, Fable-II-inspired 3D interactive settlement, off-world ECLSS, and humanoid-robotics simulator built with **Godot 4.7.2**, **Jolt Physics**, **Blender 4.0.2** procedural PBR assets, and **MuJoCo 4.1.0** soft-contact focus benches.

It models a hidden underground Bell Labs-style research settlement connected to a surface parcel that can also operate across off-world habitat scenarios (`Earth FL`, `Lunar South Pole`, `Martian Lava Tube`, and `Orbital Spin-Ring`) -- combining walkable 1st/3rd-person exploration with per-biome gravity scaling, freeform runtime building and resizing, 7 seamless `1024x1024` WebP PBR surface texture sets (`21` mipmapped maps, `3.32 MiB`), 29 Tier-1 PBR `.glb` models (`5.26 MiB`, including 7 `fal.ai` Tripo H3.1 AI-ingested textured PBR hero meshes, 7 read-only sibling CAD imports, and 15 procedural Blender `4.0.2` equipment modules) with baked `COLOR_0` vertex AO and 3-tier LODs, coupled power/water/hydroponics/fabrication/ECLSS physics, bioprinting/regenerative/failover/care research benches, three verified MuJoCo `4.1.0` soft-contact manipulation benches running client-side in a lazy WebAssembly Worker, an underground galley, multi-day Earth and off-world weather sequences, surface animal/sports/gym stations, modular humanoid robots with Keyboard-Only-by-default text interaction plus a pluggable `STT -> LLM + Tools -> TTS` pipeline (Offline Deterministic, lazy self-hosted Browser WebGPU / Tool-Calling Worker, or desktop-only loopback LLM), and a closed-loop research economy working toward zero external cash burn.

**Play in Browser (GitHub Pages):** https://dylanstechmann.github.io/living-settlement-sim/

> **Project Framing & Provenance Notice**
> - This is a **personal hobby and learning project** developed with **AI-assisted coding and analysis**.
> - Engineering anchors are imported read-only from companion personal learning repositories in the `settlement-007` portfolio (`rural-florida-agriculture`, `follow-me-drone-agent`, `open-construction-equipment`, `habitat-resource-sandbox`, `regeneration-virtual-cell-lab`, `artificial-womb-sim`, and `diaper-changing-machine`) and tagged explicitly alongside open-reference engineering estimates and illustrative biology models in `project/data/catalog.json` and `project/data/soft-contact-benches.json`.
> - Automated agent-run simulations, verification harnesses, and synthetic models are distinct from work personally fabricated, measured, or physically reviewed by the repository owner. Nothing in this simulator constitutes real-world clinical, medical, pediatric, electrical, structural, orbital, life-support, or flight certification.

## Milestone 6 Highlights (7 Tripo H3.1 AI-Ingested Hero PBR `.glb` Assets)

- **7 AI-Ingested Textured Hero PBR `.glb` Assets (`fal.ai` `tripo3d/h3.1/image-to-3d` -> Headless Blender `4.0.2` Normalizer):**
  - Upgrades all `7` hero characters, companions, off-world power core, and surface foliage (`researcher_avatar`, `robot_atlas_01`, `robot_pocketpal_02`, `animal_rover_01`, `animal_clover_02`, `offworld_fission_pod`, `florida_pine_tree`) from parametric blockouts to full `512x512` PBR textured (Color + ORM + NormalGL) Tripo H3.1 meshes normalized via `tools/ingest_ai_glb.sh` (`source_provenance: "ai_ingested"`).
  - Keeps every hero `.glb` `<= 355 KiB` (`315.5-346.1 KiB` each) and the complete `29`-asset Tier-1 pack at **`5.26 MiB`** (`5,512,048` bytes `<= 5.50 MiB` budget) with Basis Universal embedded textures in Godot `.glb.import` caches (`~12.7 MiB` exported `.pck`).
  - Adds automatic UV Base Color emissive-slot extraction (`PBR_robot_visor_emissive` on `robot_atlas_01` / `robot_pocketpal_02`, `PBR_fission_beacon_emissive` on `offworld_fission_pod`) with material-delimited decimation and vertex-group protection across `LOD0_High`, `LOD1_Medium`, and `LOD2_Low` so live thermal visor glow, nominal/SCRAM reactor dome glow, flush chest status LEDs, uniform A-pose proportions (`2.15x` footprint clamp), and continuous pine trunks remain crisp across all quality tiers.

## Milestone 5 Highlights (1024px PBR Surface Textures, 29 Sculpted Tier-1 GLBs & Track B Host-GPU AI-3D Pipeline)

- **7 Seamless `1024x1024` WebP PBR Surface Texture Sets (`21` Mipmapped Maps, `3.32 MiB`):**
  - `assets_pipeline/build_pbr_textures.py` generates and verifies seamless `albedo`, OpenGL tangent-space `normal`, and calibrated grayscale `roughness` WebP textures under `project/assets/textures/` alongside `project/data/pbr-textures-manifest.json`.
  - Applied with world-space triplanar mapping across underground labs (`lab_concrete_floor`, `lab_wall_panel`, `atrium_ceiling_acoustic`) and all 4 playable biomes (`florida_grass_soil`, `lunar_regolith`, `mars_regolith`, `orbital_hull_deck`), giving `pbrTextureSetsApplied === 4` in Tier-1 PBR mode and cleanly stripping back to `0` in Tier-0 Blockout mode.
- **29 Tier-1 PBR `.glb` Assets (`5.26 MiB` total pack after Milestone 6 hero upgrades):**
  - Expands the Milestone 3 equipment library (`20` meshes) with `9` hero `.glb` models featuring 3-tier LODs (`LOD0_High`, `LOD1_Medium`, `LOD2_Low`) and baked `COLOR_0` vertex ambient occlusion: the **Researcher** avatar, **Atlas-01** and **PocketPal-02** humanoid robots, **Rover-01** border collie and **Clover-02** dwarf dairy goat, the **43 kWe Fission Reactor Pod**, **Pressurized Airlock Collar**, **Concealed Hatch House**, and perimeter **Florida Pines** (`tier1LoadedCount >= 30`, `71` active campus instances at boot).
  - Refines underground Bell Labs atrium lighting and preserves strict Jolt Physics collider invariance across Tier-1 PBR and Tier-0 Blockout toggles.
- **Track B Zero-Paid-Compute Host-GPU AI-3D Pipeline (`assets_pipeline/` & `tools/ingest_ai_glb.sh`):**
  - *Local Open-Weight Generator (`assets_pipeline/run_local_3d_gen.py`):* Host-GPU runner with zero paid API calls supporting **Tencent Hunyuan3D-2.1** (and Hunyuan3D-2 fallback), **Microsoft TRELLIS**, and **StableX Hi3DGen**, pre-configured with `8gb` / `12gb` / `16gb` / `24gb` VRAM profiles for local generation from concept prompts/images.
  - *Automated Headless Blender Drop-In Normalizer (`tools/ingest_ai_glb.sh` / `assets_pipeline/ingest_ai_glb.py`):* Strips stray cameras/lights, grounds meshes bottom-center to exact manifest metric dimensions, decimates into `LOD0_High` / `LOD1_Medium` / `LOD2_Low`, bakes `COLOR_0` vertex AO, caps embedded textures at `<= 512 px`, enforces `<= 450 KiB` GLB budgets, and updates only the ingested asset's manifest entries.
  - *Synthetic Round-Trip Test (`assets_pipeline/test_ingest_ai_glb.py`):* Exercises runner dry-runs, headless Blender raw-mesh synthesis, `tools/ingest_ai_glb.sh` normalization, binary GLB header/texture/LOD/AO checks, isolated manifest updates, and optional Godot `GLTFDocument` loading inside temporary directories without mutating committed assets.

## Milestone 4 Highlights (Off-World Biomes, Closed-Loop ECLSS & Pluggable Voice / LLM Pipeline)

- **4 Playable Biomes & Dynamic 3D Surface Rig (`BiomeConfig` & `WorldBuilder`):**
  - *Earth Underground Bell Labs (FL)* (`earth_underground_fl`, `9.81 m/s2` / `1.00g`, `101.3 kPa` open atmosphere) -- default boot scenario.
  - *Lunar South Pole Subsurface Crater* (`lunar_south_pole`, `1.62 m/s2` / `0.17g`, vacuum exterior, `200 K` thermal sink, `263.8 W/m2` passive radiator flux, `43 kWe` fission + `1,422.59 kWh` 24 h transient battery buffer anchored to `habitat-resource-sandbox` / `settlement-007`).
  - *Martian Subsurface Lava Tube* (`martian_lava_tube`, `3.72 m/s2` / `0.38g`, `0.65 kPa` CO2 exterior, `240 K` sink, `181.0 W/m2` radiator flux, `43 kWe` fission + `1,422.33 kWh` buffer, optional 72 h Martian dust storm sequence `mars_dust_72h`).
  - *Deep-Space Orbital Spin-Ring Habitat* (`orbital_spin_ring`, `6.38 m/s2` / `0.65g`, vacuum exterior, `50 K` deep-space sink, `340.6 W/m2` radiator flux, `43 kWe` fission + `1,422.59 kWh` buffer).
  - Switching biomes live updates `PlayerController` gravity scaling, procedural sky/fog/sunlight/terrain PBR materials, Earth foliage visibility, and reveals the 3D **Pressurized Surface Airlock Collar**, **43 kWe Surface Fission Reactor Pod**, perimeter beacon ring, and dynamically scaled **290 K Passive Radiator Wing Array** on off-world scenarios.
- **Closed-Loop Deep-Space ECLSS & Surface Fission Physics (`OffWorldEclssSim`):**
  - Models metabolic O2 closure stoichiometry `r_O2 = 1 / (2 - alpha)` up to the `83.1%` stoichiometric CO2 ceiling across four architectures: `OGA + Sabatier Baseline` (`50.0%`), `Sabatier + PPA` (up to `80.0%`), `Sabatier + CH4 Pyrolysis Mode A` (up to `83.1%` with solid carbon & cartridge mass accumulation), and `Standalone Bosch Mode B` (up to `83.1%` with solid carbon output).
  - Models `43 kWe` surface fission supply with SCRAM failover onto the habitat battery bus, `290 K` passive thermal radiator sizing against each biome's sink flux, CO2 scrubber power, and manual cabin vent valve with **zero artificial safety lockouts** -- undersizing radiators, opening the vent valve, starving scrubbers, or tripping SCRAM triggers realistic Settlement Hazards (`eclss_radiator_overheat`, `eclss_cabin_depressurization`, `eclss_co2_buildup`, `eclss_o2_depletion`, `eclss_fission_scram`).
- **Pluggable `STT -> LLM + Tools -> TTS` Robot Dialogue (`DialogueBridge` & `web/llm-worker.js`):**
  - Boots strictly in **Keyboard Only** + **Offline Deterministic** mode (`stt_enabled = false`, `tts_enabled = false`, `provider_mode = "offline_deterministic"`, `workerStarted = false`) with zero network calls and zero microphone prompts.
  - *Browser WebGPU / Tool-Calling AI (`browser_webgpu_llm`):* 100% self-hosted ES-module Web Worker (`web/llm-worker.js`) exposed via `window.__LIVING_SETTLEMENT_LLM__` in `web/index.html`. Spawns **strictly on demand** when the player routes a message in `browser_webgpu_llm` mode (`workerStarted === false` at boot), probes `navigator.gpu.requestAdapter()` truthfully (plus optional browser `LanguageModel` API detection), scores user intents into `DialogueRouter.VALID_TOOLS`, and grounds replies strictly in the live settlement telemetry snapshot with zero external requests.
  - *Local Loopback LLM (`local_loopback_llm` + `tools/local_llm_bridge.py`):* Desktop-only opt-in connector speaking OpenAI (`/v1/chat/completions`) and Ollama (`/api/chat`) JSON formats, strictly rejecting any non-loopback host outside `127.0.0.1`, `localhost`, or `[::1]`, with automatic fallback to deterministic offline routing on timeout or malformed output.
  - All robot tool side effects execute authoritatively in GDScript (`DialogueRouter.execute_tool()`) after strict schema validation (`DialogueRouter.validate_provider_intent()`).
- **Backward-Compatible Atomic Saves (`save/1`, `save/2`, & `save/3` -> `save/4`):** Exports `living-settlement-sim/save/4` JSON (persisting `biome_id`, `offworld_eclss`, and `voice_settings.llm_model`), cleanly migrates legacy `save/1`, `save/2`, and `save/3` payloads to safe Earth + Tier-1 + Keyboard-Only defaults, and validates every section (including strict loopback enforcement on `local_endpoint_url`) before committing so corrupt payloads roll back atomically.

## Milestone 3 Highlights (Tier-1 PBR `.glb` Assets & MuJoCo `4.1.0` Soft-Contact Benches)

- **Tier-1 PBR `.glb` Asset Library with Baked Vertex AO & 3-Tier LODs (`assets_pipeline/` & `AssetLibrary`):**
  - Headless **Blender 4.0.2** (`assets_pipeline/build_assets.py` / `tools/build_tier1_assets.sh`) procedurally authors metric-scaled PBR `.glb` meshes under `project/assets/tier1/` (now `29` assets total across Milestones 3 and 5, covering hydroponic racks, battery cabinets, solar arrays, water cisterns, R2 drone printers, workbenches, bioprinting/regen/womb/diaper/galley lab benches, modular humanoid robot components, sculpted Researcher/robot/animal characters, and surface/off-world hero modules) with metallic-roughness materials, baked `COLOR_0` vertex ambient occlusion, and 3 explicit LOD levels (`LOD0_High`, `LOD1_Medium`, `LOD2_Low`) driven by the Settings Quality Tier.
  - Jolt Physics collision shapes remain strictly invariant across Tier-1 PBR and Tier-0 procedural blockout modes, and players can live-toggle **Tier-1 PBR / Tier-0 Blockout** directly in Settings (`setVisualAssetTier`).
- **3 Verified MuJoCo `4.1.0` Soft-Contact Focus Benches (`soft_contact/` & `MuJoCoBridge`):**
  - *Bioprint Soft-Silicone Gripper Bench (`bioprint_gripper_bench`)* -- twin opposing soft-silicone gripper fingers grasping a `0.045 kg` compliant vascularized hydrogel construct (`12.0 N` rupture threshold -> `mujoco_bioprint_crush`).
  - *M01 Overhead Gantry Soft-Actuator Bench (`diaper_soft_actuator_bench`)* -- `600 x 400 x 360 mm` linear gantry (`360 mm` X travel anchored to `m01.json`) pressing a compliant silicone pad onto a `2.8 kg` soft anthropometric foam test phantom (`35.0 N` pinch threshold -> `mujoco_diaper_pinch`).
  - *R2 Drone Tag-Enclosure Assembly Fixture Bench (`drone_fixture_assembly_bench`)* -- 2-finger centering gripper and vertical seating press inserting the verified `0.01333 kg` (`13.33 g`, `91 x 51 x 16 mm`) PLA `tag_enclosure` into a machined alignment nest (`40.0 N` jam threshold -> `mujoco_fixture_jam`).
  - **Zero Artificial Safety Lockouts:** Operator force commands pass unclamped straight to MuJoCo `4.1.0` so unsafe commands produce realistic contact-force spikes and red Settlement Hazard alerts.
  - **Self-Hosted Lazy Browser WASM Worker + Desktop Backends:**
    - *Browser (GitHub Pages):* Uses pinned, SHA-256-verified Apache-2.0 `@mujoco/mujoco@4.1.0` WASM bundled locally under `dist/web/vendor/mujoco/` (zero external CDN calls) inside a dedicated ES-module Web Worker (`web/mujoco-worker.js`). The Worker starts **strictly on demand** when the player opens or steps the Soft-Contact Focus Bench (`window.__LIVING_SETTLEMENT_MUJOCO__.workerStarted === false` at boot).
    - *Calibrated Analytical Fallback:* `SoftContactSolverAdapter` provides an unconditionally stable Kelvin-Voigt soft-contact fallback calibrated directly to the MuJoCo `4.1.0` verification sweeps whenever WASM or a desktop sidecar is unavailable.
    - *Optional Desktop Backends:* Includes an opt-in loopback-only (`127.0.0.1` / `localhost` / `[::1]`) Python MuJoCo `4.1.0` HTTP JSON sidecar (`soft_contact/mujoco_sidecar.py`) and a native C++ `godot-cpp` + `libmujoco` GDExtension scaffold (`soft_contact/gdextension/`).

## Milestone 2 Highlights (Voice/Keyboard Controls, Research Labs, Weather & Surface Activities)

- **Keyboard-Only Default + Optional Client-Side Web Speech STT/TTS:** Robot Chat (`T`) and Settings boot strictly in **Keyboard Only** mode (`stt_enabled = false`, `tts_enabled = false`) with zero automatic microphone permission prompts and zero unsolicited speech. Both the Robot Chat drawer and Settings provide immediate toggles for **Keyboard Only**, **STT** (push-to-talk via browser `SpeechRecognition` / `webkitSpeechRecognition` in `web/index.html`, degrading cleanly to `"Browser STT unavailable - keyboard active"` when unsupported or denied), **TTS** (spoken robot replies via `window.speechSynthesis` on Web or `DisplayServer` TTS on native desktop, with `0.8x`-`1.5x` rate presets and **Stop Audio**), and pluggable dialogue provider selection.
- **Bioprinting, Regenerative Med, Artificial Womb Failover & Diaper Prototype Labs (`BioLabsSim`):** Four interactive benches inside the Bio Wing with zero artificial safety lockouts -- extreme player settings produce realistic hazards and recoverable faults:
  - *Bioprinting Workbench* -- nozzle pressure, printhead temperature, UV crosslink irradiance, sterile hood toggle, cell viability & sterility tracking.
  - *Regenerative Medicine / Virtual-Cell Bench* -- 10 cataloged open-reference adapters (`cellgemma`, `tahoe-x1`, `arc-state-st`, `bionemo-nim`, etc.), incubator temperature/CO2, reagent-backed assays, and contamination recovery.
  - *Artificial Womb Failover & Hysteresis Bench* -- explicitly non-clinical synthetic bus-availability & hysteresis model (no clinical claims).
  - *Diaper-Changing Machine Prototype Bench* -- open-reference `M01_gantry` / `M02_changepod` / `M03_robonanny` / `M09_neopod` concepts, actuator force, dryer temperature, sensor calibration, cartridge stock, and pinch-force / thermal jam faults.
- **Underground Galley / Kitchen (`KitchenSim`):** Cooks prepared meals from hydroponic harvests and pantry stock, tracks cold-chain refrigeration and warm-fridge spoilage hazards, and feeds crew nutrition, hydration, and stamina.
- **Multi-Day Florida & Off-World Weather Sequences (`WeatherEngine`):** Supports instant regimes (`Clear`, `Overcast`, `Convective Storm`, `Hurricane Squall`) and scripted sequences (**3d FL Storm** `storm_3d_fl`, **3d Heatwave** `heatwave_3d`, **72h Mars Dust Storm** `mars_dust_72h`, and **24h Lunar Eclipse** `lunar_eclipse_24h`) affecting solar PV output, storm rainwater makeup, animal shelter exposure, and surface VFX.
- **Surface Activities (`RecreationAndAnimalsSim` & `ActivityEntities3D`):**
  - *Animal Pen* -- sculpted 3D companions (`Rover-01` border collie & `Clover-02` dwarf dairy goat) supporting `sit`, `heel`, `fetch`, and `agility` drills, feeding, and severe-weather sheltering.
  - *Sports Court* -- Jolt Physics `RigidBody3D` soccer/tennis ball with court bounds & OOB recovery, player/robot rallies, and goal-mouth scoring.
  - *Weightlifting Rack* -- interactive 3D squat rack and barbell whose visible bumper-plate pairs scale dynamically with load (up to 6 pairs at 200+ kg), vertical lift animations, strength progression, and unclamped overload strain hazards.

## Dual MT/ST WebAssembly & Native Desktop Architecture

Static GitHub Pages hosting serves two WebGL 2.0 (`gl_compatibility`) Godot WebAssembly builds alongside the self-hosted `@mujoco/mujoco@4.1.0` WASM Worker and lazy WebGPU / tool-calling LLM Worker with zero backend server compute and zero third-party network calls:

- **Desktop Chrome / Edge / Firefox (`Web_MT`, Multi-Threaded WASM):** `web/index.html` registers a self-hosted Cross-Origin Isolation Service Worker (`web/coi-serviceworker.js`) once (protected by a `sessionStorage` 1-reload guard) so static hosting achieves `crossOriginIsolated === true` and runs multi-threaded Jolt Physics & navigation baking under `dist/web/mt/`.
- **iPhone 15 Pro Max / iOS & iPadOS Safari (`Web_ST`, Single-Threaded WASM-SIMD):** `web/index.html` detects iOS/iPadOS Safari (or `?mode=st`, or any browser where COI cannot activate) and boots `dist/web/st/` immediately with zero reload loops, synchronous navigation baking, and on-screen touch controls.
- **Lazy Soft-Contact Worker (`web/mujoco-worker.js` + `dist/web/vendor/mujoco/`):** Runs single-threaded Apache-2.0 `@mujoco/mujoco@4.1.0` WASM cleanly in both MT and ST browser contexts without adding boot latency or RAM overhead until the Soft-Contact Focus Bench is opened.
- **Lazy Browser WebGPU / Tool-Calling LLM Worker (`web/llm-worker.js`):** Pure self-hosted ES-module Web Worker spawned only when `browser_webgpu_llm` routes a dialogue request, keeping `window.__LIVING_SETTLEMENT_LLM__.workerStarted === false` at page boot.
- **Native Desktop Vulkan Forward+ (`Linux`, `Windows`, `macOS`):** Exported via `project/export_presets.cfg` and `tools/export_all.sh` using the pinned Godot 4.7.2-stable release (`project/tools.lock.json`).

## Repository Layout

- `project/` -- Godot 4.7.2 + Jolt Physics project (`project.godot`, `export_presets.cfg`, `tools.lock.json`, `assets/textures/`, `assets/tier1/`, `data/`, `sim_core/`, `scripts/`, `scenes/`, `tests/`).
- `project/sim_core/` -- Pure, render-free deterministic GDScript simulation modules tested headlessly without a GPU (`settlement_sim.gd`, `biome_config.gd`, `offworld_eclss_sim.gd`, `power_water_thermal_sim.gd`, `hydroponic_crop_sim.gd`, `drone_fab_sim.gd`, `bio_labs_sim.gd`, `kitchen_sim.gd`, `recreation_animals_sim.gd`, `soft_contact_solver_adapter.gd`, `weather_engine.gd`, `robot_fleet_sim.gd`, `dialogue_router.gd`, `research_economy_sim.gd`, `campus_layout_model.gd`, `hazard_engine.gd`, `sim_clock.gd`).
- `project/scripts/` -- Scene controllers and bridges (`main.gd`, `world_builder.gd`, `hud_controller.gd`, `player_controller.gd`, `dialogue_bridge.gd`, `voice_bridge.gd`, `mujoco_bridge.gd`, `asset_library.gd`, `activity_entities_3d.gd`, `consequence_vfx.gd`, `build_mode_controller.gd`, `chunked_nav_manager.gd`, `quality_manager.gd`, `robot_visual_3d.gd`).
- `project/data/` -- Synced simulation registries: `catalog.json` (`living-settlement-sim/catalog/1` with synced `settlement-007` off-world transient-bus & radiator anchors), `assets-manifest.json` (`living-settlement-sim/assets-manifest/1` referencing all 29 Tier-1 `.glb` models), `pbr-textures-manifest.json` (`living-settlement-sim/pbr-textures-manifest/1` referencing all 7 `1024x1024` WebP PBR texture sets / 21 maps), and `soft-contact-benches.json` (`living-settlement-sim/soft-contact-benches/1` verified by MuJoCo `4.1.0`).
- `assets_pipeline/` -- Headless Blender `4.0.2` generator (`build_assets.py`) producing the 29 Tier-1 PBR `.glb` models with baked `COLOR_0` vertex AO and 3-tier LODs, `1024x1024` WebP PBR surface texture builder (`build_pbr_textures.py`), and Track B host-GPU AI-3D pipeline (`run_local_3d_gen.py`, `ingest_ai_glb.py`, `test_ingest_ai_glb.py`).
- `soft_contact/` -- Self-contained MuJoCo `4.1.0` MJCF benches (`benches/`), automated audit & sweep verifier (`verify_mjcf.py`), optional loopback-only Python HTTP sidecar (`mujoco_sidecar.py`), and native C++ `libmujoco` GDExtension scaffold (`gdextension/`).
- `web/` -- Self-hosted dual MT/ST WebAssembly boot shell (`index.html`, exposing `window.__LIVING_SETTLEMENT_VOICE__`, lazy `window.__LIVING_SETTLEMENT_MUJOCO__`, and lazy `window.__LIVING_SETTLEMENT_LLM__`), Cross-Origin Isolation Service Worker (`coi-serviceworker.js`), ES-module MuJoCo Worker (`mujoco-worker.js`), and ES-module WebGPU/tool-calling LLM Worker (`llm-worker.js`).
- `tools/` -- Reproducible portfolio data sync (`sync_portfolio_data.py`), optional loopback-only desktop LLM bridge (`local_llm_bridge.py`), Tier-1 Blender asset builder (`build_tier1_assets.sh`), AI `.glb` drop-in normalizer (`ingest_ai_glb.sh`), SHA-256-verified Godot & `@mujoco/mujoco` installers (`install_godot.sh`, `install_mujoco_wasm.sh`), multi-target exporter (`export_all.sh`), and automated Playwright E2E verifier (`verify_web.cjs`).
- `.github/workflows/ci-and-pages.yml` -- Automated portfolio sync, MJCF, and PBR texture checks, 26 headless Godot test suites, dual WebAssembly + native desktop export pipeline, Playwright browser verification, and GitHub Pages deployment.
- `docs/superpowers/` -- Design specifications and Milestone 1-5 implementation plans.

## Controls

| Action | Keys | Purpose |
| --- | --- | --- |
| Move | `W` `A` `S` `D` / Arrow Keys | Walk / strafe (`1x` real-time even when sim time is paused or accelerated) |
| Sprint | `Shift` | Sprint |
| Jump / Mantle | `Space` | Jump (scaled by active biome gravity) and ledge mantle |
| Interact / Climb | `E` | Open room consoles (Grow, Bio Labs, Soft-Contact Bench, Biome & ECLSS, Kitchen, Workshop, Surface Activities), climb ladders, talk to robots |
| Toggle Camera | `V` | Switch 3rd-person over-the-shoulder and 1st-person view |
| Build Mode | `B` | Freeform place, move, rotate, and resize structures and equipment |
| Pause Sim | `P` | Toggle tactical simulation pause |
| Robot Chat | `T` | Open Robot Dialogue & Quick-Command Drawer (Keyboard-Only default + optional STT/TTS & LLM provider toggles) |

On touchscreens and iOS Safari, an adaptive on-screen D-pad, Climb, Jump, Interact, Camera, and Build Mode HUD activates automatically.

## Running Tests, Exports & Verification Locally

### 1. Install Pinned Godot 4.7.2-stable & `@mujoco/mujoco@4.1.0` WASM

Downloads and SHA-256 verifies the pinned Godot binary/templates and Apache-2.0 `@mujoco/mujoco@4.1.0` WebAssembly runtime listed in `project/tools.lock.json`:

```bash
bash tools/install_godot.sh
bash tools/install_mujoco_wasm.sh
```

### 2. Verify Synced Data, PBR Textures, MuJoCo MJCF Benches & Headless Test Suites

```bash
python3 -B tools/sync_portfolio_data.py --check --offline
uv run soft_contact/verify_mjcf.py --check
uv run assets_pipeline/build_pbr_textures.py --check
GODOT_BIN="$(bash tools/install_godot.sh --check)"
"$GODOT_BIN" --headless --path ./project --import --quit
"$GODOT_BIN" --headless --path ./project --script res://tests/run_tests.gd
```

The test runner discovers all **26** `project/tests/test_*.gd` suites (`11,927` assertions covering Milestone 1-2 physics/labs/voice/activities, Milestone 3 Tier-1 PBR `.glb` loading, baked vertex AO, 3-tier LODs, `SoftContactSolverAdapter` & `MuJoCoBridge`, Milestone 4 `BiomeConfig`, `OffWorldEclssSim`, 3D off-world surface rigs & gravity scaling, `DialogueBridge` pluggable WebGPU/loopback LLM pipeline, Off-World Biome & ECLSS HUD panel, backward-compatible `save/1`, `save/2`, & `save/3` -> `save/4`, Milestone 5 `1024x1024` WebP PBR surface textures and lighting polish, and Milestone 6 Tripo H3.1 AI-ingested hero PBR `.glb` assets, live emissive visor/beacon bindings, and 7 studio concept references), exits `0` when every assertion passes, and exits `1` on any failure.

To re-emit `project/data/catalog.json` and `project/data/assets-manifest.json` from a local sibling `portfolio-settlement-007-2026-12-02` bundle, rebuild the 29 Tier-1 `.glb` assets with Blender `4.0.2`, regenerate the 7 WebP PBR texture sets, or test the Track B local AI-3D pipeline:

```bash
python3 -B tools/sync_portfolio_data.py emit
bash tools/build_tier1_assets.sh
# Use --procedural-fallback on fresh clones where assets_pipeline/raw_textures/ is empty
uv run assets_pipeline/build_pbr_textures.py emit --procedural-fallback
uv run soft_contact/verify_mjcf.py emit

# Track B zero-paid-compute host-GPU AI-3D workflow & synthetic round-trip test
python3 -B assets_pipeline/run_local_3d_gen.py --dry-run
bash tools/ingest_ai_glb.sh --help
python3 -B assets_pipeline/test_ingest_ai_glb.py
```

Optional local desktop loopback bridges (strictly bound to `127.0.0.1` / `localhost` / `::1`):

```bash
# Optional MuJoCo 4.1.0 soft-contact desktop sidecar
uv run soft_contact/mujoco_sidecar.py --host 127.0.0.1 --port 8765

# Optional zero-dependency OpenAI/Ollama tool-calling local LLM bridge for desktop testing
python3 tools/local_llm_bridge.py --host 127.0.0.1 --port 11434
```

### 3. Export Dual WebAssembly & Native Desktop Builds

```bash
# Dual WebAssembly bundle (dist/web/ with st/, mt/, vendor/mujoco/, mujoco-worker.js, llm-worker.js, index.html, coi-serviceworker.js)
bash tools/export_all.sh --target web

# Native desktop Vulkan builds (dist/linux/, dist/windows/, dist/macos/)
bash tools/export_all.sh --target linux
bash tools/export_all.sh --target desktop
bash tools/export_all.sh --target all
```

### 4. Run Automated Playwright WebAssembly Verification

Verifies three browser passes against `dist/web/` with zero console/page/HTTP/external errors:
1. **Plain HTTP + iPhone 15 Pro Max / iOS Safari UA:** direct `Web_ST` boot, zero reloads, mobile touch HUD active, Earth default biome, `tier1LoadedCount >= 30` and `pbrTextureSetsApplied === 4`, lazy MuJoCo WASM worker & lazy LLM Web Worker both idle (`workerStarted === false`), non-blank WebGL 2 frames.
2. **Plain HTTP Desktop Chromium:** Cross-Origin Isolation Service Worker upgrade, `sessionStorage` 1-reload fallback guard, and hardened blocked-`sessionStorage` ST fallback.
3. **COOP/COEP Isolated Desktop Chromium:** `Web_MT` boot (`crossOriginIsolated === true`), both MuJoCo and LLM workers idle at boot, default Earth biome (`1.0g`), default Milestone 5 Tier-1 PBR (`tier1LoadedCount >= 30`, `pbrTextureSetsApplied === 4`) and live `tier0` (`0` / `0`) <-> `tier1` (`>= 30` / `4`) toggle, client-side `window.__LIVING_SETTLEMENT_VOICE__` & Keyboard-Only boot defaults, STT/TTS toggle & simulated voice command -> silent Keyboard-Only fallback, camera toggle, Grow Room sculpted `PocketPal-02` view & extreme Grow Console heat-stress consequence, zero-lockout Bioprinting + Diaper Machine hazards, Kitchen cooking, Animal Pen fetch training + outdoor Florida PBR yard & Hatch House visual captures, Jolt Sports Court ball kick, 220 kg Weightlifting overload & 6-pair plate sync, 3-day Florida tropical storm sequence (`storm_3d_fl`), lazy real `@mujoco/mujoco@4.1.0` WASM Web Worker nominal (`6 N`) + unsafe overload (`90 N` -> `mujoco_bioprint_crush` red hazard) + bench reset, lazy self-hosted `web/llm-worker.js` round-trip (`browser_webgpu_llm` routing `"Atlas, report O2 closure and fission reactor metrics"` -> `report_lab_metrics` / `eclss` with grounded telemetry and loopback enforcement), Off-World Biome switching (`lunar_south_pole` + `sabatier_plus_ppa` + undersized radiator red `eclss_radiator_overheat` + depressurization/repressurization, `martian_lava_tube` outdoor 3D surface rig, `FissionReactorPod`, `AirlockCollar`, PBR regolith & gravity scaling, `orbital_spin_ring`, clean return to `earth_underground_fl`), robot dialogue & live fabrication telemetry, Build Mode placement, and backward-compatible `save/1`, `save/2`, & `save/3` -> `save/4` migration + atomic `save/4` & smuggled-remote-URL rollback.

```bash
node tools/verify_web.cjs --dist dist/web
```

Optional query-parameter overrides for local browser inspection: `?mode=st` forces Single-Threaded WASM-SIMD; `?mode=mt` requests Multi-Threaded WASM.

## Open-Source Credits & Acknowledgements

- **Godot Engine 4.7.2** (MIT License) -- 3D engine, GDScript runtime, Vulkan Forward+ desktop backend, and WebGL 2.0 (`gl_compatibility`) web export pipeline.
- **Jolt Physics** (MIT License) -- Built-in 3D rigid-body and character physics backend.
- **MuJoCo `4.1.0` & `@mujoco/mujoco` WASM** (Apache-2.0 License, Google DeepMind) -- Soft-contact physics engine for the verified MJCF benches, Python verification/sidecar scripts, optional C++ GDExtension scaffold, and client-side WebAssembly Worker.
- **Blender `4.0.2`** (GPL License) -- Headless procedural modeling, PBR material setup, `COLOR_0` vertex AO baking, 3-tier LOD `.glb` export pipeline (`assets_pipeline/build_assets.py`), and Track B AI-3D drop-in normalizer (`assets_pipeline/ingest_ai_glb.py`).
- **Pillow & NumPy** (HPND / BSD Licenses) -- Seamless `1024x1024` WebP PBR albedo/normal/roughness map synthesis and verification (`assets_pipeline/build_pbr_textures.py`).
- **Tripo3D H3.1 via `fal.ai` (`tripo3d/h3.1/image-to-3d`)** -- Used in Milestone 6 to generate the 7 hero PBR `.glb` source meshes (`researcher_avatar`, `robot_atlas_01`, `robot_pocketpal_02`, `animal_rover_01`, `animal_clover_02`, `offworld_fission_pod`, `florida_pine_tree`) from the committed `1024x1024` studio concept images before headless Blender `4.0.2` normalization (`tools/ingest_ai_glb.sh`).
- **Open-Weight Host-GPU AI-3D Backends (Optional Track B)** -- Compatible with **Tencent Hunyuan3D-2.1 / Hunyuan3D-2**, **Microsoft TRELLIS**, and **StableX Hi3DGen** via `assets_pipeline/run_local_3d_gen.py` (user-installed locally on host GPU; not bundled in this repository).
- **Cross-Origin Isolation Service Worker** (MIT License, inspired by `coi-serviceworker`) -- Enables `SharedArrayBuffer` on static hosts like GitHub Pages while preserving single-threaded fallback on iOS Safari.
- **Web Speech API & WebGPU API (Browser Native)** -- Optional, 100% client-side `SpeechRecognition`, `speechSynthesis`, and `navigator.gpu` / ES-module Web Worker integration with zero external servers or API keys.
- **Companion `settlement-007` Hobby Repositories** -- Read-only engineering data anchors and CAD references from `rural-florida-agriculture`, `follow-me-drone-agent`, `open-construction-equipment`, `habitat-resource-sandbox`, `regeneration-virtual-cell-lab`, `artificial-womb-sim`, and `diaper-changing-machine`.

## License

Released under the [MIT License](LICENSE).
