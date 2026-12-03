# `living-settlement-sim` Milestone 1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build and publish Milestone 1 (Playable Vertical Slice) of `dylanstechmann/living-settlement-sim`: an open-source, Fable-II-inspired 3D hidden underground Bell Labs research settlement + concealed surface parcel in Godot 4.7.2 + Jolt Physics running at full playable capability in both client-side browser WebAssembly (dual MT/ST with iOS Safari fallback) and native desktop builds.

**Architecture:** All simulation state (power/water/thermal/weather, hydroponic crop physiology, drone fabrication, closed-loop USD research economy with satellite freelance & surface gig outings, authoritative humanoid robot fleet + typed dialogue/tool router, freeform campus build layout, and strict JSON save/load) lives in pure, render-free GDScript under `project/sim_core/` so every law and failure mode is unit-tested headlessly via `godot --headless --script tests/run_tests.gd`. The 3D presentation layer (`project/scenes/` & `project/scripts/`) consumes `sim_core` signals to drive Jolt `CharacterBody3D` walking/jumping/climbing, 16 m × 16 m chunked asynchronous `NavigationRegion3D` rebaking, per-module AO procedural blockouts (`MultiMeshInstance3D`), interactive room/robot/workshop/satellite consoles, and Low/Medium/High quality tiers.

**Tech Stack:** Godot `4.7.2-stable` (MIT) + Jolt Physics (`physics/3d/physics_engine="Jolt Physics"`), pure GDScript, `gl_compatibility` (WebGL 2.0) for web + Forward+ Vulkan for native desktop, `coi-serviceworker` (MIT) + dual `Web_MT` / `Web_ST` static boot shell, Python 3.12 (read-only portfolio sync), Playwright Chromium (automated web verification), GitHub Actions & GitHub Pages.

