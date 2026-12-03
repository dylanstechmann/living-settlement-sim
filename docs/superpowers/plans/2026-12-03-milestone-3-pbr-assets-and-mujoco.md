# `living-settlement-sim` Milestone 3 Implementation Plan — Blender/CAD PBR `.glb` Asset Pipeline & Pluggable MuJoCo 4.1.0 Soft-Contact Benches

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Upgrade `living-settlement-sim` from Tier-0 geometric blockouts to an automated headless Blender `bpy` + sibling CAD PBR `.glb` pipeline (per-module baked vertex AO + 3-tier LODs) and add real pluggable MuJoCo `4.1.0` soft-contact manipulation focus benches running 100% client-side via `@mujoco/mujoco` WASM Web Worker in the browser and real `mujoco` Python / C++ GDExtension on desktop.

**Architecture:** `assets_pipeline/build_assets.py` runs headless Blender `4.0.2` (`bpy`/`bmesh`) to normalize real sibling-repository `.glb` CAD meshes (read-only) and generate bespoke PBR `.glb` modules with bottom-center pivots, baked glTF `COLOR_0` per-module vertex AO, and 3-tier LOD meshes (`LOD0_High`, `LOD1_Medium`, `LOD2_Low`), tracked deterministically in `project/data/assets-manifest.json` and instantiated by `AssetLibrary` with automatic Tier-0 fallback. In parallel, `soft_contact/benches/*/model.xml` defines three standards-compliant MuJoCo MJCF focus benches verified against real `mujoco` `4.1.0` (`soft_contact/verify_mjcf.py`) and stepped live in the browser via a lazy-loaded dedicated ES-module Web Worker (`web/mujoco-worker.js` + SHA-256-pinned Apache-2.0 `@mujoco/mujoco@4.1.0` WASM), with a deterministic Kelvin-Voigt soft-contact fallback in `SoftContactSolverAdapter` and an opt-in loopback-only desktop Python sidecar + C++ GDExtension scaffold.

**Tech Stack:** Godot `4.7.2-stable` + Jolt Physics, pure GDScript, Blender `4.0.2` headless `bpy`, glTF 2.0 `.glb` (PBR + vertex AO + 3-tier LODs), MuJoCo `4.1.0` MJCF XML, `@mujoco/mujoco@4.1.0` Apache-2.0 WASM Web Worker (single-threaded for desktop + iOS Safari parity), Python `mujoco` (`uv run`), Playwright Chromium E2E.

**Spec:** [2026-12-03-living-settlement-sim-design.md](../specs/2026-12-03-living-settlement-sim-design.md)

## Global Constraints

- 100% open-source & zero backend compute: MIT license for project code, Apache-2.0 for `@mujoco/mujoco` WASM (fetched & SHA-256-verified at build/CI time via `project/tools.lock.json` — never bloating git history with raw `.wasm` blobs), zero external CDN/API fetches at runtime.
- Engine & WebGPU-forward portability: Godot `4.7.2-stable`, pure GDScript, `physics/3d/physics_engine="Jolt Physics"`, `StandardMaterial3D` / glTF 2.0 PBR materials only (never setting `vertex_color_use_as_albedo = true` on meshes lacking vertex colors), total committed `project/assets/tier1/*.glb` size kept lean (`<= 3.5 MiB` total so Web `.pck` loads quickly on iPhone 15 Pro Max and laptops).
- Preserve ALL Milestone 1–2 spatial, physics, doorway, NavMesh, ladder, mantle, voice, and test invariants: all `15/15` existing headless test suites remain green; Tier-1 `.glb` meshes act strictly as visual upgrades over exact M1/M2 Jolt colliders & `nav_source` hulls, with instant one-click Tier-1 ↔ Tier-0 toggle.
- MuJoCo MJCF standards compliance: SI units (`m`, `kg`, `s`, `<compiler angle="radian" autolimits="true"/>`), `+Z` up / `+X` front, semantic `snake_case` root body at zero transform (`no <freejoint/>` on static bench root), `class="visual"` (`group="2"`, `contype="0" conaffinity="0" density="0" mass="0"`), `class="collision"` (`group="3"`, `contype="1" conaffinity="1"`, visible semi-transparent `rgba` alpha in `[0.35, 0.60]`, realistic `condim="4"` & `solref` / `solimp`), `group="4"` affordance `<site>`s (`alpha > 0`), verified zero `NaN`/`Inf` in real `mujoco` `4.1.0`.
- Zero artificial safety lockouts: Every MuJoCo soft-contact bench allows excessive unsafe closure force, speed, or low compliance without banning input, emitting honest amber/red `HazardEngine` alerts (`mujoco_bioprint_crush`, `mujoco_diaper_pinch`, `mujoco_fixture_jam`) and simulated damage/rupture/jam consequences.
- Provenance, secrets & path hygiene: Personal hobby/learning & AI-assisted framing, never mutate frozen sibling repositories, zero absolute host or home-directory paths in any committed file, pure ASCII UI labels.

