# `assets_pipeline/` -- Track A (Blender/CAD PBR) & Track B (Local AI-3D Drop-In)

Reproducible headless asset pipelines for `living-settlement-sim` combining:

- **Track A (Zero-GPU Reproducible Pack):** Seamless `1024x1024` WebP PBR surface texture maps (`build_pbr_textures.py`) and `29` Tier-1 headless Blender `4.0.2` / read-only sibling CAD `.glb` models (`build_assets.py` + `tools/build_tier1_assets.sh`).
- **Track B (Zero-Paid-Compute Host-GPU Drop-In):** Local open-weight Image-to-3D generation pre-configured for an NVIDIA RTX 3080 Laptop 16 GB VRAM (`run_local_3d_gen.py` supporting Hunyuan3D-2.1, Microsoft TRELLIS, and StableX Hi3DGen, plus free-tier Meshy/Tripo web drop-in), paired with a one-command headless Blender `4.0.2` normalizer, 3-tier LOD decimator, `COLOR_0` AO baker, and size-budget verifier (`ingest_ai_glb.py` + `tools/ingest_ai_glb.sh`).

> **Personal Hobby & AI-Assisted Framing:** Developed as a personal hobby and learning simulation pipeline with AI-assisted authoring and agent-run build/verification scripts. Sibling CAD models are read strictly read-only from companion repositories in the parent directory (never modified) with clean procedural Blender fallbacks when absent. Upstream open-source tools and research models credited below.

---

## Track A: Reproducible PBR Surface Textures & 29-Asset Blender/CAD Pack

### 1. Seamless `1024x1024` WebP PBR Surface Textures (`build_pbr_textures.py`)

Derives calibrated albedo, OpenGL tangent-space normal (`+Y` up), and grayscale roughness WebP maps under `project/assets/textures/` with SHA-256 verification in `project/data/pbr-textures-manifest.json` (total budget `<= 3.50 MiB`):

```bash
# Verify committed 7 sets (21 x 1024x1024 WebP files) with zero raw inputs required
uv run assets_pipeline/build_pbr_textures.py --check

# Rebuild from raw images placed in assets_pipeline/raw_textures/ (gitignored)
uv run assets_pipeline/build_pbr_textures.py emit

# Or rebuild deterministically using built-in procedural fallbacks
uv run assets_pipeline/build_pbr_textures.py emit --procedural-fallback
```

### 2. 29 Tier-1 PBR `.glb` Modules (`build_assets.py` + `tools/build_tier1_assets.sh`)

Every Tier-1 `.glb` exported under `project/assets/tier1/` satisfies:

1. **Exact Metric Normalization:** Normalized against `project/data/catalog.json` and `project/data/assets-manifest.json` (`size_m`) with resting bottom flush at `y = 0.0` (Godot Y-up, `-Z` forward) and centered on `X` / `Z`.
2. **Per-Module Baked Vertex AO (`COLOR_0`):** Deterministic 16-ray Fibonacci-hemisphere `BVHTree` raycast + floor-contact ambient occlusion baked per vertex (`0.55..1.0` linear grayscale) into glTF `COLOR_0` across 100% of primitives for WebGL 2 safety.
3. **Calibrated PBR Materials:** Standard glTF 2.0 `pbrMetallicRoughness` materials compatible with Godot `4.7.2-stable` `forward_plus` and WebGL 2 `gl_compatibility`.
4. **3-Tier Explicit LODs:** Three named `Mesh` children (`LOD0_High`, `LOD1_Medium`, `LOD2_Low`) with strictly decreasing triangle counts (`lod0 > lod1 > lod2 > 0`) and strict per-LOD AABB retention (`0.80x..1.15x` of `LOD0_High` per axis, grounded within `+-0.08 m`).
5. **Lean Web Pack Budget:** Total committed size across all `29` `.glb` files is strictly validated `<= 10.00 MiB` (`<= 450 KiB` per individual `.glb`).

