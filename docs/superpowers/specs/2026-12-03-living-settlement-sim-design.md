# Design Document — `living-settlement-sim`

**Date:** 2026-12-03  
**Repository:** `dylanstechmann/living-settlement-sim` *(new dedicated public open-source repository, MIT licensed; static browser build published via GitHub Pages and linked from `dylanstechmann` GitHub bio)*  
**Framing:** Personal hobby and learning project (AI-assisted, 100% open-source, practical engineering & research simulation in the interest of human progress).  
**Selected Stack:** **Approach A** — Godot 4.7.2+ with **Jolt Physics** (single codebase targeting full desktop/console-grade gameplay in **both** 100% client-side dual Multi-Threaded / Single-Threaded WebAssembly in the browser AND native desktop Vulkan Forward+, ready to adopt upstream Godot WebGPU when merged) + pluggable **MuJoCo** soft-contact solver (`@mujoco/mujoco` WASM Web Worker in browser; native `libmujoco` GDExtension on desktop) + **Blender / OpenSCAD `.glb`** PBR asset pipeline.

---

## 1. Intent & Why

`living-settlement-sim` is an open-source, Fable-II-inspired 3D interactive settlement and humanoid-robotics simulator built around a **hidden underground Bell Labs–style research settlement** connected to a **concealed surface parcel**.

The overarching arc is **practical engineering, research toward eternal youth, and closing the loop so the settlement eventually needs zero outside money**:
- Early on, the settlement still depends on outside cash for unavoidable external inputs: **satellite internet uplink**, **hard-to-synthesize biological & nutritional compounds** (vitamins, supplements, research peptides, specialty reagents), and **raw hardware/electronics** you cannot yet fabricate on-site.
- To pay for those without turning the game into an arcade tycoon or wave-shooter, the player works like a real bootstrapping R&D lab: **completing remote freelance engineering/computational tasks over the satellite internet terminal** inside the underground lab, OR **sneaking up to the surface to take local off-site gig work** to afford more materials and equipment.
- As you expand the underground campus, build out hydroponic grow rooms, improve drone and parts fabrication, upgrade humanoid robots, and advance regenerative-medicine / bioprinting / bio-lab research milestones, your recurring external cash burn drops steadily toward true closed-loop self-sufficiency.

The player physically **walks, sprints, jumps, climbs ladders/scaffolding/ledges, and explores in 1st-person or 3rd-person view**—stepping inside working rooms, adjusting real controls, placing/moving/resizing structures and equipment at runtime, and talking to roaming humanoid robots (via text first, architected cleanly for `STT → LLM + tools → TTS` and speech-to-speech later). **Hazard warning signs and alarms inform the player honestly without prohibiting actions:** you are always free to override safeties and watch the real simulated physical, biological, and financial consequences unfold.

---

## 2. Goals, Non-Goals & Anti-Goals

### Goals
1. **Desktop/Console-Grade Fable-II Experience Running 100% Client-Side in Browser & Native Desktop:**
   - One Godot 4 + Jolt codebase delivers full gameplay in the user's browser (zero GitHub server compute; dual MT/ST WebAssembly auto-loader) AND as native desktop binaries (Linux/Windows/macOS Vulkan Forward+).
   - Smooth 1st-person and 3rd-person over-the-shoulder mouse/keyboard controls (plus auto-enabled mobile touch controls on iPhone 15 Pro Max / tablets), jumping, climbing ladders/scaffolding, ledge mantling onto roofs/catwalks, and seamless walkable underground & surface interiors (`1 unit = 1 meter`).
2. **Hidden Underground Bell Labs Complex + Concealed Surface Parcel:**
   - **Subsurface Campus (Multi-Level Underground Facility):** Central atrium with stairs, catwalks, and climbable maintenance ladders linking the **Hydroponic Grow Rooms**, **Robot Workshop & Charging Bay**, **Drone Fabrication Lab**, **Bio / Regenerative Medicine / Bioprinting / Artificial Womb / Diaper-Machine Research Wing**, **Kitchen & Living Quarters**, **Satellite Comms & Freelance Desk**, **Subsurface Utility Core** (battery bank, cistern, HVAC/scrubbers), and **Expandable Underground Excavation Bays**.
   - **Concealed Surface Access & Exterior Parcel:** Climbable access shaft/ladder/freight lift to daylight—discreet solar array, camouflaged satellite dish, backup generator, rainwater catchment, weather station, climbable utility sheds/rooftops, drone flight test pad, animal training pen, soccer/tennis court, weightlifting rack, and the **Off-Site Gig Access Gate** for sneaking out to earn cash.
