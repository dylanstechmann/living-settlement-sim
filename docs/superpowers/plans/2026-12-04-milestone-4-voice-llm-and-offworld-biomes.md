# `living-settlement-sim` Milestone 4 Implementation Plan — Voice (`STT -> LLM + Tools -> TTS`) & Off-World Biome Scenarios

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver Milestone 4 from the approved design spec (`docs/superpowers/specs/2026-12-03-living-settlement-sim-design.md`): (1) a pluggable **Voice & LLM + Tools `DialogueProvider`** (`STT -> LLM + Tools -> TTS`) supporting **Offline Deterministic** (default), **Browser WebGPU / Client-Side Tool-Calling Web Worker** (lazy, zero-CDN, zero external calls), and **Local Loopback Desktop LLM** (`127.0.0.1` / `localhost` / `[::1]` OpenAI-compatible & Ollama endpoints) while keeping **Keyboard-Only (`stt_enabled = false`, `tts_enabled = false`)** as the default; and (2) a top-level **`BiomeConfig` Off-World Scenario Selector** adding pressurized **Lunar South Pole**, **Martian Lava Tube**, and **Orbital Spin-Ring** habitats alongside **Earth Underground Bell Labs (Florida)**, backed by verified `habitat-resource-sandbox` O₂ pyrolysis/PPA/Bosch (`r_O2 = 1 / (2 - alpha)`) and 43 kWe fission + scram-failover solvers, live 3D biome visuals/gravity, and backward-compatible atomic `save/4` persistence.

**Architecture:** `tools/sync_portfolio_data.py` imports read-only verified anchors from `portfolio-settlement-007-2026-12-02/artifacts/transient-bus-storage-study.json` alongside existing `deep-space-o2-pyrolysis-bosch-trade.json` into `project/data/catalog.json` (with pinned-offline CI parity). In `sim_core/`, `BiomeConfig` + `OffWorldEclssSim` model pressurized habitat atmosphere (`O2`, `CO2`, `cabin_pressure_kpa`), closed-form IUPAC O₂ recovery (`oga_sabatier_baseline`, `sabatier_plus_ppa`, `sabatier_plus_ch4_pyrolysis_mode_a`, `standalone_bosch_mode_b`), `43 kWe` fission supply + scram failover, and `290 K` passive radiator rejection at `50 K` / `200 K` / `240 K` sinks (with zero artificial safety lockouts: undersized radiators, scrubber shutdowns, or manual depressurization raise honest red `HazardEngine` alerts). `DialogueBridge` wires `VoiceBridge` (`STT`/`TTS`), `DialogueRouter` (`VALID_TOOLS`), the lazy client-side `web/llm-worker.js` WebGPU/tool-calling worker, and the strict loopback-only desktop LLM HTTP client into a unified async/sync pipeline. `WorldBuilder` and `PlayerController` apply live biome lighting, sky, surface terrain, airlock/fission/radiator 3D props, and gravity scaling (`1.0 g` Earth, `0.165 g` Lunar, `0.379 g` Mars, `0.65 g` Orbital) while keeping Earth Underground FL 100% authentic and backward compatible.

**Tech Stack:** Godot `4.7.2-stable` + Jolt Physics, pure GDScript, Python 3.12 (`tools/sync_portfolio_data.py`, `tools/local_llm_bridge.py`), Browser ES-Module Web Worker (`web/llm-worker.js`, `navigator.gpu` WebGPU detection + optional Chrome on-device `LanguageModel` API + deterministic grounded tool-calling worker), Dual MT/ST WebAssembly + Linux/Windows/macOS exports, Playwright Chromium E2E.

---

### Milestone 4 Review Focus Areas (Enforced Across All Tasks)
1. **Keyboard-Only Default & Lazy Worker Invariant:** At boot, `stt_enabled == false`, `tts_enabled == false`, `provider_mode == "offline_deterministic"`, `window.__LIVING_SETTLEMENT_LLM__.workerStarted === false`, and `window.__LIVING_SETTLEMENT_MUJOCO__.workerStarted === false`. Zero mic prompts, zero auto-speech, zero external network requests, zero CDN downloads.
2. **Strict Loopback Security & Typed Tool Validation:** `local_loopback_llm` enforces strict loopback-only URLs (`127.0.0.1`, `localhost`, `[::1]` only; rejects remote hosts, `@` userinfo, `?`/`#`, `0.0.0.0`, non-HTTP schemes, and save-file URL smuggling). Every LLM/worker response is validated strictly against `DialogueRouter.VALID_TOOLS` before executing inside `DialogueRouter.execute_tool()` — never allowing arbitrary execution or fabricated telemetry, and always falling back cleanly to `offline_deterministic` on error/timeout.
3. **Zero Artificial Player Safety Lockouts (Off-World ECLSS):** Players may undersize `radiator_area_m2`, trigger a reactor `scram_test_active`, turn down `co2_scrubber_power_kw`, or open `vent_valve_open` on off-world biomes; `OffWorldEclssSim` computes honest physics and raises red `HazardEngine` alerts (`eclss_radiator_overheat`, `eclss_co2_buildup`, `eclss_cabin_depressurization`, `eclss_o2_depletion`) rather than blocking inputs.
4. **Atomic `save/4` Backward Compatibility:** `SAVE_SCHEMA` bumps to `"living-settlement-sim/save/4"`, atomically migrating genuine `save/1`, `save/2`, AND `save/3` payloads cleanly (defaulting `biome_id = "earth_underground_fl"`, default `offworld_eclss`, and M4 `voice_settings` keys) while rejecting corrupt `save/4` payloads without mutating live state.
5. **Compact Pure-ASCII UI & Dual-Target Web/Desktop Integrity:** TopTelemetryBar stays compact (`ControlsRow <= 1220px`, `height <= 92px` at `1280x720`, `FOCUS_NONE` on all top-bar buttons, zero non-ASCII tofu glyphs), `0` host path leaks, `0` secrets, and `0` console/page/HTTP/failed/external errors across all Playwright E2E passes.