#### Read-Only Sibling CAD Provenance

When companion repositories are present alongside `living-settlement-sim`:

| Asset ID | Read-Only Sibling CAD Source | Notes |
| --- | --- | --- |
| `bioprinting_bench` | `bioprinting-workbench/assets/bioprinter.glb` | Mounted on stainless lab bench plinth |
| `regen_incubator_bench` | `bioprinting-workbench/assets/incubator.glb` | Mounted on cleanroom cabinet + assay monitor |
| `artificial_womb_bench` | `bioprinting-workbench/assets/perfusion_chamber.glb` + `perfusion_pump.glb` | Combined on dual-bus failover stand |
| `diaper_machine_m01_gantry` | `diaper-changing-machines/cad-studies/m01-gantry/builds/baseline-e9dbe12ab861/assembly.glb` | Millimeter-normalized on test bench with PBR roughness calibration |
| `lab_workbench` | `bioprinting-workbench/assets/microscope.glb` | Mounted on brushed stainless workbench |
| `drone_printer_r2` | `follow-me-drone-agent/_site/parts/tag_enclosure.glb` + `thrust_stand.glb` | CoreXY enclosure with R2 parts on build plate & inspection shelf |
| `drone_part_tag_enclosure` | `follow-me-drone-agent/_site/parts/tag_enclosure.glb` | Exact metric R2 PLA enclosure (`13.33 g` anchor) |

The `29` Tier-1 assets currently combine `3` parametric Blender `bmesh` / read-only CAD modules (`source_provenance: "blender_bpy_pbr"` / `"sibling_cad_import"`: `partition_wall_4m`, `grow_led_bar`, and `drone_part_tag_enclosure`) and `26` AI-ingested hero PBR `.glb` models (`source_provenance: "ai_ingested"`):

- **Wave 1 (Milestone 6 -- 7 hero characters, robots, animals, fission pod & foliage):** `researcher_avatar`, `robot_atlas_01`, `robot_pocketpal_02`, `animal_rover_01`, `animal_clover_02`, `offworld_fission_pod`, and `florida_pine_tree`.
- **Wave 2 (Milestone 8 -- 12 hero lab machines, hydroponics, life-support & surface structures):** `bioprinting_bench`, `regen_incubator_bench`, `artificial_womb_bench`, `diaper_machine_m01_gantry`, `drone_printer_r2`, `lab_workbench`, `hydro_rack_4tier`, `kitchen_galley`, `weightlifting_rack`, `surface_hatch_house`, `offworld_airlock_collar`, and `air_scrubber_unit`.
- **Wave 3 (Milestone 9 -- 7 settlement utility, solar, workshop, shelter & shed props):** `water_cistern_200l`, `solar_panel_row_5kw`, `battery_cabinet_20kwh`, `robot_charger_pad`, `storage_shelf`, `animal_pen_shelter`, and `surface_shed_module`.

All `26` AI-ingested assets were generated from the committed `1024x1024` concept references under `assets_pipeline/concepts/` with `fal.ai` `tripo3d/h3.1/image-to-3d` and normalized via `tools/ingest_ai_glb.sh` (total 29-asset pack `<= 10.00 MiB`). Parametrically authored Blender fallback builders remain in `build_assets.py` for all 29 assets.

#### Track A Commands

```bash
# Rebuild all 29 Tier-1 .glb assets, update project/data/tier1-build-report.json, and re-sync manifests
bash tools/build_tier1_assets.sh

# Rebuild a subset directly via headless Blender
blender --background --factory-startup --python assets_pipeline/build_assets.py -- \
  --only bioprinting_bench,hydro_rack_4tier

# Verify manifest & SHA-256 alignment without rebuilding
python3 -B tools/sync_portfolio_data.py --check
python3 -B tools/sync_portfolio_data.py --check --offline
```

---