## Review Focus

1. **Lean, WebGL2-safe Tier-1 `.glb` imports & 3-tier LODs (Tasks 1, 2, 6):** Every `.glb` under `project/assets/tier1/` must have bottom-center pivot (`min_y ~ 0`), baked `COLOR_0` vertex AO, valid `LOD0_High`/`LOD1_Medium`/`LOD2_Low` meshes, total pack size `<= 3.5 MiB`, zero Godot `--import` errors, and seamless Tier-0 fallback if an asset has `tier1_glb == null` or `visual_asset_tier == "tier0"`.
2. **Real MuJoCo `4.1.0` MJCF validity & zero artificial safety lockouts (Tasks 3, 4, 5, 6):** All 3 MJCF models compile and step cleanly for 500 steps in real `mujoco` `4.1.0` (both Python `uv run` and browser `@mujoco/mujoco` WASM Web Worker) with zero `NaN`/instability; excessive target force (`>= 90 N`) is never clamped away and triggers real contact force spikes + `HazardEngine` rupture/pinch/jam alerts.
3. **Lazy-loaded, self-hosted MuJoCo WASM Worker & iOS Safari memory safety (Task 6):** `web/mujoco-worker.js` MUST load `./vendor/mujoco/mujoco.js` + `./vendor/mujoco/mujoco.wasm` ONLY on demand (when a Soft-Contact Bench is opened or stepped), keeping initial boot time & iOS Safari ST RAM identical to M2; missing worker/WASM degrades gracefully to `analytical_soft_contact` with zero console/page errors and zero external network requests.
4. **Backward-compatible `save/1` & `save/2` → `save/3` atomic persistence (Task 4, 5, 6):** `SettlementSim` bumps `SAVE_SCHEMA` to `"living-settlement-sim/save/3"` persisting `soft_contact` and `visual_asset_tier`, migrates both `"living-settlement-sim/save/1"` and `"living-settlement-sim/save/2"` cleanly to safe defaults, and atomically rejects corrupt `save/3` payloads leaving all live state untouched.
5. **Zero regressions across all 15 Milestone 1–2 suites & loopback-only sidecar security (Tasks 2, 4, 5, 6):** All M1–M2 doorways, ladders, mantling, `SportsCourt_Net`, Keyboard/STT/TTS voice toggles, and Playwright Passes A / B1–B3 / C remain green; optional desktop `mujoco_sidecar.py` endpoint enforces strict loopback-only (`127.0.0.1`/`localhost`/`[::1]`) validation.

---

### Task 1: Headless Blender 4.0.2 `bpy` PBR `.glb` Pipeline (`assets_pipeline/`) & Real Sibling CAD Ingestion

**Files:**
- Create: `assets_pipeline/build_assets.py`
- Create: `assets_pipeline/README.md`
- Create: `tools/build_tier1_assets.sh`
- Create: `project/assets/tier1/*.glb` (`20` lean PBR `.glb` assets with baked vertex AO & 3-tier LODs, total `<= 3.5 MiB`)
- Create: `project/data/tier1-build-report.json`
- Modify: `tools/sync_portfolio_data.py`
- Regenerate: `project/data/assets-manifest.json`
- Copy: `docs/superpowers/plans/2026-12-03-milestone-3-pbr-assets-and-mujoco.md`
- Create/Test: `project/tests/test_tier1_pbr_assets.gd`