3. **Freeform Runtime Building, Placement & Resizing (Engineered for Weak Devices):**
   - Players can place, move, expand, and resize buildings, underground room partitions, grow racks, battery banks, solar arrays, and lab benches at runtime—backed by **chunked asynchronous `NavigationRegion3D` rebaking** (only the edited 16 m × 16 m chunk rebakes) and **per-module baked Ambient Occlusion (AO)** embedded directly inside each modular mesh so movable structures look rich even on low-end GPUs and iPhone Safari without static-world lightmap breakage.
4. **Closed-Loop Research Economy & Hybrid Anchored Physics:**
   - Imports verified `settlement-007` physics anchors (storm battery `C_min = 135.42 kWh`, 25 kW generator fuel, water cistern drawdown, drone R2 filament/SPC, O₂/energy/thermal balances) paired with clearly provenance-tagged open-reference engineering tables (`data/catalog.json`) for USD prices, modular robot part mass/power/speed/cost, crop growth/wilting/burn/mold curves, and synthesis/research milestones.
   - Cash-constrained research economy: live USD balance, recurring satellite internet bill, hard-to-synthesize consumables (vitamins, supplements, peptides, reagents) with real procurement lead times (including storm delivery delays), funded by **satellite freelance tasks** and **sneaking to the surface for gig work**, trending toward zero cash burn as closed-loop research and fabrication mature.
5. **Autonomous Humanoid Robots You Talk To, Lead, Modify & Task:**
   - Roaming robots navigate underground corridors, ramps, and surface paths; answer text questions about live simulation state (e.g., drone print percentage, battery SOC, active room task); obey `"Follow me"` to walk with the player to the **Robot Workshop & Charging Bay**; recharge from the settlement electrical bus; accept **modular part swaps** (arms, grippers, battery packs, sensor heads, tools—updating live mass, power draw, USD cost, speed, and unlocked capabilities); and execute assigned jobs across the entire settlement (`grow_room_tending`, `cleaning`, `drone_fabrication`, `kitchen_prep`, `bioprinting_assist`, `regen_lab_assist`, `maintenance`, `animal_training`, `sports_soccer_tennis`, `weightlifting`).
6. **Progressive Visual Pipeline (Barebones Geometry → Photoreal Blender/OpenSCAD PBR):**
   - Starts with clean, dimensionally accurate geometric shapes tagged with real material/mass/price metadata, and upgrades drop-in room-by-room via headless Blender `bpy` PBR `.glb` meshes and OpenSCAD-exported parts from sibling repos (`diaper-changing-machines`, `open-construction-equipment`, `follow-me-drone-agent`, `machine-cad-agent`, `bioprinting-workbench`).
7. **Pluggable MuJoCo Soft-Contact Benches & Future Voice AI:**
   - Clean async `SoftContactSolverAdapter` seam for dense contact manipulation benches (`@mujoco/mujoco` WASM Web Worker in browser; native `libmujoco` GDExtension on desktop) and clean `DialogueProvider` seam for future `STT → LLM + tools → TTS` / speech-to-speech.

### Non-Goals
- **No cloud servers, accounts, or GitHub backend compute:** 100% local client-side browser + native desktop execution using open-source software only.
- **No tycoon/arcade-wave focus in initial milestones:** Optional tycoon or survival-wave modes may be explored later, never at the expense of Bell-Labs-style research and engineering realism.
- **No day-one photorealism or full-town monolithic MuJoCo:** Progressive asset replacement and focused soft-contact benches keep every milestone playable across weak laptops, iPhone 15 Pro Max, and gaming laptops.
- **No edits to frozen `settlement-001..007` sibling repositories:** All cross-repo inputs enter read-only via reproducible sync scripts.
- **No real-world medical, clinical, flight, or structural sign-off claims:** Honest in-world hazard signage and provenance labels distinguish simulated engineering from physical certification.

