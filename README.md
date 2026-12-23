# Living Settlement Sim

`living-settlement-sim` is a personal hobby and learning project exploring an open-source, Fable-II-inspired 3D interactive settlement, off-world ECLSS, and humanoid-robotics simulator built with **Godot 4.7.2**, **Jolt Physics**, **Blender 4.0.2** procedural PBR assets, **MuJoCo 4.1.0** soft-contact and musculoskeletal focus benches, and an optional local **Settlement Hub** (`aiohttp` + isolated git worktrees).

It models a hidden underground Bell Labs-style research settlement connected to a surface parcel that can also operate across off-world habitat scenarios (`Earth FL`, `Lunar South Pole`, `Martian Lava Tube`, and `Orbital Spin-Ring`) -- combining walkable 1st/3rd-person exploration with per-biome gravity scaling, freeform runtime building and resizing, 7 seamless `1024x1024` WebP PBR surface texture sets (`21` mipmapped maps, `3.32 MiB`), 29 Tier-1 PBR `.glb` models (`9.57 MiB <= 10.00 MiB` pack budget, including `26 / 29` `fal.ai` Tripo H3.1 AI-ingested textured PBR meshes across Milestones 6, 8, and 9, 1 read-only sibling CAD import, and 2 procedural Blender `4.0.2` architectural/lighting modules) with baked `COLOR_0` vertex AO, 3-tier LODs (`0.80x..1.15x` AABB retention), and raycast-verified carved walkthrough openings on `surface_hatch_house`, `offworld_airlock_collar`, and `animal_pen_shelter`, an autonomous multi-humanoid fleet (`2` core + up to `4` fabricated `Anthro-03..06` units, max `6`) built on the uncovered anatomical **Anthro-01** endoskeleton (`1.65 MiB`, `104` bodies, `123` DoF, `416` Hill-type muscles, `424` tendons, `51` couplings, unobscured 5-finger hands) with 3D station waypointing, articulated work animations, covering specialization physics, fabricable `printed_polymer`, `printed_metal`, and vascularized `bioprinted_skin` + living iris/Anagen scalp hair pigment cutaway coverings, 4 zero-lockout quantitative humanoid experiments with JSON/CSV export, a lazy **MuJoCo `4.1.0`** WASM Motor Lab supporting fail-closed client-side Policy JSON drop-in plus live Hub auto-discovered RL policies, client-side 3-slot + autosave browser/desktop saves (`save/7`), coupled power/water/hydroponics/fabrication/ECLSS physics, bioprinting/regenerative/failover/care research benches, three verified MuJoCo `4.1.0` soft-contact manipulation benches running client-side in a lazy WebAssembly Worker, an underground galley, multi-day Earth and off-world weather sequences, surface animal/sports/gym stations, Keyboard-Only-by-default robot text interaction plus a pluggable `STT -> LLM + Tools -> TTS` pipeline, an optional Local Settlement Hub (`hub/README.md`, with native Windows launchers) providing two-way isolated git worktree sync, `[F]` in-game lab workbenches, in-game live repo experiment dispatch, two-way `experiments/settlement_runs/` artifact persistence, and an opt-in read-only `/spectator` research gallery across 15 companion repositories, and a closed-loop research economy working toward zero external cash burn.

**Play in Browser (GitHub Pages):** https://dylanstechmann.github.io/living-settlement-sim/

> **Project Framing & Provenance Notice**
> - This is a **personal hobby and learning project** developed with **AI-assisted coding and analysis**.
> - Engineering anchors are imported read-only from companion personal learning repositories in the `settlement-007` portfolio (`humanoid-robotics`, `rural-florida-agriculture`, `follow-me-drone-agent`, `open-construction-equipment`, `habitat-resource-sandbox`, `regeneration-virtual-cell-lab`, `artificial-womb-sim`, and `diaper-changing-machine`) and tagged explicitly alongside open-reference engineering estimates and illustrative biology models in `project/data/catalog.json`, `project/data/soft-contact-benches.json`, and `project/data/anthro/`.
> - Automated agent-run simulations, verification harnesses, RL pipeline smoke checks (`smoke_untrained.json`), and synthetic models are distinct from work personally fabricated, measured, trained, or physically reviewed by the repository owner. Nothing in this simulator constitutes real-world clinical, medical, pediatric, electrical, structural, orbital, life-support, or flight certification.

## Milestone 12 Highlights (Cross-Repo Integration Pulse: Pinned 15-Clip Anthro-01 Showcase Clip Replay)

- **Zero-Touch Remote Showcase Pin-Pull (`tools/sync_anthro_showcase.py` -> `project/data/anthro/showcase-clips.json` & `showcase-clips-pin.json`):**
  - Vendored the `15`-clip (`9` promoted zero-QP neural policies + `6` deterministic QP references, `237,663` bytes / `232.09 KiB <= 250 KiB`, SHA-256 `0ccadad5b72277af957d5941209f07dbef0eccf4e5857a46705c4e35ddfd3ece`) floating-base Anthro-01 showcase bundle from `humanoid-robotics` tag `checkpoint/milestone-33-2026-12-23` (`af9d527e0d9f`, built on `MyoHub/myo_sim` `0.2.5` Apache-2.0 and `MuJoCo 4.1.0` Apache-2.0) strictly via an isolated temporary bare Git clone (`--remote`, zero sibling checkout directory access), leaving `project/data/anthro/anthro-model-pin.json` (`6` files) and `project/data/anthro/motion-clips.json` 100% untouched.
  - Enforces fail-closed pure-ASCII, `<= 256,000` B budget, zero host path leaks, SHA-256 pin verification, and strict `simulation_only: true` / `physical_operation_authorized: false` / `wood_used: false` / `bioprinted_skin_used: false` guards via `tools/sync_anthro_showcase.py --check --offline` in `.github/workflows/ci-and-pages.yml` and `tools/export_all.sh`, plus opt-in `--include-humanoid-showcase` support in `tools/integration_pulse.py`.