**Spec:** [living_settlement_sim_design.md](file:///home/vscode/.gemini/antigravity/brain/11b82b61-0de2-40af-9c95-9e69b1bd5574/living_settlement_sim_design.md) *(copied into `docs/superpowers/specs/2026-12-03-living-settlement-sim-design.md` in Task 1; Milestones 2–4 will each receive dedicated follow-up plans building on Milestone 1's interfaces)*.

---

## Global Constraints

- **100% open-source software & zero backend compute:** MIT license for `living-settlement-sim` code; zero GitHub server runtime, zero external network calls or CDN fetches at runtime; 100% client-side in browser (`https://dylanstechmann.github.io/living-settlement-sim/`) and local native desktop.
- **Engine & language pins:** Godot `4.7.2-stable`, pure GDScript (no C#), `physics/3d/physics_engine="Jolt Physics"`, `StandardMaterial3D` / portable Godot shaders only (zero raw WebGL-only GLSL hacks so future upstream Godot WebGPU works cleanly).
- **No artificial lockouts:** Warning signs and alarms must clearly report hazards (amber caution → red critical) without clamping or prohibiting unsafe player settings; physical/biological/financial failure consequences must actually execute.
- **Hybrid anchored provenance:** Every item in `project/data/catalog.json` must carry an explicit `provenance` tag (`verified_settlement_007`, `open_reference_estimate`, or `illustrative_biology_model`) and never mutate any frozen sibling repo under `/workspace/`.
- **Weak-device & iOS Safari discipline:** Automatic dual MT/ST static boot shell (`window.crossOriginIsolated` + 1-reload guard falling back cleanly to single-threaded WASM-SIMD on iOS Safari), `< 512 MB` RAM target on Low/Medium, `MultiMeshInstance3D` instancing, per-module baked/vertex AO (no static world lightmaps that break under freeform building), and 16 m × 16 m chunked async navmesh rebakes.
- **Personal hobby & learning framing (`/workspace/AGENTS.md`):** Keep AI-assisted development visible, credit upstream open-source tools/repos, never leak `/workspace/` or `/home/vscode/` host paths into committed artifacts, and run `secrets-guard` / secret checks before every push.

---

## Review Focus

1. **Safari / non-isolated browser infinite-reload or black-screen trap:** Visiting the GitHub Pages URL on iPhone 15 Pro Max Safari (where `coi-serviceworker` cannot enable `window.crossOriginIsolated`) must never loop-reload or stall; the boot shell must detect iOS/Safari or a single-attempt `sessionStorage` guard and boot `st/index.html` cleanly with `0` console errors. *(Pinned in Task 10)*
2. **Freeform build overlap / blocked doorway / robot stuck loop:** Placing or resizing a rack/partition onto the player or across a doorway must emit a live clearance/navigation warning (without blocking placement), avoid trapping the player capsule, rebake only the dirty 16 m × 16 m nav chunk asynchronously, and cause `RobotFleetSim` to report an honest `"path_blocked"` state instead of clipping through walls or freezing. *(Pinned in Task 6 & Task 8)*
3. **Extreme unsafe console inputs (`0` irrigation, `45°C` HVAC, `5x` Salt A/B, disabled battery floor during `0.25x` squall):** Must produce zero `NaN`, zero division-by-zero, and zero negative resource stocks while authentically triggering wilting/burn, breaker trips, battery exhaustion, and recoverable repair/replant states. *(Pinned in Task 2 & Task 3)*
4. **Time-jump (`+24h`) + `"Follow me"` desync & insufficient-cash procurement edge:** Triggering `"Follow me"` must clamp sim speed to `1x`; manual `+6h/+24h` jumps must cancel follow mode, advance robot tasks/travel deterministically on the authoritative waypoint graph, and reconcile 3D positions cleanly; ordering supplies without enough USD must warn cleanly without corrupting cash or inventory. *(Pinned in Task 4 & Task 5)*
5. **Corrupt save JSON & UI text-input hotkey capture:** Loading invalid/truncated save JSON must return an error without mutating live world state; typing `"follow me"` or `"v"` / `"b"` / `"e"` / `"space"` inside Robot Chat or Grow Console text fields must never move the player, jump, toggle camera, or toggle Build Mode. *(Pinned in Task 6, Task 7 & Task 9)*

---

## File Structure Map

```text
living-settlement-sim/
├── LICENSE                                  # MIT license
├── README.md                                # Hobby/learning framing, controls, local & web build docs
├── .gitignore                               # Ignores builds/, .godot/, *.pyc, OS cruft
├── docs/superpowers/
│   ├── specs/2026-12-03-living-settlement-sim-design.md
│   └── plans/2026-12-03-milestone-1-vertical-slice.md
├── tools/
│   ├── sync_portfolio_data.py               # Read-only anchor import from sibling settlement-007 JSONs -> catalog.json
│   ├── install_godot.sh                     # Downloads/extracts pinned 4.7.2-stable (Web ST + Web MT + Desktop templates)
│   ├── export_all.sh                        # Exports Web_ST, Web_MT (+ dual boot shell), and Linux/Windows/macOS desktop
│   └── verify_web.cjs                       # Playwright Chromium test for plain-HTTP ST + isolated MT boot & gameplay smoke
├── web/
│   ├── index.html                           # Dual MT/ST static boot shell + Safari/reload guard + loading bar
│   └── coi-serviceworker.js                 # MIT client-side COOP/COEP header injector for GitHub Pages MT desktop
├── .github/workflows/ci-and-pages.yml       # Headless GDScript tests + dual web export + Playwright + Pages + desktop artifacts
└── project/
    ├── project.godot                        # Godot 4.7.2, Jolt Physics, gl_compatibility web + Forward+ desktop, input map
    ├── export_presets.cfg                   # Presets: Web_ST, Web_MT, Linux, Windows, macOS
    ├── tools.lock.json                      # SHA-256 pinned Godot 4.7.2 binary & export templates
    ├── data/
    │   ├── catalog.json                     # Verified settlement-007 anchors + provenance-tagged USD/robot/crop/supply tables
    │   └── assets-manifest.json             # Tier-0 metric procedural asset registry (ready for Milestone 3 .glb drop-ins)
    ├── sim_core/
    │   ├── sim_clock.gd                     # Pause / 1x..300x + discrete +6h/+24h/event jumps (decoupled from 1x player)
    │   ├── weather_engine.gd                # Diurnal solar curve + Clear/Cloudy/Convective Storm/0.25x Hurricane Squall
    │   ├── hazard_engine.gd                 # Amber/red warning registry + breaker/damage/recovery states (no input lockouts)
    │   ├── power_water_thermal_sim.gd       # Microgrid bus, battery SOC/floor override, 25 kW generator, cistern, subsurface HVAC
    │   ├── hydroponic_crop_sim.gd           # PPFD/temp/RH/VPD/irrigation/Salt A&B physiology, wilting/burn/mold, harvests
    │   ├── drone_fab_sim.gd                 # 3D printer bays synced to R2/R3 enclosure/thrust-stand prints, filament & SPC
    │   ├── research_economy_sim.gd          # USD wallet, sat-internet bill, consumables/deliveries, freelance, gig outings, closed-loop %
    │   ├── robot_fleet_sim.gd               # Authoritative waypoint graph, battery/heat/wear, modular parts, 10-job taxonomy
    │   ├── dialogue_router.gd               # Pluggable DialogueProvider + typed RobotToolRouter intent parser & live responses
    │   ├── campus_layout_model.gd           # Freeform/grid placement/move/resize state, 16m dirty chunks, clearance warnings, JSON saves
    │   └── settlement_sim.gd                # Top-level deterministic coordinator uniting all sim_core subsystems & fixed ticks
    ├── scripts/
    │   ├── quality_manager.gd               # Low / Medium / High presets + mobile detection (<512 MB Safari budget)
    │   ├── world_builder.gd                 # Procedural metric underground Bell Labs + concealed surface parcel + per-module AO + MultiMesh
    │   ├── chunked_nav_manager.gd           # 16 m x 16 m chunked async NavigationRegion3D manager
    │   ├── player_controller.gd             # Fable-II CharacterBody3D + Jolt: 1st/3rd camera, jump, ladders, ledge mantle, UI hotkey guard
    │   ├── robot_visual_3d.gd               # Articulated geometric humanoid rig + NavigationAgent3D + part attachments + follow steering
    │   ├── build_mode_controller.gd         # Build/Rearrange Mode (B): 3D ghost placement/move/resize + live cost/clearance preview
    │   ├── consequence_vfx.gd               # Live visual feedback: grow LEDs, crop wilting color, fog/rain, hazard beacons, charger glow
    │   ├── hud_controller.gd                # Main HUD, consoles (Grow/Workshop/Drone/Satellite/Gig), Robot Chat Drawer, Touch HUD
    │   └── main.gd                          # Scene orchestrator + JS `window.__LIVING_SETTLEMENT__` verification bridge
    ├── scenes/
    │   └── main.tscn                        # Root 3D scene wired to main.gd
    └── tests/
        ├── test_harness.gd                  # Minimal pure-GDScript assertion runner (returns exit code 0/1)
        ├── run_tests.gd                     # Discovers and executes all tests/test_*.gd headlessly
        ├── test_catalog_sync.gd
        ├── test_power_water_thermal.gd
        ├── test_hydroponics_and_drone_fab.gd
        ├── test_research_economy.gd
        ├── test_robot_fleet_and_dialogue.gd
        ├── test_campus_layout_and_saves.gd
        ├── test_player_and_world_scene.gd
        ├── test_robot_3d_and_build_mode.gd
        └── test_ui_interactions_and_hud.gd
```

---

### Task 1: Repository Bootstrap, Synced Portfolio Data (`catalog.json`), Godot 4.7.2 + Jolt Config & Headless Test Harness

**Files:**
- Create: `/workspace/living-settlement-sim/LICENSE`
- Create: `/workspace/living-settlement-sim/README.md`
- Create: `/workspace/living-settlement-sim/.gitignore`
- Create: `/workspace/living-settlement-sim/docs/superpowers/specs/2026-12-03-living-settlement-sim-design.md`
- Create: `/workspace/living-settlement-sim/docs/superpowers/plans/2026-12-03-milestone-1-vertical-slice.md`
- Create: `/workspace/living-settlement-sim/tools/sync_portfolio_data.py`
- Create: `/workspace/living-settlement-sim/project/tools.lock.json`
- Create: `/workspace/living-settlement-sim/project/project.godot`
- Create: `/workspace/living-settlement-sim/project/data/catalog.json`
- Create: `/workspace/living-settlement-sim/project/data/assets-manifest.json`
- Create: `/workspace/living-settlement-sim/project/tests/test_harness.gd`
- Create: `/workspace/living-settlement-sim/project/tests/run_tests.gd`
- Test: `/workspace/living-settlement-sim/project/tests/test_catalog_sync.gd`

**Interfaces:**
- Consumes: Read-only sibling JSONs under `/workspace/portfolio-settlement-007-2026-12-02/artifacts/` (`rural-fl-multiday-storm-and-30d-nutrient-ledger.json`, `drone-r3-spc-batch-and-lip-trade.json`, `deep-space-o2-pyrolysis-bosch-trade.json`, `oce-workshop-campaign-energy-and-bom-rollup.json`).
- Produces:
  - `project/data/catalog.json` schema (`living-settlement-sim/catalog/1`) with top-level keys `verified_anchors`, `consumables`, `robot_parts`, `buildables`, `research_milestones`, `freelance_contracts`, `gig_outings` (every entry has `id`, `provenance`, `unit_cost_usd`, `mass_kg`, `power_kw`, `material_class`).
  - `project/data/assets-manifest.json` schema (`living-settlement-sim/assets-manifest/1`) mapping every buildable/room/robot asset ID to `tier0_procedural` (`size_m`, `albedo_hex`, `roughness`, `ao_strength`, `category`) and `tier1_glb: null`.
  - `TestHarness` (`project/tests/test_harness.gd`): `assert_true(cond, msg)`, `assert_eq(a, b, msg)`, `assert_near(a, b, eps, msg)`, `assert_gt(a, b, msg)`, `assert_contains(haystack, needle, msg)`.
  - Headless test command: `/home/vscode/.cache/godot/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64 --headless --path /workspace/living-settlement-sim/project --script res://tests/run_tests.gd` (exits `0` on all pass, `1` on any failure).

- [ ] **Step 1: Initialize `/workspace/living-settlement-sim` git repository and write `test_harness.gd`, `run_tests.gd`, and failing `test_catalog_sync.gd`**
  Initialize `git init -b main`, add MIT `LICENSE`, `.gitignore`, copy spec & plan into `docs/superpowers/`, and create `project/tests/test_catalog_sync.gd`:

```gdscript
extends RefCounted

func run(t: TestHarness) -> void:
	t.assert_eq(ProjectSettings.get_setting("physics/3d/physics_engine"), "Jolt Physics", "Jolt physics must be active")
	var cat_text := FileAccess.get_file_as_string("res://data/catalog.json")
	t.assert_true(not cat_text.is_empty(), "catalog.json must exist")
	var cat: Dictionary = JSON.parse_string(cat_text)
	t.assert_eq(cat.get("schema", ""), "living-settlement-sim/catalog/1", "catalog schema pin")
	t.assert_near(float(cat["verified_anchors"]["fl_day2_c_min_kwh"]), 135.421655, 1e-4, "FL C_min anchor")
	t.assert_near(float(cat["verified_anchors"]["fl_generator_kw"]), 25.0, 1e-4, "FL generator anchor")
	t.assert_near(float(cat["verified_anchors"]["fl_water_prefill_zero_shortfall_l"]), 54.0, 1e-4, "FL water pre-fill")
	t.assert_true(cat["consumables"].size() >= 6, "vitamins/supplements/peptides/reagents/fuel/salts present")
	t.assert_true(cat["robot_parts"].size() >= 10, "modular robot parts present")
	t.assert_true(cat["buildables"].size() >= 10, "freeform buildable modules present")
	for group_key in ["consumables", "robot_parts", "buildables"]:
		for item in cat[group_key]:
			t.assert_true(item.get("provenance", "") in ["verified_settlement_007", "open_reference_estimate", "illustrative_biology_model"], "valid provenance tag on " + str(item.get("id")))
			t.assert_true(item.has("unit_cost_usd") and float(item["unit_cost_usd"]) >= 0.0, "non-negative USD price")
	t.assert_true(not cat_text.contains("/workspace/") and not cat_text.contains("/home/vscode/"), "zero host path leaks")
```

- [ ] **Step 2: Run headless test runner to verify `test_catalog_sync.gd` fails**
  Run: `GODOT_BIN=/home/vscode/.cache/godot/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64 "$GODOT_BIN" --headless --path /workspace/living-settlement-sim/project --script res://tests/run_tests.gd`
  Expected: FAIL (`catalog.json` missing / Jolt setting not configured yet).

- [ ] **Step 3: Create `project/project.godot`, `project/tools.lock.json`, `tools/sync_portfolio_data.py`, and emit `catalog.json` + `assets-manifest.json`**
  - Configure `project/project.godot` with `config/name="Living Settlement Sim"`, `physics/3d/physics_engine="Jolt Physics"`, `rendering/renderer/rendering_method="forward_plus"`, `rendering/renderer/rendering_method.mobile="gl_compatibility"`, `rendering/renderer/rendering_method.web="gl_compatibility"`, `run/main_scene="res://scenes/main.tscn"`, and full input map (`move_forward`, `move_back`, `move_left`, `move_right`, `jump`, `sprint`, `interact`, `toggle_camera`, `toggle_build`, `toggle_pause`, `open_chat`).
  - Implement `tools/sync_portfolio_data.py` (supports `emit` and `--check`, portable repo-relative provenance strings only, zero `/workspace/` paths in outputs) reading verified `settlement-007` anchors and assembling deterministic `project/data/catalog.json` and `project/data/assets-manifest.json`.
  - Write `project/tools.lock.json` pinning Godot `4.7.2-stable` (`linux_x86_64` SHA-256 `cadd3204e728a35d3f13adb7fd0d7902636b79f6b95c40c265eb73b6c35329e4`, `export_templates` SHA-256 `f298490b8d44d934be425a5a65a51bf15f422428b229a06a6e11d9ffea248011` extracting `web_nothreads_*`, `web_*`, `linux_release.x86_64`, `windows_release_x86_64.exe`, `macos.zip`, and `version.txt`).

- [ ] **Step 4: Run sync check and headless Godot test runner to verify PASS**
  Run: `python3 -B /workspace/living-settlement-sim/tools/sync_portfolio_data.py --check && /home/vscode/.cache/godot/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64 --headless --path /workspace/living-settlement-sim/project --script res://tests/run_tests.gd`
  Expected: `OK` + `PASS: test_catalog_sync.gd`.

- [ ] **Step 5: Commit**
  ```bash
  cd /workspace/living-settlement-sim
  git add LICENSE README.md .gitignore docs/ tools/sync_portfolio_data.py project/
  git commit -m "feat: bootstrap living-settlement-sim repo, Jolt config, catalog sync, and headless test runner"
  ```

---

### Task 2: `SimClock`, `WeatherEngine`, `HazardEngine` & `PowerWaterThermalSim` (`sim_core/`)

**Files:**
- Create: `project/sim_core/sim_clock.gd`
- Create: `project/sim_core/weather_engine.gd`
- Create: `project/sim_core/hazard_engine.gd`
- Create: `project/sim_core/power_water_thermal_sim.gd`
- Test: `project/tests/test_power_water_thermal.gd`

**Interfaces:**
- Consumes: `project/data/catalog.json` (`verified_anchors`).
- Produces:
  - `SimClock`: `sim_hours: float`, `day_index: int`, `hour_of_day: float`, `speed_scale: float` (`0.0`, `1.0`, `10.0`, `60.0`, `300.0`), `paused: bool`, `set_speed(mult: float)`, `toggle_pause()`, `step_real_dt(dt: float) -> float` (returns `sim_hours_delta`), `fast_forward(hours: float, step_cb: Callable) -> Dictionary` (steps in `0.25h` increments, stops early if `step_cb` returns `"interrupt"`).
  - `WeatherEngine`: `regime: String` (`"clear"`, `"cloudy"`, `"convective_storm"`, `"hurricane_squall"`), `set_regime(r: String)`, `solar_multiplier(hour_of_day: float) -> float`, `ambient_temp_c(hour_of_day: float) -> float`, `rain_intensity() -> float`, `is_delivery_delayed() -> bool`.
  - `HazardEngine`: `active_hazards: Dictionary` (`id -> {severity: "amber"|"red", zone: String, message: String, timestamp_h: float}`), `raise_hazard(id: String, severity: String, zone: String, message: String, now_h: float)`, `clear_hazard(id: String)`, `list_active() -> Array`.
  - `PowerWaterThermalSim`: `battery_capacity_kwh: float` (default `140.0`), `battery_soc_kwh: float`, `battery_floor_kwh: float` (`35.0`), `enforce_floor_protection: bool` (`true`, toggleable by player to `false`!), `generator_enabled: bool`, `generator_fuel_l: float`, `water_cistern_l: float`, `water_reserve_l: float` (`40.0`), `water_makeup_outage: bool`, `subsurface_temp_c: float`, `breaker_tripped: bool`, `step_hours(dt_h: float, loads: Dictionary, weather: WeatherEngine, hazards: HazardEngine, now_h: float) -> Dictionary` (returns `{solar_kwh, gen_kwh, fuel_used_l, shed_kwh, water_shortfall_l, opex_fuel_usd}`), `reset_breaker()`.

- [ ] **Step 1: Write failing `project/tests/test_power_water_thermal.gd`**
  Include exact assertions for:
  - Normal daylight solar charging and conservation (`solar_kwh + gen_kwh + batt_discharge == served_kwh + batt_charge + curtailed_kwh` within `1e-4`).
  - `135 kWh` vs `140 kWh` battery capacity under convective storm outage load (verifying low-SOC amber warning and breaker/shed when battery exhausts).
  - **Review Focus #3 (extreme unsafe override):** Setting `enforce_floor_protection = false`, `generator_enabled = false`, `water_makeup_outage = true`, and applying a `60 kW` overload during `"hurricane_squall"` must NEVER produce `NaN`, negative `battery_soc_kwh`, or negative `water_cistern_l`; must trip `breaker_tripped = true` or shed load honestly and raise red hazards in `HazardEngine`; calling `reset_breaker()` recovers cleanly.
  - `SimClock.fast_forward(24.0, cb)` stops early when `cb` returns `"interrupt"` on an alarm.

- [ ] **Step 2: Run headless tests to confirm FAIL**
  Run: `/home/vscode/.cache/godot/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64 --headless --path /workspace/living-settlement-sim/project --script res://tests/run_tests.gd`
  Expected: FAIL (`sim_clock.gd` / `power_water_thermal_sim.gd` missing).

- [ ] **Step 3: Implement `sim_clock.gd`, `weather_engine.gd`, `hazard_engine.gd`, and `power_water_thermal_sim.gd`**
  Use `0.30 L/kWh` fuel rate for the `25 kW` generator, `0.90` discharge efficiency, `0.25x` solar factor in `hurricane_squall`, and explicit `maxf(0.0, ...)` clamps on physical stocks so no stock ever goes negative or `NaN`.

- [ ] **Step 4: Run headless tests to verify PASS**
  Expected: `PASS: test_catalog_sync.gd`, `PASS: test_power_water_thermal.gd`.

- [ ] **Step 5: Commit**
  ```bash
  git add project/sim_core/sim_clock.gd project/sim_core/weather_engine.gd project/sim_core/hazard_engine.gd project/sim_core/power_water_thermal_sim.gd project/tests/test_power_water_thermal.gd
  git commit -m "feat(sim_core): add SimClock, WeatherEngine, HazardEngine, and PowerWaterThermalSim"
  ```

---

### Task 3: `HydroponicCropSim` & `DroneFabSim` (`sim_core/`)

**Files:**
- Create: `project/sim_core/hydroponic_crop_sim.gd`
- Create: `project/sim_core/drone_fab_sim.gd`
- Test: `project/tests/test_hydroponics_and_drone_fab.gd`

**Interfaces:**
- Consumes: `HazardEngine` (Task 2), `project/data/catalog.json` (`verified_anchors`, `consumables`).
- Produces:
  - `HydroponicCropSim`:
    - Player-editable settings (unclamped hazard ranges allowed—only physically bounded against negative values): `ppfd_umol: float` (`0..1200`, default `350`), `photoperiod_h: float` (`0..24`, default `16`), `target_temp_c: float` (`5..50`, default `22`), `target_rh_pct: float` (`15..98`, default `62`), `irrigation_l_per_h: float` (`0..30`, default `6.0`), `salt_ec_ms: float` (`0..8.0`, default `1.8`), `co2_ppm: float` (`400..2500`, default `900`), `dehumidifier_on: bool` (`true`), `breaker_override_bypass: bool` (`false`), `rack_count: int` (`4`, updated dynamically when racks are added/removed in Build Mode!).
    - Live state: `actual_temp_c`, `actual_rh_pct`, `vpd_kpa`, `crop_health_pct` (`0..100`), `biomass_kg`, `harvested_food_kg`, `salt_a_kg`, `salt_b_kg`, `grime_pct` (`0..100`), `visual_tint_state: String` (`"healthy"|"stressed"|"wilted"|"burned"`).
    - Methods: `compute_electrical_load_kw(hour_of_day: float) -> float`, `compute_water_demand_l(dt_h: float) -> float`, `step_hours(dt_h: float, hour_of_day: float, power_available_frac: float, water_available_frac: float, hazards: HazardEngine, now_h: float) -> Dictionary`, `apply_tending(quality: float) -> float`, `apply_cleaning(amount: float)`, `replant_racks()`.
  - `DroneFabSim`:
    - Live state: `printer_count: int` (`2`), `active_job: Dictionary` (`part_id`, `progress_pct`, `material`, `mass_g`), `completed_parts: Array`, `pla_spool_g: float`, `petg_spool_g: float`, `spc_pass_count: int`, `spc_reject_count: int`, `maintenance_needed: bool`.
    - Methods: `compute_electrical_load_kw() -> float`, `queue_part(part_id: String) -> bool`, `step_hours(dt_h: float, power_available_frac: float, robot_tending_boost: float, hazards: HazardEngine, now_h: float) -> Dictionary`, `get_status_summary() -> String`.

- [ ] **Step 1: Write failing `project/tests/test_hydroponics_and_drone_fab.gd`**
  Assert:
  - Optimal settings (`ppfd=350`, `temp=22`, `rh=62`, `ec=1.8`, full power/water) increase `biomass_kg` and eventually harvest `harvested_food_kg > 0` without raising hazards.
  - **Review Focus #3 (extreme unsafe grow settings):** Setting `target_temp_c = 45.0` and `irrigation_l_per_h = 0.0` drops `crop_health_pct`, sets `visual_tint_state` to `"wilted"` or `"burned"`, raises red hazards in `HazardEngine`, keeps all stocks `>= 0` and finite, and `replant_racks()` recovers cleanly. Setting `salt_ec_ms = 7.5` triggers nutrient-burn hazard; setting `dehumidifier_on = false` raises RH and triggers mold risk alert.
  - `DroneFabSim` progresses `tag_enclosure` / `thrust_stand` prints, deducts real PLA/PETG grams matching `catalog.json`, increments `spc_pass_count` (or `spc_reject_count`), and returns a concise live `get_status_summary()` string.

- [ ] **Step 2: Run headless tests to verify FAIL**
  Expected: FAIL (`hydroponic_crop_sim.gd` / `drone_fab_sim.gd` missing).

- [ ] **Step 3: Implement `hydroponic_crop_sim.gd` and `drone_fab_sim.gd`**
  Compute saturation vapor pressure via Tetens equation for accurate `vpd_kpa`; scale power/water demand linearly with `rack_count` so adding/removing grow racks in Build Mode immediately changes microgrid load and yield.

- [ ] **Step 4: Run headless tests to verify PASS**
  Expected: PASS on all 3 test files.

- [ ] **Step 5: Commit**
  ```bash
  git add project/sim_core/hydroponic_crop_sim.gd project/sim_core/drone_fab_sim.gd project/tests/test_hydroponics_and_drone_fab.gd
  git commit -m "feat(sim_core): add HydroponicCropSim and DroneFabSim with consequence physics"
  ```

---

### Task 4: `ResearchEconomySim` (Closed-Loop Autonomy, Satellite Freelance, Surface Gig Outings & Procurement)

**Files:**
- Create: `project/sim_core/research_economy_sim.gd`
- Test: `project/tests/test_research_economy.gd`

**Interfaces:**
- Consumes: `project/data/catalog.json` (`consumables`, `research_milestones`, `freelance_contracts`, `gig_outings`), `WeatherEngine` (Task 2), `HazardEngine` (Task 2).
- Produces:
  - `ResearchEconomySim`:
    - State: `cash_usd: float` (starting `$2,400.00`), `total_capex_usd: float`, `total_opex_usd: float`, `satellite_internet_online: bool`, `satellite_bill_usd_per_30d: float` (`150.0`), `surface_stealth_risk_pct: float` (`0..100`), `consumable_stocks: Dictionary` (`vitamins_doses`, `supplements_doses`, `peptides_vials`, `reagents_kits`, `filament_pla_spools`, `filament_petg_spools`, `salt_a_bags`, `salt_b_bags`, `fuel_drums`), `pending_deliveries: Array`, `completed_milestones: Array`, `research_points: float`.
    - Methods:
      - `order_supply(item_id: String, qty: int, now_h: float, weather: WeatherEngine) -> Dictionary` (`{ok: bool, reason: String, cost_usd: float, eta_h: float}`) — deducts cash only when affordable; rejects cleanly without mutating cash/stock if insufficient funds.
      - `complete_freelance_contract(contract_id: String) -> Dictionary` (`{ok, earned_usd, hours_spent, reason}`) — requires `satellite_internet_online == true`.
      - `run_surface_gig_outing(gig_id: String) -> Dictionary` (`{ok, earned_usd, hours_spent, stealth_delta_pct, reason}`) — earns cash for materials even if internet is offline, raising `surface_stealth_risk_pct` (and warning hazard if high!).
      - `unlock_research_milestone(milestone_id: String) -> Dictionary` — spends research points + reagents to unlock closed-loop breakthroughs (e.g., `on_site_vitamin_fermentation`, `closed_loop_peptide_synthesis`, `automated_filament_recycling`, `longevity_biomarker_pipeline`) that permanently cut recurring external USD burn!
      - `compute_closed_loop_autonomy_pct(power_self_frac: float, water_self_frac: float, food_self_frac: float) -> float`
      - `monthly_net_burn_usd() -> float`
      - `step_hours(dt_h: float, now_h: float, weather: WeatherEngine, hazards: HazardEngine) -> Dictionary` (processes deliveries with storm delays, recurring internet billing, daily vitamin/supplement/peptide consumption, stealth decay).

- [ ] **Step 1: Write failing `project/tests/test_research_economy.gd`**
  Assert:
  - Ordering `peptides_vials` deducts exact `unit_cost_usd * qty`, queues a delivery with positive lead time, and extends ETA when `weather.is_delivery_delayed()` is true.
  - **Review Focus #4 (insufficient cash edge):** Ordering an item costing more than `cash_usd` returns `{ok: false, reason: "insufficient_funds"}` and leaves `cash_usd` and `pending_deliveries` untouched.
  - Satellite freelance contract fails cleanly when `satellite_internet_online == false`, succeeds when online, and credits exact `earned_usd`.
  - Surface gig outing credits cash and raises `surface_stealth_risk_pct` (raising an amber/red stealth warning when `>= 70%`).
  - Unlocking a closed-loop research milestone permanently reduces `monthly_net_burn_usd()` and raises `compute_closed_loop_autonomy_pct(...)`.

- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Implement `project/sim_core/research_economy_sim.gd`**
- [ ] **Step 4: Run headless tests to verify PASS**
- [ ] **Step 5: Commit**
  ```bash
  git add project/sim_core/research_economy_sim.gd project/tests/test_research_economy.gd
  git commit -m "feat(sim_core): add ResearchEconomySim for closed-loop Bell Labs autonomy, freelance, and gigs"
  ```

---

### Task 5: `RobotFleetSim`, Modular Parts & Extensible `DialogueRouter` (`sim_core/`)

**Files:**
- Create: `project/sim_core/robot_fleet_sim.gd`
- Create: `project/sim_core/dialogue_router.gd`
- Test: `project/tests/test_robot_fleet_and_dialogue.gd`

**Interfaces:**
- Consumes: `project/data/catalog.json` (`robot_parts`), `HydroponicCropSim` & `DroneFabSim` (Task 3), `ResearchEconomySim` (Task 4), `SimClock` & `HazardEngine` (Task 2).
- Produces:
  - `RobotFleetSim`:
    - `TASK_TYPES`: `["idle", "follow_player", "dock_workshop", "recharge", "grow_room_tending", "cleaning", "drone_fabrication", "kitchen_prep", "bioprinting_assist", "regen_lab_assist", "maintenance", "animal_training", "sports_soccer_tennis", "weightlifting"]`.
    - `ZONE_WAYPOINTS`: authoritative 3D metric positions for all underground & surface zones.
    - `robots: Dictionary` (`"atlas-01"`, `"pocketpal-02"`, each tracking `id`, `name`, `zone`, `position: Vector3`, `target_zone`, `state`, `current_task`, `task_progress_pct`, `battery_wh`, `max_battery_wh`, `motor_temp_c`, `wear_pct`, `mass_kg`, `speed_mps`, `installed_parts: Dictionary`, `unlocked_skills: Array`, `path_blocked: bool`).
    - Methods:
      - `recompute_robot_specs(robot_id: String)` (derives exact `mass_kg`, `max_battery_wh`, `speed_mps`, `draw_w`, `unlocked_skills` from `installed_parts` in `catalog.json`!).
      - `swap_part(robot_id: String, slot: String, part_id: String, econ: ResearchEconomySim) -> Dictionary` (must be docked at `robot_workshop`, checks ownership or charges `unit_cost_usd`, recomputes specs).
      - `assign_task(robot_id: String, task_type: String, target_zone: String) -> Dictionary` (warns if missing recommended skill/part, does NOT hard-block—runs slower with higher motor heat/wear so player sees physical consequence!).
      - `command_follow(robot_id: String, clock: SimClock) -> Dictionary` (clamps `clock.set_speed(1.0)`).
      - `on_fast_forward_started()` (cancels `follow_player` cleanly and transitions to authoritative waypoint stepping).
      - `step_hours(dt_h: float, bus_power_frac: float, hydro: HydroponicCropSim, drone_fab: DroneFabSim, hazards: HazardEngine, now_h: float) -> Dictionary` (returns charging kW demand & task completions).
  - `DialogueRouter`:
    - Pluggable `DialogueProvider` base/callable slot (`provider_fn: Callable`, defaults to built-in deterministic offline `parse_and_route()` so future WebGPU/local STT→LLM→TTS plugs right in!).
    - `handle_message(robot_id: String, text: String, context: Dictionary) -> Dictionary` (`{reply: String, tool_called: String, tool_args: Dictionary, tool_result: Dictionary}`) routing natural text (`"what is your progress on drone fabrication"`, `"follow me"`, `"clean the grow room"`, `"tend the grow room"`, `"dock at workshop"`, `"recharge"`, `"train animals"`, `"play soccer"`, `"weightlifting"`, `"work in bioprinting lab"`, `"work in regen lab"`, `"help in kitchen"`, `"do maintenance"`, `"status"`).

- [ ] **Step 1: Write failing `project/tests/test_robot_fleet_and_dialogue.gd`**
  Assert:
  - Swapping `battery_pack` and `gripper` on `atlas-01` while docked in `robot_workshop` updates `max_battery_wh`, `mass_kg`, `unlocked_skills`, and deducts USD cost; attempting swap outside workshop returns `{ok: false, reason: "must_dock_at_workshop"}`.
  - **Review Focus #4 (`"Follow me"` clamp + fast-forward reconciliation):** Calling `DialogueRouter.handle_message("atlas-01", "follow me", ctx)` while `clock.speed_scale == 60.0` sets `atlas-01.current_task == "follow_player"` AND clamps `clock.speed_scale == 1.0`. Calling `on_fast_forward_started()` cancels `follow_player` cleanly.
  - Asking `"report your progress on drone fabrication"` returns live `DroneFabSim` percentage and part name (verified by changing `DroneFabSim` progress and asserting the reply text updates dynamically!).
  - Assigning `weightlifting` without heavy-actuator part succeeds with warning (no hard lockout!) and increases `motor_temp_c` faster than with heavy-duty actuators.
  - Assigning `cleaning` / `grow_room_tending` lowers `hydro.grime_pct` and boosts crop health over simulated hours.

- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Implement `project/sim_core/robot_fleet_sim.gd` and `project/sim_core/dialogue_router.gd`**
- [ ] **Step 4: Run headless tests to verify PASS**
- [ ] **Step 5: Commit**
  ```bash
  git add project/sim_core/robot_fleet_sim.gd project/sim_core/dialogue_router.gd project/tests/test_robot_fleet_and_dialogue.gd
  git commit -m "feat(sim_core): add RobotFleetSim, modular part swapping, and typed DialogueRouter"
  ```

---

### Task 6: `CampusLayoutModel` (Freeform Build/Resize, 16 m Dirty Chunks, Strict JSON Save/Load) & `SettlementSim` Coordinator

**Files:**
- Create: `project/sim_core/campus_layout_model.gd`
- Create: `project/sim_core/settlement_sim.gd`
- Test: `project/tests/test_campus_layout_and_saves.gd`

**Interfaces:**
- Consumes: All Task 1–5 `sim_core/` classes + `project/data/catalog.json` (`buildables`).
- Produces:
  - `CampusLayoutModel`:
    - `CHUNK_SIZE_M := 16.0`
    - `items: Dictionary` (`instance_id -> {id, type_id, level: "underground"|"surface", position: Vector3, rotation_y: float, scale: Vector3, size_m: Vector3}`)
    - `place_item(type_id: String, level: String, pos: Vector3, rot_y: float, scale: Vector3, econ: ResearchEconomySim, player_pos: Vector3) -> Dictionary` (`{ok, instance_id, warnings: Array, dirty_chunks: Array, player_nudge: Vector3}`)
    - `move_or_resize_item(instance_id: String, pos: Vector3, rot_y: float, scale: Vector3, player_pos: Vector3) -> Dictionary`
    - `remove_item(instance_id: String) -> Dictionary`
    - `check_corridor_blocked(from_zone: String, to_zone: String) -> bool`
    - `compute_capacity_bonuses() -> Dictionary` (`extra_solar_kw`, `extra_battery_kwh`, `grow_rack_count`, `extra_cistern_l`, `printer_count`)
  - `SettlementSim`:
    - Owns `clock`, `weather`, `hazards`, `power_water`, `hydro`, `drone_fab`, `economy`, `robots`, `dialogue`, `layout`.
    - `step_real_dt(dt: float)` (advances `sim_core` at fixed timestep and propagates `layout.compute_capacity_bonuses()` into `power_water`/`hydro`/`drone_fab`).
    - `fast_forward(hours: float, stop_on_event: bool = true) -> Dictionary`
    - `serialize_save_json() -> String` and `load_save_json(raw_json: String) -> Dictionary` (`{ok: bool, error: String}` — validates schema & required keys BEFORE mutating any live state!).

- [ ] **Step 1: Write failing `project/tests/test_campus_layout_and_saves.gd`**
  Assert:
  - Placing a new `hydro_rack_4tier` or resizing a `battery_cabinet_20kwh` updates `compute_capacity_bonuses()`, marks only intersecting `16 m × 16 m` chunks dirty, and immediately increases `SettlementSim.hydro.rack_count` / `power_water.battery_capacity_kwh`.
  - **Review Focus #2 (overlap / blocked doorway / player nudge):** Placing a partition overlapping `player_pos` succeeds with a `"player_overlap_nudged"` warning and non-zero `player_nudge` vector (zero hard lockout!); placing a partition directly across the Grow Room ↔ Workshop doorway succeeds with a `"corridor_narrow_or_blocked"` warning and causes `check_corridor_blocked("grow_room", "robot_workshop") == true` so `robots` flags `path_blocked = true` instead of silently ignoring it.
  - **Review Focus #5 (corrupt save rejection):** Round-tripping `serialize_save_json()` → `load_save_json()` preserves exact cash, battery SOC, crop health, robot parts, and placed items; passing `"{bad json"`, `"{}"`, or wrong schema to `load_save_json()` returns `{ok: false}` and leaves live `cash_usd` and `items` 100% unchanged!

- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Implement `project/sim_core/campus_layout_model.gd` and `project/sim_core/settlement_sim.gd`**
- [ ] **Step 4: Run headless tests to verify PASS**
- [ ] **Step 5: Commit**
  ```bash
  git add project/sim_core/campus_layout_model.gd project/sim_core/settlement_sim.gd project/tests/test_campus_layout_and_saves.gd
  git commit -m "feat(sim_core): add CampusLayoutModel, freeform build/resize state, SettlementSim, and strict JSON save/load"
  ```

---

### Task 7: 3D World Builder (Underground Bell Labs + Surface Parcel), Per-Module AO, Chunked Async NavMesh & Fable-II 1st/3rd-Person Player Controller

**Files:**
- Create: `project/scripts/quality_manager.gd`
- Create: `project/scripts/world_builder.gd`
- Create: `project/scripts/chunked_nav_manager.gd`
- Create: `project/scripts/player_controller.gd`
- Create: `project/scenes/main.tscn`
- Test: `project/tests/test_player_and_world_scene.gd`

**Interfaces:**
- Consumes: `SettlementSim` & `CampusLayoutModel` (Task 6), `project/data/assets-manifest.json` (Task 1).
- Produces:
  - `QualityManager`: `apply_preset(tier: String, env: WorldEnvironment, sun: DirectionalLight3D)` supporting `"low"`, `"medium"`, `"high"` (disables costly dynamic shadow cascades on `"low"`, caps shadow resolution on `"medium"`, enables full quality on `"high"`).
  - `WorldBuilder`: `build_initial_campus(layout: CampusLayoutModel)` constructing:
    - **Subsurface level (`y = -8.0 m` floor, `4.2 m` ceiling height):** Central Atrium with stairs/mezzanine catwalk (`y = -4.2 m`), Hydroponic Grow House (`MultiMeshInstance3D` grow racks + Wall Console interactable), Robot Workshop & Charging Bay (3 pads + Modular Parts Rack + Terminal), Drone Fabrication Lab (printer benches), Bio/Regen/Bioprinting/Womb/Diaper Research Wing (4 labeled bays with hazard signs & telemetry placards), Kitchen & Living Hall, Satellite Comms & Freelance Desk, Subsurface Utility Core, plus **Climbable Surface Access Shaft & Ladder (`y = -8.0 m → 0.0 m`)**!
    - **Concealed Surface Parcel (`y = 0.0 m`, 80 m × 80 m):** Concealed hatch house, solar array (`MultiMesh`), battery shelter, 25 kW generator, water cistern, weather mast, climbable sheds/rooftops (`y = 3.2 m` with ladders & mantle ledges!), drone pad, animal pen, soccer/tennis court, weightlifting rack, and Off-Site Gig Access Gate.
    - All procedural meshes generated via `SurfaceTool` with **per-module baked vertex AO** (darkened base/corner contact shading carried automatically when any module moves or resizes!) and `StandardMaterial3D` with `vertex_color_use_as_albedo = true` (100% WebGL 2 & future WebGPU compatible!).
    - `sync_dynamic_buildables(layout: CampusLayoutModel)` updating 3D nodes & collision shapes whenever items are placed/moved/resized/removed.
  - `ChunkedNavManager`: partitions walkable space into `16 m × 16 m` `NavigationRegion3D` chunks; `mark_chunks_dirty(chunk_keys: Array)` triggers asynchronous `bake_navigation_mesh(true)` on ONLY dirty chunks!
  - `PlayerController` (`CharacterBody3D`): `camera_mode: String` (`"third_person"` default / `"first_person"` via `V`), `ui_captures_input: bool`, `set_ui_captures_input(captured: bool)`, `toggle_camera_mode()`, `is_climbing: bool`, `can_mantle() -> bool`, ladder climbing, dual chest+head raycast ledge mantling, coyote time (`0.12 s`), jump buffer (`0.12 s`), `get_focused_interactable() -> Dictionary`.

- [ ] **Step 1: Write failing `project/tests/test_player_and_world_scene.gd`**
  Instantiate `WorldBuilder`, `ChunkedNavManager`, `QualityManager`, and `PlayerController` headlessly in SceneTree and assert:
  - All 7 subsurface + surface zone anchors exist with non-zero static collision boxes (`grow_room`, `robot_workshop`, `drone_lab`, `bio_wing`, `kitchen`, `satellite_desk`, `surface_yard`, `gig_gate`) and at least 2 climbable ladder volumes (surface access shaft + rooftop ladder).
  - `PlayerController.toggle_camera_mode()` flips `"third_person" <-> "first_person"`.
  - **Review Focus #5 (UI hotkey capture):** When `player.set_ui_captures_input(true)` is active, simulated `jump` / `move_forward` / `toggle_camera` checks leave player velocity and `camera_mode` unchanged.
  - `QualityManager.apply_preset("low"|"medium"|"high", ...)` sets distinct shadow/environment properties without errors.
  - `ChunkedNavManager.mark_chunks_dirty(["0_0"])` queues only chunk `"0_0"`, leaving other chunks clean.

- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Implement `quality_manager.gd`, `world_builder.gd`, `chunked_nav_manager.gd`, `player_controller.gd`, and `scenes/main.tscn`**
- [ ] **Step 4: Run headless tests to verify PASS**
- [ ] **Step 5: Commit**
  ```bash
  git add project/scripts/quality_manager.gd project/scripts/world_builder.gd project/scripts/chunked_nav_manager.gd project/scripts/player_controller.gd project/scenes/main.tscn project/tests/test_player_and_world_scene.gd
  git commit -m "feat(3d): add underground Bell Labs + surface parcel world builder, chunked navmesh, and Fable-II player controller"
  ```

---

### Task 8: 3D Humanoid Robot Avatars, Build Mode (`B`) 3D Gizmo & Visual Consequence Feedback

**Files:**
- Create: `project/scripts/robot_visual_3d.gd`
- Create: `project/scripts/build_mode_controller.gd`
- Create: `project/scripts/consequence_vfx.gd`
- Test: `project/tests/test_robot_3d_and_build_mode.gd`

**Interfaces:**
- Consumes: `SettlementSim` (Task 6), `WorldBuilder`, `ChunkedNavManager`, `PlayerController` (Task 7).
- Produces:
  - `RobotVisual3D` (`CharacterBody3D` + `NavigationAgent3D`): articulated geometric humanoid rig (torso, head visor, 2 arms, swappable gripper/battery/sensor visual sub-meshes driven by `installed_parts`, overhead floating status badge, thermal glow when `motor_temp_c > 65°C`). `sync_from_sim(robot_state: Dictionary, player_pos: Vector3, sim_speed: float, dt: float)` drives real-time `NavigationAgent3D` walking at `1x–10x`, `"Follow me"` steering at `2.2 m` stop radius, and direct reconciliation after fast-forward jumps; reports `path_blocked` back to `RobotFleetSim` if navigation path is unreachable!
  - `BuildModeController`: `active: bool`, `toggle()`, `select_buildable(type_id: String)`, `rotate_ghost(deg: float)`, `adjust_scale(delta: float)`, `confirm_placement(player_pos: Vector3) -> Dictionary` (calls `layout.place_item`, updates `WorldBuilder`, calls `ChunkedNavManager.mark_chunks_dirty`, applies `player_nudge` if needed, returns `{ok, warnings}`!).
  - `ConsequenceVfx`: `update_from_sim(sim: SettlementSim, world: WorldBuilder)` dynamically updates grow-room LED bar color/emission (`ppfd_umol` × power frac), plant canopy material tint (`healthy` green → `stressed` yellow-green → `wilted` olive-brown → `burned` scorched brown), subsurface humidity mist/fog density, surface storm sky/rain particles, and pulsing amber/red wall warning beacons whenever `HazardEngine` has active alarms.

- [ ] **Step 1: Write failing `project/tests/test_robot_3d_and_build_mode.gd`**
  Assert:
  - `RobotVisual3D` instantiates for both `atlas-01` and `pocketpal-02`, swaps visible gripper/battery sub-mesh state when `installed_parts` changes, and reconciles cleanly to authoritative `sim_core` position after a `+6h` fast-forward.
  - **Review Focus #2 (Build Mode placement + dirty chunk + player nudge):** Activating `BuildModeController`, selecting `hydro_rack_4tier`, calling `confirm_placement()` increases `layout.items.size()`, updates `WorldBuilder` dynamic node count, marks only intersecting nav chunks dirty, and returns a warning + nudge vector when placed directly on `player_pos`.
  - `ConsequenceVfx.update_from_sim()` shifts plant tint material albedo from green to brown when `hydro.visual_tint_state == "burned"` and activates hazard beacon emission when `HazardEngine` has an active red hazard.

- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Implement `robot_visual_3d.gd`, `build_mode_controller.gd`, and `consequence_vfx.gd`**
- [ ] **Step 4: Run headless tests to verify PASS**
- [ ] **Step 5: Commit**
  ```bash
  git add project/scripts/robot_visual_3d.gd project/scripts/build_mode_controller.gd project/scripts/consequence_vfx.gd project/tests/test_robot_3d_and_build_mode.gd
  git commit -m "feat(3d): add 3D humanoid robot avatars, freeform Build Mode controller, and live consequence VFX"
  ```

---

### Task 9: Interactive Consoles, Robot Text Dialogue Drawer, Workshop Part Swapper, Satellite Freelance Desk, HUD & Touch Controls

**Files:**
- Create: `project/scripts/hud_controller.gd`
- Create: `project/scripts/main.gd`
- Modify: `project/scenes/main.tscn`
- Test: `project/tests/test_ui_interactions_and_hud.gd`

**Interfaces:**
- Consumes: All Task 6–8 modules.
- Produces:
  - `HudController` (`CanvasLayer`):
    - **Top Status Strip:** Cash USD, Monthly Net Burn, Closed-Loop Autonomy %, Battery SOC kWh (bar + warning tint), Water Cistern L, Weather selector, Time Controls (`Pause`, `1x`, `10x`, `60x`, `300x`, `+6h`, `+24h`, `Skip Event`), Quality (`Low`/`Med`/`High`), Save/Load JSON buttons, Active Hazard Banner.
    - **Context Interact Prompt:** `[E] Open Grow Console` / `[E] Talk to Atlas-01` / `[E] Climb to Surface` / `[E] Workshop Terminal` / `[E] Satellite Freelance Desk` / `[E] Surface Gig Gate`.
    - **Modal Panels** (all toggle `player.set_ui_captures_input(true/false)` cleanly on open/close!):
      1. **Hydroponic Grow Console:** Live sliders/toggles for PPFD, photoperiod, temp, RH, irrigation, Salt A/B EC, CO₂, dehumidifier, breaker override, Replant button, and live crop health/VPD/power/hazard readouts.
      2. **Robot Dialogue Drawer:** Transcript log, text `LineEdit` input, quick-command chips (`Status`, `Drone Fab Progress`, `Follow Me`, `Clean Grow Room`, `Tend Grow Room`, `Dock at Workshop`, `Assign Task`), and live robot battery/temp/task header.
      3. **Robot Workshop & Recharger Panel:** Select docked robot, toggle charging from bus, browse modular parts per slot (`gripper`, `battery_pack`, `arm`, `sensor_head`, `tool_mount`) showing mass/power/USD delta + provenance tag, and apply swap.
      4. **Satellite Comms & Supply Desk:** Complete remote freelance contracts for USD, view monthly uplink status, order vitamins/supplements/peptides/reagents/filament/fuel/salts with live ETA & storm-delay indicator, and unlock closed-loop research milestones.
      5. **Surface Gig Outing Panel:** Choose local surface gig (cash reward, hours elapsed, stealth risk delta) to earn cash for materials.
      6. **Build Mode Bar (`B`):** Select buildable module, rotate (`Q`/`R`), scale (`-`/`+`), grid-snap toggle, live USD CapEx + clearance warning readout.
      7. **Mobile Touch Overlay:** Auto-visible on touchscreen devices (virtual move pad + Jump / Climb / Interact / Camera / Chat buttons).
  - `Main` (`project/scripts/main.gd`): Orchestrates `SettlementSim`, `WorldBuilder`, `ChunkedNavManager`, `PlayerController`, `RobotVisual3D`s, `BuildModeController`, `ConsequenceVfx`, `HudController`, and exposes a deterministic JS bridge `window.__LIVING_SETTLEMENT__` on Web exports (`ready`, `cameraMode`, `cashUsd`, `batterySocKwh`, `cropHealthPct`, `activeHazards`, `robotStates`, `openPanel(name)`, `sendRobotCommand(id, text)`, `setGrowTemp(c)`, `toggleBuildMode()`, `fastForward(h)`).

- [ ] **Step 1: Write failing `project/tests/test_ui_interactions_and_hud.gd`**
  Instantiate `main.tscn` headlessly and assert:
  - Opening Robot Dialogue Drawer sets `player.ui_captures_input == true`; submitting `"report drone fabrication progress"` appends a dynamic status reply referencing `DroneFabSim`; submitting `"follow me"` clamps `sim.clock.speed_scale == 1.0` and switches `atlas-01` to `follow_player`; closing restores `player.ui_captures_input == false`.
  - **Review Focus #5 (UI hotkey isolation & corrupt save):** While Robot Chat `LineEdit` is open, `player.ui_captures_input` stays `true` (blocking WASD/V/B/Space); calling `hud.import_save_json("{broken")` displays an error status without altering `sim.economy.cash_usd`.
  - Adjusting Hydroponic Grow Console temperature to `45.0` updates `sim.hydro.target_temp_c == 45.0` with no artificial clamp.
  - Completing a freelance contract from the Satellite Desk increases `sim.economy.cash_usd`.

- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Implement `project/scripts/hud_controller.gd`, `project/scripts/main.gd`, and wire `project/scenes/main.tscn`**
- [ ] **Step 4: Run full headless Godot test suite to verify ALL 9 test suites PASS**
  Run: `/home/vscode/.cache/godot/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64 --headless --path /workspace/living-settlement-sim/project --script res://tests/run_tests.gd`
  Expected: `9/9` test suites PASS, exit code `0`.

- [ ] **Step 5: Commit**
  ```bash
  git add project/scripts/hud_controller.gd project/scripts/main.gd project/scenes/main.tscn project/tests/test_ui_interactions_and_hud.gd
  git commit -m "feat(ui): add HUD, Grow/Workshop/Satellite/Gig consoles, Robot Chat Drawer, touch overlay, and main scene wiring"
  ```

---

### Task 10: Dual MT/ST WebAssembly Boot Shell (`coi-serviceworker` + iOS Safari Fallback), Native Desktop Export Presets, Playwright Verification, CI & Public GitHub Pages Publication

**Files:**
- Create: `project/export_presets.cfg`
- Create: `tools/install_godot.sh`
- Create: `tools/export_all.sh`
- Create: `tools/verify_web.cjs`
- Create: `web/index.html`
- Create: `web/coi-serviceworker.js`
- Create: `.github/workflows/ci-and-pages.yml`
- Modify: `/workspace/dylanstechmann/README.md` (add live `living-settlement-sim` link alongside `settlement-007` playground!)

**Interfaces:**
- Consumes: `project/project.godot`, `project/tools.lock.json`, `window.__LIVING_SETTLEMENT__` JS bridge (Task 9).
- Produces:
  - Static web bundle under `builds/web/` with `index.html` (boot router), `coi-serviceworker.js`, `st/` (`variant/thread_support=false` WASM-SIMD for iOS Safari / plain HTTP), and `mt/` (`variant/thread_support=true` Multi-Threaded Jolt WASM for cross-origin-isolated desktop Chrome/Edge/Firefox).
  - Native desktop export presets (`Linux`, `Windows`, `macOS`) in `project/export_presets.cfg` and `tools/export_all.sh --target web|desktop|all`.
  - Automated browser test `node tools/verify_web.cjs --dist builds/web`.

- [ ] **Step 1: Write `tools/verify_web.cjs` (failing until web export & dual boot shell exist)**
  Must start TWO local HTTP servers (1: plain HTTP without COOP/COEP simulating iOS Safari / non-isolated browser; 2: COOP+COEP isolated HTTP simulating desktop MT browser) and verify in headless Playwright Chromium:
  - **Review Focus #1 (Safari / non-isolated reload guard):** Under plain HTTP with simulated iOS user-agent (`iPhone OS 18_0`), `index.html` loads `st/` directly with ZERO infinite reload loop, `0` console/page/external errors, and `window.__LIVING_SETTLEMENT__.ready === true`.
  - Under COOP/COEP isolated HTTP, `index.html` selects `mt/` (`crossOriginIsolated === true`), reaches `ready === true`, renders non-blank WebGL 2 frames (`distinctBuckets >= 12`, `lumaSpread >= 25`), toggles 1st↔3rd person camera (`V`), opens Grow Console & sets `45°C` verifying crop stress/hazard response, sends `"report drone fabrication progress"` & `"follow me"` via Robot Chat verifying live reply + `1x` speed clamp, toggles Build Mode (`B`), and records `0` console errors, `0` page errors, and `0` external network requests.

- [ ] **Step 2: Run `node tools/verify_web.cjs` to confirm FAIL before export**
  Expected: FAIL (`builds/web/index.html` missing).

- [ ] **Step 3: Implement `project/export_presets.cfg`, `tools/install_godot.sh`, `web/coi-serviceworker.js`, `web/index.html`, `tools/export_all.sh`, and `.github/workflows/ci-and-pages.yml`**
  - `web/index.html` checks `/iPhone|iPad|iPod/i.test(navigator.userAgent)` OR `sessionStorage.getItem('coiReloaded') === '1'` when `!window.crossOriginIsolated` → immediately boots `st/index.html` (no infinite loop!); registers `coi-serviceworker.js` once on non-iOS desktop browsers and boots `mt/index.html` once `window.crossOriginIsolated === true` (with manual `?mode=st` / `?mode=mt` query override for testing!).
  - `tools/install_godot.sh` checks/extracts `web_nothreads_*`, `web_*` (threaded), `linux_release.x86_64`, `windows_release_x86_64.exe`, and `macos.zip` from pinned `4.7.2-stable` templates into `/home/vscode/.cache/godot/4.7.2-stable/templates/`.
  - `tools/export_all.sh` runs `sync_portfolio_data.py --check`, headless Godot tests, exports `Web_ST` → `builds/web/st/`, `Web_MT` → `builds/web/mt/`, copies `web/index.html` + `web/coi-serviceworker.js` + `.nojekyll`, and optionally exports Linux/Windows/macOS desktop zips into `builds/desktop/`.

- [ ] **Step 4: Export dual MT/ST WebAssembly + Linux desktop test build and verify with Playwright Chromium**
  Run: `bash /workspace/living-settlement-sim/tools/export_all.sh --target web && node /workspace/living-settlement-sim/tools/verify_web.cjs --dist /workspace/living-settlement-sim/builds/web`
  Expected: `status: "ok"`, both `st` (iOS/plain-HTTP) and `mt` (isolated multi-threaded) verified with `0` console/page/external errors! Also run `bash /workspace/living-settlement-sim/tools/export_all.sh --target linux` to confirm native desktop export compiles cleanly.

- [ ] **Step 5: Commit, create public GitHub repo `dylanstechmann/living-settlement-sim`, push `main`, enable GitHub Pages, and add the link to `dylanstechmann/README.md`**
  - Verify `secrets-guard` clean across all tracked files (`0` findings, `0` `/workspace/` or `/home/vscode/` leaks, `builds/` gitignored).
  - Run `gh repo create dylanstechmann/living-settlement-sim --public --description ...`, `git push -u origin main`, enable GitHub Pages via Actions (`ci-and-pages.yml`), and add the live URL (`https://dylanstechmann.github.io/living-settlement-sim/`) to `/workspace/dylanstechmann/README.md` (commit & push `dylanstechmann`).