### Anti-Goals
- **Browser treated as a watered-down viewer:** Full walking, jumping, climbing, building/resizing, robot dialogue, workshop part swapping, and consequence physics must run smoothly client-side in the browser.
- **Hard-blocking unsafe player choices:** Never silently clamp dangerous grow-room, electrical, chemical, or robot actions—display clear warnings and simulate the real failure consequences (wilting, nutrient burn, breaker trips, battery cutoff, thermal alarms, robot overheat/stall, missed deliveries, budget shortfalls).
- **Safari / weak-device crashes or unplayable stutter:** Never ship unguarded `SharedArrayBuffer`, full-map synchronous navmesh stalls, or > 512 MB RAM budgets on Low/Medium tiers.
- **Cosmetic dials or canned chat:** Every console setting, part swap, freelance job, and robot order must mutate and read the single authoritative `sim_core` state.

---

## 3. Constraints & Browser / Hardware Architecture

- **100% Open-Source Toolchain:** Godot 4.7.2+ (MIT), Jolt Physics (MIT), GDScript, Blender 4+ (headless `.glb`/AO/LOD pipeline), OpenSCAD (parametric mechanical imports), MuJoCo (`@mujoco/mujoco` Apache-2.0 WASM + `libmujoco` C++ GDExtension), `coi-serviceworker` (MIT).
- **WebGL 2 Today, WebGPU-Ready Tomorrow:**
  - Official Godot 4.7 web exports use `gl_compatibility` (WebGL 2.0); native desktop builds use Vulkan Forward+ (with Compatibility fallback).
  - All materials use Godot `StandardMaterial3D` and portable Godot shaders (zero raw WebGL-only hacks) so upgrading to Godot's official WebGPU backend when merged requires no rewrite.
- **Dual Multi-Threaded / Single-Threaded Static Web Boot (`web/index.html`):**
  - Static GitHub Pages hosting (`https://dylanstechmann.github.io/living-settlement-sim/`).
  - Desktop Chrome/Edge/Firefox load `coi-serviceworker` → `window.crossOriginIsolated == true` → boot **Multi-Threaded Jolt WASM** (`variant/thread_support=true`) across multiple CPU cores.
  - **iPhone 15 Pro Max (iOS Safari)** and non-isolated browsers skip the reload loop cleanly and boot **Single-Threaded WASM-SIMD Jolt** (`variant/thread_support=false`) within a strict `< 512 MB` Low/Medium RAM budget.
- **Scalable Graphics Tiers (`Low` / `Medium` / `High`, Auto-Detected + User Override):**
  - **Low (Older Laptop / Weak Mobile):** Per-module baked AO + hemispheric ambient + key directional light (no costly dynamic shadow cascades), `MultiMesh` instancing, aggressive LOD distances, minimal weather particles.
  - **Medium (iPhone 15 Pro Max / Midrange Laptop):** Per-module baked AO + crisp 2K directional/room shadows, PBR roughness/metallic maps, smooth 60 fps target.
  - **High (Gaming Laptop / Native Desktop):** Full Vulkan Forward+ (desktop) or high-res shadows/MSAA/SSR/rich storm rain & fog (browser MT), higher LOD budgets and physics substeps.

---

## 4. Approaches Considered & Selected