---

### Task 1: Sync Off-World `transient_bus` + `deep_space_o2` Anchors & Build `BiomeConfig` + `OffWorldEclssSim` (`sim_core/`)

**Files:**
- Modify: `tools/sync_portfolio_data.py`
- Regenerate: `project/data/catalog.json` (and verify `project/data/assets-manifest.json` unchanged)
- Copy: `docs/superpowers/plans/2026-12-04-milestone-4-voice-llm-and-offworld-biomes.md`
- Create: `project/sim_core/biome_config.gd`
- Create: `project/sim_core/offworld_eclss_sim.gd`
- Modify: `project/tests/test_catalog_sync.gd`
- Create/Test: `project/tests/test_offworld_biomes_and_eclss.gd`

**Interfaces:**
- Consumes: Read-only `../portfolio-settlement-007-2026-12-02/artifacts/transient-bus-storage-study.json` + `deep-space-o2-pyrolysis-bosch-trade.json` (with pinned offline CI constants in `tools/sync_portfolio_data.py`), `HazardEngine`.
- Produces:
  - `project/data/catalog.json` adds `transient_bus` source (`transient-bus-storage-study/1`, `habitat-resource-sandbox`) plus verified `offworld_biomes` & `eclss_architectures` sections anchored to real `settlement-007` numbers (`moon-subsurface` `43 kWe` fission / `1,422.59 kWh` Li-ion / `708 h`; `mars-subsurface` `43 kWe` fission / `1,422.33 kWh` Li-ion / `720 h`; `deep_space_o2` molar RQ `0.83095825`, `83.095825%` stoichiometric CO₂ ceiling, `50 K`=`340.595 W/m²`, `200 K`=`263.779 W/m²`, `240 K`=`180.987 W/m²`, and all 4 O₂ recovery architectures).
  - `BiomeConfig` (`class_name BiomeConfig extends RefCounted`):
    - Canonical IDs: `"earth_underground_fl"`, `"lunar_south_pole"`, `"martian_lava_tube"`, `"orbital_spin_ring"`.
    - Static catalog helpers: `get_biome_ids()`, `is_valid_biome(biome_id)`, `get_biome(biome_id) -> Dictionary` (gravity `m/s²` & `gravity_scale`, exterior `pressure_kpa`, `pressurized_habitat: bool`, `sink_temp_k`, `radiator_flux_w_per_m2`, `fission_nominal_kwe`, `battery_buffer_kwh`, `solar_multiplier`, `dust_storm_possible`, `sky_top_hex`, `sky_horizon_hex`, `ground_hex`, `fog_enabled`, `fog_color_hex`, `sun_color_hex`, `sun_energy`, `surface_title`, `provenance`).
  - `OffWorldEclssSim` (`class_name OffWorldEclssSim extends RefCounted`):
    - State: `biome_id`, `architecture_id` (`"oga_sabatier_baseline"` | `"sabatier_plus_ppa"` | `"sabatier_plus_ch4_pyrolysis_mode_a"` | `"standalone_bosch_mode_b"`), `crew_count: int = 2` (scaled per-resident or `24`-resident reference mode cleanly documented), `target_o2_recovery_pct: float` (`50.0..83.095825%`), `alpha_ch4_h2_recovery: float`, `effective_o2_recovery_pct: float`, `o2_tank_kg: float`, `o2_tank_capacity_kg: float`, `o2_net_drawdown_kg_day: float`, `o2_endurance_days: float`, `solid_carbon_kg: float`, `carbon_cartridge_mass_kg: float`, `cabin_pressure_kpa: float = 101.3`, `cabin_o2_pct: float = 20.9`, `cabin_co2_ppm: float = 520.0`, `co2_scrubber_power_kw: float = 1.6`, `vent_valve_open: bool = false`, `fission_enabled: bool`, `fission_target_kwe: float = 43.0`, `fission_output_kwe: float`, `scram_test_active: bool = false`, `radiator_area_m2: float = 95.0`, `radiator_required_m2: float`, `thermal_load_kw: float`, `radiator_margin_pct: float`, `eclss_power_kw: float`.
    - Methods: `configure_for_biome(biome_id: String, catalog: Dictionary = {})`, `set_architecture(arch_id: String) -> bool`, `set_controls(p: Dictionary) -> Dictionary` (unclamped extreme values permitted — Review Focus #3!), `step_hours(dt_h: float, external_heat_kw: float, power_available: bool, hazards: HazardEngine, now_h: float) -> Dictionary`, `get_state_summary() -> Dictionary`, `to_save_dict() -> Dictionary`, `from_save_dict(d: Dictionary) -> bool`.
    - Exact closed-form stoichiometry helper: `static compute_o2_recovery_from_alpha(alpha: float) -> float` (`1.0 / (2.0 - clampf(alpha, 0.0, 0.7966))`) and inverse `static compute_required_alpha(recovery_fraction: float) -> float` (`2.0 - 1.0 / recovery_fraction`), matching `deep-space-o2-pyrolysis-bosch-trade.json`!

- [ ] **Step 1: Write failing `project/tests/test_offworld_biomes_and_eclss.gd` (and update `test_catalog_sync.gd` for M4 plan doc + `transient_bus` anchors)**
  Assert:
  - `catalog.json` includes `transient_bus` source and verified off-world biome / ECLSS anchors, and `sync_portfolio_data.py --check` passes both live and `--offline`.
  - Exact IUPAC closure math `r_O2(0) = 0.50`, `r_O2(0.143967) = 0.53878...`, `r_O2(0.666667) = 0.75`, stoichiometric CO₂ ceiling `<= 83.095825%`, zero solid carbon on `oga_sabatier_baseline` and `sabatier_plus_ppa`, positive solid carbon + `0.35 kg/kg C` cartridge tare on Mode A Pyrolysis and Mode B Bosch.
  - Passive `290 K` radiator area at `50 K` (`340.595 W/m²`, Orbital) < `200 K` (`263.779 W/m²`, Lunar) < `240 K` (`180.987 W/m²`, Mars) for identical heat loads!
  - Review Focus #3 (Zero safety lockouts): undersizing `radiator_area_m2` raises red `eclss_radiator_overheat`, disabling `co2_scrubber_power_kw` raises `eclss_co2_buildup`, opening `vent_valve_open` on Lunar/Mars/Orbital depressurizes cabin and raises red `eclss_cabin_depressurization`, and `scram_test_active = true` drops fission output to `0 kWe`!
  - Atomic `to_save_dict()` / `from_save_dict()` round-trip & corrupt rollback.
- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Update `tools/sync_portfolio_data.py`, regenerate `project/data/catalog.json`, copy M4 plan doc, and implement `biome_config.gd` + `offworld_eclss_sim.gd`**
- [ ] **Step 4: Run `sync_portfolio_data.py --check` (live + offline) and full Godot headless test suite (`20/20` suites PASS, zero warnings/errors)**
- [ ] **Step 5: Commit** (`feat(biomes): sync settlement-007 transient-bus anchors and add BiomeConfig + OffWorldEclssSim`)

---

### Task 2: Integrate `BiomeConfig` & `OffWorldEclssSim` into `SettlementSim` (`save/4`), `PowerWaterThermalSim`, `WeatherEngine`, and `DialogueRouter`

**Files:**
- Modify: `project/sim_core/power_water_thermal_sim.gd`
- Modify: `project/sim_core/weather_engine.gd`
- Modify: `project/sim_core/dialogue_router.gd`
- Modify: `project/sim_core/settlement_sim.gd`
- Modify: `project/tests/test_recreation_animals_and_save_v2.gd` (only current `SAVE_SCHEMA` check if pinned to `save/3`)
- Create/Test: `project/tests/test_save_v4_and_biome_sim.gd`

**Interfaces:**
- Consumes: `BiomeConfig`, `OffWorldEclssSim`, `PowerWaterThermalSim`, `WeatherEngine`, `DialogueRouter`, `SettlementSim`.
- Produces:
  - `PowerWaterThermalSim`: accepts optional `external_fission_kw: float = 0.0` and `biome_solar_mult: float = 1.0` cleanly (default `0.0` and `1.0` on Earth so 100% of existing Earth M1–M3 physics tests remain bit-identical!). On off-world biomes, fission reactor `43 kWe` feeds the settlement bus and reactor scram (`0 kWe`) forces clean Li-ion battery failover!
  - `WeatherEngine`: adds `"mars_dust_72h"` and `"lunar_eclipse_24h"` biome-aware weather sequences alongside existing `"clear"`, `"storm_3d_fl"`, `"heatwave_3d"`, cleanly selectable and queryable.
  - `DialogueRouter`:
    - Expands `report_lab_metrics` to report live **`biome`** / **`eclss`** (`o2`, `sabatier`, `pyrolysis`, `bosch`, `fission`, `radiator`, `airlock`, `pressure`, `lunar`, `mars`, `orbital`) AND **`soft_contact`** (`mujoco`, `gripper`, `bench`) metrics!
    - Adds typed helper `static build_llm_tool_prompt(robot_id: String, text: String, context: Dictionary) -> Dictionary` producing a compact structured JSON context + `VALID_TOOLS` schema for Task 3's `DialogueBridge` (WebGPU worker & loopback LLM), AND `static validate_provider_intent(raw_intent: Variant) -> Dictionary` strictly verifying `tool_called in VALID_TOOLS`, sanitizing `tool_args: Dictionary` (type-checked primitives only), and capping `reply_override` length (`<= 480` chars, pure ASCII-safe)!
  - `SettlementSim`:
    - `SAVE_SCHEMA := "living-settlement-sim/save/4"` supporting atomic loading/migration of `"save/1"`, `"save/2"`, `"save/3"`, AND `"save/4"`!
    - Owns `biome_id: String = "earth_underground_fl"` and `offworld_eclss: OffWorldEclssSim = OffWorldEclssSim.new()`.
    - `set_biome_scenario(next_biome_id: String) -> Dictionary`: switches biome cleanly, reconfigures `offworld_eclss`, sets biome-appropriate `battery_capacity_kwh` (e.g., `140 kWh` Earth vs `1422.59 kWh` Lunar/Mars/Orbital failover pack), resets stale biome-specific hazards cleanly, and leaves `earth_underground_fl` as the untouched default!
    - `voice_settings` adds additive M4 keys: `provider_mode` (`"offline_deterministic"` | `"browser_webgpu_llm"` | `"local_loopback_llm"`), `llm_model: String = "local-instruct"`, `local_endpoint_url` (strict loopback-only validated even in save files!).

- [ ] **Step 1: Write failing `project/tests/test_save_v4_and_biome_sim.gd`**
  Assert:
  - Switching `SettlementSim.set_biome_scenario(...)` across all 4 biomes updates fission supply, radiator sink, battery buffer, and `offworld_eclss` cleanly; reactor scram on `lunar_south_pole` shifts load onto the Li-ion buffer cleanly.
  - `DialogueRouter` answers `"Check O2 closure and fission reactor status"` and `"Check MuJoCo soft-contact bench"` accurately, and `validate_provider_intent()` rejects unknown tools/non-dict args/malformed overrides cleanly.
  - Genuine `save/1`, `save/2`, AND `save/3` payloads migrate cleanly into `save/4` (defaulting `biome_id = "earth_underground_fl"` and default `offworld_eclss`), `save/4` round-trips off-world biome + ECLSS + `browser_webgpu_llm` provider state, and corrupt `save/4` (or smuggled remote `local_endpoint_url`) rolls back atomically without mutating live state!
- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Implement updates in `power_water_thermal_sim.gd`, `weather_engine.gd`, `dialogue_router.gd`, and `settlement_sim.gd`**
- [ ] **Step 4: Run ALL headless tests (`21/21` suites PASS, zero warnings/errors)**
- [ ] **Step 5: Commit** (`feat(sim): integrate OffWorldEclssSim, BiomeConfig switching, M4 DialogueRouter tools, and atomic save/4`)

---

### Task 3: Pluggable `DialogueBridge` (`STT -> LLM + Tools -> TTS`) & Optional Loopback Desktop LLM Bridge (`tools/local_llm_bridge.py`)

**Files:**
- Modify: `project/scripts/voice_bridge.gd` (add `"browser_webgpu_llm"` to `VALID_PROVIDER_MODES`, add `llm_model` setting, tighten `?`/`#` rejection in `is_loopback_url`)
- Create: `project/scripts/dialogue_bridge.gd`
- Create: `tools/local_llm_bridge.py`
- Create/Test: `project/tests/test_dialogue_llm_bridge.gd`

**Interfaces:**
- Consumes: `SettlementSim`, `DialogueRouter`, `VoiceBridge`, browser `window.__LIVING_SETTLEMENT_LLM__` (Task 6), optional loopback HTTP `127.0.0.1` OpenAI/Ollama endpoint.
- Produces:
  - `DialogueBridge` (`class_name DialogueBridge extends Node`):
    - Signals: `response_ready(robot_id: String, result: Dictionary)`, `provider_state_changed(state: Dictionary)`.
    - State: `provider_mode` (`"offline_deterministic"` | `"browser_webgpu_llm"` | `"local_loopback_llm"`), `llm_model: String = "local-instruct"`, `worker_started: bool = false` (strictly `false` at boot — Review Focus #1!), `webgpu_supported: bool = false`, `browser_ai_supported: bool = false`, `active_backend_label: String`, `last_provider_used: String`, `last_latency_ms: float`, `request_in_flight: bool`, `total_requests: int`, `fallback_count: int`.
    - Methods:
      - `setup(p_sim: SettlementSim, p_voice: VoiceBridge = null)` (never starts Web Worker or sends HTTP requests at boot!).
      - `sync_from_sim()` (syncs provider mode/model/URL, cancels any stale in-flight HTTP request with monotonic `_request_epoch`!).
      - `set_provider_mode(mode: String) -> Dictionary`, `set_llm_model(model: String) -> Dictionary`, `set_local_endpoint_url(url: String) -> Dictionary` (enforces `VoiceBridge.is_loopback_url`!).
      - `submit_message(robot_id: String, text: String, source: String = "keyboard") -> Dictionary`:
        - If `offline_deterministic`: runs `sim.dialogue.handle_message(robot_id, text, {"sim": sim})` synchronously, emits `response_ready`, optionally triggers `voice_bridge.speak(reply)` ONLY if `voice_bridge.tts_enabled == true`, returns `{ok, async_pending: false, provider_used: "offline_deterministic", ...}`!
        - If `browser_webgpu_llm` on Web (`OS.has_feature("web")`) and not latched failed: lazily calls `window.__LIVING_SETTLEMENT_LLM__.routeIntent(requestId, robotId, text, contextJson)` (retaining all `JavaScriptBridge.create_callback` handles in `_js_callbacks: Array` and cleaning up in `_exit_tree()`!). On async callback `_on_js_llm_result(jsonStr)`: validates intent via `DialogueRouter.validate_provider_intent()`, executes typed tool inside `sim.dialogue.execute_tool(...)` (so ALL tool side effects are authoritative in GDScript!), emits `response_ready`, and speaks ONLY if `tts_enabled == true`! If not on Web or worker errors, latches graceful fallback to `offline_deterministic` cleanly!
        - If `local_loopback_llm` on non-Web desktop: verifies `VoiceBridge.is_loopback_url(url)` strictly, dispatches non-blocking `HTTPRequest` (`POST` to OpenAI-compatible `/v1/chat/completions` or Ollama `/api/chat` depending on URL path/port) with timeout (`8.0 s`) + `_request_epoch` staleness guard; parses JSON response strictly, validates tool intent via `DialogueRouter.validate_provider_intent()`, executes typed tool in GDScript, and falls back cleanly to `offline_deterministic` on timeout, HTTP error, or malformed JSON!
      - `ingest_provider_response(request_id: int, raw_payload: Dictionary) -> Dictionary` (testable deterministic ingestion seam used by both async callbacks and headless unit tests!).
      - `get_state() -> Dictionary`.
  - `tools/local_llm_bridge.py`: zero-dependency stdlib Python loopback-only (`127.0.0.1`/`localhost`/`[::1]`, hard-rejecting non-loopback hosts!) local OpenAI-compatible `/v1/chat/completions` & `/health` dev bridge for local desktop testing or proxying local runtimes.

- [ ] **Step 1: Write failing `project/tests/test_dialogue_llm_bridge.gd`**
  Assert:
  - `DialogueBridge` boots with `provider_mode == "offline_deterministic"`, `worker_started == false`, `fallback_count == 0`.
  - Switching to `"browser_webgpu_llm"` headless falls back gracefully to `offline_deterministic` while still executing real robot tools; `ingest_provider_response()` executes valid JSON tool calls (`follow_player`, `report_lab_metrics` with `{"lab": "eclss"}`), rejects invalid/hallucinated tool names & stale `request_id`s cleanly, and NEVER speaks TTS unless `voice_bridge.tts_enabled == true`!
  - `set_local_endpoint_url("https://evil.example.com")` and `http://127.0.0.1:11434?q=1` are rejected (`loopback_only_enforced`), `"http://127.0.0.1:11434"` accepted.
  - Full `STT -> DialogueBridge -> Tool -> TTS` signal chain verified when `stt_enabled == true` & `tts_enabled == true`, and silent/keyboard-only verified when `stt_enabled == false` & `tts_enabled == false`!
- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Update `voice_bridge.gd`, implement `dialogue_bridge.gd` and `tools/local_llm_bridge.py` (smoke-test `local_llm_bridge.py` non-loopback rejection + `/health` + `/v1/chat/completions` cleanly)**
- [ ] **Step 4: Run ALL headless tests (`22/22` suites PASS, zero warnings/errors)**
- [ ] **Step 5: Commit** (`feat(dialogue): add pluggable DialogueBridge (WebGPU + loopback LLM + STT/TTS pipeline) and local bridge tool`)

---

### Task 4: 3D Off-World Biome Environments, Airlock/Fission/Radiator Props & Biome Gravity in `WorldBuilder` & `PlayerController`

**Files:**
- Modify: `project/scripts/player_controller.gd`
- Modify: `project/scripts/world_builder.gd`
- Modify: `project/scripts/consequence_vfx.gd`
- Create/Test: `project/tests/test_offworld_3d_scene_and_gravity.gd`

**Interfaces:**
- Consumes: `BiomeConfig`, `OffWorldEclssSim`, `WorldBuilder`, `PlayerController`, `ConsequenceVfx`.
- Produces:
  - `PlayerController`:
    - `gravity_scale: float = 1.0`, `effective_gravity: float = GRAVITY` (`14.5`), `set_gravity_scale(scale: float) -> float` (clamped sensibly `[0.15, 2.0]` so Lunar `0.165 g` feels floaty/athletic without getting stuck in ceiling, Mars `0.379 g` has crisp low-g arc, Orbital `0.65 g` feels brisk, Earth `1.0 g` is 100% identical to M1–M3!).
  - `WorldBuilder`:
    - `active_biome_id: String = "earth_underground_fl"`
    - `apply_biome_visuals(biome_id: String) -> Dictionary`:
      - Updates `WorldEnvironment` (`ProceduralSkyMaterial` sky/horizon/ground colors, fog enable/color/density), `SunLight` color & energy, `SurfaceGround` albedo/roughness (Florida grass/soil vs Lunar gray regolith vs Martian iron-oxide dust vs Orbital metallic hull deck), and surface title signage!
      - Toggles an `OffWorldSurfaceRig` node group (hidden on `earth_underground_fl` so Earth remains 100% authentic with zero premature airlock clutter; visible on Lunar/Mars/Orbital!):
        - Pressurized surface **Airlock Collar** framing the vertical access hatch,
        - **43 kWe Surface Fission Reactor Pod** (with glowing radiator status LED driven by `ConsequenceVfx`: cyan nominal, amber scram/warm, pulsing red overheat!),
        - **290 K Passive Radiator Wing Array** (dynamically scaled visually along X to reflect `offworld_eclss.radiator_area_m2`!),
        - **Pressurized Habitat Perimeter Beacon Ring**!
      - Keeps all existing colliders, `"nav_source"`, `"mantle_ledge"`, Tier-1 PBR `.glb` instances (`>= 12`), and Earth foliage/hedges cleanly managed (hides Earth trees/perimeter trees on vacuum/Mars/Orbital biomes and restores them cleanly when switching back to `earth_underground_fl`!).
  - `ConsequenceVfx`:
    - Drives off-world fission reactor & radiator emissive LEDs (`fission_status_material`, `radiator_panel_material`) from `sim.offworld_eclss` state (cooling glow vs amber scram vs red thermal overheat / depressurization warning!).

- [ ] **Step 1: Write failing `project/tests/test_offworld_3d_scene_and_gravity.gd`**
  Assert:
  - Default boot is `earth_underground_fl` (`gravity_scale == 1.0`, `OffWorldSurfaceRig.visible == false`, Earth surface trees visible).
  - Switching to `lunar_south_pole`, `martian_lava_tube`, and `orbital_spin_ring` updates `PlayerController.gravity_scale` (`~0.165`, `~0.379`, `~0.65`), makes `OffWorldSurfaceRig` visible, hides Earth trees, updates `ProceduralSkyMaterial` & `SurfaceGround` colors cleanly, and switching back to `earth_underground_fl` restores Earth state cleanly with zero leaked nodes!
  - `ConsequenceVfx` updates `fission_status_material` / `radiator_panel_material` on reactor scram and radiator overheat!
- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Implement updates in `player_controller.gd`, `world_builder.gd`, and `consequence_vfx.gd`**
- [ ] **Step 4: Run ALL headless tests (`23/23` suites PASS, zero warnings/errors) + `main.tscn --quit-after 3` exit `0`**
- [ ] **Step 5: Commit** (`feat(world): add 3D off-world biome sky/terrain/airlock/fission visuals, VFX, and biome gravity scaling`)

---

### Task 5: Off-World Biome & ECLSS Console UI (`"biome"`), Upgraded Voice/LLM Provider Controls & Root `main.gd` / `main.tscn` Wiring

**Files:**
- Modify: `project/scenes/main.tscn` (add `DialogueBridge` node under `Main`)
- Modify: `project/scripts/main.gd`
- Modify: `project/scripts/hud_controller.gd`
- Create/Test: `project/tests/test_m4_biome_ui_and_voice_llm.gd`

**Interfaces:**
- Consumes: `SettlementSim`, `BiomeConfig`, `OffWorldEclssSim`, `DialogueBridge`, `VoiceBridge`, `WorldBuilder`, `PlayerController`, `HudController`.
- Produces:
  - `HudController` additions (100% pure ASCII, `X Close [Esc]`, `FOCUS_NONE` on all top-bar buttons, `TopTelemetryBar` compact `ControlsRow <= 1220px` and `height <= 92px` at `1280x720`!):
    - Compact top-bar button `"Biome"` opening **`OffWorldBiomePanel` (`"biome"`)**:
      - Scenario switcher buttons: `Earth FL (1.0g)`, `Lunar Pole (0.17g)`, `Mars Tube (0.38g)`, `Orbital Ring (0.65g)` with live biome badge & gravity/exterior pressure summary.
      - O₂ Closure Architecture selector (`Sabatier 50%`, `Sabatier + PPA`, `CH4 Pyrolysis A`, `Bosch Mode B`) + target O₂ recovery % slider/SpinBox (`50..83.1%`, calling `.apply()` & focus-safe 8 Hz refresh!).
      - Live readouts + progress bars: O₂ Recovery % & `alpha`, O₂ Reserve (`kg` & days), Solid Carbon & Cartridge Mass (`kg`), Cabin Pressure (`kPa`), Cabin `CO2` (`ppm`), Fission Output (`kWe`), Radiator Area (`m²` actual vs required at biome sink `K`)!
      - Zero-lockout engineering controls: Fission Target `kWe` (`0..60`), Radiator Area `m²` (`20..200`), CO₂ Scrubber `kW` (`0..4`), `Toggle Reactor SCRAM`, `Toggle Manual Vent Valve` (with honest red hazard banners when overloaded/depressurized!).
    - Upgraded **`RobotChatDrawer` & `SettingsSavePanel` Voice/LLM controls**:
      - Provider selector: `Offline Deterministic` (default) | `Browser WebGPU AI` | `Local Loopback LLM` + live provider status pill (`Keyboard Only (STT/TTS Off)` default preserved!) + model name input (focus-safe in 8 Hz refresh!) + loopback URL editor!
      - Full `STT -> DialogueBridge -> Tool -> TTS` flow when user opts into STT/TTS, while keyboard `LineEdit` remains 100% usable at all times!
  - `main.tscn` & `main.gd` additions:
    - Wires `DialogueBridge` under `Main`, connects `VoiceBridge.stt_final_received` -> `DialogueBridge.submit_message(...)` -> `RobotChatDrawer` transcript + conditional `VoiceBridge.speak(...)`!
    - Restores `biome_id`, `offworld_eclss`, `WorldBuilder.apply_biome_visuals(...)`, `PlayerController.set_gravity_scale(...)`, and `DialogueBridge.sync_from_sim()` cleanly on `load_save_json(...)`!
    - Extends `window.__LIVING_SETTLEMENT__` additively (preserving 100% of M1+M2+M3 properties/methods!):
      - New live properties: `biomeId`, `biomeState`, `eclssState`, `dialogueProviderState`.
      - New callable methods: `setBiomeScenario(biomeId)`, `setEclssArchitecture(archId)`, `setEclssControls(controlsObj)`, `setDialogueProvider(mode)`, `setLlmModel(modelName)`, `sendRobotDialogueAsync(robotId, text)` (and existing `sendRobotChat` routed cleanly through `DialogueBridge`!).

- [ ] **Step 1: Write failing `project/tests/test_m4_biome_ui_and_voice_llm.gd`**
  Assert:
  - `main.tscn` boots on `earth_underground_fl` with `DialogueBridge` wired, `worker_started == false`, `stt_enabled == false`, `tts_enabled == false`, `provider_mode == "offline_deterministic"`, and `TopTelemetryBar` compact (`ControlsRow <= 1220px`, `height <= 92px`, `FOCUS_NONE`, pure ASCII).
  - Opening `"biome"`, switching to `lunar_south_pole` / `martian_lava_tube` / `orbital_spin_ring`, switching O₂ architecture to `sabatier_plus_ppa`, undersizing radiator -> red `eclss_radiator_overheat`, venting -> red `eclss_cabin_depressurization`, and switching back to `earth_underground_fl` all work cleanly!
  - `RobotChatDrawer` & `SettingsSavePanel` provider switching (`offline_deterministic` / `browser_webgpu_llm` / `local_loopback_llm`), `Keyboard Only` preset, and `save/4` round-trip restoration work cleanly!
  - All new M4 JS bridge properties & methods work cleanly via `invoke_bridge_method(...)`.
- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Upgrade `main.tscn`, `main.gd`, and `hud_controller.gd`**
- [ ] **Step 4: Run ALL headless tests (`24/24` suites PASS, zero warnings/errors) + `main.tscn --quit-after 5` exit `0`**
- [ ] **Step 5: Commit** (`feat(ui): add Off-World Biome & ECLSS console, Voice/LLM provider controls, and M4 JS bridge`)

---

### Task 6: Lazy Client-Side WebGPU / Tool-Calling LLM Worker (`web/llm-worker.js`), Exports, CI, Playwright M4 E2E & Updated README

**Files:**
- Create: `web/llm-worker.js`
- Modify: `web/index.html` (add lazy `window.__LIVING_SETTLEMENT_LLM__` bridge with `navigator.gpu` WebGPU capability detection + optional browser `LanguageModel` API + lazy `web/llm-worker.js`)
- Modify: `tools/export_all.sh` (copy & assert `dist/web/llm-worker.js`)
- Modify: `.github/workflows/ci-and-pages.yml` (update headless test label to `24 suites` and verify M4 Playwright checks)
- Modify: `tools/verify_web.cjs` (add M4 lazy LLM worker, Browser WebGPU/Tool-Calling worker round-trip, Off-World Biome switching across Lunar/Mars/Orbital + ECLSS radiator/depressurization hazards, `save/1`+`save/2`+`save/3` -> `save/4` migration + corrupt rollback, and screenshots `passC-11-lunar-biome-eclss.png` + `passC-12-mars-biome-3d.png`)
- Modify: `README.md`

**Interfaces:**
- Produces:
  - `window.__LIVING_SETTLEMENT_LLM__` in `web/index.html` matching `project/scripts/dialogue_bridge.gd` verbatim:
    - `workerStarted: false` at initial page load (Review Focus #1!).
    - Probes `typeof navigator !== 'undefined' && 'gpu' in navigator` cleanly without prompting or allocating GPU buffers at boot.
    - Lazily spawns `new Worker('./llm-worker.js', { type: 'module' })` ONLY when `routeIntent(...)` is called under `browser_webgpu_llm` mode!
    - Inside `web/llm-worker.js`: probes `navigator.gpu.requestAdapter()` (reporting real WebGPU adapter availability truthfully), performs deterministic structured semantic scoring & argument extraction over `VALID_TOOLS` + live settlement/biome/ECLSS/MuJoCo telemetry JSON, and returns strict `{request_id, ok: true, tool_called, tool_args, reply_override, backend_label, webgpu_active, latency_ms}` (100% self-hosted, 0 external network requests!).
  - `tools/verify_web.cjs` Pass A + Pass C verifies:
    - Initial load keeps BOTH `window.__LIVING_SETTLEMENT_MUJOCO__.workerStarted === false` AND `window.__LIVING_SETTLEMENT_LLM__.workerStarted === false`!
    - Default `biomeId === "earth_underground_fl"`, `providerMode === "offline_deterministic"`, `sttEnabled === false`, `ttsEnabled === false`.
    - Switching `setDialogueProvider("browser_webgpu_llm")` + sending `"Atlas, report O2 closure and fission reactor metrics"` lazily boots `web/llm-worker.js` (`workerStarted === true`), routes through `report_lab_metrics` (`eclss`), and returns grounded telemetry with `0` errors!
    - Switching to `lunar_south_pole`, selecting `sabatier_plus_ppa`, undersizing radiator -> red `eclss_radiator_overheat` (`passC-11-lunar-biome-eclss.png`), switching to `martian_lava_tube` (`passC-12-mars-biome-3d.png`), switching to `orbital_spin_ring`, and returning cleanly to `earth_underground_fl`!
    - Migrating genuine `save/1`, `save/2`, AND `save/3` -> `save/4` and rolling back corrupt `save/4` atomically!
    - `0` console errors, `0` page errors, `0` HTTP `>= 400`, `0` failed requests, `0` external network requests across ALL passes!

- [ ] **Step 1: Extend `tools/verify_web.cjs` with M4 assertions and confirm RED fail on pre-M4 `dist/web/`**
- [ ] **Step 2: Implement `web/llm-worker.js`, `web/index.html` lazy bridge, update `tools/export_all.sh`, `.github/workflows/ci-and-pages.yml`, and `README.md`**
- [ ] **Step 3: Run `sync_portfolio_data.py --check` (live + offline), `uv run soft_contact/verify_mjcf.py --check`, `24/24` headless Godot tests, `bash tools/export_all.sh --target all`, Linux binary smoke test (`--headless --quit-after 3`), and full Playwright `verify_web.cjs` confirming PASS with `0` errors**
- [ ] **Step 4: Visually inspect regenerated screenshots (`passC-01-desktop-mt-third-person.png`, `passC-11-lunar-biome-eclss.png`, `passC-12-mars-biome-3d.png`, `passA-ios-safari-st.png`)**
- [ ] **Step 5: Commit** (`feat(export): add lazy WebGPU/tool-calling LLM worker, M4 CI/Playwright E2E, and updated README`)

---

### Task 7: Final Whole-Branch Review (`pro` model), Single Polish Wave, Merge to `main`, Tag `checkpoint/milestone-4-2026-12-04`, Push & Verify Live GitHub Pages

- [ ] **Step 1: Run Final Whole-Branch Review (`pro` model) over `main..HEAD` + all deferred minors from the M4 ledger**
- [ ] **Step 2: Apply single polish wave if any findings emerge, then scoped re-review (`flash`)**
- [ ] **Step 3: Re-verify `sync_portfolio_data.py --check` (live + offline), `uv run soft_contact/verify_mjcf.py --check`, all `24/24` headless Godot suites, `export_all.sh --target web --skip-import`, Playwright `verify_web.cjs`, and `secrets-guard`**
- [ ] **Step 4: Delete M4 SDD workspace cleanly, fast-forward merge `feat/milestone-4-voice-llm-and-offworld-biomes` into `main`, create annotated tag `checkpoint/milestone-4-2026-12-04`, push `main` + tag to `origin`, watch `CI & GitHub Pages` workflow succeed, verify live `https://dylanstechmann.github.io/living-settlement-sim/` + `/llm-worker.js` + `/mujoco-worker.js` + `/vendor/mujoco/mujoco.wasm` (`HTTP 200`), and update `dylanstechmann/README.md`**