- **In-Game Motor Lab Showcase Clip Replay (`AnthroShowcasePlayer`, `AnthroBridge`, `HudController`, `main.gd`):**
  - Pure-GDScript `AnthroShowcasePlayer` (`project/scripts/anthro_showcase_player.gd`) decodes quantized `int16` base64 `129`-DOF `qpos` streams and 7D prop trajectories (`SLERP` on pelvis and prop quaternions, driving `AnthroRig.apply_qpos(..., run_couplings=false)` and distinct disposable `ShowcasePropsRoot` proxies under `AnthroAxisRoot` including articulated `juicer_lever`, cylindrical `juicer_plunger_body`, and flat folding-board wings) across all `15` clips: the Earth (`1.000 g`) / Mars (`0.378 g`) / Moon (`0.165 g`) zero-QP bipedal walking GRU triad, promoted `tennis_rally_gru`, `soccer_goalie_save`, M29 upgraded `12/12` `laundry_handling_gru`, M30 ES-tuned `9/12` `modular_plastic_assembly_gru`, M31 ES-tuned `9/12` `pancake_cooking_gru`, M32 first 2-skill hierarchical `9/12` `fruit_juicing_gru` (`neural_hierarchical_gru`, `18.6 s`), and the `6` deterministic QP reference scenes (honestly retaining `sapling_planting_tamp` on QP after M33's fail-closed hold-back).
  - Integrates a **Showcase Clip Replay** card (`MotorLabShowcaseCard`) directly inside the Motor Lab HUD panel with clip selector, formatted controller badges (`Neural Hier GRU`, `Neural GRU`, `Neural MLP`, `QP Ref`), Play/Pause, Stop, scrub slider, live time readout, and `SIMULATION ONLY` provenance metadata, plus additive `window.__LIVING_SETTLEMENT__` showcase replay controls (`getShowcaseClips`, `playShowcaseClip`, `seekShowcaseClip`, `stopShowcaseClip`), with automatic prop/mode cleanup on Motor Lab close, robot switch, reset, or muscle twitch.
  - Verified headlessly by Godot suite #39 (`project/tests/test_m12_anthro_showcase.gd`), `hub/tests/test_sync_tools.py` (`122/122` Hub pytest tests), and Playwright WebAssembly E2E (`tools/verify_web.cjs`).

## Milestone 11 Highlights (Multi-Repo Pinned Sync, Decoupled Contribution Promotion & Sync Status Panel)

- **Committed-Ref Outside->Inside Companion Sync (`tools/sync_companion_labs.py` -> `project/data/companions/`):**
  - Extends SHA-256-pinned Outside->Inside sync beyond `humanoid-robotics` to five companion research labs (`reversible-iris-color-change`, `base-editing-hub`, `bioprinting-workbench`, `anagen`, `regen-workbench`), reading strictly from committed Git blobs (`git show <sha>:<path>`) so dirty sibling working trees are never touched or leaked.
  - Emits pure-ASCII canonical summary JSON extracts (`project/data/companions/*.summary.json`) alongside `project/data/companions/companion-labs-pin.json`, verified offline in CI and during `tools/export_all.sh` (`--check --offline`) without reading sibling checkout directories.
  - Supports zero-touch periodic **Integration Pulses** (`python3 -B tools/integration_pulse.py` / `sync_companion_labs.py --remote --require-green-ci --keep-pin-on-skip`, plus `--remote` support in `sync_humanoid_model.py`), fetching committed blobs directly from remote Git repositories into isolated temporary bare caches gated on green upstream CI without accessing sibling `../<repo>` checkout directories on disk.
  - Adds dedicated live Hub feed adapters (`reversible_iris_color_change`, `base_editing_hub`, `anagen`), incorporates the `reversible-iris-color-change` Wave 1-6 verification actions (`verify_wave_receipts`, `verify_artifacts`), repairs `regen-workbench` actions (`compare_progress`, `validate_env`), and wires allowlisted `audit_settlement_run` actions across all 6 synced companion repositories.
- **Non-Colliding Artifact/Promotion Split & Repo-Aware Intake Across 6 Companion Labs (`hub/worktrees.py`, `RobotFleetSim`, `HubClient`):**
  - Moves raw telemetry artifact saves (`POST /api/repos/<id>/artifacts`) to `experiments/settlement_artifacts/` (with full raw-save, forbidden-flag, prototype-key, and host-path hygiene checks), reserving `experiments/settlement_runs/` exclusively for curated `settlement-sim/contribution/1` promotion bundles with reserved-stem guards (`schema.*`, `example_*`, `readme`) and overwrite-different `409` protection.
  - Enforces repo-aware direction allowlists and domain safety boundaries across all 6 synced labs (`humanoid-robotics`, `reversible-iris-color-change`, `base-editing-hub`, `bioprinting-workbench`, `anagen`, `regen-workbench`) with per-repo pinned SHA resolution (never falling back to Anthro-01's SHA for non-humanoid repos).
- **Hub Sync & Promotion Status Panel, SQLite Ledger & Enriched `/spectator` (`hub/storage.py`, `hub/settlement_hub.py`, `web/index.html`, `HudController`):**
  - Persists promoted bundles in the Hub SQLite `promotions` ledger and exposes `GET /api/sync-status` (pinned SHA, live drift classification `pinned`/`dirty`/`ahead`/`behind`/`drifted`/`missing`, worktree state, intake readiness, promotion counts), `GET /api/promotions`, and `GET /api/saves`.
  - Adds a **Sync & Promotion** tab inside the Web Workbench overlay with a selective save-run / lab-direction picker (`single_user` and `external_contributor` provenance modes, live JSON preview, Promote + Export buttons) and promotion ledger, plus compact multi-repo sync summary cards in Godot `LabWorkbenchPanel`, Promote/Export controls in `BioLabsPanel` (Bioprinting + Regen), and read-only pin/drift/promotion columns in the opt-in `/spectator` gallery.

## Milestone 10 Highlights (Committed-Ref Upstream Sync & Three-Layer Save-Aware Promotion)

- **Committed-Ref Upstream Sync (`tools/sync_humanoid_model.py`, `tools/sync_portfolio_data.py`, `tools/export_all.sh`):**
  - Reads Anthro-01 model/manifest/physics/policy artifacts strictly from committed Git refs (`git show <sha>:<path>`, pinned in `project/data/anthro/anthro-model-pin.json`) so uncommitted sibling working-tree edits never leak into exports.
- **Three-Layer Save-Aware Contribution Promotion (`settlement-sim/contribution/1`, `POST /api/repos/<id>/promote`):**
  - Separates curated research contribution bundles from `save/7` player state (`simulation_only: true`, `physical_operation_authorized: false`) with owner-only Hub worktree submission (`auto_commit`) and offline-safe JSON export on static GitHub Pages.

## Milestone 9 Highlights (Autonomous 6-Humanoid Work, Quantitative Experiments, Two-Way Live Artifacts, Auto-Discovered RL Policies, Opt-In Spectator Gallery & Wave-3 PBR Props)

- **Autonomous 6-Robot Task Scheduler, Covering Specialization & 3D Station Walking (`RobotFleetSim`, `SettlementSim`, `RobotVisual3D`, `AnthroRig`):**
  - Dispatches up to `6` humanoids (`Atlas-01`, `PocketPal-02`, and fabricated `Anthro-03..06`) autonomously across `8` station schedules (`idle`, `tend_crops`, `maintain_power_water`, `assist_bioprinting`, `run_drone_fabrication`, `patrol_surface_yard`, `recharge_dock`, `experiment_motor_lab`) with per-robot `auto_assign` toggles, role-affinity priority, `<25% / >=80%` battery recharge hysteresis (gated on power/charger availability so robots are never trapped during blackouts), and zero dual-stepping double-counting when explicit chat commands are active.
  - Applies physical covering specialization modifiers (`printed_metal` `-45%` wear / heavy maintenance, `printed_polymer` `-25%` wear / grow+fab, `bioprinted_skin` `+15%` bio & animal care + passive perfusion wear healing, uncovered `"none"` `+10%` telemetry fidelity & coolest thermals) directly into settlement subsystems.
  - Drives real-time 3D station waypointing (`8 x 6` unobstructed walkable coordinates across underground labs and `Ground_North` surface patrol), cross-level surface shaft climbing, floating disambiguated status badges (`Name | Task | Bat %`), and zero-allocation articulated `AnthroRig` work poses (`work_bench`, `tend_crops`, `inspect`, `recharge_dock`) that preserve unobscured 5-finger hands and suppress cleanly when paused, blocked, or depleted.
- **Zero-Lockout Quantitative Humanoid Experiments, Iris/Hair Pigments, Atomic `save/7` & 3-Slot Local Saves (`RobotFleetSim`, `AnthroRig`, `HudController`, `Main`, `web/index.html`):**
  - Adds `4` quantitative in-game benchmark runners (`locomotion_benchmark`, `dexterous_manipulation`, `thermal_wear_stress`, `vascular_skin_flex`) inside the Workshop **"Fleet Schedule & Experiments"** panel with zero artificial safety lockouts (thermal throttling, wear, and biological strain are logged honestly), FIFO `64`-run history, deterministic JSON (`living-settlement-sim/experiment-runs/1`, `simulation_only: true`, `physical_operation_authorized: false`) and RFC-4180 formula-safe CSV export.
  - Adds `5` living iris pigments (`cyan_sensor`, `amber_hazel`, `emerald_green`, `sapphire_blue`, `warm_brown`) and `5` Anagen scalp hair pigments (`obsidian_black`, `chestnut_brown`, `auburn_copper`, `golden_blonde`, `silver_platinum`) rendered on `bioprinted_skin` with per-rig material isolation while preserving glowing cyan optical sensors whenever uncovered (`covering = "none"`) or in hard shells.
  - Upgrades save persistence to atomic `living-settlement-sim/save/7` with full backward-compatible migration from `save/1..6` and fail-closed rollback on invalid tasks, pigments, coverings, or remote URLs.
  - Adds a client-side **3-Slot + Autosave** local save manager (`slot_1`, `slot_2`, `slot_3`, `autosave`, `4 MiB` cap) backed by browser `localStorage` (`window.__LIVING_SETTLEMENT_SAVES__`) on GitHub Pages and `user://save_slots/` on native desktop, complete with one-click `.json` download/upload.
- **Two-Way Game-to-Repo Artifacts, Auto-Discovered RL Policies & Opt-In Read-Only `/spectator` Gallery (`hub/` & `HubClient`):**
  - *Owner-Only Artifact Persistence (`POST /api/repos/<id>/artifacts`):* Saves validated `.json`/`.md` simulation run exports (`<= 1 MiB`, strict filename allowlist, `O_NOFOLLOW`, zero traversal) strictly under `<worktree>/experiments/settlement_artifacts/` on `settlement-sim/live` (separated from curated `settlement-sim/contribution/1` bundles in `experiments/settlement_runs/`, with optional single-file `--only` git commit and `repo.artifact_saved` WebSocket event) without ever touching the user's primary working tree. Wired to `"Save Run to Live Repo"` buttons in Workshop Experiments, Bioprinting, Regen, and Grow Room drawers (cleanly offline-safe `hub_offline` on static GitHub Pages).
  - *Auto-Discovered Anthro-01 RL Policies (`GET /api/anthro/policies` & `GET /api/anthro/policies/<policy_id>`):* Scans `humanoid-robotics` `robots/anthro-01/policies/*.json` and `rl/runs/**/*.json` read-only (`<= 16 MiB`, stat-cached metadata, forbidden-key filtering, collision-proof multi-segment + hash IDs, `CORP: cross-origin`) and exposes discovered `[Hub]` checkpoints inside Motor Lab (`Refresh Hub Policies`) alongside client-side `"Load Policy JSON..."`.
  - *Opt-In Read-Only `/spectator` Research Gallery (`GET /spectator`, `GET /api/spectator/summary`):* Strictly disabled (`HTTP 403 spectators_disabled`) by default unless the hub starts with `--spectators`; serves a dark Bell Labs read-only telemetry dashboard (`hub/static/spectator.html` + `hub/static/spectator.js`, strict CSP, `X-Frame-Options: DENY`, zero write controls, zero terminal links, zero tokens or host paths).
- **Wave-3 `fal.ai` Tripo H3.1 Final 7 Settlement Props Upgrade (`26 / 29` AI-Ingested Tier-1 GLBs, `$2.63` M9 Spend):**
  - Upgrades the final `7` visible procedural equipment & surface props (`water_cistern_200l`, `solar_panel_row_5kw`, `battery_cabinet_20kwh`, `robot_charger_pad`, `storage_shelf`, `animal_pen_shelter`, `surface_shed_module`) from `7` new `1024x1024` studio concepts (`26` committed concepts total, `2.62 MiB <= 3.50 MiB`) through `assets_pipeline/ingest_ai_glb.py`, bringing the Tier-1 library to **`26 / 29` AI-ingested assets** (`9.57 MiB <= 10.00 MiB` pack budget, every `.glb <= 450 KiB`, `512px` max textures, `100%` `COLOR_0` AO, `0.80x..1.15x` per-LOD AABB retention, `gltf/embedded_image_handling=2`).
  - Carves a raycast-verified wide-open South walkthrough entrance into `animal_pen_shelter.glb` (`0` blocking hits across `9` Moller-Trumbore rays on `LOD0`/`LOD1`/`LOD2`, joining `surface_hatch_house` and `offworld_airlock_collar`), aligns per-bay walkable colliders on `solar_panel_row_5kw` (`12` bays), and routes `Rover-01` and `Clover-02` cleanly through the open shelter bay.
  - Milestone 9 `fal.ai` Tripo H3.1 API spend was `$2.63` (`$2.625` exact for `7` assets at `$0.375/asset`), preserving `~$10.24` in remaining credits.

## Milestone 8 Highlights (Fabricable & Bioprinted Coverings, Multi-Humanoid Fleet, Policy Drop-In, Live Lab Dispatch & Wave-2 PBR Lab Machines)

- **Uncovered Default (`covering = "none"`) + Fabricable Conformal Coverings & Cutaway Opacity (`AnthroRig`, `RobotVisual3D`, `RobotFleetSim`, `BioLabsSim`):**
  - Preserves the uncovered Ti-6Al-4V / carbon / muscle / tendon endoskeleton (`covering = "none"`) as the default for both starter and newly fabricated humanoids, with unobscured 5-finger articulated hands across all conformal covering layers.
  - Unlocks three fabricable anatomical coverings backed by conserved covering inventory (`requires_fabrication` enforced atomically across Workshop UI, JS hooks, and `save/6`):
    - `printed_polymer` (`$120`, `1.5 kWh` at Workshop 3D Printer) -- matte slate-charcoal conformal shells with cyan seam rings and visor accents.
    - `printed_metal` (`$280`, `4.0 kWh` at Workshop Metal CNC) -- brushed titanium/gunmetal beveled armor plates with warm amber-gold accents.
    - `bioprinted_skin` (grown in Bioprinting Lab via the `"Anthro-01 Vascular Skin + Hair"` `anthro_vascular_skin` batch; zero safety lockouts) -- translucent anatomical dermis with 22 contained subdermal arterial/venous vessels driven by vascular perfusion %, an Anagen scalp hair crown driven by hair follicle density (`/cm2`), and a live **Cutaway / Opacity** slider (`0%..100%`, default `65%`).
- **Dynamic Multi-Humanoid Fleet (`Anthro-03..06`, Max `6` Units) & Atomic `save/6`:**
  - Fabricate up to `4` additional customizable Anthro-01 humanoids (`anthro-03..06`, `$650`, `12 kWh` each) across `3` archetypes (`standard_anthro`, `compact_lab`, `heavy_utility`) and `6` role focuses (`general`, `maintenance`, `bioprinting_assist`, `grow_room_tending`, `drone_fabrication`, `motor_lab_subject`) with dynamic Workshop, Robot Chat, and Motor Lab fleet selectors and clean decommissioning (returning equipped coverings to inventory with zero orphan 3D nodes).
  - Caps live MuJoCo WASM exact tendon wrapping (`anthroKinematics`) strictly to the single closest uncovered or cutaway robot within `8.0 m` so WebGL 2 and iOS Safari ST stay within frame budgets.
  - Upgrades save persistence to atomic `living-settlement-sim/save/6` with full backward-compatible migration from `save/1..5` and fail-closed rejection of smuggled unfabricated coverings.
- **Motor Lab Fail-Closed Client-Side Policy JSON Drop-In & Windows RTX 3080 RL Launcher:**
  - Adds a `"Load Policy JSON..."` drop-in loader (`16 MiB` limit, 100% client-side with zero external upload) validated fail-closed across both GDScript (`AnthroBridge`) and `web/mujoco-worker.js` (`humanoid-robotics/anthro-policy/1`, `1515 -> 416`, finite IEEE-754 weights, SHA-256 physics pin check, non-destructive `policyRejected` error path, verified by `54` Node worker parity assertions in `tools/test_policy_worker_parity.cjs`).
  - Preserves honest `smoke_untrained.json` labeling (`2,000`-step untrained CPU pipeline check only) alongside local Windows GPU training launcher `humanoid-robotics/rl/train_rtx3080.ps1` (documented in `humanoid-robotics/rl/README.md`).
- **In-Game `"Run Live Repo Experiment"` Dispatch & Native Windows Hub Launchers:**
  - Adds `"Run Live Repo Experiment"` buttons inside Bioprinting (`bioprinting-workbench` / `check_readiness`), Regen/Anagen (`regen-workbench` / `compare_progress`), Grow Room (`rural-florida-agriculture` / `run_tests`), and Motor Lab (`humanoid-robotics` / `run_anthro_tests`) drawers. Buttons stay cleanly offline-safe (`hub_offline`) with zero outbound network requests on static GitHub Pages.
  - Adds native Windows PowerShell / batch launchers (`hub/start-hub.ps1`, `hub/start-hub.bat`, `hub/install-task-scheduler.ps1`) documented in [`hub/README.md`](hub/README.md).
- **Wave-2 `fal.ai` Tripo H3.1 Hero Lab Machine & Walkthrough Surface Upgrades (`12` Assets, `$4.50` M8 Spend):**
  - Upgrades `12` hero lab machines and surface structures (`bioprinting_bench`, `regen_incubator_bench`, `artificial_womb_bench`, `diaper_machine_m01_gantry`, `drone_printer_r2`, `lab_workbench`, `hydro_rack_4tier`, `kitchen_galley`, `weightlifting_rack`, `surface_hatch_house`, `offworld_airlock_collar`, `air_scrubber_unit`) through `assets_pipeline/ingest_ai_glb.py`, bringing the Tier-1 library to **`19` AI-ingested assets total** (`29` Tier-1 `.glb` assets overall, **`7.47 MiB <= 8.00 MiB`** pack budget, every `.glb <= 450 KiB`, `512px` max textures, `100%` `COLOR_0` AO, `0.80x..1.15x` per-LOD AABB retention).
  - Preserves live `PBR_foliage_green` crop tinting and `PBR_led_grow_emissive` grow-LED VFX across all `3` LODs of `hydro_rack_4tier.glb`, and carves raycast-verified walkthrough interior shafts and North portals (`0` blocking hits across `LOD0`/`LOD1`/`LOD2`) into `surface_hatch_house.glb` and `offworld_airlock_collar.glb` with aligned Jolt colliders and `Gym_RubberMat` seating.
  - Milestone 8 `fal.ai` Tripo H3.1 API spend was `$4.50` exact (preserving `~$12.87` remaining account credits).

## Milestone 7 Highlights (Anthro-01 Anatomical Endoskeleton, Motor Lab WASM & Local Settlement Hub)

- **Uncovered Anthro-01 Anatomical Endoskeleton (`AnthroRig`, `project/assets/anthro/anthro01_endoskeleton.glb`, `1.65 MiB`):**
  - Synced read-only with SHA-256 pinning (`tools/sync_humanoid_model.py`) from the companion `humanoid-robotics` repository (`robots/anthro-01/`, derived from **MyoHub MyoSim** `myo-sim==0.2.5` `myofullbody`, Apache-2.0) and assembled by headless Blender `4.0.2` (`assets_pipeline/build_anthro_robot.py` / `tools/build_anthro_robot.sh`).
  - Renders `104` anatomical bodies (`86` visual bone meshes across `LOD0`/`LOD1`/`LOD2` with baked `COLOR_0` vertex AO), `123` DoF, `416` Hill-type muscles, `424` spatial tendons, `51` polynomial joint couplings (verified MuJoCo FK parity `<= 1e-4 m` / `<= 1e-3 rad`), and bilateral 5-finger articulated hands (`44` hand/wrist joints).
  - Defaults to `covering = "none"` (exposed non-organic materials: Ti-6Al-4V primary bones, carbon-fiber composite axial bones, artificial muscle fiber bundles, UHMWPE tendon cables, PEEK/ceramic joint bearings), with live toggle to `legacy_printed_shell` and clearly labeled locked placeholders for future coverings (`printed_polymer`, `printed_metal`, `bioprinted_skin`).
  - Includes deterministic normative motion clips (`tools/build_anthro_motion_clips.py` -> `project/data/anthro/motion-clips.json`) and backward-compatible atomic `save/5` persistence (`save/1..4` -> `save/5`).
- **Anthro-01 Motor Lab (`MuJoCo 4.1.0` WASM Worker & `AnthroBridge`):**
  - Extends the lazy self-hosted `web/mujoco-worker.js` with fail-closed SHA-256 loading of `web/anthro/anthro01_physics.xml` (`loadAnthro`), zero-copy kinematics (`anthroKinematics`), Pelvis Weld / free-standing physics stepping (`anthroPhysics`, running `>= 0.5x` real-time in headless Chromium with batched WebGL 2 tube rendering), and a framework-free pure-JS MLP policy runner (`loadPolicy`, `< 1e-4` parity vs Python stdlib/NumPy).
  - **Honest RL Policy Status:** The bundled `project/data/anthro/policies/smoke_untrained.json` (`quality: "smoke_untrained"`) is an **untrained 2,000-step CPU pipeline verification check only** -- it does **NOT** stand or walk stably. Local GPU training commands for full multi-million-step policies live in `humanoid-robotics/rl/README.md`.
- **Local Settlement Hub & Two-Way Worktree Sync (`hub/` & `[F]` Lab Workbenches):**
  - Self-hosted PEP 723 local companion server (`uv run hub/settlement_hub.py --workspace .. --open`; full CLI, security, worktree cleanup, and 24/7 hosting guide in [`hub/README.md`](hub/README.md)).
  - Serves `dist/web/` with `COOP`/`COEP` headers on `127.0.0.1:8700`, manages isolated `settlement-sim/live` git worktrees across 15 registered companion repos (`hub/registry.default.json`) without modifying user working trees automatically, exposes allowlisted `argv`-only actions and guarded conflict-checked merges, stores versioned saves in SQLite, serves per-repo web UIs on dedicated ports (`8701..8715`), and provides an owner-authenticated browser terminal (vendored MIT `@xterm/xterm@6.0.0` + `@xterm/addon-fit@0.11.0`) plus a confined read-only file viewer for CLI repos.
  - In-game `HubClient` + `LiveDataOverlay` stream live repo telemetry and Anthro-01 model-update notifications and unlock `[F] Open <repo> workbench` iframe overlays when hosted by the hub, while keeping static GitHub Pages 100% standalone with zero 404s or external calls. Zero paid external API spend (`$0.00`) in Milestone 7.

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

- `project/` -- Godot 4.7.2 + Jolt Physics project (`project.godot`, `export_presets.cfg`, `tools.lock.json`, `assets/textures/`, `assets/tier1/`, `assets/anthro/`, `data/`, `sim_core/`, `scripts/`, `scenes/`, `tests/`).
- `project/sim_core/` -- Pure, render-free deterministic GDScript simulation modules tested headlessly without a GPU (`settlement_sim.gd`, `biome_config.gd`, `offworld_eclss_sim.gd`, `power_water_thermal_sim.gd`, `hydroponic_crop_sim.gd`, `drone_fab_sim.gd`, `bio_labs_sim.gd`, `kitchen_sim.gd`, `recreation_animals_sim.gd`, `soft_contact_solver_adapter.gd`, `weather_engine.gd`, `robot_fleet_sim.gd`, `dialogue_router.gd`, `research_economy_sim.gd`, `campus_layout_model.gd`, `hazard_engine.gd`, `sim_clock.gd`).
- `project/scripts/` -- Scene controllers and bridges (`main.gd`, `world_builder.gd`, `hud_controller.gd`, `player_controller.gd`, `dialogue_bridge.gd`, `voice_bridge.gd`, `mujoco_bridge.gd`, `anthro_rig.gd`, `anthro_bridge.gd`, `anthro_showcase_player.gd`, `hub_client.gd`, `live_data_overlay.gd`, `asset_library.gd`, `activity_entities_3d.gd`, `consequence_vfx.gd`, `build_mode_controller.gd`, `chunked_nav_manager.gd`, `quality_manager.gd`, `robot_visual_3d.gd`).
- `project/data/` -- Synced simulation registries: `catalog.json` (`living-settlement-sim/catalog/1`), `assets-manifest.json` (`living-settlement-sim/assets-manifest/1`, 29 Tier-1 `.glb` models, `26 / 29` AI-ingested, `9.57 MiB <= 10.00 MiB`), `pbr-textures-manifest.json` (`living-settlement-sim/pbr-textures-manifest/1`, 7 WebP PBR texture sets / 21 maps), `soft-contact-benches.json` (`living-settlement-sim/soft-contact-benches/1`), `anthro/` (SHA-256-pinned Anthro-01 profile, `anthro-model-pin.json`, `rig-manifest.json`, `build-manifest.json`, `anthro-glb-report.json`, deterministic `motion-clips.json`, additive `15`-clip `showcase-clips.json` + `showcase-clips-pin.json`, and `policies/smoke_untrained.json` + parity fixture), and `companions/` (`companion-labs-pin.json` plus `5` SHA-256-pinned canonical companion lab summary extracts).
- `assets_pipeline/` -- Headless Blender `4.0.2` generators (`build_assets.py` for 29 Tier-1 PBR `.glb` models, `build_anthro_robot.py` for `project/assets/anthro/anthro01_endoskeleton.glb`), `26` committed `1024x1024` concept JPEGs (`concepts/`), `1024x1024` WebP PBR surface texture builder (`build_pbr_textures.py`), and Track B host-GPU AI-3D pipeline (`run_local_3d_gen.py`, `ingest_ai_glb.py`, `test_ingest_ai_glb.py` with `8/8` checks).
- `soft_contact/` -- Self-contained MuJoCo `4.1.0` MJCF benches (`benches/`), automated audit & sweep verifier (`verify_mjcf.py`), optional loopback-only Python HTTP sidecar (`mujoco_sidecar.py`), and native C++ `libmujoco` GDExtension scaffold (`gdextension/`).
- `hub/` -- Optional Local Settlement Hub (`settlement_hub.py`, `auth.py`, `worktrees.py`, `feeds.py`, `storage.py`, `lab_ui.py`, `terminal.py`, `file_viewer.py`, `registry.default.json`, opt-in read-only `static/spectator.html` + `static/spectator.js`, Windows launchers `start-hub.ps1` / `start-hub.bat` / `install-task-scheduler.ps1`, vendored SHA-pinned `static/vendor/xterm/`, `tests/` pytest verification suite, and [`hub/README.md`](hub/README.md)).
- `web/` -- Self-hosted dual MT/ST WebAssembly boot shell (`index.html`, exposing `window.__LIVING_SETTLEMENT_VOICE__`, lazy `window.__LIVING_SETTLEMENT_MUJOCO__`, lazy `window.__LIVING_SETTLEMENT_ANTHRO__` with client-side policy JSON drop-in, lazy `window.__LIVING_SETTLEMENT_LLM__`, client-side 3-slot `window.__LIVING_SETTLEMENT_SAVES__`, and hub workbench/sync/promotion/experiment/artifact/policy bridge), Cross-Origin Isolation Service Worker (`coi-serviceworker.js`), ES-module MuJoCo Worker (`mujoco-worker.js`), ES-module WebGPU/tool-calling LLM Worker (`llm-worker.js`), and pinned `anthro/anthro01_physics.xml`.
- `tools/` -- Reproducible portfolio, humanoid model, showcase clip & companion lab sync (`sync_portfolio_data.py`, `sync_humanoid_model.py`, `sync_anthro_showcase.py`, `sync_companion_labs.py`, and zero-touch remote pulse runner `integration_pulse.py`), Anthro-01 motion-clip generator & Blender wrapper (`build_anthro_motion_clips.py`, `build_anthro_robot.sh`), worker policy parity suite (`test_policy_worker_parity.cjs`, `54` assertions), optional loopback-only desktop LLM bridge (`local_llm_bridge.py`), Tier-1 Blender asset builder (`build_tier1_assets.sh`), AI `.glb` drop-in normalizer (`ingest_ai_glb.sh`), SHA-256-verified Godot & `@mujoco/mujoco` installers (`install_godot.sh`, `install_mujoco_wasm.sh`), multi-target exporter (`export_all.sh`), and automated Playwright E2E verifiers (`verify_web.cjs`, `verify_hub.cjs`).
- `.github/workflows/ci-and-pages.yml` -- Automated portfolio/Anthro/showcase/companion sync, motion-clip, MJCF, PBR texture, and worker policy parity (`54` assertions) checks, hub pytest suite, `39` headless Godot test suites, dual WebAssembly + native desktop export pipeline, Linux binary headless smoke test, Playwright browser & hub E2E verification, and GitHub Pages deployment.
- `docs/superpowers/` -- Design specifications and Milestone 1-11 implementation plans.

## Controls

| Action | Keys | Purpose |
| --- | --- | --- |
| Move | `W` `A` `S` `D` / Arrow Keys | Walk / strafe (`1x` real-time even when sim time is paused or accelerated) |
| Sprint | `Shift` | Sprint |
| Jump / Mantle | `Space` | Jump (scaled by active biome gravity) and ledge mantle |
| Interact / Climb | `E` | Open room consoles (Grow, Bio Labs, Soft-Contact Bench, Anthro-01 Motor Lab, Biome & ECLSS, Kitchen, Workshop, Surface Activities), climb ladders, talk to robots |
| Open Lab Workbench | `F` | Open the active zone's live companion-repo workbench overlay (when running via the Local Settlement Hub; shows standalone quickstart notice on static hosting) |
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

### 2. Verify Synced Data, Anthro-01 Pins, PBR Textures, MuJoCo MJCF, Hub Pytest & Headless Godot Suites

| Suite / Verifier | Command | Coverage |
| :--- | :--- | :--- |
| Portfolio, Anthro & companion pins | `python3 -B tools/sync_portfolio_data.py --check --offline`, `python3 -B tools/sync_humanoid_model.py --check --offline` & `python3 -B tools/sync_companion_labs.py --check --offline` | Catalog/asset parity, SHA-256-pinned Anthro-01 files, and 5 pinned companion lab summaries |
| Anthro motion clips | `python3 -B tools/build_anthro_motion_clips.py --check --offline` | Deterministic normative gait clips (`motion-clips.json`) |
| MuJoCo 4.1.0 MJCF & PBR | `uv run soft_contact/verify_mjcf.py --check` & `uv run assets_pipeline/build_pbr_textures.py --check` | 3 soft-contact MJCF benches & 7 `1024x1024` WebP PBR texture sets |
| Worker policy parity (`54`) | `node tools/test_policy_worker_parity.cjs` | `54` Node worker assertions covering fail-closed policy JSON validation, hot-swap, `resetAnthro`, and SHA invalidation |
| AI GLB ingest checks (`8/8`) | `python3 -B assets_pipeline/test_ingest_ai_glb.py` | `8/8` GLB normalization, `0.80x..1.15x` LOD AABB retention, `hydro_rack_4tier` live slot, walkthrough raycasts (`surface_hatch_house`, `offworld_airlock_collar`, `animal_pen_shelter`), and Godot load checks |
| Godot headless suites (`38`) | `"$GODOT_BIN" --headless --path ./project --script res://tests/run_tests.gd` | `38` `project/tests/test_*.gd` suites (`19,059` assertions across Milestones 1-11: sim core, labs, PBR/GLB assets, off-world ECLSS, Anthro-01, coverings & multi-humanoid fleet, policy drop-in, autonomous fleet & experiments, station walking & pigments, `HubClient` artifacts/policies/sync-status & 3-slot saves, repo-aware `settlement-sim/contribution/1` promotion bundles & `save/1..7`) |
| Hub Python suite | `uv run --no-project --with aiohttp --with pytest --with pytest-aiohttp pytest hub/tests -v` | Pytest suite covering auth/Origin/CSWSH, isolated worktrees & watcher, feeds, SQLite saves & promotions ledger, lab reverse proxies, vendored xterm PTY, file viewer, Windows launchers, `POST /api/repos/<id>/artifacts` (`settlement_artifacts/`), repo-aware `POST /api/repos/<id>/promote` (`settlement_runs/`), `GET /api/sync-status`, `GET /api/promotions`, `GET /api/saves`, `GET /api/anthro/policies`, zero-touch `--remote` Integration Pulse sync, and opt-in `/spectator` gallery |
| Playwright Web E2E | `node tools/verify_web.cjs --dist dist/web` | Pass A (iOS ST), Pass B (COI guard), Pass C (Desktop MT + PBR + Wave-2/Wave-3 Tier-1 GLBs + Soft-Contact + Anthro-01 Motor Lab & policy drop-in + M8/M9 fleet, scheduling, iris/hair pigments, quantitative experiments, 3-slot local saves, offline-safe M9/M10 hub hooks + `exportPromotionBundle` + Off-World + WebGPU LLM + `save/1..6 -> save/7`) |
| Playwright Hub E2E | `node tools/verify_hub.cjs --dist dist/web` | Live COOP/COEP hub server, cross-port lab iframe (`8701+`), allowlisted worktree action commit, 5 s watcher push, CLI xterm + file viewer, M9 `POST /api/repos/<id>/artifacts` isolated worktree commit + traversal `400`, M10 `POST /api/repos/<id>/promote` `settlement-sim/contribution/1` worktree commit + zero-SHA `400`, `GET /api/anthro/policies` (`CORP: cross-origin`), and `/spectator` default-`403` / `--spectators` opt-in `200` guard |

```bash
python3 -B tools/sync_portfolio_data.py --check --offline
python3 -B tools/sync_humanoid_model.py --check --offline
python3 -B tools/sync_companion_labs.py --check --offline
python3 -B tools/build_anthro_motion_clips.py --check --offline
uv run soft_contact/verify_mjcf.py --check
uv run assets_pipeline/build_pbr_textures.py --check
node tools/test_policy_worker_parity.cjs
uv run --no-project --with aiohttp --with pytest --with pytest-aiohttp pytest hub/tests -v
GODOT_BIN="$(bash tools/install_godot.sh --check)"
"$GODOT_BIN" --headless --path ./project --import --quit
"$GODOT_BIN" --headless --path ./project --script res://tests/run_tests.gd
```

The Godot test runner discovers all **38** `project/tests/test_*.gd` suites (`19,059` assertions covering Milestones 1-11, including `test_m9_autonomy_and_experiments.gd`, `test_m9_station_walking_and_ui.gd`, `test_m9_hub_artifacts_and_slots.gd`, `test_m10_promotion_bundle.gd`, and `test_m11_multi_repo_sync_and_promotion.gd`), exits `0` when every assertion passes, and exits `1` on any failure. In-game simulation exports (`settlement-sim/contribution/1` via **Promote Run / Direction** or the **Sync & Promotion** tab when connected to the optional Local Settlement Hub, or **Export Contribution Bundle** offline) keep `save/7` pure player state and remain marked `simulation_only: true` and `physical_operation_authorized: false`.

To re-emit `project/data/catalog.json` and `project/data/assets-manifest.json` from a local sibling `portfolio-settlement-007-2026-12-02` bundle, re-sync/rebuild Anthro-01 from `../humanoid-robotics`, rebuild the 29 Tier-1 `.glb` assets with Blender `4.0.2`, regenerate the 7 WebP PBR texture sets, or test the Track B local AI-3D pipeline:

```bash
# Zero-touch periodic remote Integration Pulse (fetches into isolated /tmp bare caches, gated on green CI)
python3 -B tools/integration_pulse.py

# Or local sibling sync / asset rebuild workflows:
python3 -B tools/sync_portfolio_data.py emit
python3 -B tools/sync_humanoid_model.py --ref main
python3 -B tools/sync_companion_labs.py
bash tools/build_anthro_robot.sh
python3 -B tools/build_anthro_motion_clips.py
bash tools/build_tier1_assets.sh
# Use --procedural-fallback on fresh clones where assets_pipeline/raw_textures/ is empty
uv run assets_pipeline/build_pbr_textures.py emit --procedural-fallback
uv run soft_contact/verify_mjcf.py emit

# Track B zero-paid-compute host-GPU AI-3D workflow & synthetic round-trip test
python3 -B assets_pipeline/run_local_3d_gen.py --dry-run
bash tools/ingest_ai_glb.sh --help
python3 -B assets_pipeline/test_ingest_ai_glb.py
```

Optional local desktop loopback hub & bridges (strictly bound to `127.0.0.1` / `localhost` / `::1` by default):

```bash
# Local Settlement Hub with isolated two-way git worktree sync & [F] lab workbenches (see hub/README.md)
uv run hub/settlement_hub.py --workspace .. --open

# Optional MuJoCo 4.1.0 soft-contact desktop sidecar
uv run soft_contact/mujoco_sidecar.py --host 127.0.0.1 --port 8765

# Optional zero-dependency OpenAI/Ollama tool-calling local LLM bridge for desktop testing
python3 tools/local_llm_bridge.py --host 127.0.0.1 --port 11434
```

### 3. Export Dual WebAssembly & Native Desktop Builds

```bash
# Dual WebAssembly bundle (dist/web/ with st/, mt/, anthro/, vendor/mujoco/, mujoco-worker.js, llm-worker.js, index.html, coi-serviceworker.js)
bash tools/export_all.sh --target web

# Native desktop Vulkan builds (dist/linux/, dist/windows/, dist/macos/)
bash tools/export_all.sh --target linux
bash tools/export_all.sh --target desktop
bash tools/export_all.sh --target all
```

### 4. Run Automated Playwright WebAssembly Verification

Verifies three standalone browser passes (`verify_web.cjs`) plus a live Local Settlement Hub E2E pass (`verify_hub.cjs`) against `dist/web/` with zero console/page/HTTP/external errors:
1. **Plain HTTP + iPhone 15 Pro Max / iOS Safari UA:** direct `Web_ST` boot, zero reloads, mobile touch HUD active, Earth default biome, `tier1LoadedCount >= 30` and `pbrTextureSetsApplied === 4`, lazy MuJoCo WASM worker & lazy LLM Web Worker both idle (`workerStarted === false`), non-blank WebGL 2 frames.
2. **Plain HTTP Desktop Chromium:** Cross-Origin Isolation Service Worker upgrade, `sessionStorage` 1-reload fallback guard, and hardened blocked-`sessionStorage` ST fallback.
3. **COOP/COEP Isolated Desktop Chromium (`verify_web.cjs`):** `Web_MT` boot (`crossOriginIsolated === true`), both MuJoCo and LLM workers idle at boot, default Earth biome (`1.0g`), default Tier-1 PBR (`tier1LoadedCount >= 30`, `pbrTextureSetsApplied === 4`) and live `tier0` (`0` / `0`) <-> `tier1` (`>= 30` / `4`) toggle, client-side `window.__LIVING_SETTLEMENT_VOICE__` & Keyboard-Only boot defaults, STT/TTS toggle & simulated voice command -> silent Keyboard-Only fallback, camera toggle, Grow Room sculpted `PocketPal-02` view & extreme Grow Console heat-stress consequence, zero-lockout Bioprinting + Diaper Machine hazards, Kitchen cooking, Animal Pen fetch training + outdoor Florida PBR yard & Hatch House visual captures, Jolt Sports Court ball kick, 220 kg Weightlifting overload & 6-pair plate sync, 3-day Florida tropical storm sequence (`storm_3d_fl`), lazy real `@mujoco/mujoco@4.1.0` WASM Web Worker soft-contact nominal (`6 N`) + unsafe overload (`90 N` -> `mujoco_bioprint_crush`) + bench reset, **Anthro-01 uncovered endoskeleton atrium + Motor Lab WASM (`>= 0.5x RT` muscle twitch, `smoke_untrained` policy parity `<= 1e-4`, fail-closed client-side Policy JSON drop-in rejecting malformed/wrong-dimension JSON and hot-swapping valid `rtx3080_demo` while preserving `smoke_untrained` badge) + 5-finger hand close-up**, **Milestone 8 & 9 multi-humanoid fleet fabrication (`Anthro-03`), autonomous task scheduling (`setRobotTask`/`setRobotAutoAssign`), unfabricated covering rejection (`requires_fabrication`), `printed_polymer`/`printed_metal` fabrication, vascularized `bioprinted_skin` + living iris/Anagen scalp hair pigments (`emerald_green` / `auburn_copper`) & `0.60` cutaway capture (`passC-16`), quantitative humanoid experiments (`locomotion_benchmark` + `vascular_skin_flex`) with JSON/CSV export, client-side 3-slot browser `localStorage` save/restore/delete + invalid-slot fail-closed guard, offline-safe `hub_offline` checks for `dispatchLabExperiment`, `saveExperimentArtifact`, and `refreshHubAnthroPolicies`, and Wave-2/Wave-3 upgraded Bio Wing, Grow Room, Surface Hatch, Robot Workshop (`passC-20`), and Surface Yard panorama (`passC-21`) captures**, lazy self-hosted `web/llm-worker.js` round-trip (`browser_webgpu_llm` routing `"Atlas, report O2 closure and fission reactor metrics"` -> `report_lab_metrics` / `eclss` with grounded telemetry and loopback enforcement), Off-World Biome switching (`lunar_south_pole`, `martian_lava_tube`, `orbital_spin_ring`, clean return to `earth_underground_fl`), robot dialogue & live fabrication telemetry, Build Mode placement, and backward-compatible `save/1..6 -> save/7` migration + atomic rollback (including smuggled unfabricated covering and invalid `save/7` task/pigment rejection).
4. **Live Local Settlement Hub E2E (`verify_hub.cjs`):** Launches `hub/settlement_hub.py` against isolated temporary git repos, verifies COOP/COEP hosting + `/hub.js` injection, authenticates as owner, opens static (`:8701+`) and CLI lab workbench overlays via `[F]`, verifies cross-port iframe loading, executes an allowlisted action and verifies the commit on `settlement-sim/live` without touching the user checkout, triggers the 5 s watcher `repo.updated` push, verifies vendored xterm.js + read-only file viewer, verifies owner-only `POST /api/repos/<id>/artifacts` isolated worktree commit (`experiments/settlement_artifacts/e2e_m9_run.json`) and path-traversal `400` rejection, verifies owner-only `POST /api/repos/<id>/promote` curated `settlement-sim/contribution/1` worktree commit (`experiments/settlement_runs/e2e-m10-promo-001.json`) and zero-SHA `400` rejection, verifies `GET /api/anthro/policies` (`HTTP 200` + `CORP: cross-origin`), and verifies opt-in `/spectator` gallery default-`403` (`spectators_disabled`) and `--spectators` read-only `200` mode with zero console/page/HTTP errors.

```bash
node tools/verify_web.cjs --dist dist/web
node tools/verify_hub.cjs --dist dist/web
```

Optional query-parameter overrides for local browser inspection: `?mode=st` forces Single-Threaded WASM-SIMD; `?mode=mt` requests Multi-Threaded WASM.

## Open-Source Credits & Acknowledgements

- **Godot Engine 4.7.2** (MIT License) -- 3D engine, GDScript runtime, Vulkan Forward+ desktop backend, and WebGL 2.0 (`gl_compatibility`) web export pipeline.
- **Jolt Physics** (MIT License) -- Built-in 3D rigid-body and character physics backend.
- **MyoSuite / MyoHub MyoSim (`myo-sim==0.2.5`, `myofullbody`)** (Apache-2.0 License, V. Caggiano et al., L4DC 2022) -- Upstream anatomical musculoskeletal reference model adapted via `humanoid-robotics` for Anthro-01 (`104` bodies, `123` DoF, `416` Hill-type muscles, `424` tendons, `51` joint couplings).
- **MuJoCo `4.1.0` & `@mujoco/mujoco` WASM** (Apache-2.0 License, Google DeepMind) -- Soft-contact and musculoskeletal physics engine for the verified MJCF benches, Anthro-01 Motor Lab, Python verification/sidecar scripts, optional C++ GDExtension scaffold, and client-side WebAssembly Worker.
- **`aiohttp`** (Apache-2.0 License) -- Async HTTP, WebSocket, and per-lab reverse proxy server powering the optional Local Settlement Hub (`hub/`).
- **`@xterm/xterm` `6.0.0` & `@xterm/addon-fit` `0.11.0`** (MIT License) -- Self-hosted, SHA-256-pinned browser terminal assets vendored in `hub/static/vendor/xterm/` for CLI-only companion repository workbenches.
- **Blender `4.0.2`** (GPL License) -- Headless procedural modeling, PBR material setup, `COLOR_0` vertex AO baking, 3-tier LOD `.glb` export pipeline (`assets_pipeline/build_assets.py`, `assets_pipeline/build_anthro_robot.py`), and Track B AI-3D drop-in normalizer (`assets_pipeline/ingest_ai_glb.py`).
- **Pillow & NumPy** (HPND / BSD Licenses) -- Seamless `1024x1024` WebP PBR albedo/normal/roughness map synthesis and verification (`assets_pipeline/build_pbr_textures.py`).
- **Tripo3D H3.1 via `fal.ai` (`tripo3d/h3.1/image-to-3d`)** -- Used in Milestone 6 (`7` hero characters/fauna/power/pine assets), Milestone 8 Wave-2 (`12` hero lab machines & walkthrough surface structures, `$4.50` spend), and Milestone 9 Wave-3 (`7` remaining visible settlement & surface props including walkthrough `animal_pen_shelter`, `$2.63` / `$2.625` exact spend preserving `~$10.24` remaining account credits; `26 / 29` AI-ingested assets total) from the `26` committed `1024x1024` studio concept images before headless Blender `4.0.2` normalization (`tools/ingest_ai_glb.sh`). Milestone 7 spent `$0.00` on external paid APIs.
- **Open-Weight Host-GPU AI-3D Backends (Optional Track B)** -- Compatible with **Tencent Hunyuan3D-2.1 / Hunyuan3D-2**, **Microsoft TRELLIS**, and **StableX Hi3DGen** via `assets_pipeline/run_local_3d_gen.py` (user-installed locally on host GPU; not bundled in this repository).
- **Cross-Origin Isolation Service Worker** (MIT License, inspired by `coi-serviceworker`) -- Enables `SharedArrayBuffer` on static hosts like GitHub Pages while preserving single-threaded fallback on iOS Safari.
- **Web Speech API & WebGPU API (Browser Native)** -- Optional, 100% client-side `SpeechRecognition`, `speechSynthesis`, and `navigator.gpu` / ES-module Web Worker integration with zero external servers or API keys.
- **Companion `settlement-007` Hobby Repositories** -- Read-only engineering data anchors, CAD references, and optional Local Settlement Hub integration across `humanoid-robotics`, `rural-florida-agriculture`, `follow-me-drone-agent`, `open-construction-equipment`, `habitat-resource-sandbox`, `regeneration-virtual-cell-lab` / `regen-workbench`, `artificial-womb-sim` / `artificial-womb-models`, `diaper-changing-machine` / `diaper-changing-machines`, `bioprinting-workbench`, `machine-cad-agent`, `anagen`, `geroscience-compound-atlas`, `uniStemCourseSimulators`, [`reversible-iris-color-change`](https://github.com/dylanstechmann/reversible-iris-color-change) (formerly `iris-color-without-contacts`; coupled PK-optics, LHS/PRCC uncertainty, pulsed-dosing / `q`-recycling / optical-pathway structural stress tests, strict `verify_wave_receipts.py --check-explorer`, and standalone `docs/iris-research-explorer.html` live on GitHub Pages at `https://dylanstechmann.github.io/reversible-iris-color-change/`, crediting `GSE199013`, RCSB PDB, AlphaFold DB, Sarna & Swartz 1988, `RDKit`, `SciPy`, `NumPy`, `AnnData`, and `Matplotlib`), and `base-editing-hub` (`v0.7.0` 26-locus (24 GRCh38 + 2 rice IRGSP-1.0) / `13`-modality-supplement-study / `54`-observation catalog, `Ensembl 116`).

## License

Released under the [MIT License](LICENSE).