## Track B: Zero-Paid-Compute Local Host-GPU AI-3D Drop-In Pipeline

Track B lets you upgrade any of the `26` hero characters, robots, animals, foliage, lab machines, hydroponics, utility props, and surface structures listed in `assets_pipeline/concepts/prompts.json` (`7` Wave-1 + `12` Wave-2 + `7` Wave-3) using committed `1024x1024` concept references under `assets_pipeline/concepts/` (`prompts.json` + `.jpg`), running open-weight Image-to-3D models locally on your own GPU with **zero paid API calls and zero API keys** -- or dropping in `.glb` files exported from external generators (such as Tripo H3.1 via `fal.ai` or free-tier Meshy/Tripo web tools; the `26` committed Milestone 6 + Milestone 8 + Milestone 9 hero assets were generated with `fal.ai` `tripo3d/h3.1/image-to-3d` and normalized through `tools/ingest_ai_glb.sh`).

Large intermediate raw meshes in `assets_pipeline/raw_ai_glb/` are gitignored; only the lean normalized `<= 450 KiB` `.glb` files under `project/assets/tier1/` are committed.

### Step 1: Generate Raw High-Poly `.glb` Meshes Locally (`run_local_3d_gen.py`)

Pre-configured for an **RTX 3080 Laptop 16 GB VRAM / 64 GB RAM / 8-core i9** host (`--backend hunyuan3d --vram 16gb`). Generates assets sequentially and flushes `torch.cuda.empty_cache()` between assets to protect laptop VRAM.

```bash
# Inspect all 26 concept assets and status
python3 -B assets_pipeline/run_local_3d_gen.py --list-assets

# Print copy-paste uv / pip CUDA + upstream clone setup commands for your chosen backend
python3 -B assets_pipeline/run_local_3d_gen.py --print-setup --backend hunyuan3d

# Validate concept images & print exact execution plan on CPU (zero GPU/torch required)
python3 -B assets_pipeline/run_local_3d_gen.py --dry-run

# Live local-GPU run (default: Hunyuan3D-2.1 hy3dshape + low-VRAM offloaded hy3dpaint)
python3 -B assets_pipeline/run_local_3d_gen.py \
  --backend hunyuan3d --vram 16gb --repo-dir external_hunyuan3d_2_1

# Alternative open-weight backends & VRAM tiers (8gb | 12gb | 16gb | 24gb)
python3 -B assets_pipeline/run_local_3d_gen.py \
  --backend trellis --vram 16gb --repo-dir external_trellis --only researcher_avatar,robot_atlas_01
python3 -B assets_pipeline/run_local_3d_gen.py \
  --backend hi3dgen --vram 12gb --repo-dir external_hi3dgen --only offworld_fission_pod
```

| Backend | Upstream Repo / Model | Default `16gb` Settings | Notes |
| --- | --- | --- | --- |
| `hunyuan3d` (default) | `Tencent-Hunyuan/Hunyuan3D-2.1` (`hy3dshape` + `hy3dpaint`) or `Hunyuan3D-2` (`hy3dgen`) | `fp16`, 50 steps, octree `384`, stage VRAM flush + `low_vram_mode=True` offloaded `512px` PBR paint | Clone repo, install `requirements.txt`, build `custom_rasterizer` & `DifferentiableRenderer`, pass `--repo-dir external_hunyuan3d_2_1` |
| `trellis` | `microsoft/TRELLIS` (`microsoft/TRELLIS-image-large`) | `fp16`, `spconv` + `xformers`/`flash-attn` fallback, `1024px` GLB bake | Clone `--recurse-submodules`, run `./setup.sh --basic --xformers --diffoctreerast --spconv --mipgaussian --nvdiffrast`, pass `--repo-dir external_trellis` |
| `hi3dgen` | `Stable-X/Hi3DGen` (`Stable-X/trellis-normal-v0-1`) | `fp16`, 50 steps, geometry-first + optional `hy3dpaint` pass | Clone repo, install `requirements.txt`, pass `--repo-dir external_hi3dgen` |