**Interfaces:**
- Consumes: Read-only sibling `.glb` files when present (`../bioprinting-workbench/assets/{bioprinter,incubator,microscope,perfusion_chamber,perfusion_pump}.glb`, `../diaper-changing-machines/cad-studies/m01-gantry/builds/baseline-e9dbe12ab861/assembly.glb`, `../follow-me-drone-agent/_site/parts/{tag_enclosure,thrust_stand}.glb`) and `project/data/catalog.json` (`buildables`, `lab_benches`).
- Produces:
  - `project/assets/tier1/<asset_id>.glb` (`20` Tier-1 PBR `.glb` assets: `bioprinting_bench`, `regen_incubator_bench`, `artificial_womb_bench`, `diaper_machine_m01_gantry`, `lab_workbench`, `drone_printer_r2`, `hydro_rack_4tier`, `battery_cabinet_20kwh`, `solar_panel_row_5kw`, `water_cistern_200l`, `kitchen_galley`, `robot_charger_pad`, `air_scrubber_unit`, `surface_shed_module`, `storage_shelf`, `partition_wall_4m`, `grow_led_bar`, `weightlifting_rack`, `animal_pen_shelter`, `drone_part_tag_enclosure`).
  - Each `.glb` contains bottom-center-normalized meshes with glTF `COLOR_0` baked vertex AO, PBR roughness/metallic materials, and 3 named LOD mesh children (`LOD0_High`, `LOD1_Medium`, `LOD2_Low`).
  - `project/data/assets-manifest.json` updated deterministically via `tools/sync_portfolio_data.py` so every built Tier-1 asset populates `tier1_glb` (`"res://assets/tier1/<id>.glb"`), `tier1_sha256`, `tier1_bytes`, `lod_distances_m` (`[0.0, 14.0, 28.0]`), `lod_tris` (`{lod0, lod1, lod2}`), and `source_provenance` (`"sibling_cad_import"` | `"blender_bpy_pbr"`), passing `sync_portfolio_data.py --check` in BOTH live and pinned-offline CI modes!

- [ ] **Step 1: Write failing `project/tests/test_tier1_pbr_assets.gd`**
  Assert:
  - `assets-manifest.json` has `>= 20` entries with non-null `tier1_glb` (`res://assets/tier1/*.glb`), valid `tier1_sha256` (64 hex chars), `lod_distances_m`, and `lod_tris` (`lod0 >= lod1 >= lod2 > 0`).
  - Every populated `tier1_glb` loads cleanly via `ResourceLoader.load(path)` as a `PackedScene`, instantiates with `LOD0_High`, `LOD1_Medium`, and `LOD2_Low` `MeshInstance3D` nodes, has finite AABB matching catalog `size_m` within sensible tolerance, and total `.glb` pack bytes `<= 3.5 * 1024 * 1024`.
  - Zero absolute host or home-directory paths in `docs/superpowers/plans/2026-12-03-milestone-3-pbr-assets-and-mujoco.md`, `assets_pipeline/`, `project/data/assets-manifest.json`, and `project/data/tier1-build-report.json`.

- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Implement `assets_pipeline/build_assets.py`, `assets_pipeline/README.md`, `tools/build_tier1_assets.sh`, generate all 20 `.glb` files via headless Blender `4.0.2`, update `tools/sync_portfolio_data.py`, and re-emit `assets-manifest.json`**
- [ ] **Step 4: Run `sync_portfolio_data.py --check` (live + offline), Godot `--import --quit`, and full headless test suite (`16/16` suites PASS, zero import warnings/errors)**
- [ ] **Step 5: Commit** (`feat(assets): add headless Blender PBR .glb pipeline, sibling CAD imports, baked vertex AO, and 3-tier LODs`)

---

### Task 2: Runtime `AssetLibrary`, 3-Tier LOD Switching & `WorldBuilder` / `QualityManager` Integration

**Files:**
- Create: `project/scripts/asset_library.gd`
- Modify: `project/scripts/world_builder.gd`
- Modify: `project/scripts/quality_manager.gd`
- Test: `project/tests/test_asset_library_and_lods.gd`

**Interfaces:**
- Consumes: `project/data/assets-manifest.json`, `project/assets/tier1/*.glb`, `WorldBuilder`, `QualityManager`.
- Produces:
  - `AssetLibrary` (`class_name AssetLibrary extends RefCounted`):
    - `visual_asset_tier: String = "tier1"` (`"tier1"` | `"tier0"` — instant visual comparison & fallback!)
    - `has_tier1_asset(asset_id: String) -> bool`
    - `get_manifest_entry(asset_id: String) -> Dictionary`
    - `get_tier1_asset_ids() -> Array[String]`
    - `instantiate_visual(asset_id: String, target_size_m: Vector3, quality_tier: String = "medium") -> Node3D` (loads & caches `PackedScene`, normalizes/fits bottom-center to `target_size_m`, applies `LOD0_High`/`LOD1_Medium`/`LOD2_Low` `visibility_range_begin`/`visibility_range_end` tuned by `quality_tier`, returns `null` when `visual_asset_tier == "tier0"` or `tier1_glb == null` so caller cleanly falls back to Tier-0!).
    - `static apply_lod_tier_to_subtree(root: Node, quality_tier: String) -> int` (`"high"`: `LOD0 [0..14m]`, `LOD1 [14..28m]`, `LOD2 [28..120m]`; `"medium"`: `LOD0 hidden`, `LOD1 [0..22m]`, `LOD2 [22..100m]`; `"low"`: `LOD0/LOD1 hidden`, `LOD2 [0..85m]`).
  - `WorldBuilder` additions:
    - `asset_library: AssetLibrary`, `visual_asset_tier: String = "tier1"`, `tier1_visual_instance_count: int`.
    - `set_visual_asset_tier(tier: String, layout: CampusLayoutModel = null) -> int`: toggles `"tier1"` (Blender/CAD PBR `.glb` visual overlay on benches, props, and dynamic buildables!) vs `"tier0"` (barebones AO blockouts!) while keeping ALL Jolt `CollisionShape3D`, `"nav_source"`, `"mantle_ledge"`, doorway clearances, and `ConsequenceVfx` status-LED hooks 100% unchanged!
  - `QualityManager` additions:
    - Calls `AssetLibrary.apply_lod_tier_to_subtree(world_root, tier)` inside `apply_tier(...)` / `apply_preset(...)` so switching `Low` / `Medium` / `High` dynamically adjusts LOD visibility ranges across all Tier-1 `.glb` instances!

