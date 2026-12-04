# `living-settlement-sim` Visual Polish & Automated 3D Asset Pipeline Plan (Milestone 5)

## Goal Description

Milestones 1–4 delivered all gameplay systems, 20 Tier-1 Blender/CAD PBR `.glb` lab/facility benches (`2.60 MiB`), live `@mujoco/mujoco@4.1.0` WASM soft-contact benches, pluggable Voice/LLM routing, and 4 off-world biomes. However, visual inspection of our live Playwright screenshots (`passC-01`, `passC-12`) shows that **four remaining visual layers still look boxy / Minecraft-like**:

1. **Characters & Companions:**
   - Researcher player avatar (`project/scripts/player_controller.gd`, lines 229–253) — currently 8 raw `BoxMesh` blocks.
   - Humanoid robots `Atlas-01` & `PocketPal-02` (`project/scripts/robot_visual_3d.gd`) — currently primitive `BoxMesh`/`CylinderMesh` limbs & torso.
   - Animal companions `Rover-01` (Border Collie) & `Clover-02` (Dwarf Dairy Goat) (`project/scripts/activity_entities_3d.gd`, lines 241–360) — currently stacked `BoxMesh` shapes.
2. **Architectural & Terrain Surfaces:** Underground concrete floors/walls, atrium ceiling/columns, Florida grass/soil, Lunar regolith, Martian iron-oxide dust, and Orbital metal deck currently use untextured flat colors + vertex AO (no albedo grain, normal maps, or roughness variation).
3. **Hero Surface & Off-World Structures:** `FissionReactorPod`, `RadiatorWings`, `AirlockCollar`, `HatchHouse`, and surface trees are still basic primitives rather than detailed PBR `.glb` modules.
4. **Lighting & Atmosphere Polish:** Upgrading fill lights, rim lighting, atrium practical fixtures, and biome sky/sun contrast while keeping `WebGL 2` + iPhone 15 Pro Max (`Web_ST`) smooth at `60 fps`.

**Constraint from Owner:** Zero manual sculpting/drawing, **avoid burning paid API compute**, leverage existing **Gemini Ultra 20x / Antigravity subscription** and **powerful host laptop GPU (RTX 3080 16GB)**, and stay cleanly inside our automated Godot 4.7.2 + WebAssembly pipeline.

---

## Tool & Ecosystem Audit (2026 Ground Truth)

### 1. Environment & API Keys Checked (Read-Only, Names Only)
- Sibling `regen-workbench/.env` currently has **no populated `KEY=VALUE` entries**; `regen-workbench/.env.example` lists only biology/ML keys (`HF_TOKEN`, `NGC_API_KEY`, `NVIDIA_API_KEY`, `OMTX_API_KEY`, `JAPANFOLD_API_KEY`, `NCBI_API_KEY`, `OPENALEX_API_KEY`) — **no OpenRouter, Meshy, Tripo, or Gemini keys are present there.**
- Per workspace security rules (`AGENTS.md`), credentials must never be copied into repositories or shared container volumes.
- The Linux dev container has **16 CPU cores, 31 GB RAM, Blender 4.0.2, and no GPU passthrough** (`NO_GPU_IN_CONTAINER`), so local GPU 3D inference runs directly on the **host laptop GPU (RTX 3080 16GB)** and drops outputs into the repo's automated Blender post-processor.

### 2. Generator Comparison Matrix