Run `--print-setup --backend <name>` for complete copy-paste `git clone`, `uv`/`pip`, CUDA PyTorch, and native extension build commands.

#### Free-Tier Web Drop-In Alternative (Meshy / Tripo)

If you prefer not to install local CUDA weights, upload any concept `.jpg` from `assets_pipeline/concepts/` to a free-tier web generator (Meshy or Tripo), download the raw `.glb`, and save it as:

```text
assets_pipeline/raw_ai_glb/<asset_id>.glb
```

(for example `assets_pipeline/raw_ai_glb/researcher_avatar.glb`), then run Step 2 below.

### Step 2: One-Command Headless Blender Drop-In Ingest (`tools/ingest_ai_glb.sh`)

Automatically converts raw dense AI `.glb` meshes into strict Godot `4.7.2` + WebGL 2 compliant Tier-1 assets:

1. Strips cameras, lights, armatures, empties, and non-mesh objects; bakes depsgraph-evaluated geometry and transforms.
2. Welds split vertices (preserving UV maps), clears custom split normals, normalizes orientation (`+Y` up, `-Z` forward; optional `--yaw-deg 180` or per-asset `yaw_deg` in `prompts.json`), scales uniformly to target height from `project/data/assets-manifest.json` (with `2.15x` footprint safety clamp for A-pose arms, configurable via `--max-footprint-ratio`), grounds bottom-center (`min_y = 0.0`, `center_x = center_z = 0.0`), and runs deterministic Boolean architectural walkthrough carving on `surface_hatch_house`, `offworld_airlock_collar` (open central shaft floor, dark industrial interior bulkhead walls, and unobstructed North `-Z` entryway doorway), and `animal_pen_shelter` (open South `+Z` front entrance trimmed flush to ground floor) verified by binary raycast on all 3 LODs.
3. Automatically extracts live-consequence material slots via Base Color UV sampling before decimation: cyan emissive slots (`PBR_robot_visor_emissive` on `robot_atlas_01` / `robot_pocketpal_02`, `PBR_fission_beacon_emissive` on `offworld_fission_pod`) and dual hydroponics slots (`PBR_foliage_green` + `PBR_led_grow_emissive` on `hydro_rack_4tier`, toggleable with `--auto-emissive-slots` / `--no-auto-emissive-slots`).
4. Decimates into 3 strict monotonic LODs (`LOD0_High <= 4,000`, `LOD1_Medium <= 1,600`, `LOD2_Low <= 650` tris) with smooth shading, material-boundary delimiting (`delimit={'MATERIAL'}`), 6-axis AABB anchor & interior-corner vertex-group protection (enforcing `0.80x..1.15x` per-LOD AABB retention and grounded `|min_y| <= 0.08 m`), semantic 3-way frame/foliage/LED splitting on `hydro_rack_4tier`, and per-LOD live-slot safeguards.
5. Bakes 16-ray Fibonacci `BVHTree` + floor-contact vertex AO into `COLOR_0` across 100% of vertices on all 3 LODs.
6. Caps embedded textures to `<= 512 px` and exports JPEG-compressed GLB with adaptive LOD/JPEG-quality retry to stay within `--max-bytes` (default `450 KiB`, validating total 29-asset pack `<= 10.00 MiB`).
7. Self-verifies the binary `.glb` and updates only the ingested asset(s) in `project/data/tier1-build-report.json` and `project/data/assets-manifest.json` (`source_provenance: "ai_ingested"`, `source_kind: "ai_ingested"`).

