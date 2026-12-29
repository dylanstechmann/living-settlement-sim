# `soft_contact/` - MuJoCo 4.1.0 Soft-Contact Manipulation Benches

Self-contained MuJoCo `4.1.0` MJCF focus benches, automated static + physics verification (`verify_mjcf.py`), shared Float32 neural policy runtime (`policy_runtime.py`), closed-loop neural policy verifier & trainer (`verify_policies.py`, `train_soft_contact_policies.py`), optional loopback-only desktop Python sidecar (`mujoco_sidecar.py`) with HTTP security/integration tests (`test_sidecar.py`), and native C++ `libmujoco` GDExtension scaffold (`gdextension/`) for `living-settlement-sim`.

> **Hobby / AI-Assisted Framing & Simulation Disclaimer:** Developed as a personal hobby and learning simulation suite with AI-assisted authoring. Verified physical anchor masses and dimensions are carried over read-only from `settlement-007` and sibling open-reference CAD studies; illustrative biological and mechatronic soft-contact parameters carry zero real-world clinical, medical, pediatric, flight, or structural certification claims. Operator actuator force inputs are intentionally unclamped so unsafe commands expose honest simulated contact-force spikes and rupture/pinch/jam hazards.

## Verified MuJoCo 4.1.0 Soft-Contact Benches

All three models live under `soft_contact/benches/<bench_id>/model.xml` as 100% self-contained XML (zero external `.obj`, `.stl`, or `.png` file dependencies) so the exact verified XML string embedded in `project/data/soft-contact-benches.json` executes identically across Python `mujoco` `4.1.0`, native C++ `libmujoco`, and the browser `@mujoco/mujoco@4.1.0` WASM Web Worker.

| Bench ID | Anchor Zone & Provenance | Specimen & Key Contact Parameters | Nominal Cmd / Threshold | Overload Hazard (`90 N`) |
| --- | --- | --- | --- | --- |
| `bioprint_gripper_bench` | `bioprinting_lab` (`illustrative_biology_model`) | Compliant hydrogel vascular construct (`0.045 kg`, `60 x 24 x 30 mm`), twin opposing sliding soft-silicone fingers (`left_jaw_slide`, `right_jaw_slide`), `solref="0.025 1"`, `solimp="0.85 0.95 0.002"`, `condim="4"` | `4.0 N` / `12.0 N` | `Hydrogel Vascular Rupture` (`mujoco_bioprint_crush`) |
| `diaper_soft_actuator_bench` | `bio_wing` (`open_reference_estimate`) | M01 overhead linear gantry (`600 x 400 x 360 mm`, `gantry_x_slide` `360 mm` travel anchored to `m01.json`, `head_z_slide`), compliant silicone wipe/clamp pad on `2.8 kg` anthropometric foam test phantom, `solref="0.030 1"`, `solimp="0.82 0.94 0.003"`, `condim="4"` | `12.0 N` / `35.0 N` | `Soft-Tissue Pinch Hazard` (`mujoco_diaper_pinch`) |
| `drone_fixture_assembly_bench` | `drone_lab` (`verified_settlement_007`) | Precision 2-finger centering gripper (`jaw_left_slide`, `jaw_right_slide`) + vertical seating press (`press_z_slide`) seating the `0.01333 kg` (`13.33 g`, `91 x 51 x 16 mm`) R2 PLA `tag_enclosure` into a hollow alignment nest, `solref="0.010 1"`, `solimp="0.90 0.98 0.001"`, `friction="0.7 0.02 0.005"`, `condim="4"` | `10.0 N` / `40.0 N` | `Fixture Jam & Over-Torque` (`mujoco_fixture_jam`) |

### MJCF Standards Compliance

Every `model.xml` is statically and dynamically verified by `soft_contact/verify_mjcf.py`:
- SI units (`m`, `kg`, `s`, `N`), `+Z` up / `+X` front, `<compiler angle="radian" autolimits="true"/>`.
- `<option timestep="0.002" gravity="0 0 -9.81" integrator="implicitfast" cone="elliptic" impratio="10"/>`.
- Semantic root body `<body name="<bench_id>_root" pos="0 0 0" quat="1 0 0 0">` with zero transform and no `<freejoint/>`.
- Strict geom separation: `class="visual"` (`group="2"`, `contype="0"`, `conaffinity="0"`, `density="0"`, `mass="0"`), `class="collision"` (`group="3"`, `contype="1"`, `conaffinity="1"`, `condim="4"`, visible semi-transparent `rgba` alpha in `[0.35, 0.60]`, explicit positive mass & positive finite principal inertia), and `class="site_anchor"` (`group="4"`, visible semi-transparent `rgba` alpha in `[0.25, 0.50]`).
- Zero initial interpenetration at `qpos0` (`ncon == 0`), plus 500-step (`1.0 s`) rest, nominal, `90 N` overload, and `200 N` unclamped sweeps with `0` `NaN`/`Inf` values and verified `<touch>` sensor parity against `mj_contactForce`.