- [ ] **Step 1: Write failing `project/tests/test_asset_library_and_lods.gd`**
  Assert:
  - `AssetLibrary` caches & instantiates Tier-1 `.glb` visuals for `bioprinting_bench`, `diaper_machine_m01_gantry`, `hydro_rack_4tier`, `solar_panel_row_5kw`, `drone_printer_r2`, and returns `null` cleanly for Tier-0-only entries or when `visual_asset_tier == "tier0"`.
  - `WorldBuilder.build_initial_campus()` populates `tier1_visual_instance_count >= 12` (including underground benches & surface props) AND `sync_dynamic_buildables()` attaches Tier-1 `.glb` visuals to newly placed `hydro_rack_4tier` / `battery_cabinet_20kwh` while preserving `CollisionShape3D`, `"nav_source"`, and `"mantle_ledge"` metadata!
  - Switching `QualityManager.apply_tier("low" / "medium" / "high", world_builder)` toggles `LOD0_High`, `LOD1_Medium`, and `LOD2_Low` visibility & ranges accurately!
  - `set_visual_asset_tier("tier0")` cleanly switches back to Tier-0 blockouts and `"tier1"` restores PBR meshes without leaking nodes!

- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Implement `project/scripts/asset_library.gd` and integrate with `world_builder.gd` & `quality_manager.gd`**
- [ ] **Step 4: Run ALL headless tests (`17/17` suites PASS, zero warnings/errors) + `main.tscn --quit-after 3` exit `0`**
- [ ] **Step 5: Commit** (`feat(world): add runtime AssetLibrary with 3-tier LODs and Tier-1 PBR .glb WorldBuilder integration`)

---

### Task 3: Real MuJoCo `4.1.0` Soft-Contact MJCF Benches (`soft_contact/`) & Python Verification

**Files:**
- Create: `soft_contact/benches/bioprint_gripper_bench/model.xml`
- Create: `soft_contact/benches/diaper_soft_actuator_bench/model.xml`
- Create: `soft_contact/benches/drone_fixture_assembly_bench/model.xml`
- Create: `soft_contact/verify_mjcf.py`
- Create: `soft_contact/mujoco_sidecar.py`
- Create: `soft_contact/gdextension/SConstruct`
- Create: `soft_contact/gdextension/src/mujoco_soft_contact.h`
- Create: `soft_contact/gdextension/src/mujoco_soft_contact.cpp`
- Create: `soft_contact/README.md`
- Generate: `project/data/soft-contact-benches.json`

