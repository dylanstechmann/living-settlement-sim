# `living-settlement-sim` Milestone 2 Implementation Plan — Voice/Keyboard Toggles, Deep Lab Benches, Multi-Day Weather & Living Activities

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Expand the live `living-settlement-sim` vertical slice with optional client-side STT & TTS voice controls featuring explicit Keyboard-Only / Voice toggles, full interactive lab benches (Bioprinting, Regenerative Medicine, Artificial Womb, Diaper-Changing Machine, Kitchen), dynamic multi-day Florida storm & heatwave weather sequences, animated 3D surface activities (Animal Training Pen, Jolt Soccer/Tennis Court, Weightlifting Rack), and backward-compatible `save/2` persistence across both Dual MT/ST WebAssembly and native desktop builds.

**Architecture:** All new simulation mechanics live in pure deterministic `RefCounted` GDScript classes under `project/sim_core/` (`BioLabsSim`, `KitchenSim`, `RecreationAndAnimalsSim`, upgraded `WeatherEngine`, `DialogueRouter`, and `SettlementSim`) with zero rendering dependencies. Voice input/output (`VoiceBridge`) cleanly abstracts browser Web Speech API (`SpeechRecognition` + `speechSynthesis`) and native desktop (`DisplayServer.tts_speak` + opt-in loopback-only local STT/LLM endpoint) behind independent `stt_enabled` / `tts_enabled` toggles that default to Keyboard-Only (`false` / `false`) and never block typing. Interactive 3D benches, animated companions, Jolt ball physics, and barbell rigs layer cleanly onto Milestone 1's `WorldBuilder`, `ConsequenceVfx`, `HudController`, `SettlementMain`, and `window.__LIVING_SETTLEMENT__` Web bridge.

**Tech Stack:** Godot `4.7.2-stable` + Jolt Physics, pure GDScript, WebGL 2 (`gl_compatibility`, WebGPU-forward `StandardMaterial3D`), browser Web Speech API (`SpeechRecognition`/`speechSynthesis`), Godot `DisplayServer` native TTS, dual MT/ST WebAssembly (`coi-serviceworker.js`), Playwright Chromium E2E.

**Spec:** [2026-12-03-living-settlement-sim-design.md](../specs/2026-12-03-living-settlement-sim-design.md)

## Global Constraints