```bash
# Batch-ingest every recognized raw .glb in assets_pipeline/raw_ai_glb/ and refresh Godot imports
bash tools/ingest_ai_glb.sh --reimport

# Single-file ingest with facing override (e.g. external generator outputting +Z forward)
bash tools/ingest_ai_glb.sh \
  --input assets_pipeline/raw_ai_glb/researcher_avatar.glb \
  --asset-id researcher_avatar \
  --yaw-deg 180 \
  --reimport

# Test ingest into a scratch folder without touching committed manifests or reports
bash tools/ingest_ai_glb.sh \
  --input assets_pipeline/raw_ai_glb/researcher_avatar.glb \
  --asset-id researcher_avatar \
  --out-dir /tmp/test_out \
  --no-update-manifests
```

### Optional Rigging & Emissive Material Notes (UniRig / Mixamo)

- **Static / Rigid Hero Props (`offworld_fission_pod`):** No skeletal rig required; drop directly into `assets_pipeline/raw_ai_glb/`. Note that in Track A tests and live telemetry, `offworld_fission_pod` uses the named emissive material slot `PBR_fission_beacon_emissive` for live nominal/SCRAM glow updates (and `robot_atlas_01` / `robot_pocketpal_02` use `PBR_robot_visor_emissive` for thermal/status glow). Preserve or assign those material names if you want live runtime glow bindings on AI-replaced models.
- **Characters & Humanoid Robots (`researcher_avatar`, `robot_atlas_01`, `robot_pocketpal_02`):** Concept images are generated in clean A-pose so you can optionally auto-rig with open-weight **UniRig** or free **Mixamo** before or alongside Blender segmentation (note that `ingest_ai_glb.py` bakes static Tier-1 LOD meshes for `AssetLibrary`, while articulated rigs can be wired into `PlayerController` / `RobotVisual3D` separately).
- **Companion Animals (`animal_rover_01`, `animal_clover_02`):** Ready for UniRig quadruped rigging or static Tier-1 visual drop-in under `ActivityEntities3D`.

### Step 3: Automated End-to-End Round-Trip Verification (`test_ingest_ai_glb.py`)

Validates `run_local_3d_gen.py` dry-runs and live exit-2 setup guards, synthesizes both a dense raw `.glb` (`>= 12,000` tris, `1024x1024` embedded texture, unwanted camera + light, `5.0 m` floating off-center) and edge-case inputs (already low-poly `~400`-tri untextured asymmetric mesh, `--yaw-deg 180` rotation, custom `--out-dir` guard, `--help` short-circuit), runs `tools/ingest_ai_glb.sh` inside a temporary directory (mutating zero committed files), verifies binary GLB / image headers / manifest isolation, and runs a headless Godot `GLTFDocument` runtime load check when `GODOT_BIN` or `godot` is available:

```bash
python3 -B assets_pipeline/test_ingest_ai_glb.py
```

---

## Credits & Upstream Open-Source Projects

- **Tripo3D H3.1 via `fal.ai`** (`tripo3d/h3.1/image-to-3d`) -- generated the `26` Milestone 6 + Milestone 8 + Milestone 9 hero PBR `.glb` meshes from the committed `assets_pipeline/concepts/*.jpg` studio references before headless Blender normalization.
- **Blender** (`4.0.2`, `bpy` / `bmesh` / `io_scene_gltf2`) -- headless mesh authoring, decimation, AO baking, and glTF 2.0 export.
- **Tencent Hunyuan3D-2.1 / Hunyuan3D-2** (`hy3dshape` + `hy3dpaint` / `hy3dgen`) -- open-weight single-image-to-3D shape and PBR texture generation.
- **Microsoft TRELLIS** (`TRELLIS-image-large`) -- structured 3D latent image-to-3D generation.
- **StableX Hi3DGen** (`trellis-normal-v0-1`) -- high-detail geometry-first image-to-3D generation.
- **Pillow** & **NumPy** -- deterministic 1024 px seamless PBR albedo, tangent-space normal, and roughness WebP map generation.
- **Godot Engine** (`4.7.2-stable`) -- runtime glTF 2.0 loading, LOD visibility ranges, and WebGL 2 rendering.