| Approach | Trade-Offs | Decision |
| --- | --- | --- |
| **A. Godot 4 + Jolt Single Codebase (Native Vulkan Desktop + Dual MT/ST WebAssembly) + Pluggable MuJoCo + Blender/OpenSCAD `.glb`** | *Pros:* Authentic Fable-II 3D game engine (`CharacterBody3D`, climbing, `NavigationServer3D`, built-in editor, Vulkan desktop today, dual MT/ST WASM in browser, inherits Godot WebGPU later). *Cons:* Larger cached initial web download (~20–35 MB); browser stays WebGL 2 until upstream Godot WebGPU lands. | **Selected** |
| **B. Three.js (`WebGPURenderer`) + Rapier3D WASM + MuJoCo WASM + Tauri Desktop** | *Pros:* WebGPU in browser today (~3–6 MB download), native HTML UI. *Cons:* No integrated 3D game editor; climbing/camera/navmesh built from scratch; desktop limited to webview graphics. | Not selected |
| **C. Shared WASM Sim Core + Dual Frontends (Three.js Web + Native Godot Desktop)** | *Pros:* Per-platform tuning. *Cons:* Doubles 3D scene, controller, and art maintenance work. | Rejected |

---

## 5. Core System Architecture

### 5.1 Repository Layout (`dylanstechmann/living-settlement-sim`)
- `project/` — Godot 4.7.2 project (`project.godot`, `export_presets.cfg`, `scenes/`, `scripts/`, `assets/`, `data/`).
- `sim_core/` — Pure deterministic GDScript simulation engine (authoritative world state, zero rendering dependency, headlessly unit-tested in CI):
  - `PowerWaterThermalSim` (solar × weather, battery SOC & over-discharge/breaker faults, 25 kW generator fuel burn, cisterns, subsurface HVAC/ventilation/thermal load).
  - `HydroponicCropSim` (PPFD, temp, RH, VPD, irrigation, Salt A/B EC, crop growth, wilting/scorch/burn/mold consequences, harvest yield → Kitchen).
  - `ResearchEconomySim` (USD cash balance, satellite internet bill, hard-to-synthesize consumables [vitamins, supplements, peptides, specialty reagents], external order queue with storm delivery delays, satellite freelance task board, surface off-site gig runs with time/visibility trade-offs, and **Closed-Loop Research Progress** tracking eternal-youth & synthesis milestones that permanently reduce external cash dependence).
  - `CampusLayoutModel` (freeform & grid-snapped placement/move/resize state for structures, room partitions, grow racks, utility hardware, and lab equipment; serializes cleanly to JSON saves and emits chunk-dirty signals to `NavigationRegion3D`).
  - `RobotFleetSim` (authoritative waypoint/task graph, battery/motor-temp/wear physics, modular parts inventory, task execution across all settlement zones).
  - `DialogueRouter` (pluggable `DialogueProvider` transport + strictly typed `RobotToolRouter` actions).
  - `HazardConsequenceEngine` (tracks active warnings/alarms, damage/repair states, and physical consequences with zero artificial input lockouts).
- `assets_pipeline/` — Headless Blender `bpy` scripts & OpenSCAD importers generating `.glb` assets with **per-module baked AO**, 3-tier LODs, and `data/assets-manifest.json`.
- `soft_contact/` — MuJoCo MJCF benches + async `SoftContactSolverAdapter` (`@mujoco/mujoco` WASM Web Worker in browser; C++ `libmujoco` GDExtension on desktop).
- `web/` — Dual MT/ST static boot page (`index.html`, `coi-serviceworker.js`, iOS Safari auto-ST detection, touch HUD).
- `tools/` — `sync_portfolio_data.py` (read-only import of verified `settlement-007` anchors), `export_all.sh` (MT Web, ST Web, Linux/Windows/macOS desktop), `verify_web.cjs` (Playwright Chromium verification).
- `tests/` — Headless GDScript simulation & invariant test suite.

### 5.2 Player Controller, Camera & Freeform Build/Resize Mode
- **Explore Mode (Default):**
  - `V` toggles **3rd-Person** (Fable-II over-the-shoulder `SpringArm3D` with wall collision pull-in) and **1st-Person** (eye-height `1.68 m`).
  - `WASD` walk, `Shift` sprint, `Space` jump (with coyote time + jump buffer), `E` contextual interact / climb ladders & scaffolding / open hatches / talk to robots; automatic chest+head raycast **ledge mantling** onto rooftops, catwalks, and upper mezzanines.
  - Player movement ALWAYS remains smooth **`1x` real-time** even when simulation time is paused or accelerated (`10x–300x`).