| Tool / Platform | Runs Locally on Laptop GPU? | Outputs Game `.glb` + Rig? | Paid API Cost | Fit for `living-settlement-sim` |
| :--- | :--- | :--- | :--- | :--- |
| **Antigravity built-in `image-generator` + Headless Blender `bpy`** | Runs **right now in this session** (CPU + Gemini Ultra sub) | Seamless PBR textures + sculpted multi-part articulated `.glb` + 3-tier LODs | **$0 extra** (included in Antigravity/Ultra) | **Best immediate Track A upgrade** — zero wait, deterministic, tiny web bundle |
| **Hunyuan3D-2 / 2.1 (`Hy3D 2.1`)** (open weights) | **Yes** (`12–16 GB VRAM` fp16/low-VRAM) | Textured PBR `.glb` (pair with **UniRig** or free **Mixamo** for skeleton) | **$0** (local GPU) | **Best Track B hero character/animal generator** on host RTX 3080 16GB |
| **Microsoft TRELLIS / Hi3DGen** (open weights) | **Yes** (`8–12 GB VRAM`) | High-detail PBR `.glb` (no native rig) | **$0** (local GPU) | **Great Track B alternative** for lower VRAM or ultra-crisp geometry |
| **Hunyuan3D 3.6 (`Hy3D 3.6`)** | No (cloud API only: Tencent/fal/Replicate) | High-poly `.glb` | Paid (`$0.22–$2.00` / model) | Skip unless specifically opting to pay per hero asset |
| **Meshy (7.1) / Tripo (3.1)** | No (closed cloud SaaS) | `.glb` + **built-in AI auto-rigging** | `~$20/mo` Pro (`~$0.40–$0.63`/model); Meshy has ~100 free cr/mo (CC-BY) | Optional drop-in only (e.g., 1–2 free-tier characters); no need to pay |
| **Genie 4 (`models/genie-4`)** | No (cloud WebRTC/WS stream) | **No `.glb` export!** Streams `720p @ 24fps` interactive video + audio (`120 s` max session) | **Paid only** (`~$6.05/min`, `0` free tier, no tools) | **Not suitable** for 3D game assets or deterministic Jolt/MuJoCo sim |
| **OpenRouter** | Cloud LLM gateway | **Text/vision LLMs only** (no `.glb` 3D mesh models) | Pay-per-token | Useful only for code/prompting, not 3D mesh generation |
| **Google AI Studio / Gemini Ultra 20x web** | Cloud web UI | Great for **concept turnaround sheets** (`front/side/back`) & art direction from the GitHub repo; **not** direct `.glb` export | **$0 extra** in consumer web UI (note: API keys bill separately!) | Great optional feeder into Track B local Image-to-3D — or generated directly via `image-generator` |

> **Why switching to Cline / Kilo Code is unnecessary:** Moving to another coding extension does not give free access to closed paid 3D APIs (Meshy/Tripo/Hy3D 3.6). The highest-leverage **$0 paid-compute** stack is **Track A (Antigravity built-in `image-generator` 1024px PBR textures + sculpted Blender `bpy` character/robot/animal/prop upgrades + lighting)** combined with **Track B (a one-command local GPU runner on the host RTX 3080 16GB for open-weight Hunyuan3D-2.1 / TRELLIS + automated Blender decimate/LOD/pivot/AO ingestion)** that seamlessly upgrades any character or prop `.glb` generated locally.

---

## Approved Execution Decisions

1. **Execution Scope — Track A + Track B Scaffolding Together:** Build **Track A immediately** (1024px seamless PBR textures + sculpted articulated Blender `.glb`s for Researcher, `Atlas-01`, `PocketPal-02`, `Rover-01`, `Clover-02`, `FissionReactorPod`, `AirlockCollar`, `HatchHouse`, stylized trees + atrium/surface lighting polish + studio concept turnaround sheets) **AND** ship **Track B's automated drop-in pipeline** (`assets_pipeline/ingest_ai_glb.py`, `assets_pipeline/run_local_3d_gen.py` for Hunyuan3D-2.1 / TRELLIS on host RTX 3080 16GB, and `assets_pipeline/concepts/` studio turnarounds) so running one command on the host GPU automatically upgrades any hero character/prop without touching Godot code.
2. **Visual Art Direction — Photorealistic High-Density (`1024x1024` WebP PBR Textures):** Tactile PBR concrete/brushed-metal/regolith/grass/acoustic textures at `1024x1024` with derived tangent-space OpenGL normal maps and physically calibrated roughness maps (`<= 3.5 MiB` total across all 21 `.webp` files), paired with warm laboratory key lights + cool cyan telemetry accents — sharp on desktop and smoothly compressed for mobile/WebGL 2.
3. **Host Laptop GPU Defaults:** NVIDIA RTX 3080 16 GB VRAM -> default Track B backend `"hunyuan3d"` (`Hunyuan3D-2.1` fp16 + `UniRig` / `Mixamo` rigging notes), with `--backend trellis` and `--vram 8gb|12gb|16gb` options also supported.