**Interfaces:**
- Consumes: `uv run soft_contact/verify_mjcf.py` (real `mujoco` `4.1.0` + `numpy`).
- Produces:
  - 3 MuJoCo `4.1.0` MJCF models strictly conforming to `mujoco_asset_standards.md`:
    1. `bioprint_gripper_bench`: compliant hydrogel vascular construct (`mass = 0.045 kg`, soft `solref="0.025 1"`, `condim="4"`) grasped between twin sliding soft-silicone robot fingers (`left_jaw_slide`, `right_jaw_slide`, position/motor actuators, `<touch>` & `<force>` sensors; rupture threshold `12.0 N`).
    2. `diaper_soft_actuator_bench`: M01 overhead gantry linear actuator (`gantry_x_slide`, `head_z_slide`, anchored to `m01.json` `360 mm` travel) pressing a compliant wipe/clamp pad (`solref="0.030 1"`, `condim="4"`) onto a soft anthropometric foam test phantom (`mass = 2.8 kg`; pinch hazard threshold `35.0 N`).
    3. `drone_fixture_assembly_bench`: precision 2-finger gripper seating the `0.01333 kg` (`13.33 g`) R2 `tag_enclosure` into an alignment fixture (`solref="0.010 1"`, `friction="0.7 0.02 0.005"`; over-torque/jam threshold `40.0 N`).
  - `soft_contact/verify_mjcf.py` (supports `emit` and `--check`):
    - Compiles all 3 MJCF models via `mujoco.MjModel.from_xml_path(...)`, audits group/mass/alpha/inertia rules (`group 2` zero mass, `group 3` non-zero alpha & positive mass, finite inertia, semantic root body at zero transform), steps 500 `mj_step` ticks at BOTH nominal and unsafe overload actuation (`0` `NaN`/`Inf`), verifies overload contact forces exceed safety thresholds, and emits/verifies `project/data/soft-contact-benches.json` (`schema: "living-settlement-sim/soft-contact-benches/1"`, containing full MJCF XML text, joint/actuator/sensor metadata, thresholds, and verified MuJoCo `4.1.0` nominal vs overload reference forces!).
  - `soft_contact/mujoco_sidecar.py`: optional loopback-only (`127.0.0.1`) HTTP JSON server stepping real `mujoco` `4.1.0` for local desktop development.
  - `soft_contact/gdextension/`: clean native C++ `libmujoco` GDExtension scaffold (`SConstruct` + header/source) documented in `soft_contact/README.md`.

- [ ] **Step 1: Author the 3 MuJoCo MJCF `model.xml` benches under `soft_contact/benches/`**
- [ ] **Step 2: Write `soft_contact/verify_mjcf.py` and run `uv run soft_contact/verify_mjcf.py emit && uv run soft_contact/verify_mjcf.py --check` verifying all 3 models pass MuJoCo `4.1.0` static hygiene + 500-step nominal & overload physics sweeps**
- [ ] **Step 3: Implement `soft_contact/mujoco_sidecar.py`, `soft_contact/gdextension/` scaffold, and `soft_contact/README.md` (with pure ASCII and zero host paths)**
- [ ] **Step 4: Re-run `uv run soft_contact/verify_mjcf.py --check` + `python3 -m py_compile soft_contact/verify_mjcf.py soft_contact/mujoco_sidecar.py` + Godot headless test suite (`17/17` suites PASS)**
- [ ] **Step 5: Commit** (`feat(mujoco): add 3 verified MuJoCo 4.1.0 soft-contact MJCF benches, Python verifier, sidecar, and GDExtension scaffold`)

---

### Task 4: `SoftContactSolverAdapter` (`sim_core/`), `MuJoCoBridge`, and `save/3` Backward-Compatible Persistence

**Files:**
- Create: `project/sim_core/soft_contact_solver_adapter.gd`
- Create: `project/scripts/mujoco_bridge.gd`
- Modify: `project/sim_core/settlement_sim.gd`
- Test: `project/tests/test_soft_contact_benches.gd`