- **Build / Rearrange Mode (`B` key):**
  - Place, move, rotate, remove, or resize modular structures, lab benches, grow racks, solar panels, battery cabinets, and underground partitions right in 3D space (toggleable grid snap + freeform mode), showing live **USD CapEx cost**, **mass/power footprint**, and **clearance warnings** (never hard-blocking unsafe cramped placements—only warning about thermal/clearance/navigation consequences!).
  - Confirming a placement marks only the affected **16 m × 16 m chunk** dirty and triggers an asynchronous `NavigationRegion3D` rebake so robots immediately route around the new layout without freezing the frame.

### 5.3 Underground Bell Labs + Surface Parcel & Closed-Loop Progression
- **Subsurface Complex (Hidden Underground):**
  - **Hydroponic Grow Rooms:** Walkable aisles, interactive Wall Console (PPFD, photoperiod, temp, RH/dehumidifier, irrigation, Salt A/B dosing, CO₂, breaker override). Poor settings visibly wilt/brown plants, trigger fog/mold alerts, blow breakers, or drain battery/cistern reserves.
  - **Robot Workshop & Charging Bay:** Docking pads, live high-current chargers drawn from the settlement bus, Modular Parts Rack, and Configuration Terminal.
  - **Drone Fabrication Lab:** Live 3D printers linked to `follow-me-drone-agent` R2/R3 enclosure & thrust-stand jobs, filament spool consumption, SPC pass/reject diagnostics.
  - **Bio / Regenerative Medicine / Bioprinting / Artificial Womb / Diaper-Machine Wing:** Distinct walkable underground research rooms with live power/thermal/sterility/reagent gauges, hazard signage, and research milestones (integrating `regen-workbench` virtual-cell/longevity workflows, `bioprinting-workbench`, `artificial-womb-models`, and `diaper-changing-machines` concepts).
  - **Satellite Comms & Freelance Terminal + Surface Gig Hatch:**
    - **Satellite Terminal:** Shows monthly uplink bill, active remote freelance engineering/software/bio-data contracts (completable in-game via interactive engineering/diagnostic micro-tasks or time-budgeted work sessions) to earn USD, plus the **Supply Order Desk** for hard-to-synthesize inputs (vitamins, supplements, peptides, reagents, robot parts, filament) with real lead times and weather-delay risk.
    - **Concealed Surface Hatch:** Climb up to the camouflaged outdoor parcel (solar array, generator, cistern, weather mast, drone pad, climbable sheds, animal pen, soccer/tennis court, weightlifting rack) and the **Off-Site Gig Gate** where the player can sneak out for local gig work (advancing sim time, earning cash, and tracking stealth/visibility awareness).
  - **Closed-Loop Self-Sufficiency Tracker:** Live HUD/terminal readout showing **% Closed-Loop Autonomy** (energy, water, calories, structural spares, biological/supplement synthesis) and **Net Monthly Cash Burn**—visualizing progress toward the Bell Labs goal of sustainable eternal-youth research without external money dependency.

### 5.4 Time Control & Authoritative Robot Simulation
- **Time Controls:** `Pause` (tactical pause while you can still walk/inspect), continuous `1x / 10x / 60x / 300x`, PLUS discrete event-interruptible fast-forward jumps (`+6h`, `+24h`, `"Skip to Next Storm / Delivery / Harvest / Alarm"`).
- **Authoritative `RobotFleetSim`:** `sim_core` owns each robot's authoritative zone, waypoint progress, battery Wh, motor temperature, wear, installed parts, and task queue.
  - At `1x–10x`, Godot's `NavigationAgent3D` steers robots smoothly through hallways, ramps, and doorways in real time (and `"Follow me"` automatically clamps sim speed to `1x` so the robot walks faithfully beside you to the Workshop!).
  - Above `10x` or during discrete `+6h/+24h` jumps, `sim_core` advances travel/tasks deterministically on the campus waypoint graph and reconciles/repositions the 3D robot models cleanly upon resuming real time.

