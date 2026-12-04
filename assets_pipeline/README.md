# `assets_pipeline/` — Headless Blender PBR `.glb` Asset Pipeline

Automated, deterministic headless Blender `4.0.2` (`bpy` / `bmesh`) pipeline that produces `29` Tier-1 PBR `.glb` modules under `project/assets/tier1/` for `living-settlement-sim`.

> **Hobby / AI-Assisted Framing:** Developed as a personal hobby and learning simulation pipeline with AI-assisted authoring. Sibling CAD models are read strictly read-only from companion repositories in the parent directory (never modified) with clean procedural Blender fallbacks if sibling repositories are absent.

## What Each `.glb` Contains

1. **Exact Metric Normalization:** Every asset is normalized against `project/data/catalog.json` / `project/data/assets-manifest.json` (`size_m`) with bottom resting surface flush at `y = 0.0` (Godot Y-up) and centered on `X` / `Z`.
2. **Per-Module Baked Vertex AO (`COLOR_0`):** Deterministic 16-ray Fibonacci-hemisphere `BVHTree` raycast + floor-contact ambient occlusion baked per face corner (`0.55..1.0` linear grayscale) into glTF `COLOR_0`.
3. **Calibrated PBR Materials:** Pure glTF 2.0 `pbrMetallicRoughness` (metallic, roughness, base color, subtle emissive strips/screens) compatible with Godot `4.7.2-stable` `forward_plus` and WebGL2 `gl_compatibility` without runtime texture bloat.
4. **3-Tier Explicit LODs:** Every `.glb` exports three named `Mesh` children (`LOD0_High`, `LOD1_Medium`, `LOD2_Low`) with strictly decreasing triangle counts (`lod0 > lod1 > lod2 > 0`).
5. **Lean Web Pack Budget:** Total committed size across all `29` `.glb` files is strictly validated `<= 5.5 MiB`.

## Sibling CAD Provenance (Read-Only)

When sibling repositories are present alongside `living-settlement-sim`:

| Asset ID | Read-Only Sibling CAD Source | Notes |
| --- | --- | --- |
| `bioprinting_bench` | `bioprinting-workbench/assets/bioprinter.glb` | Mounted on stainless lab bench plinth |
| `regen_incubator_bench` | `bioprinting-workbench/assets/incubator.glb` | Mounted on cleanroom cabinet + assay monitor |
| `artificial_womb_bench` | `bioprinting-workbench/assets/perfusion_chamber.glb` + `perfusion_pump.glb` | Combined on dual-bus failover stand |
| `diaper_machine_m01_gantry` | `diaper-changing-machines/cad-studies/m01-gantry/builds/baseline-e9dbe12ab861/assembly.glb` | Millimeter-normalized on test bench with PBR roughness calibration |
| `lab_workbench` | `bioprinting-workbench/assets/microscope.glb` | Mounted on brushed stainless workbench |
| `drone_printer_r2` | `follow-me-drone-agent/_site/parts/tag_enclosure.glb` + `thrust_stand.glb` | CoreXY enclosure with R2 parts on build plate & inspection shelf |
| `drone_part_tag_enclosure` | `follow-me-drone-agent/_site/parts/tag_enclosure.glb` | Exact metric R2 PLA enclosure (`13.33 g` anchor) |

The remaining 22 assets (`hydro_rack_4tier`, `battery_cabinet_20kwh`, `solar_panel_row_5kw`, `water_cistern_200l`, `kitchen_galley`, `robot_charger_pad`, `air_scrubber_unit`, `surface_shed_module`, `storage_shelf`, `partition_wall_4m`, `grow_led_bar`, `weightlifting_rack`, `animal_pen_shelter`, plus the 9 Milestone 5 sculpted assets `researcher_avatar`, `robot_atlas_01`, `robot_pocketpal_02`, `animal_rover_01`, `animal_clover_02`, `offworld_fission_pod`, `offworld_airlock_collar`, `surface_hatch_house`, and `florida_pine_tree`) are authored parametrically in Blender `bmesh` (`source_provenance: "blender_bpy_pbr"`).

## Usage

Rebuild all 29 Tier-1 `.glb` assets, write `project/data/tier1-build-report.json`, and re-sync `project/data/assets-manifest.json`:

```bash
bash tools/build_tier1_assets.sh
```

Or invoke Blender directly for a subset:

```bash
blender --background --factory-startup --python assets_pipeline/build_assets.py -- \
  --only bioprinting_bench,hydro_rack_4tier
```

Verify deterministic manifest & SHA-256 alignment without rebuilding:

```bash
python3 -B tools/sync_portfolio_data.py --check
```