**Interfaces:**
- Consumes: `project/data/soft-contact-benches.json`, `HazardEngine`, `BioLabsSim`, `DroneFabSim`, `VoiceBridge.is_loopback_url()`.
- Produces:
  - `SoftContactSolverAdapter` (`class_name SoftContactSolverAdapter extends RefCounted`):
    - Benches: `"bioprint_gripper_bench"`, `"diaper_soft_actuator_bench"`, `"drone_fixture_assembly_bench"`.
    - State: `active_bench_id: String = "bioprint_gripper_bench"`, `backend_mode: String = "analytical_soft_contact"` (`"mujoco_wasm_worker"` | `"local_mujoco_sidecar"` | `"analytical_soft_contact"`), `sidecar_url: String = "http://127.0.0.1:8765"`, `running: bool = false`, `target_force_n: float = 6.0` (unclamped `0..200 N` — Review Focus #2!), `actuator_speed: float = 0.5` (`0.1..3.0`), `pad_compliance: float = 1.0` (`0.2..2.5`), `sim_time_s: float = 0.0`, `step_count: int = 0`, `qpos: Array[float]`, `ncon: int`, `peak_force_n: float`, `contact_pressure_kpa: float`, `indentation_mm: float`, `slip_detected: bool`, `fault_active: bool`, `fault_reason: String`, `passed_trials: int`, `faulted_trials: int`.
    - Methods:
      - `get_bench_ids() -> Array[String]`, `get_bench_spec(bench_id: String) -> Dictionary`, `get_bench_mjcf_xml(bench_id: String) -> String`.
      - `select_bench(bench_id: String) -> bool`, `reset_bench(hazards: HazardEngine = null) -> void`.
      - `set_command(p_target_force_n: float, p_speed: float = -1.0, p_compliance: float = -1.0) -> Dictionary` (never clamps away extreme unsafe force!).
      - `set_sidecar_url(url: String) -> Dictionary` (enforces strict loopback-only `127.0.0.1`/`localhost`/`[::1]`!).
      - `apply_external_snapshot(snapshot: Dictionary, hazards: HazardEngine = null, now_h: float = 0.0) -> Dictionary` (ingests live MuJoCo `4.1.0` WASM Web Worker / desktop sidecar `qpos`, `ncon`, `peak_force_n`, `indentation_mm`, `contact_pressure_kpa`, evaluates rupture/pinch/jam hazards cleanly!).
      - `step_analytical(steps: int = 10, hazards: HazardEngine = null, now_h: float = 0.0) -> Dictionary` (deterministic Kelvin-Voigt / Hunt-Crossley soft-contact fallback matching MuJoCo `4.1.0` nominal & overload thresholds; raises `mujoco_bioprint_crush`, `mujoco_diaper_pinch`, or `mujoco_fixture_jam` in `HazardEngine` on overload!).
      - `get_state_summary() -> Dictionary`, `to_save_dict() -> Dictionary`, `from_save_dict(d: Dictionary) -> bool`.
  - `MuJoCoBridge` (`class_name MuJoCoBridge extends Node`):
    - Wires `SoftContactSolverAdapter` to `window.__LIVING_SETTLEMENT_MUJOCO__` when `OS.has_feature("web")` (retaining all `JavaScriptBridge.create_callback(...)` handles in `_js_callbacks: Array`!), lazy-initializing the Web Worker ONLY when `activate_bench(...)` / `step_bench(...)` is invoked (Review Focus #3!), and falling back cleanly to `step_analytical(...)` headless or when WASM is unavailable!
    - Signals: `snapshot_updated(state: Dictionary)`, `backend_changed(backend_mode: String)`.
  - `SettlementSim` M3 upgrades (**Review Focus #4**):
    - Owns `soft_contact: SoftContactSolverAdapter` and `visual_asset_tier: String = "tier1"`.
    - `SAVE_SCHEMA := "living-settlement-sim/save/3"` supporting `"save/1"`, `"save/2"`, AND `"save/3"` atomically!

- [ ] **Step 1: Write failing `project/tests/test_soft_contact_benches.gd`**
  Assert:
  - All 3 benches load valid MJCF XML from `res://data/soft-contact-benches.json`.
  - Nominal grasp on `bioprint_gripper_bench` (`6.0 N`) produces positive `ncon >= 1`, `peak_force_n` below `12.0 N` rupture threshold, and zero fault; Review Focus #2 extreme `90.0 N` produces `peak_force_n > 12.0 N`, `fault_active == true`, and raises red `mujoco_bioprint_crush` in `HazardEngine`.
  - Overload tests on `diaper_soft_actuator_bench` (`120.0 N` -> `mujoco_diaper_pinch`) and `drone_fixture_assembly_bench` (`100.0 N` -> `mujoco_fixture_jam`).
  - `set_sidecar_url("https://evil.example.com")` rejected (`loopback_only_enforced`), `"http://127.0.0.1:8765"` accepted.
  - Review Focus #4: genuine `save/1` AND `save/2` payloads migrate cleanly into `save/3` with default `soft_contact` + `visual_asset_tier = "tier1"`; corrupt `save/3` rolls back atomically without mutating live state!

- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Implement `soft_contact_solver_adapter.gd`, `mujoco_bridge.gd`, and upgrade `settlement_sim.gd`**
- [ ] **Step 4: Run ALL headless tests (`18/18` suites PASS, zero warnings/errors)**
- [ ] **Step 5: Commit** (`feat(mujoco): add SoftContactSolverAdapter, MuJoCoBridge, and backward-compatible save/3`)

---

### Task 5: Soft-Contact Bench Console UI, Tier-1/Tier-0 Visual Toggle & Root `main.gd` Wiring

**Files:**
- Modify: `project/scripts/hud_controller.gd`
- Modify: `project/scripts/main.gd`
- Modify: `project/scenes/main.tscn`
- Test: `project/tests/test_m3_soft_contact_ui_and_assets.gd`

**Interfaces:**
- Consumes: `SettlementSim`, `WorldBuilder` (`set_visual_asset_tier`, `tier1_visual_instance_count`), `AssetLibrary`, `MuJoCoBridge`, `SoftContactSolverAdapter`, `HudController`.
- Produces:
  - `HudController` additions (pure ASCII, `X Close [Esc]`, `FOCUS_NONE` on all non-modal top-bar buttons, `TopTelemetryBar` still `<= 92px` tall & `ControlsRow <= 1220px` at `1280×720`!):
    - **`SoftContactPanel` (`"soft_contact"`):** Top-bar button `MuJoCo` (or compact `Bench`) opening the dark-slate Soft-Contact Focus Bench console:
      - Backend status pill (`MuJoCo 4.1.0 WASM Worker` / `Analytical Soft-Contact Fallback`),
      - Bench selector (`Bioprint Soft Gripper`, `Diaper M01 Soft Actuator`, `Drone R2 Fixture`),
      - Unclamped sliders + `SpinBox` (calling `.apply()`) for Target Force (`0..200 N`), Actuator Speed (`0.1..3.0`), and Pad Compliance (`0.2..2.5`),
      - `Step Bench`, `Play / Pause`, and `Reset Bench` buttons,
      - Live readouts + progress bars for Contact Force (`N` vs safety limit), Contact Pressure (`kPa`), Indentation (`mm`), Active Contacts (`ncon`), `qpos`, and amber/red rupture/pinch/jam hazard warning banner!
    - **`SettingsSavePanel` Visual Asset Tier toggle:** `Visual Assets: [Tier-1 PBR GLB] / [Tier-0 Blockout]` button pair calling `main.set_visual_asset_tier(...)` so users can toggle photoreal PBR `.glb` vs geometric blockout live!
  - `main.tscn` & `main.gd` additions:
    - Adds `MuJoCoBridge` node under `Main`, wires `mujoco_bridge.setup(sim)`, restores `visual_asset_tier` + `soft_contact` on `load_save_json(...)`.
    - Extends `window.__LIVING_SETTLEMENT__` additively (preserving all M1 + M2 fields/methods!):
      - New live properties: `visualAssetTier`, `tier1LoadedCount`, `softContactState`.
      - New callable methods: `setVisualAssetTier(tier)`, `selectSoftContactBench(benchId)`, `setSoftContactCommand(targetForceN, speed?, compliance?)`, `stepSoftContact(steps?)`, `resetSoftContactBench()`.

- [ ] **Step 1: Write failing `project/tests/test_m3_soft_contact_ui_and_assets.gd`**
  Assert:
  - `main.tscn` boots with `MuJoCoBridge` wired, `world_builder.tier1_visual_instance_count >= 12`, and `TopTelemetryBar` compact (`ControlsRow <= 1220px`, `height <= 92px`).
  - Opening `"soft_contact"` sets `player.ui_captures_input == true`, uses pure ASCII (`X Close [Esc]`, zero tofu glyphs), steps `bioprint_gripper_bench` nominally and at unsafe `90 N` raising `mujoco_bioprint_crush`, and `resetSoftContactBench()` clears fault.
  - `setVisualAssetTier("tier0")` switches visuals cleanly (`tier1LoadedCount == 0`) and `"tier1"` restores Tier-1 PBR meshes (`tier1LoadedCount >= 12`).
  - All new M3 JS bridge fields & methods execute cleanly via `invoke_bridge_method(...)`.

- [ ] **Step 2: Run headless tests to verify FAIL**
- [ ] **Step 3: Upgrade `hud_controller.gd`, `main.gd`, and `scenes/main.tscn`**
- [ ] **Step 4: Run ALL headless tests (`19/19` suites PASS, zero warnings/errors) + `main.tscn --quit-after 5` exit `0`**
- [ ] **Step 5: Commit** (`feat(ui): add Soft-Contact MuJoCo bench console, Tier-1/Tier-0 visual toggle, and M3 JS bridge`)

---

### Task 6: Self-Hosted `@mujoco/mujoco@4.1.0` WASM Web Worker, Dual MT/ST + Desktop Re-Export, CI & Playwright E2E

**Files:**
- Modify: `project/tools.lock.json` (pin `@mujoco/mujoco@4.1.0` URL & SHA-256 `d312a6de29c529eb8a928f487e670346abee6e1dcd632bd3e9765b559eabc900`)
- Create: `tools/install_mujoco_wasm.sh`
- Create: `web/mujoco-worker.js`
- Modify: `web/index.html` (add lazy-loaded `window.__LIVING_SETTLEMENT_MUJOCO__` bridge to `web/mujoco-worker.js`)
- Modify: `tools/export_all.sh` (install & copy `web/mujoco-worker.js` + `web/vendor/mujoco/{mujoco.js,mujoco.wasm}` into `dist/web/`)
- Modify: `.gitignore` (ignore `web/vendor/`)
- Modify: `.github/workflows/ci-and-pages.yml` (add `uv` + `soft_contact/verify_mjcf.py --check`, `install_mujoco_wasm.sh`, `19 suites` label)
- Modify: `tools/verify_web.cjs` (add M3 Tier-1 PBR & real `@mujoco/mujoco` 4.1.0 WASM Web Worker Playwright E2E assertions + `passC-09-mujoco-soft-contact.png` + `passC-10-tier1-pbr-campus.png`)
- Modify: `README.md`

**Interfaces:**
- Produces:
  - `window.__LIVING_SETTLEMENT_MUJOCO__` in `web/index.html` matching `project/scripts/mujoco_bridge.gd` verbatim:
    - Lazy-starts `new Worker('./mujoco-worker.js', { type: 'module' })` ONLY when `loadBench(benchId, xmlText)` or `stepBench(...)` is called (never during initial page load — Review Focus #3!).
    - Real `@mujoco/mujoco@4.1.0` WASM compiles the MJCF XML inside the Worker, steps `mj_step`, reads real `qpos`, `ncon`, `sensordata` / contact forces, and delivers snapshots back to Godot via `_onSnapshot(jsonStr)` and `_onBackendState(backendMode, statusText)`.
  - `tools/verify_web.cjs` Pass C verifies:
    - Initial load keeps `window.__LIVING_SETTLEMENT_MUJOCO__.workerStarted === false` (proving lazy loading & zero boot RAM overhead!),
    - `state.visualAssetTier === "tier1"` and `state.tier1LoadedCount >= 12` + live toggle `"tier0"` -> `"tier1"` works cleanly,
    - Opening `"soft_contact"` and calling `stepSoftContact(30)` lazily boots the real `@mujoco/mujoco@4.1.0` WASM Web Worker (`softContactState.backend === "mujoco_wasm_worker"`), returns real `ncon >= 1` and finite `peak_force_n > 0`, AND commanding unsafe `90 N` on `bioprint_gripper_bench` triggers real MuJoCo WASM contact force spike `> 12 N` + red `mujoco_bioprint_crush` hazard!
    - Legacy `save/1` AND `save/2` payloads migrate cleanly into `save/3`, and corrupt `save/3` rolls back atomically!
    - `0` console errors, `0` page errors, `0` HTTP >= 400, `0` failed requests, `0` external network requests across Pass A, Pass B1/B2/B3, and Pass C!

- [ ] **Step 1: Extend `tools/verify_web.cjs` with M3 assertions and confirm FAIL on pre-M3 `dist/web/`**
- [ ] **Step 2: Pin `@mujoco/mujoco@4.1.0` in `project/tools.lock.json`, implement `tools/install_mujoco_wasm.sh`, `web/mujoco-worker.js`, `web/index.html` lazy bridge, update `tools/export_all.sh`, `.gitignore`, `.github/workflows/ci-and-pages.yml`, and `README.md`**
- [ ] **Step 3: Run `bash tools/install_mujoco_wasm.sh`, `uv run soft_contact/verify_mjcf.py --check`, `python3 -B tools/sync_portfolio_data.py --check`, all `19/19` headless Godot tests, `bash tools/export_all.sh --target all`, Linux binary smoke test (`--headless --quit-after 3`), and full Playwright `verify_web.cjs` confirming PASS with `0` errors**
- [ ] **Step 4: Visually inspect regenerated screenshots (`passC-01-desktop-mt-third-person.png`, `passC-07-bio-labs.png`, `passC-09-mujoco-soft-contact.png`, `passA-ios-safari-st.png`)**
- [ ] **Step 5: Commit** (`feat(export): bundle pinned @mujoco/mujoco 4.1.0 WASM worker, M3 CI/Playwright E2E, and updated README`)

---

### Task 7: Final Whole-Branch Review (`pro` model), Single Polish Wave, Merge to `main`, Tag, Push & Verify Live GitHub Pages

- [ ] **Step 1: Run Final Whole-Branch Review (`pro` model) over `main..HEAD` + all deferred minors from the M3 ledger**
- [ ] **Step 2: Apply single polish wave if any Critical/Important findings emerge, then scoped re-review**
- [ ] **Step 3: Re-verify `sync_portfolio_data.py --check`, `uv run soft_contact/verify_mjcf.py --check`, all `19/19` headless Godot test suites, `export_all.sh --target all`, Playwright `verify_web.cjs`, and `secrets-guard`**
- [ ] **Step 4: Delete M3 SDD workspace cleanly, merge `feat/milestone-3-pbr-assets-and-mujoco` into `main`, tag `checkpoint/milestone-3-2026-12-03`, push `main` + tag to `origin`, watch `CI & GitHub Pages` workflow succeed, verify live `https://dylanstechmann.github.io/living-settlement-sim/` + `/vendor/mujoco/mujoco.wasm`, and update `dylanstechmann/README.md`**