### 5.5 Robot Dialogue, Modular Parts & Future Voice Plug-In
- **Typed Tool Contract (`RobotToolRouter`):** `get_status`, `follow_player`, `stay_here`, `dock_at_workshop`, `recharge`, `swap_part`, `assign_task`, `clean_area`, `set_priority`, `report_lab_metrics`.
- **Milestone 1 Text Interface:** Walk up + press `E` to open the Robot Chat & Quick-Command Drawer (free-text input + one-click chips for common commands; deterministic intent parser reading live `sim_core` state—never canned fake answers!).
- **Milestone 4 Voice/LLM Drop-In:** Implement new `DialogueProvider` backends (`WebGPU Whisper + local LLM + TTS` in browser; `localhost WebSocket` to local Whisper/Ollama/Piper or speech-to-speech on desktop) emitting the exact same typed tool calls.

### 5.6 Pluggable MuJoCo Soft-Contact Benches (Milestone 3)
- `SoftContactSolverAdapter` runs isolated asynchronous focus benches (robot gripper picking labware/bioprint constructs, diaper-machine soft-contact actuators, precision mechanical assembly): Godot sends high-level targets → MuJoCo steps MJCF → streams `qpos` and contact forces back at 60 Hz while Jolt continues handling town walking, climbing, and sports cleanly.
- **Browser runtime:** `@mujoco/mujoco` Apache-2.0 WASM inside a dedicated Web Worker (zero-copy typed-array state buffer bridged to Godot).
- **Desktop runtime:** Compiled C++ GDExtension wrapping `libmujoco` for self-contained desktop binaries (with an optional local Python sidecar hook for rapid MJCF prototyping).

### 5.7 Data Provenance Model (`data/catalog.json` — Hybrid Anchored)
Every catalog entry carries an explicit `provenance` tag (`verified_settlement_007`, `open_reference_estimate`, or `illustrative_biology_model`) and `unit_cost_usd`, `mass_kg`, `power_kw`, and `material_class`:
- **Verified anchors** imported read-only via `tools/sync_portfolio_data.py`: `rural-florida-agriculture` 3-day storm (`135.42 kWh` `C_min`, `25 kW` generator fuel, `54/94 L` cistern pre-fill, `Salt A/B` depletion), `follow-me-drone-agent` R2 filament mass & SPC harness, `open-construction-equipment` fab hours, and `habitat-resource-sandbox` O₂/bus constants.
- **Open-reference engineering tables** (transparently labeled in tooltips/inspector): realistic USD prices for solar panels, LiFePO₄ racks, satellite internet, vitamins/supplements/peptides/reagents, modular humanoid parts (with mass/power/speed/skill specs), and mechanistic hydroponic crop stress/growth curves—enabling live end-to-end numeric rollups from Day 1.

---

## 6. Phased Delivery Milestones

- **Milestone 1 — Playable Vertical Slice (Full Browser Dual MT/ST WASM + Native Desktop):**
  - Create public `dylanstechmann/living-settlement-sim` repo (MIT), Godot 4.7.2 + Jolt project, headless test suite, and GitHub Actions CI publishing dual MT/ST WebAssembly to GitHub Pages (linked from `dylanstechmann` bio) + downloadable unsigned Linux/Windows/macOS desktop archives via `export_presets.cfg` and `export_all.sh`.
  - Playable 2-level **Underground Bell Labs Settlement + Concealed Surface Hatch/Parcel** (clean true-to-scale geometric blockouts with per-module AO), 1st/3rd person movement, jumping, ladders, ledge mantling, Low/Medium/High quality presets, and **Build/Rearrange Mode (`B`)** supporting runtime placement, moving, and resizing of modular racks/structures with chunked async navmesh rebaking.
  - Full interactive **Hydroponic Grow House** (all environmental dials + crop growth/wilting/burn/mold + electrical/water consequences), **Utility Yard & Subsurface Utility Core**, **Drone Fabrication Lab**, **Robot Workshop & Charging Bay**, **Satellite Comms & Freelance Desk + Surface Gig Gate** (cash ledger, internet bill, vitamins/supplements/peptides orders with lead times, closed-loop autonomy tracker), plus walkable shells for Bio/Regen/Bioprinting/Womb/Diaper Wing, Kitchen, and Sports/Animal yard.
  - **2 roaming modular humanoid robots** with text dialogue (`DialogueProvider` + `RobotToolRouter`), live drone-fab/task status, `"Follow me"` to Workshop, recharging, modular part swapping (live mass/power/cost/skill updates), and full task assignment across all zones; continuous `Pause/1x–300x` + `+6h/+24h`/event fast-forward jumps.
  - Verified by headless GDScript physics/economy/robot tests + Playwright Chromium browser smoke tests (zero console/page errors).