- 100% open-source & zero backend compute: MIT license, zero GitHub server compute, zero external CDN/API/network fetches at runtime (default STT/TTS/LLM paths are 100% local/client-side; optional localhost bridge rejects non-loopback hosts unless explicitly configured).
- Engine & portability pins: Godot `4.7.2-stable`, pure GDScript (no C#), `physics/3d/physics_engine="Jolt Physics"`, `StandardMaterial3D` with `vertex_color_use_as_albedo = false` on primitive meshes (WebGL 2 & future WebGPU safe).
- Keyboard-first voice ergonomics: `stt_enabled = false` and `tts_enabled = false` by default; toggling STT/TTS ON or OFF never disables keyboard typing in the Robot Chat Drawer, never auto-prompts for microphone permission on boot, and degrades gracefully if browser STT/TTS is unsupported or denied.
- Zero artificial safety lockouts: Every M2 lab console, diaper machine bench, artificial womb failover bench, and weightlifting rack warns honestly via `HazardEngine` (`amber`/`red`) and executes real simulated physical/biological/financial failure consequences without clamping or banning player choices.
- Provenance & framing: Personal hobby/learning project with AI-assisted development disclosure; all synthetic biology, artificial-womb, and diaper-machine mechanics carry explicit `illustrative_biology_model` or `open_reference_estimate` provenance tags with zero clinical or physical certification claims; never mutate frozen sibling repos; zero absolute host or home-directory paths in any committed file.

## Review Focus

1. **Keyboard-first & safe STT/TTS toggles (Tasks 4, 6, 7):** Boot defaults to `stt_enabled = false` and `tts_enabled = false` with zero mic prompts; toggling STT or TTS off immediately halts listening/speech while keyboard input remains 100% responsive; unsupported or `NotAllowedError`-throwing browser speech APIs degrade cleanly with an inline status badge and zero console/page errors.
2. **Zero artificial safety lockouts across M2 labs & gym (Tasks 2, 3, 6, 7):** Extreme inputs on Bioprinting (`400 kPa`, `95 °C`, `200 mW/cm²` UV), Regen Incubator (`46 °C`), Artificial Womb (redundant failover bypass), Diaper Machine (`180 N` uncalibrated clamp), and Weightlifting (`220 kg` fatigued lift) are stored verbatim, emit amber/red `HazardEngine` alerts, and execute real failure consequences with finite, non-negative state.
3. **Zero external network calls at runtime (Tasks 4, 7):** Default STT/TTS and deterministic `DialogueRouter` make zero HTTP/WebSocket requests; optional local LLM/STT endpoint enforces loopback (`127.0.0.1` / `localhost`) validation by default; Playwright verifies `0` external network requests.
4. **Backward-compatible `save/1` → `save/2` atomic load (Task 3, 6, 7):** Loading a Milestone 1 `living-settlement-sim/save/1` JSON succeeds and cleanly initializes M2 subsystems to safe defaults; corrupt or schema-invalid `save/2` payloads return `{ok: false}` leaving every M1 and M2 field completely untouched; paused-save `Autonomy %` fractions (`last_power_self_frac`, `last_water_self_frac`, `last_food_self_frac`) now persist cleanly.
5. **Multi-day storm sequences & 3D activity bounds stability (Tasks 1, 3, 5, 7):** Running `storm_3d_fl` (3-day Florida tropical storm) or `heatwave_3d` across `+24h`/`+72h` triggers exact `settlement-007` outage windows (including Day 1 `19:00–22:00` water makeup outage and Day 2 7-hour squall), keeps kitchen spoilage/animal care/Jolt ball coordinates bounded and finite (never tunneling to `NaN`/`Inf`), and keeps all 9 Milestone 1 headless test suites green.

---

### Task 1: Milestone 2 Portfolio Sync (`catalog.json` v2 Anchors) & Dynamic Multi-Day Weather Sequences

**Files:**
- Modify: `tools/sync_portfolio_data.py`
- Regenerate: `project/data/catalog.json`, `project/data/assets-manifest.json`
- Modify: `project/sim_core/weather_engine.gd`
- Modify: `project/tests/test_catalog_sync.gd`
- Create/Test: `project/tests/test_weather_sequences.gd`

**Interfaces:**
- Consumes: Read-only sibling artifacts under `../portfolio-settlement-007-2026-12-02/artifacts/` (`rural-fl-multiday-storm-and-30d-nutrient-ledger.json`, `womb-transient-bus-failover-hysteresis-audit.json`, `bioprinting-virtual-cell-exchange-bundle.json`, `regen-virtual-cell-adapters.json`).
- Produces:
  - `project/data/catalog.json` additive top-level keys (preserving all existing M1 keys/anchors unchanged!):
    - `verified_anchors` additions: `womb_mean_service_fraction` (`0.973843`), `womb_min_service_fraction` (`0.75`), `womb_max_shortfall_ratio` (`0.25`), `fl_storm_day1_outage_hours` (`4`), `fl_storm_day2_outage_hours` (`7`), `regen_virtual_cell_adapter_count` (`11`), `bioprint_hypothesis_count` (`2`).
    - `lab_benches`: Array of metadata entries (`bioprinting_bench`, `regen_incubator_bench`, `artificial_womb_bench`, `diaper_machine_m01_gantry`, `kitchen_galley`) with `id`, `name`, `zone`, `unit_cost_usd`, `mass_kg`, `power_kw`, `provenance`, `material_class`, `disclaimer`.
    - `regen_adapters`: Array of the verified adapter IDs (`cellgemma`, `arc-state-st`, `arc-state-se`, `arc-stack`, `tahoe-x1`, `luna`, `c2s-scale`, `omtx`, `bionemo-nim`, `fold-japanfold`) tagged `verified_settlement_007` (dry-run metadata only).
    - `diaper_machine_concepts`: Array (`M01_gantry`, `M02_changepod`, `M03_robonanny`, `M09_neopod`) tagged `open_reference_estimate`.
    - `weather_sequences`: Array (`storm_3d_fl`, `heatwave_3d`) defining deterministic multi-day hourly regime/outage/makeup-outage schedules.
  - `WeatherEngine` additions:
    - `active_sequence_id: String = ""` (`""` | `"storm_3d_fl"` | `"heatwave_3d"`), `sequence_start_h: float = 0.0`, `sequence_elapsed_h: float = 0.0`, `sequence_duration_h: float = 0.0`.
    - `start_sequence(seq_id: String, now_h: float) -> bool`, `clear_sequence() -> void`, `step_sequence(now_h: float) -> Dictionary` (`{active, sequence_id, day_label, regime, grid_solar_outage, water_makeup_outage, heatwave_temp_bonus_c, remaining_h}`).
    - `is_water_makeup_outage(now_h: float = -1.0) -> bool`, `get_sequence_status() -> Dictionary`, `to_save_dict() -> Dictionary`, `from_save_dict(d: Dictionary) -> bool`.
    - `ambient_temp_c(hour_of_day: float)` adds `+10.5 °C` during active `"heatwave_3d"` peaks (`38–42 °C` afternoon highs).

- [ ] **Step 1: Write failing `project/tests/test_weather_sequences.gd` and extend `test_catalog_sync.gd`**
  Assert:
  - `catalog.json` contains all M1 anchors unchanged plus the new M2 `verified_anchors`, `lab_benches`, `regen_adapters`, `diaper_machine_concepts`, and `weather_sequences` with explicit `provenance` tags and zero host path leaks.
  - `WeatherEngine.start_sequence("storm_3d_fl", 0.0)` transitions deterministically through Day 1 `15:00–19:00` `convective_storm` + `19:00–22:00` `water_makeup_outage == true`, Day 2 `12:00–19:00` `hurricane_squall` (`is_delivery_delayed() == true`), and clears cleanly after `72.0 h`.
  - `WeatherEngine.start_sequence("heatwave_3d", 0.0)` pushes `ambient_temp_c(15.0) >= 38.0` and clears after `72.0 h`.
  - `to_save_dict()` / `from_save_dict()` round-trips sequence state cleanly.

- [ ] **Step 2: Run sync check and headless tests to verify FAIL**
- [ ] **Step 3: Update `tools/sync_portfolio_data.py` (live + pinned-offline parity), emit `catalog.json` & `assets-manifest.json`, and upgrade `project/sim_core/weather_engine.gd`**
- [ ] **Step 4: Run `python3 -B tools/sync_portfolio_data.py --check` and full headless test suite (`10/10` suites PASS)**
- [ ] **Step 5: Commit** (`feat(sim_core): sync M2 settlement-007 lab/weather anchors and add multi-day weather sequences`)

---

### Task 2: `BioLabsSim` (Bioprinting, Regen Med, Artificial Womb, Diaper Machine) & `KitchenSim`

**Files:**
- Create: `project/sim_core/bio_labs_sim.gd`
- Create: `project/sim_core/kitchen_sim.gd`
- Test: `project/tests/test_bio_labs_and_kitchen.gd`

**Interfaces:**
- Consumes: `HazardEngine`, `HydroponicCropSim`, `ResearchEconomySim`, `project/data/catalog.json` (`lab_benches`, `regen_adapters`, `diaper_machine_concepts`).
- Produces:
  - `BioLabsSim` (`class_name BioLabsSim extends RefCounted`):
    - **Bioprinting Workbench (`bioprinting` dict):** `active_batch: String`, `progress_pct: float`, `nozzle_pressure_kpa: float = 65.0`, `printhead_temp_c: float = 37.0`, `uv_crosslink_mw_cm2: float = 18.0`, `sterility_pct: float = 100.0`, `cell_viability_pct: float = 94.0`, `completed_constructs: int = 0`, `failed_constructs: int = 0`, `set_bioprint_controls(pressure_kpa, temp_c, uv_mw, sterile_hood_on)` (unclamped — Review Focus #2!), `start_bioprint_batch(construct_id: String) -> Dictionary`.
    - **Regenerative Medicine / Virtual-Cell Bench (`regen` dict):** `selected_adapter: String = "cellgemma"`, `incubator_temp_c: float = 37.0`, `incubator_co2_pct: float = 5.0`, `media_freshness_pct: float = 100.0`, `assay_progress_pct: float = 0.0`, `completed_assays: int = 0`, `contaminated: bool = false`, `set_regen_controls(adapter_id, temp_c, co2_pct)` (unclamped!), `start_regen_assay(econ: ResearchEconomySim) -> Dictionary`, `refresh_culture_media() -> void`.
    - **Artificial Womb Failover & Hysteresis Bench (`womb` dict — explicitly synthetic dimensionless life-support bus bench):** `redundancy_enabled: bool = true`, `failover_threshold_v: float = 0.85`, `hysteresis_band: float = 0.05`, `perfusate_temp_c: float = 37.0`, `service_fraction: float = 1.0`, `fault_latched: bool = false`, `set_womb_controls(redundancy_on, threshold_v, hysteresis, perfusate_temp_c)` (unclamped!), `reset_womb_latch(hazards: HazardEngine = null) -> void`.
    - **Diaper-Changing Machine Prototype Bench (`diaper` dict — M01–M09 concept bench):** `selected_concept: String = "M01_gantry"`, `actuator_force_n: float = 18.0`, `dryer_temp_c: float = 38.0`, `sensors_calibrated: bool = true`, `cartridge_supplies: int = 24`, `cycles_passed: int = 0`, `cycles_faulted: int = 0`, `jammed: bool = false`, `set_diaper_controls(concept_id, force_n, dryer_temp_c, sensors_calibrated)` (unclamped!), `run_diaper_test_cycle(hazards: HazardEngine, now_h: float) -> Dictionary`, `clear_diaper_jam(hazards: HazardEngine = null) -> void`.
    - `compute_electrical_load_kw() -> float`, `compute_water_demand_l(dt_h: float) -> float`, `step_hours(dt_h: float, power_frac: float, water_frac: float, robot_bio_boost: float, hazards: HazardEngine, now_h: float) -> Dictionary` (returns `{electrical_kw, water_demand_l, research_points_gained, constructs_delta, assays_delta}`).
    - `get_status_summary() -> String`, `to_save_dict() -> Dictionary`, `from_save_dict(d: Dictionary) -> bool`.
  - `KitchenSim` (`class_name KitchenSim extends RefCounted`):
    - State: `raw_food_kg: float = 6.0`, `prepared_meals: float = 8.0`, `spoiled_food_kg: float = 0.0`, `fridge_temp_c: float = 4.0`, `fridge_enabled: bool = true`, `crew_nutrition_pct: float = 95.0`, `crew_hydration_pct: float = 95.0`, `crew_stamina_pct: float = 95.0`, `meals_cooked_total: int = 0`.
    - Methods: `cook_meals(count: int, hydro: HydroponicCropSim = null, power_frac: float = 1.0) -> Dictionary` (converts `hydro.harvested_food_kg` + `raw_food_kg` into `prepared_meals`), `consume_meal(econ: ResearchEconomySim = null) -> Dictionary` (restores nutrition & stamina), `compute_electrical_load_kw() -> float`, `compute_water_demand_l(dt_h: float) -> float`, `step_hours(dt_h: float, power_frac: float, water_frac: float, hydro: HydroponicCropSim, econ: ResearchEconomySim, robot_kitchen_boost: float, hazards: HazardEngine, now_h: float) -> Dictionary` (fridge power loss raises `fridge_temp_c` and spoils `prepared_meals` + raises `kitchen_spoilage` hazard; zero lockouts!), `to_save_dict() -> Dictionary`, `from_save_dict(d: Dictionary) -> bool`.

- [ ] **Step 1: Write failing `project/tests/test_bio_labs_and_kitchen.gd`**
  Assert:
  - Nominal bioprint batch completes and awards Research Points; Review Focus #2 extreme `400 kPa` + `95 °C` + `200 mW/cm²` UV stores verbatim, drops `cell_viability_pct`, raises `bioprint_viability_collapse` hazard, and fails batch.
  - Regen incubator at `46 °C` stores verbatim, triggers `regen_culture_contaminated` hazard, and `refresh_culture_media()` recovers cleanly.
  - Artificial Womb with `redundancy_enabled = false` during power dip (`power_frac < 0.8`) drops `service_fraction`, latches `fault_latched = true`, raises red `womb_bus_failover_fault`, and resets cleanly via `reset_womb_latch()`.
  - Diaper machine test cycle at `180 N` + `sensors_calibrated = false` runs without lockout, raises red `diaper_pinch_force_hazard`, increments `cycles_faulted`, and jams cleanly.
  - Kitchen cooks harvested hydroponic food into meals; turning off fridge (`fridge_enabled = false` or `power_frac = 0.0`) warms `fridge_temp_c` and spoils stored meals with `kitchen_spoilage` warning.

- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Implement `project/sim_core/bio_labs_sim.gd` and `project/sim_core/kitchen_sim.gd`**
- [ ] **Step 4: Run headless tests (`11/11` suites PASS)**
- [ ] **Step 5: Commit** (`feat(sim_core): add BioLabsSim and KitchenSim with zero-lockout failure consequences`)

---

### Task 3: `RecreationAndAnimalsSim` & `SettlementSim` M2 Integration (`save/1` → `save/2` Atomic Compatibility)

**Files:**
- Create: `project/sim_core/recreation_animals_sim.gd`
- Modify: `project/sim_core/settlement_sim.gd`
- Test: `project/tests/test_recreation_animals_and_save_v2.gd`

**Interfaces:**
- Consumes: `WeatherEngine`, `HazardEngine`, `KitchenSim`, `BioLabsSim`, `RobotFleetSim`, `PowerWaterThermalSim`, `HydroponicCropSim`, `DroneFabSim`, `ResearchEconomySim`, `CampusLayoutModel`.
- Produces:
  - `RecreationAndAnimalsSim` (`class_name RecreationAndAnimalsSim extends RefCounted`):
    - **Animals (`animals: Array[Dictionary]`):** `"rover-01"` (Border Collie companion) and `"clover-02"` (dwarf dairy goat) with `id`, `name`, `species`, `obedience_pct`, `hunger_pct`, `hydration_pct`, `health_pct`, `mood_pct`, `sheltered: bool`, `last_command: String`.
    - Methods: `train_animal(animal_id: String, drill: String) -> Dictionary` (`"sit"`, `"heel"`, `"fetch"`, `"agility"` — raises obedience & mood, lowers energy/raises hunger), `feed_animals(kitchen: KitchenSim) -> Dictionary`, `toggle_pen_shelter(sheltered: bool) -> void` (leaving animals unsheltered during `convective_storm`/`hurricane_squall` or `heatwave_3d` drops `health_pct`/`mood_pct` and raises `animal_weather_exposure` amber/red hazard — no lockout!).
    - **Sports Court (`sports: Dictionary`):** `mode: String = "soccer"` (`"soccer"` | `"tennis"`), `player_score: int = 0`, `robot_score: int = 0`, `rallies_completed: int = 0`, `record_kick(power: float, by_robot: bool = false) -> Dictionary`, `record_goal(scorer: String) -> void`, `set_sport_mode(mode: String) -> bool`.
    - **Weightlifting Rack (`gym: Dictionary`):** `barbell_load_kg: float = 60.0` (unclamped `20.0..300.0`!), `player_strength_index: float = 100.0`, `player_fatigue_pct: float = 0.0`, `reps_completed: int = 0`, `strain_warning_active: bool = false`, `set_barbell_load_kg(load_kg: float) -> void`, `perform_lift_set(reps: int, kitchen: KitchenSim, hazards: HazardEngine, now_h: float) -> Dictionary` (Review Focus #2: `220 kg` lift while fatigued succeeds/fails honestly without banning the attempt, raising amber/red `gym_overload_strain` hazard and draining stamina/adding fatigue!).
    - `step_hours(dt_h: float, weather: WeatherEngine, kitchen: KitchenSim, robot_animal_h: float, robot_sports_h: float, robot_gym_h: float, hazards: HazardEngine, now_h: float) -> Dictionary`.
    - `to_save_dict() -> Dictionary`, `from_save_dict(d: Dictionary) -> bool`.
  - `SettlementSim` M2 upgrades:
    - Owns `bio_labs: BioLabsSim`, `kitchen: KitchenSim`, `recreation: RecreationAndAnimalsSim`, plus `voice_settings: Dictionary` (`{stt_enabled: false, tts_enabled: false, tts_rate: 1.0, provider_mode: "offline_deterministic", local_endpoint_url: "http://127.0.0.1:11434"}`).
    - Steps `weather.step_sequence(clock.sim_hours)` (feeding `water_makeup_outage` into `power_water`), sums `bio_labs` & `kitchen` electrical/water loads into `power_water.step_hours(...)`, feeds `bio_labs` Research Points into `economy.research_points`, feeds `robots` activity hours (`animal_training_h`, `recreation_h`, `strength_training_h`, `kitchen_work_h`, `research_rate_bonus`) into `bio_labs`, `kitchen`, and `recreation`.
    - `SAVE_SCHEMA := "living-settlement-sim/save/2"` (with full backward-compatible migration for `"living-settlement-sim/save/1"`!). Also serializes `last_power_self_frac`, `last_water_self_frac`, `last_food_self_frac`, `weather_sequence`, `bio_labs`, `kitchen`, `recreation`, and `voice_settings` atomically!

- [ ] **Step 1: Write failing `project/tests/test_recreation_animals_and_save_v2.gd`**
  Assert:
  - Animal training (`sit`/`fetch`), feeding from `KitchenSim`, and storm exposure hazard when unsheltered during `hurricane_squall`.
  - Sports court mode switch (`soccer` ↔ `tennis`) + kick/goal tracking; Weightlifting `220 kg` overloaded lift raises `gym_overload_strain` without hard lockout.
  - `SettlementSim` propagates `storm_3d_fl` Day 1 water-makeup outage and Day 2 squall across `+48h` fast-forward.
  - **Review Focus #4:** Loading a genuine M1 `living-settlement-sim/save/1` payload succeeds (`ok == true`), preserves all M1 state, and safely initializes M2 subsystems; loading corrupt `save/2` returns `{ok: false}` without mutating live M1 or M2 state; paused `save/2` round-trip preserves `get_closed_loop_autonomy_pct()`!

- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Implement `project/sim_core/recreation_animals_sim.gd` and upgrade `project/sim_core/settlement_sim.gd`**
- [ ] **Step 4: Run ALL headless tests (`12/12` suites PASS — zero M1 regressions!)**
- [ ] **Step 5: Commit** (`feat(sim_core): add RecreationAndAnimalsSim, M2 SettlementSim wiring, and backward-compatible save/2`)

---

### Task 4: `VoiceBridge` (Keyboard-Only / STT / TTS Toggles + Loopback Provider Seam) & M2 `DialogueRouter`

**Files:**
- Create: `project/scripts/voice_bridge.gd`
- Modify: `project/sim_core/dialogue_router.gd`
- Test: `project/tests/test_voice_bridge_and_m2_dialogue.gd`

**Interfaces:**
- Consumes: `SettlementSim`, `DialogueRouter`, `JavaScriptBridge` (when `OS.has_feature("web")`), `DisplayServer` (native desktop TTS, guarded in headless).
- Produces:
  - `VoiceBridge` (`class_name VoiceBridge extends Node`):
    - Signals: `settings_changed(settings: Dictionary)`, `stt_state_changed(listening: bool, status_text: String)`, `stt_interim_received(text: String)`, `stt_final_received(text: String)`, `tts_state_changed(speaking: bool, text: String)`.
    - State (Keyboard-Only default!):
      - `stt_enabled: bool = false`
      - `tts_enabled: bool = false`
      - `tts_rate: float = 1.0` (`0.6..1.8`)
      - `provider_mode: String = "offline_deterministic"` (`"offline_deterministic"` | `"local_loopback_llm"`)
      - `local_endpoint_url: String = "http://127.0.0.1:11434"`
      - `is_listening: bool = false`, `is_speaking: bool = false`, `stt_supported: bool`, `tts_supported: bool`, `status_message: String`, `last_stt_transcript: String`, `last_tts_spoken_text: String`, `tts_spoken_count: int = 0`.
    - Methods:
      - `setup(p_sim: SettlementSim) -> void` (syncs from `sim.voice_settings` without requesting mic permissions!).
      - `set_stt_enabled(enabled: bool) -> Dictionary` (turning `false` immediately stops listening; turning `true` checks capability without auto-recording until user triggers `start_listening()`).
      - `set_tts_enabled(enabled: bool) -> Dictionary` (turning `false` immediately stops active speech via `stop_speaking()`).
      - `set_keyboard_only_mode() -> Dictionary` (convenience one-click preset: sets `stt_enabled = false`, `tts_enabled = false`, stops listening & speaking).
      - `set_tts_rate(rate: float) -> void`, `set_provider_mode(mode: String, endpoint_url: String = "") -> Dictionary` (**Review Focus #3:** validates `endpoint_url` is strictly loopback `http://127.0.0.1...` or `http://localhost...`; rejects remote non-loopback URLs with `{ok: false, reason: "loopback_only_enforced"}`!).
      - `start_listening() -> Dictionary` (requires `stt_enabled == true`; gracefully handles unavailable/denied STT without throwing or blocking keyboard input), `stop_listening() -> void`.
      - `speak_reply(text: String) -> bool` (no-op returning `false` when `tts_enabled == false`; invokes browser `window.__LIVING_SETTLEMENT_VOICE__.speak(text, rate)` on Web or `DisplayServer.tts_speak(...)` on native non-headless desktop; tracks `last_tts_spoken_text` & `tts_spoken_count` cleanly in headless tests too!).
      - `stop_speaking() -> void`.
      - `simulate_stt_transcript(text: String, is_final: bool = true) -> bool` (ignores if `not stt_enabled`, emits `stt_interim_received` or `stt_final_received` when enabled so tests & Playwright verify full STT → `DialogueRouter` → TTS round-trip!).
      - `get_settings() -> Dictionary` (persists straight into `sim.voice_settings`).
  - `DialogueRouter` M2 additions:
    - Live telemetry queries for Bioprinting (`"report bioprinting"` / `"bioprint status"`), Regen Med (`"report regen lab"` / `"virtual cell status"`), Artificial Womb (`"womb status"` / `"failover status"`), Diaper Machine (`"diaper machine status"`), Kitchen (`"kitchen status"` / `"how many meals"`), Animals (`"animal status"`), and Weather Sequences (`"weather status"`).
    - Keeps all M1 commands (`follow me`, `stay here`, `report your progress on drone fabrication`, `dock`, `recharge`, `clean`, `tend grow room`, `weightlifting`, `soccer`, `train animals`, etc.) 100% green!

- [ ] **Step 1: Write failing `project/tests/test_voice_bridge_and_m2_dialogue.gd`**
  Assert:
  - **Review Focus #1:** Fresh `VoiceBridge` defaults to `stt_enabled == false`, `tts_enabled == false`, `is_listening == false`; `speak_reply("hello")` returns `false` when TTS is off; `simulate_stt_transcript("status")` is ignored when STT is off; toggling `set_tts_enabled(true)` enables `speak_reply(...)`; toggling `set_stt_enabled(true)` enables `simulate_stt_transcript(...)` -> emits `stt_final_received`; calling `set_keyboard_only_mode()` immediately sets both `false`, stops active listening/speaking, and updates `sim.voice_settings`.
  - **Review Focus #3:** `set_provider_mode("local_loopback_llm", "https://api.example.com/v1")` is rejected (`reason == "loopback_only_enforced"`), whereas `"http://127.0.0.1:11434"` is accepted cleanly.
  - `DialogueRouter` dynamically reports live `BioLabsSim` (bioprint progress/viability, regen adapter, womb service fraction, diaper cycles), `KitchenSim` (meals/fridge temp), and `RecreationAndAnimalsSim` (animal obedience/sports score/gym load) values.

- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Implement `project/scripts/voice_bridge.gd` and upgrade `project/sim_core/dialogue_router.gd`**
- [ ] **Step 4: Run ALL headless tests (`13/13` suites PASS)**
- [ ] **Step 5: Commit** (`feat(voice): add VoiceBridge with keyboard/STT/TTS toggles and M2 DialogueRouter live lab reports`)

---

### Task 5: 3D M2 Lab Benches, Animated Animal Companions, Jolt Soccer/Tennis Ball, Weightlifting Rig & VFX

**Files:**
- Modify: `project/scripts/world_builder.gd`
- Create: `project/scripts/activity_entities_3d.gd`
- Modify: `project/scripts/consequence_vfx.gd`
- Test: `project/tests/test_m2_world_and_activities_3d.gd`

**Interfaces:**
- Consumes: `SettlementSim`, `WorldBuilder`, `PlayerController`, `RobotVisual3D`.
- Produces:
  - `WorldBuilder` M2 additions (preserving all M1 coordinates, doorways, ladders, stairs, and `MultiMeshInstance3D` batches!):
    - Distinct interactive bench structures & consoles inside `bio_wing`, `bioprinting_lab`, `regen_lab`, and `kitchen`: `BioprintingBench` (`bioprint_bench`), `RegenIncubatorBench` (`regen_bench`), `ArtificialWombBench` (`womb_bench`), `DiaperMachineBench` (`diaper_bench`), plus `KitchenGalley` (`kitchen_counter` upgraded with fridge/prep visual indicators), and surface interactables for `AnimalPenGate` (`animal_pen`), `SportsCourtBall` (`sports_court`), and `WeightliftingRack` (`gym_rack`).
    - All primitive meshes enforce `vertex_color_use_as_albedo = false` (only `create_ao_box_mesh()` uses vertex AO).
  - `ActivityEntities3D` (`class_name ActivityEntities3D extends Node3D`):
    - `setup(p_sim: SettlementSim, p_world_builder: WorldBuilder) -> void`
    - **Animals (`Animal_rover-01`, `Animal_clover-02`):** Procedural articulated quadruped meshes roaming inside the surface fenced `animal_pen` bounds (`x ∈ [-21.5, -14.5], z ∈ [-13.5, -6.5]`), wagging/moving toward trainer when trained, moving under the pen lean-to roof when `sheltered == true`, and displaying floating status `Label3D`.
    - **Interactive Jolt Ball (`SportsBall3D`, `RigidBody3D`):** Spawned at `sports_court` (`(18.0, 0.35, -10.0)`), `kick_ball(direction: Vector3, impulse: float)` applies real Jolt impulse (or kinematic fallback outside physics frames), clamps/resets back onto the court if ever pushed past parcel bounds (`Review Focus #5`: finite position guaranteed!), switches visual radius/color cleanly between `"soccer"` and `"tennis"`, and detects goal crossings!
    - **Interactive Weightlifting Rig (`WeightliftingRig3D`):** Procedural squat rack + barbell whose visible plate stacks scale dynamically with `sim.recreation.gym["barbell_load_kg"]` (`20..220+ kg`) and animates vertical lift reps on `trigger_lift_animation()`!
    - `step_activities(dt: float, player_pos: Vector3, robot_visuals: Dictionary = {}) -> Dictionary` (returns `{ball_position, ball_speed, animal_positions, barbell_plate_pairs, lift_anim_active}`).
  - `ConsequenceVfx` M2 additions:
    - Updates bio-lab status lights (amber/red on `bioprint_viability_collapse`, `regen_culture_contaminated`, `womb_bus_failover_fault`, `diaper_pinch_force_hazard`), kitchen fridge warning beacon on `kitchen_spoilage`, and warm golden-orange heatwave sky/sun tint during `heatwave_3d`!

- [ ] **Step 1: Write failing `project/tests/test_m2_world_and_activities_3d.gd`**
  Assert:
  - `WorldBuilder` spawns `bioprint_bench`, `regen_bench`, `womb_bench`, `diaper_bench`, `animal_pen`, `sports_court`, and `gym_rack` interactables with WebGL 2 safe materials.
  - `ActivityEntities3D` spawns both animated animals inside pen bounds, moves them toward shelter when `toggle_pen_shelter(true)` is called, kicks `SportsBall3D` cleanly while keeping coordinates finite and inside court/parcel bounds, and updates `barbell_plate_pairs` when `set_barbell_load_kg(200.0)` is set.
  - `ConsequenceVfx` updates heatwave sun tint during `heatwave_3d` and lights bio/kitchen hazard beacons cleanly.

- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Update `world_builder.gd`, `consequence_vfx.gd`, and implement `project/scripts/activity_entities_3d.gd`**
- [ ] **Step 4: Run ALL headless tests (`14/14` suites PASS) + `main.tscn --quit-after 3` clean**
- [ ] **Step 5: Commit** (`feat(world): add M2 lab benches, animated animals, Jolt sports ball, weightlifting rig, and heatwave VFX`)

---

### Task 6: M2 HUD Consoles, Keyboard/STT/TTS Chat Toggles, Root `main.gd` & JS Bridge Wiring

**Files:**
- Modify: `project/scripts/hud_controller.gd`
- Modify: `project/scripts/main.gd`
- Modify: `project/scenes/main.tscn`
- Test: `project/tests/test_m2_ui_and_voice_controls.gd`

**Interfaces:**
- Consumes: `SettlementSim`, `VoiceBridge`, `ActivityEntities3D`, `HudController`, `PlayerController`.
- Produces:
  - **Robot Chat Drawer Voice Controls (Honoring User Request):**
    - Explicit toggle row at the top of `RobotChatDrawer` AND mirrored in `SettingsSavePanel`:
      - `Mode: [Keyboard Only]` preset button (one-click disables STT & TTS),
      - `[ ] STT Mic` CheckButton + `Speak [Mic]` push-to-talk button (enabled only when `stt_enabled == true`),
      - `[ ] TTS Voice` CheckButton + `Stop Audio` button + `Rate` selector,
      - Live voice status pill (`"Keyboard Only (STT/TTS Off)"`, `"Mic Ready - Keyboard Active"`, `"Listening..."`, `"Browser STT Unavailable - Keyboard Active"`).
    - Typing into the keyboard `LineEdit` ALWAYS remains enabled and submits identically whether STT/TTS are on or off!
    - When `tts_enabled == true`, robot replies automatically invoke `voice_bridge.speak_reply(reply)`.
    - When `stt_enabled == true` and `voice_bridge.stt_final_received` fires, the recognized transcript routes cleanly into `submit_chat_message(selected_robot, transcript)`!
  - **Three New M2 Interactive Consoles (dark-slate styled, `X Close [Esc]`, zero tofu glyphs, zero artificial safety lockouts, Review Focus #5 input capture):**
    - `BioLabsPanel` (`"bio_labs"`): Tabbed or sectioned live console for **Bioprinting**, **Regenerative Medicine / Virtual-Cell**, **Artificial Womb Failover Bench**, and **Diaper Machine Prototype Bench** (all sliders/SpinBoxes with `.apply()`, live viability/service-fraction/jam gauges, amber/red hazard warnings, zero lockouts!).
    - `KitchenPanel` (`"kitchen"`): Raw/harvested food stock, `Cook Meals`, `Eat Meal`, `Fridge ON/OFF` override (zero lockout!), fridge temp & spoilage warning, crew nutrition/hydration/stamina bars.
    - `ActivitiesPanel` (`"activities"`): **Animal Training Pen** (train `Rover-01`/`Clover-02`, `Feed Animals`, `Shelter ON/OFF`), **Sports Court** (`Soccer`/`Tennis`, `Kick Ball`), and **Weightlifting Rack** (`Load 20..300 kg` SpinBox + `Lift Set` button with zero lockout + live fatigue/strain alerts).
  - **Top Bar M2 additions:** Multi-day sequence options in Weather dropdown (`Clear`, `Cloudy`, `Storm`, `Squall`, `3d FL Storm`, `3d Heatwave`), quick panel launcher buttons (`Labs`, `Kitchen`, `Yard`) keeping single/compact 2-row fit at `1280×720` with `FOCUS_NONE`!
  - **Extended `window.__LIVING_SETTLEMENT__` JS Bridge (`main.gd`):**
    - Additive live properties: `voiceSettings` (`{stt_enabled, tts_enabled, tts_rate, provider_mode}`), `lastTtsText`, `weatherSequence` (`active_sequence_id`), `bioLabsSummary`, `kitchenSummary`, `activitiesSummary`.
    - Additive callable methods: `setVoiceSettings(sttEnabled, ttsEnabled, ttsRate?)`, `setKeyboardOnlyMode()`, `simulateVoiceInput(text)`, `startWeatherSequence(seqId)`, `setBioprintControls(pressureKpa, tempC, uvMw, hoodOn)`, `runDiaperCycle(forceN, calibrated)`, `cookMeals(count)`, `trainAnimal(animalId, drill)`, `kickBall(power)`, `performLift(loadKg, reps)`.

- [ ] **Step 1: Write failing `project/tests/test_m2_ui_and_voice_controls.gd`**
  Assert:
  - Opening `"chat"` defaults to Keyboard-Only (`stt_enabled == false`, `tts_enabled == false`); typing works cleanly without speaking TTS; toggling `TTS` ON speaks replies; toggling `STT` ON routes `voice_bridge.simulate_stt_transcript("report bioprinting")` into live chat + TTS; clicking `Keyboard Only` immediately disables both STT & TTS while keyboard typing continues working!
  - Opening `"bio_labs"`, `"kitchen"`, and `"activities"` sets `player.ui_captures_input == true` and all buttons use crisp ASCII (`X Close [Esc]`, zero tofu glyphs).
  - Unsafe inputs in `BioLabsPanel` (`400 kPa` bioprint, `180 N` uncalibrated diaper cycle), `KitchenPanel` (`fridge = false`), and `ActivitiesPanel` (`220 kg` lift) execute without lockouts and raise hazards.
  - All new `window.__LIVING_SETTLEMENT__` bridge fields & methods execute cleanly via `invoke_bridge_method(...)`.

- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Upgrade `hud_controller.gd`, `main.gd`, and `scenes/main.tscn` (wiring `VoiceBridge` + `ActivityEntities3D`)**
- [ ] **Step 4: Run ALL headless tests (`15/15` suites PASS) + `main.tscn --quit-after 5` exit `0` with zero warnings/errors**
- [ ] **Step 5: Commit** (`feat(ui): add Keyboard/STT/TTS chat toggles, Bio/Kitchen/Activities consoles, and M2 JS bridge`)

---

### Task 7: Web Speech STT/TTS Bridge in `web/index.html`, Re-Export All Targets & Extended Playwright E2E

**Files:**
- Modify: `web/index.html`
- Modify: `tools/verify_web.cjs`
- Modify: `README.md`

**Interfaces:**
- Produces:
  - `window.__LIVING_SETTLEMENT_VOICE__` inside `web/index.html` (100% client-side, zero external scripts/fetches):
    - `getCapabilities()` -> `{sttSupported, ttsSupported}`
    - `speak(text, rate)` -> wraps `window.speechSynthesis` safely (`cancel()` + `SpeechSynthesisUtterance`), catching missing/blocked APIs gracefully.
    - `stopSpeaking()` -> calls `window.speechSynthesis.cancel()`.
    - `startListening(onInterim, onFinal, onStatus)` -> wraps `window.SpeechRecognition || window.webkitSpeechRecognition` safely (only invoked on explicit user toggle + Mic gesture; catches `NotAllowedError` / unsupported browsers cleanly and reports `"Browser STT unavailable - keyboard active"`).
    - `stopListening()` -> safely stops/aborts active recognition session.
  - Extended `tools/verify_web.cjs` Pass C M2 assertions (while keeping Pass A iOS Safari ST, Pass B1/B2/B3 COI + blocked-`sessionStorage` guard, and all M1 Pass C checks intact!):
    - Verify boot defaults to Keyboard-Only (`voiceSettings.stt_enabled === false && voiceSettings.tts_enabled === false`).
    - Toggle `setVoiceSettings(true, true)` -> call `simulateVoiceInput("report bioprinting")` -> verify live chat reply + `lastTtsText` populated -> call `setKeyboardOnlyMode()` -> verify both `false` AND keyboard `sendRobotCommand("atlas-01", "kitchen status")` succeeds with zero new TTS!
    - Trigger `setBioprintControls(400, 95, 200, false)` + `runDiaperCycle(180, false)` + `fastForward(1, false)` -> verify zero lockouts & active M2 lab hazards + capture `passC-06-bio-labs.png`!
    - Trigger `cookMeals(2)`, `trainAnimal("rover-01", "fetch")`, `kickBall(6.0)`, `performLift(180, 5)`, and `startWeatherSequence("storm_3d_fl")` -> verify live state changes & capture `passC-07-activities.png`!
    - Verify `save/1` legacy payload loads cleanly (`ok === true`) AND corrupt `save/2` is rejected atomically!
    - Verify `0` console errors, `0` page errors, `0` HTTP >= 400, `0` failed requests, `0` external network requests!

- [ ] **Step 1: Extend `tools/verify_web.cjs` with M2 Playwright E2E assertions and confirm FAIL against pre-M2 `dist/web/`**
- [ ] **Step 2: Add client-side `window.__LIVING_SETTLEMENT_VOICE__` to `web/index.html` and update `README.md` with Milestone 2 features (Keyboard/STT/TTS toggle guide, M2 labs, multi-day weather, surface activities)**
- [ ] **Step 3: Export all targets (`bash tools/export_all.sh --target all`), smoke-test Linux binary (`--headless --quit-after 3`), and run full Playwright E2E (`node tools/verify_web.cjs --dist dist/web --shots-dir dist/web-verify-screenshots`) confirming PASS with `0` errors**
- [ ] **Step 4: Visually inspect regenerated screenshots (`passA-ios-safari-st.png`, `passC-06-bio-labs.png`, `passC-07-activities.png`) confirming crisp typography and zero missing-glyph boxes**
- [ ] **Step 5: Commit** (`feat(web): add client-side Web Speech STT/TTS bridge, M2 Playwright E2E suite, and updated README`)

---

### Task 8: Final Whole-Branch Review, Polish Wave, Merge to `main`, Push & Verify Live GitHub Pages

- [ ] **Step 1: Run Final Whole-Branch Review (`pro` model) over `main..HEAD` + all deferred minors from the M2 ledger**
- [ ] **Step 2: Apply single polish wave if any Critical/Important findings emerge, then scoped re-review**
- [ ] **Step 3: Re-verify `sync_portfolio_data.py --check`, all `15/15` headless Godot test suites, `export_all.sh --target all`, Playwright `verify_web.cjs`, and `secrets-guard`**
- [ ] **Step 4: Delete M2 SDD workspace cleanly, merge `feat/milestone-2-voice-labs-activities` into `main`, push to `origin/main`, watch `CI & GitHub Pages` workflow succeed, verify live `https://dylanstechmann.github.io/living-settlement-sim/`, and update `dylanstechmann/README.md` if needed**