---

## Proposed Architecture

```mermaid
flowchart LR
    subgraph TrackA["Track A: Immediate in Antigravity ($0 Paid Compute)"]
        IG["Antigravity image-generator<br/>(Tileable Albedo + Studio Concepts)"]
        PBR["assets_pipeline/build_pbr_textures.py<br/>(Normal + Roughness Derivation, 1024px WebP)"]
        BPY["assets_pipeline/build_assets.py<br/>(Sculpted Articulated .glb: Avatar, Robots, Animals, Off-World Rig)"]
        IG --> PBR
        PBR --> TEX["project/assets/textures/*.webp"]
        BPY --> GLB["project/assets/tier1/*.glb (3-Tier LODs + COLOR_0 AO)"]
    end

    subgraph TrackB["Track B: Local Host RTX 3080 16GB ($0 Paid Compute)"]
        IG --> CON["assets_pipeline/concepts/*.jpg<br/>(Clean 1024px Studio Turnarounds)"]
        CON --> GEN["Host GPU: Hunyuan3D-2.1 / TRELLIS / Hi3DGen<br/>(or Free-Tier Meshy/Tripo .glb)"]
        GEN --> RAW["assets_pipeline/raw_ai_glb/*.glb"]
        RAW --> ING["assets_pipeline/ingest_ai_glb.py<br/>(Headless Blender Retopo, LOD0/1/2, Texture Bake, Pivot, COLOR_0 AO)"]
        ING --> GLB
    end

    TEX --> WB["WorldBuilder / PlayerController / RobotVisual3D / ActivityEntities3D"]
    GLB --> WB
    WB --> CI["Headless Godot Tests + Dual MT/ST Web + Playwright Visual Audit"]
```

---

## Proposed Changes

### 1. Seamless PBR Surface Texture Pack (`assets_pipeline/` & `project/assets/textures/`)
Generate 7 seamless tileable surface sets (`1024x1024` WebP albedo + Python/NumPy wrapped Sobel tangent-space OpenGL normal map + calibrated grayscale roughness map, total `<= 3.5 MiB`) using Antigravity's built-in `image-generator` + deterministic offline map derivation:
- `lab_concrete_floor` (subtle poured epoxy/concrete joints for underground labs)
- `lab_wall_panel` (clean Bell Labs architectural acoustic/steel paneling)
- `atrium_ceiling_acoustic` (ribbed perforated industrial lab ceiling tiles)
- `florida_grass_soil` (natural rural Florida parcel ground)
- `lunar_regolith` (cratered fine gray lunar regolith)
- `mars_regolith` (wind-rippled Martian iron-oxide dust & pebbles)
- `orbital_hull_deck` (brushed dark titanium deck grating)

#### [NEW] `assets_pipeline/build_pbr_textures.py`
- Deterministic PEP 723 Pillow/NumPy pipeline converting generated seamless base images (plus deterministic procedural fallbacks if needed) into `1024x1024` WebP `albedo`, `normal`, and `roughness` maps with SHA-256 tracking (`project/data/pbr-textures-manifest.json`), CI `--check` mode requiring zero raw source inputs, and zero external runtime calls.

#### [NEW] `project/assets/textures/*_{albedo,normal,roughness}.webp`
- Imported cleanly into Godot 4.7.2 with mipmaps (`mipmaps/generate=true`), `repeat` enabled, and `uv1_triplanar = true` (WorldBuilder architectural & terrain materials) so zero UV stretching occurs on resized rooms or surface slabs, keeping `WebGL 2` + `iOS Safari` VRAM footprint lean.

---

### 2. Sculpted Articulated Character, Robot, Animal & Hero Prop `.glb` Upgrade (`assets_pipeline/` & `project/assets/tier1/`)
Extend our deterministic headless Blender `4.0.2` pipeline so **zero core characters or hero structures remain raw Minecraft boxes**:

#### [MODIFY] `assets_pipeline/build_assets.py`
Add **9 new Tier-1 PBR `.glb` assemblies** (all bottom-center normalized, baked `COLOR_0` AO, `LOD0_High`/`LOD1_Medium`/`LOD2_Low`, keeping total Tier-1 `.glb` pack lean):
1. `researcher_avatar.glb` — sculpted Head + AR Visor + Hair/Collar, Torso Lab Coat + Utility Belt, Field Backpack, articulated Upper/Lower Arms & Legs with rounded shoulders/knees/boots so `PlayerController` animates natural walking/running/climbing/mantling swing without requiring external skeletal clips.
2. `robot_atlas_kit.glb` & `robot_pocketpal_kit.glb` — sleek beveled humanoid chassis, articulated limb shells, rounded optical/LiDAR sensor heads, dual-jaw grippers, and modular battery/tool pods preserving **100% of Milestone 1's 6-slot visual part swapping**.
3. `animal_border_collie.glb` (`Rover-01`) & `animal_dwarf_goat.glb` (`Clover-02`) — subdivided organic smooth-shaded torso, sculpted head/muzzle/ears/horns, tapered articulated legs, and wagging tail pivots preserving all M2 obedience/mood/roam behaviors.
4. `offworld_fission_pod.glb`, `offworld_airlock_collar.glb`, `surface_hatch_house.glb`, and `florida_pine_tree.glb` — upgrading the outdoor surface yard and Martian/Lunar/Orbital vistas from bare cylinders/boxes to detailed architectural/aerospace assets.

#### [MODIFY] `project/scripts/player_controller.gd`, `project/scripts/robot_visual_3d.gd`, `project/scripts/activity_entities_3d.gd`, `project/scripts/world_builder.gd`
- Bind the new sculpted `.glb` articulated visuals cleanly under the existing `AvatarRig`, robot slot pivots, animal limb pivots, and `OffWorldSurfaceRig` / `SurfaceParcel` nodes, respecting the **Tier-1 PBR GLB / Tier-0 Blockout** live toggle and `QualityManager` 3-tier LODs (`Low`/`Medium`/`High`), while keeping 100% of existing Jolt colliders, `nav_source`, `mantle_ledge`, status LEDs, and `ConsequenceVfx` bindings untouched.
- Wire seamless PBR texture sets (`albedo` + `normal_texture` + `roughness_texture`) onto `WorldBuilder` floors, walls, ceilings, and all 4 biome grounds (keeping `Tier-0 Blockout` clean for instant before/after comparison), plus lighting polish (soft warm lab fill lights, subtle rim contrast, crisp sun disk & hemisphere ambient balance).

---

### 3. Track B: Zero-Paid-Compute Local GPU AI-3D Drop-In Pipeline (`assets_pipeline/`)
So ultra-high-detail hero characters/props can be generated on the **host laptop GPU (RTX 3080 16GB)** with **Hunyuan3D-2.1**, **TRELLIS**, or **Hi3DGen** (or free-tier Meshy/Tripo `.glb`s) and ingested automatically in one command:

#### [NEW] `assets_pipeline/concepts/*.jpg` & `assets_pipeline/concepts/prompts.json`
- Clean studio-lit `1024x1024` neutral reference images generated via Antigravity's built-in `image-generator` (Researcher in lab jacket & expedition backpack, `Atlas-01` humanoid research robot, `PocketPal-02` compact lab bot, `Rover-01` Border Collie, `Clover-02` Dwarf Dairy Goat, `43 kWe` Fission Reactor Pod) + structured prompts & rigging notes for local Image-to-3D.

#### [NEW] `assets_pipeline/run_local_3d_gen.py`
- Standalone PEP 723 host-GPU script supporting open-weight **Hunyuan3D-2.1** (`--backend hunyuan3d`, default for RTX 3080 16GB) and **Microsoft TRELLIS** (`--backend trellis`) + VRAM presets (`--vram 8gb|12gb|16gb`), reading `assets_pipeline/concepts/*.jpg` and writing raw AI meshes to `assets_pipeline/raw_ai_glb/<asset_id>.glb` (`gitignored` so huge 50 MB raw meshes never bloat git).