## 1. Re-Emit & Verify Benches (`verify_mjcf.py`)

`soft_contact/verify_mjcf.py` uses PEP 723 inline script metadata (`mujoco==4.1.0`, `numpy>=1.26`), so `uv run` runs standalone locally and in CI:

```bash
# Re-verify all 3 MJCF models and regenerate project/data/soft-contact-benches.json
uv run soft_contact/verify_mjcf.py emit

# CI / deterministic byte-for-byte check (no file writes)
uv run soft_contact/verify_mjcf.py --check
```

> **XML Hash Binding Note:** Each bench entry in `project/data/soft-contact-policies.json` pins the exact SHA-256 digest of its embedded `mjcf_xml`. Modifying any `model.xml` and running `verify_mjcf.py emit` changes that digest, causing existing policies to fail closed until retrained via Section 5.

## 2. Optional Loopback-Only Desktop Python Sidecar (`mujoco_sidecar.py`)

For local desktop development without compiling C++, run the opt-in loopback-only HTTP JSON sidecar:

```bash
uv run soft_contact/mujoco_sidecar.py --host 127.0.0.1 --port 8765 \
  --benches-json project/data/soft-contact-benches.json \
  --policies-json project/data/soft-contact-policies.json
```

Security guardrails: `--host` strictly accepts only `127.0.0.1`, `localhost`, or `::1` and exits non-zero on any non-loopback address (such as `0.0.0.0`). Every endpoint (`GET`, `POST`, `OPTIONS`) validates a strict loopback `Host` header (`403` DNS rebinding defense) and canonicalized loopback `Origin` header (`403`, rejecting control characters, userinfo, and paths); `POST` endpoints require `Content-Type: application/json` (`415`) and reject deeply nested JSON (`> 64`), `NaN`/`Infinity`, or numeric overflow payloads (`400`).