- **Milestone 2 — Deep Lab Consoles, Dynamic Multi-Day Storms, Kitchen, Animals & Sports:**
  - Full interactive consoles & failure modes for Bioprinting, Regenerative Medicine, Artificial Womb, Diaper-Changing Machine, and Kitchen bays; multi-day tropical storm & heatwave weather sequences with delivery delays; animal training pen AI; interactive soccer/tennis ball physics and weightlifting rack.
- **Milestone 3 — Blender/OpenSCAD PBR Photoreal Upgrade & MuJoCo Soft-Contact Benches:**
  - Automated headless Blender `bpy` PBR `.glb` + per-module AO + 3-tier LOD asset pipeline importing real geometry from `diaper-changing-machines`, `open-construction-equipment`, `follow-me-drone-agent`, `machine-cad-agent`, and `bioprinting-workbench`; pluggable `@mujoco/mujoco` WASM / native `libmujoco` GDExtension soft-contact manipulation benches.
- **Milestone 4 — Voice (`STT → LLM + Tools → TTS`) & Off-World Biome Scenarios:**
  - Drop-in voice/LLM `DialogueProvider` (browser WebGPU + local desktop bridge); top-level `BiomeConfig` scenario selector adding pressurized Lunar, Martian, and Orbital habitat scenes backed by `habitat-resource-sandbox`'s O₂ pyrolysis/Bosch & fission solvers.

---

## 7. Engineering Calls Made (Please Check While Reading)

1. **Freeform Build Performance Strategy:** Runtime placement/moving/resizing uses **16 m × 16 m chunked asynchronous `NavigationRegion3D` rebaking** + **per-module baked AO inside `.glb`/primitive assets** (instead of static full-map lightmaps) so freeform building works smoothly in the browser on weak laptops and iPhone 15 Pro Max without frame hitches or lighting glitches.
2. **MuJoCo Soft-Contact Seam:** Milestone 3 MuJoCo runs as **isolated asynchronous focus benches** (Jolt keeps town walking/climbing/sports fast; MuJoCo runs dense contact manipulation via `@mujoco/mujoco` WASM Web Worker in browser and a compiled C++ `libmujoco` GDExtension on desktop, plus optional Python debug sidecar).
3. **Time Acceleration & Authoritative Robot Graph:** Player walking stays `1x` real-time even during `Pause` or fast-forward; discrete jumps (`+6h`, `+24h`, `"Next Storm/Delivery/Harvest/Alarm"`) complement `1x–300x`; `sim_core` owns authoritative robot location/progress and reconciles 3D `NavigationAgent3D` positions cleanly (`"Follow me"` clamps sim speed to `1x`).
4. **Milestone 1 Desktop Packaging:** GitHub Actions CI publishes dual MT/ST WebAssembly straight to GitHub Pages AND exports unsigned Linux/Windows/macOS desktop archives (no paid signing certificates required) from the same committed `export_presets.cfg`.
5. **Milestone 4 Off-World Biomes:** `BiomeConfig` acts as a top-level scenario/scene-and-solver selector so Milestone 1's Underground Bell Labs + Florida Surface Parcel stays clean and authentic without premature vacuum-airlock bloat.
6. **Code Language & License:** Pure GDScript (for official Godot 4.7 web + desktop compatibility) under MIT license.
7. **Left to the Builder:** Exact Godot sub-scene node trees, GDScript class/signal internals, exact HUD theme styling, LOD triangle counts per tier, and CI caching configuration.
