# Living Settlement Sim

`living-settlement-sim` is a personal hobby and learning project exploring an open-source, Fable-II-inspired 3D interactive settlement and humanoid-robotics simulator built with **Godot 4.7.2** and **Jolt Physics**.

It models a hidden underground Bell Labs–style research settlement connected to a concealed surface parcel—combining walkable 1st/3rd-person exploration, freeform runtime building and resizing, coupled power/water/hydroponics/fabrication physics, modular humanoid robots with live text interaction, and a closed-loop research economy working toward zero external cash burn.

> **Project Framing & Provenance Notice**
> - This is a **personal hobby and learning project** developed with **AI-assisted coding and analysis**.
> - Engineering anchors are imported read-only from companion personal learning repositories in the `settlement-007` portfolio (`rural-florida-agriculture`, `follow-me-drone-agent`, `open-construction-equipment`, and `habitat-resource-sandbox`) and tagged explicitly alongside open-reference engineering estimates and illustrative biology models in `project/data/catalog.json`.
> - Automated agent-run simulations, verification harnesses, and synthetic models are distinct from work personally fabricated, measured, or physically reviewed by the repository owner. Nothing in this simulator constitutes real-world clinical, medical, electrical, structural, or flight certification.

## Architecture Overview

- `project/` — Godot 4.7.2 + Jolt Physics project (`project.godot`, `tools.lock.json`, `data/`, `sim_core/`, `scripts/`, `scenes/`, `tests/`).
- `project/sim_core/` — Pure, render-free deterministic GDScript simulation modules tested headlessly without a GPU.
- `project/data/catalog.json` — Hybrid anchored simulation catalog (`living-settlement-sim/catalog/1`) carrying verified `settlement-007` constants alongside transparently tagged open-reference estimates and illustrative biology tables.
- `project/data/assets-manifest.json` — Tier-0 metric procedural geometry registry (`living-settlement-sim/assets-manifest/1`) prepared for drop-in Blender/OpenSCAD `.glb` PBR replacements.
- `tools/sync_portfolio_data.py` — Reproducible read-only sync and verification script for `catalog.json` and `assets-manifest.json`.
- `docs/superpowers/` — Design specification and Milestone 1 vertical-slice implementation plan.

## Controls (Planned & Configured Input Map)

| Action | Keys | Purpose |
| --- | --- | --- |
| Move | `W` `A` `S` `D` / Arrow Keys | Walk / strafe (`1x` real-time even when sim time is paused or accelerated) |
| Sprint | `Shift` | Sprint |
| Jump / Mantle | `Space` | Jump and ledge mantle |
| Interact / Climb | `E` | Open room consoles, climb ladders, talk to robots |
| Toggle Camera | `V` | Switch 3rd-person over-the-shoulder and 1st-person view |
| Build Mode | `B` | Freeform place, move, rotate, and resize structures and equipment |
| Pause Sim | `P` | Toggle tactical simulation pause |
| Robot Chat | `T` | Open Robot Dialogue & Quick-Command Drawer |

## Running Tests & Sync Locally

### 1. Verify Synced Portfolio Data

```bash
python3 -B tools/sync_portfolio_data.py --check
```

To re-emit `project/data/catalog.json` and `project/data/assets-manifest.json` from a local sibling `portfolio-settlement-007-2026-12-02` bundle:

```bash
python3 -B tools/sync_portfolio_data.py emit
```

You can also point to a custom bundle directory with `--bundle-dir <path>`.

### 2. Run the Headless Godot 4.7.2 Test Suite

With Godot `4.7.2-stable` (see `project/tools.lock.json` for pinned SHA-256 checksums):

```bash
Godot_v4.7.2-stable_linux.x86_64 --headless --path ./project --script res://tests/run_tests.gd
```

The runner discovers every `project/tests/test_*.gd` suite, exits `0` when all assertions pass, and exits `1` on any failure.

## Open-Source Credits & Acknowledgements

- **Godot Engine 4.7.2** (MIT License) — 3D engine, GDScript runtime, Vulkan Forward+ desktop backend, and WebGL 2.0 (`gl_compatibility`) web export pipeline.
- **Jolt Physics** (MIT License) — Built-in 3D rigid-body and character physics backend.
- **Companion `settlement-007` Hobby Repositories** — Read-only engineering data anchors from `rural-florida-agriculture`, `follow-me-drone-agent`, `open-construction-equipment`, and `habitat-resource-sandbox`.
- **Planned Open-Source Integrations (Milestones 2–4)** — `coi-serviceworker` (MIT), Blender (GPL) & OpenSCAD (GPL) `.glb` pipelines, and MuJoCo (Apache-2.0) soft-contact benches.

## License

Released under the [MIT License](LICENSE).