Endpoints:
- `GET /health` -> `{"ok": true, "backend": "mujoco_python_sidecar", "mujoco_version": "4.1.0", "benches": [...], "policies_loaded": [...], "policy_error": ""}`
- `POST /reset` -> `{"bench_id": "bioprint_gripper_bench", "control_mode": "manual_baseline"}` (`control_mode` optional; preserves current mode if omitted or `null`)
- `POST /step` -> `{"bench_id": "bioprint_gripper_bench", "command_force_n": 4.0, "command_position_mm": 0.0, "substeps": 25, "control_mode": "neural_policy", "pad_compliance": 1.0, "actuator_speed": 0.5}` (`control_mode` optional; preserves the bench's current mode if omitted or `null`)

## 3. Native Desktop C++ GDExtension Scaffold (`gdextension/`)

`soft_contact/gdextension/` provides an optional native Godot 4.x `godot-cpp` + `libmujoco` C++ GDExtension exposing `MuJoCoSoftContactNode` (`load_bench_xml`, `reset_bench`, `step_bench`, `get_last_telemetry`, `get_mujoco_version`, `is_bench_loaded`) with the exact same telemetry schema as the Python sidecar and browser WASM worker. The native C++ scaffold currently runs `manual_baseline` stepping only; closed-loop neural policies run in the browser WASM worker and Python sidecar.

To build natively on desktop:
1. Check out `godot-cpp` matching Godot `4.7.x` and download the official Apache-2.0 MuJoCo `4.1.0` C SDK release (containing `include/mujoco/mujoco.h` and `lib/libmujoco.*`).
2. Build with SCons:

```bash
cd soft_contact/gdextension
scons platform=linux target=template_release arch=x86_64 \
      godot_cpp_dir=path/to/godot-cpp \
      mujoco_dir=path/to/mujoco-4.1.0
```

3. Ship the resulting `bin/libmujoco_soft_contact.<platform>.<target>.<arch>.<so|dll|dylib>` alongside `libmujoco` in a `.gdextension` manifest when packaging native desktop builds.

## 4. Client-Side Browser Execution (`@mujoco/mujoco@4.1.0` WASM)

In web builds, `living-settlement-sim` loads the exact same verified `mjcf_xml` and `actuator_control_map` from `project/data/soft-contact-benches.json` inside a lazy-loaded dedicated ES-module Web Worker (`web/mujoco-worker.js`) running self-hosted, SHA-256-pinned Apache-2.0 `@mujoco/mujoco@4.1.0` WASM -- with zero backend compute and automatic fallback to the calibrated analytical Kelvin-Voigt solver in `SoftContactSolverAdapter` when WASM is unavailable.

## 5. Closed-Loop Neural Policies (`soft-contact-policies.json`, Milestone 20)

All three soft-contact focus benches also ship compact, pure-Float32 `14 -> 32 -> 32 -> nu` closed-loop MLP policies in `project/data/soft-contact-policies.json` (`31,809 B <= 128 KiB`, `living-settlement-sim/soft-contact-policy/1`, `policy_frame_skip = 5` / `100 Hz`), trained in real `MuJoCo 4.1.0` via Google Colab (`soft_contact/train_soft_contact_policies.py`) and cryptographically bound to each bench's exact `mjcf_xml` SHA-256 digest. Every policy bundle enforces fail-closed safety flags (`simulation_only: true`, `physical_operation_authorized: false`, `clinical_or_pediatric_authorized: false`, `manufacturing_release: false`).

The benchmark metrics below are measured directly in real `MuJoCo 4.1.0` rollouts (browser WASM worker and Python sidecar; the desktop analytical Kelvin-Voigt fallback uses a damped surrogate for responsiveness when MuJoCo is not attached):

| Bench ID | Baseline Nominal Peak (Overshoot) | Neural Policy Nominal Peak (Overshoot) | Stiff Compliance (`0.45x`) Baseline -> Neural Peak | Neural Steady / Rest (`0 N`) |
| --- | --- | --- | --- | --- |
| `bioprint_gripper_bench` (`4.0 N` nom / `12.0 N` limit) | `6.07 N` (`+51.8%`) | `3.91 N` (`0.0%`) | `7.03 N` -> `3.98 N` | `3.90 N` / `0.000 N` |
| `diaper_soft_actuator_bench` (`12.0 N` nom / `35.0 N` limit) | `14.63 N` (`+21.9%`) | `12.01 N` (`+0.1%`) | `16.21 N` -> `12.74 N` | `12.00 N` / `0.060 N` |
| `drone_fixture_assembly_bench` (`10.0 N` nom / `40.0 N` limit) | `14.10 N` (`+41.0%`) | `9.94 N` (`0.0%`) | `17.92 N` -> `9.84 N` | `9.94 N` / `0.123 N` |

Players can toggle **Manual (Baseline)** vs. **Trained Neural Policy** live inside `SoftContactPanel` (or via `window.__LIVING_SETTLEMENT__.setSoftContactControlMode('manual_baseline' | 'neural_policy')` and sidecar `POST /step` / `POST /reset` `control_mode`). Default `manual_baseline` stays completely unclamped across `0..200 N` (zero artificial safety lockouts); trained neural policies operate over wide per-bench actuator spans (`30 N` bioprint, `70 N` diaper pad, `80 N` drone press, trained around `0..1.55x` nominal force so excessive commands still expose hazards honestly). Cross-runtime Float32 parity (`< 1e-5` across Python, pure-JS `web/mujoco-worker.js`, and Godot GDScript `SoftContactSolverAdapter`), real `MuJoCo 4.1.0` rollouts, and loopback sidecar HTTP checks are verified in CI:

```bash
# Verify schema, mjcf_xml sha256 pins, safety flags, parity fixtures, and MuJoCo 4.1.0 rollouts
uv run soft_contact/verify_policies.py --check

# Fast schema + parity check only (skip MuJoCo physics rollouts)
uv run soft_contact/verify_policies.py --check --no-physics

# Verify loopback sidecar runtime, chunk-size invariance, fail-closed policy loading & HTTP security
uv run soft_contact/test_sidecar.py

# Verify pure-JS worker parser, web/index.html bridge & < 1e-5 parity across all 9 bench fixtures
node tools/test_policy_worker_parity.cjs

# Retrain all 3 soft-contact neural policies in real MuJoCo 4.1.0 (run on Colab or multi-core CPU)
uv run soft_contact/train_soft_contact_policies.py --iterations 35 --pop-size 40 --workers 4
```