#### [NEW] `assets_pipeline/ingest_ai_glb.py` & `tools/ingest_ai_glb.sh`
- Automated headless Blender `4.0.2` post-processor that takes **any** raw `.glb` dropped into `assets_pipeline/raw_ai_glb/<asset_id>.glb` (from Hunyuan3D-2.1, TRELLIS, Hi3DGen, Meshy, Tripo, or Blender) and automatically:
  1. Validates and strips non-visual physics/lights/cameras,
  2. Normalizes orientation (`+Y` up, `-Z` forward), metric target height/bbox from `assets-manifest.json`, and bottom-center pivot (`min_y = 0`),
  3. Decimates cleanly into `LOD0_High` (`<= 4,000` tris), `LOD1_Medium` (`<= 1,600` tris), and `LOD2_Low` (`<= 650` tris),
  4. Downscales oversized 4K AI textures to WebGL-safe `512px`–`1024px` WebP/JPEG (`<= 450 KB` per asset),
  5. Bakes `COLOR_0` per-vertex AO and writes directly to `project/assets/tier1/<asset_id>.glb`, regenerating `tier1-build-report.json` and `assets-manifest.json`.

---

## Verification Plan

### Automated Tests
1. `python3 -B tools/sync_portfolio_data.py --check && python3 -B tools/sync_portfolio_data.py --check --offline`
2. `uv run soft_contact/verify_mjcf.py --check`
3. `uv run assets_pipeline/build_pbr_textures.py --check`
4. New headless Godot suites `project/tests/test_m5_pbr_textures.gd` and `project/tests/test_m5_visual_polish_and_characters.gd` verifying:
   - All 7 seamless `1024x1024` PBR surface texture sets (`albedo`/`normal`/`roughness`, 21 WebP files `<= 3.5 MiB` total) match manifest SHA-256 digests, load as `1024x1024` `Texture2D` with mipmaps, apply across all 4 biomes without WebGL 2 vertex-color hazards, and toggle cleanly between `tier1` and `tier0` with zero node leaks.
   - All 6 Track B studio turnaround concept `.jpg` files (`<= 180 KiB` each, `< 1.0 MiB` total) and pure-ASCII `assets_pipeline/concepts/prompts.json` exist with zero host path leaks.
   - All new character/robot/animal/off-world `.glb` assets load with 3-tier LODs, `ARRAY_COLOR` on every surface, and stay within total pack byte budget.
   - `assets_pipeline/ingest_ai_glb.py` round-trip test using a synthetic dense high-poly `.glb` verifying automatic decimation, LOD generation, bottom-center normalization, and byte-budget compliance.
5. Full headless Godot test suite (`0` failures, `0` warnings/errors):
   `"$(bash tools/install_godot.sh)" --headless --path ./project --script res://tests/run_tests.gd`
6. Full dual MT/ST Web + Linux/Windows/macOS export (`bash tools/export_all.sh --target all`), Linux smoke test, and full Playwright Chromium E2E (`node tools/verify_web.cjs` — `0` console/page/HTTP/failed/external errors across Pass A iOS Safari ST, Pass B COI guards, and Pass C Desktop MT).
7. `secrets-guard` scan & host-path leak check (`0` matches).

### Manual & Visual Verification
- Visually inspect before/after Playwright screenshots (`passC-01-desktop-mt-third-person.png` showing the upgraded Researcher + `Atlas-01` + textured Bell Labs Atrium, `passC-08-activities-yard.png` showing sculpted `Rover-01` & `Clover-02`, `passC-12-mars-biome-3d.png` showing textured Martian regolith + detailed Fission Reactor Pod + Researcher, and `passA-ios-safari-st.png` verifying crisp mobile framing and load speed).
- Verify live GitHub Pages deployment (`https://dylanstechmann.github.io/living-settlement-sim/`) after `CI & GitHub Pages` passes.
