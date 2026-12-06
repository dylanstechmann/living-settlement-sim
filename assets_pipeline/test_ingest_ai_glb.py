#!/usr/bin/env python3
"""End-to-end automated synthetic round-trip test for Track B AI-3D runner & Blender ingester.

Exercises all Track B scripts inside tempfile.TemporaryDirectory() so ZERO committed
.glb files, manifests, or build reports are mutated:
  1. run_local_3d_gen.py --dry-run (hunyuan3d/16gb, trellis/16gb, hi3dgen/12gb, --only, --list-assets, --print-setup)
  2. Headless Blender 4.0.2 synthesis of a dense raw AI .glb (>= 12,000 tris, 1024x1024 embedded
     RGB texture, unwanted Camera + Light, floating off-center (3.2, -1.7, 4.5), oversized 5.0 m height)
  3. tools/ingest_ai_glb.sh single-file ingest targeting researcher_avatar with --no-update-manifests
  4. Direct binary GLB + embedded image header verification (<= 450 KiB, 3 strict LODs,
     100% COLOR_0 coverage, zero cameras/lights, textures <= 512px, bottom-center grounded 1.75 m)
  5. Batch manifest & build-report isolation test on temp copies (updating ONLY researcher_avatar
     while leaving all other assets byte-identical and leaking zero host paths)
  6. Optional Godot 4.7.2 runtime GLTFDocument loader check (auto-discovered via GODOT_BIN or PATH)

Usage:
  python3 -B assets_pipeline/test_ingest_ai_glb.py
  GODOT_BIN=/path/to/godot python3 -B assets_pipeline/test_ingest_ai_glb.py
"""

from __future__ import annotations

import hashlib
import json
import math
import os
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[1]
RUNNER_SCRIPT = REPO_ROOT / "assets_pipeline" / "run_local_3d_gen.py"
INGEST_WRAPPER = REPO_ROOT / "tools" / "ingest_ai_glb.sh"
COMMITTED_MANIFEST = REPO_ROOT / "project" / "data" / "assets-manifest.json"
COMMITTED_REPORT = REPO_ROOT / "project" / "data" / "tier1-build-report.json"

MAX_BYTES = 460800  # 450 KiB
MAX_TEX_SIZE = 512
LOD0_MAX = 4000
LOD1_MAX = 1600
LOD2_MAX = 650

FORBIDDEN_PATH_TOKENS = (
    "/" + "workspace/",
    "/" + "home/" + "vscode/",
    "/" + "Users/",
)


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def resolve_executable(env_var: str, default_name: str, fallback: str | None = None) -> str | None:
    """Resolve an executable from an env var (bare command name or path) or PATH."""
    raw = os.environ.get(env_var, "").strip()
    if raw:
        p = Path(raw)
        if p.is_file() and os.access(p, os.X_OK):
            return str(p)
        found = shutil.which(raw)
        if found:
            return found
        return None
    found = shutil.which(default_name)
    if found:
        return found
    if fallback and Path(fallback).is_file() and os.access(fallback, os.X_OK):
        return fallback
    return None


def run_cmd(cmd: list[str], cwd: Path = REPO_ROOT, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(
        cmd,
        cwd=str(cwd),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        raise AssertionError(
            f"Command failed (exit={proc.returncode}): {' '.join(cmd)}\n"
            f"--- STDOUT ---\n{proc.stdout}\n"
            f"--- STDERR ---\n{proc.stderr}"
        )
    return proc


# ---------------------------------------------------------------------------
# Pure-Python GLB + Image Binary Inspection Helpers
# ---------------------------------------------------------------------------


def parse_image_dimensions(raw: bytes, mime: str = "") -> tuple[int, int]:
    if len(raw) >= 24 and raw[:8] == b"\x89PNG\r\n\x1a\n":
        w, h = struct.unpack(">II", raw[16:24])
        return int(w), int(h)
    if len(raw) >= 4 and raw[:2] == b"\xff\xd8":
        i = 2
        n = len(raw)
        while i + 4 <= n:
            if raw[i] != 0xFF:
                i += 1
                continue
            while i < n and raw[i] == 0xFF:
                i += 1
            if i >= n:
                break
            marker = raw[i]
            i += 1
            if marker in (0xD8, 0xD9, 0x01) or (0xD0 <= marker <= 0xD7):
                continue
            if i + 2 > n:
                break
            seg_len = struct.unpack(">H", raw[i : i + 2])[0]
            if seg_len < 2 or i + seg_len > n:
                break
            if marker in (
                0xC0, 0xC1, 0xC2, 0xC3,
                0xC5, 0xC6, 0xC7,
                0xC9, 0xCA, 0xCB,
                0xCD, 0xCE, 0xCF,
            ):
                if i + 7 <= n:
                    h, w = struct.unpack(">HH", raw[i + 3 : i + 7])
                    return int(w), int(h)
                break
            i += seg_len
        raise AssertionError(f"Could not parse JPEG SOF header (mime={mime!r}, len={len(raw)})")
    if len(raw) >= 30 and raw[:4] == b"RIFF" and raw[8:12] == b"WEBP":
        chunk = raw[12:16]
        if chunk == b"VP8X":
            return 1 + int.from_bytes(raw[24:27], "little"), 1 + int.from_bytes(raw[27:30], "little")
        if chunk == b"VP8 ":
            return int(struct.unpack("<H", raw[26:28])[0] & 0x3FFF), int(struct.unpack("<H", raw[28:30])[0] & 0x3FFF)
        if chunk == b"VP8L":
            bits = struct.unpack("<I", raw[21:25])[0]
            return int((bits & 0x3FFF) + 1), int(((bits >> 14) & 0x3FFF) + 1)
    raise AssertionError(f"Unsupported embedded image format (mime={mime!r}, len={len(raw)})")


def parse_glb(glb_path: Path) -> tuple[dict[str, Any], bytes, int]:
    raw = glb_path.read_bytes()
    assert len(raw) >= 20, f"GLB too small: {len(raw)}"
    magic, version, total_len = struct.unpack_from("<4sII", raw, 0)
    assert magic == b"glTF" and version == 2 and total_len == len(raw), f"Bad GLB header on {glb_path.name}"
    offset = 12
    gltf_json: dict[str, Any] | None = None
    bin_chunk = b""
    while offset + 8 <= len(raw):
        clen, ctype = struct.unpack_from("<II", raw, offset)
        offset += 8
        cdata = raw[offset : offset + clen]
        offset += clen
        if ctype == 0x4E4F534A:
            gltf_json = json.loads(cdata.decode("utf-8"))
        elif ctype == 0x004E4942:
            bin_chunk = cdata
    assert gltf_json is not None, "GLB missing JSON chunk"
    return gltf_json, bin_chunk, len(raw)


def _mat4_mul(a: list[list[float]], b: list[list[float]]) -> list[list[float]]:
    out = [[0.0] * 4 for _ in range(4)]
    for r in range(4):
        for c in range(4):
            out[r][c] = sum(a[r][k] * b[k][c] for k in range(4))
    return out


def _mat4_vec(m: list[list[float]], v: tuple[float, float, float]) -> tuple[float, float, float]:
    x, y, z = v
    return (
        m[0][0] * x + m[0][1] * y + m[0][2] * z + m[0][3],
        m[1][0] * x + m[1][1] * y + m[1][2] * z + m[1][3],
        m[2][0] * x + m[2][1] * y + m[2][2] * z + m[2][3],
    )


def _node_mat4(node: dict[str, Any]) -> list[list[float]]:
    if "matrix" in node and len(node["matrix"]) == 16:
        m = node["matrix"]
        return [
            [m[0], m[4], m[8], m[12]],
            [m[1], m[5], m[9], m[13]],
            [m[2], m[6], m[10], m[14]],
            [m[3], m[7], m[11], m[15]],
        ]
    tx, ty, tz = [float(v) for v in node.get("translation", [0.0, 0.0, 0.0])]
    qx, qy, qz, qw = [float(v) for v in node.get("rotation", [0.0, 0.0, 0.0, 1.0])]
    sx, sy, sz = [float(v) for v in node.get("scale", [1.0, 1.0, 1.0])]
    rot = [
        [1.0 - 2.0 * (qy * qy + qz * qz), 2.0 * (qx * qy - qz * qw), 2.0 * (qx * qz + qy * qw), 0.0],
        [2.0 * (qx * qy + qz * qw), 1.0 - 2.0 * (qx * qx + qz * qz), 2.0 * (qy * qz - qx * qw), 0.0],
        [2.0 * (qx * qz - qy * qw), 2.0 * (qy * qz + qx * qw), 1.0 - 2.0 * (qx * qx + qy * qy), 0.0],
        [0.0, 0.0, 0.0, 1.0],
    ]
    tmat = [
        [1.0, 0.0, 0.0, tx],
        [0.0, 1.0, 0.0, ty],
        [0.0, 0.0, 1.0, tz],
        [0.0, 0.0, 0.0, 1.0],
    ]
    smat = [
        [sx, 0.0, 0.0, 0.0],
        [0.0, sy, 0.0, 0.0],
        [0.0, 0.0, sz, 0.0],
        [0.0, 0.0, 0.0, 1.0],
    ]
    return _mat4_mul(_mat4_mul(tmat, rot), smat)


def compute_gltf_world_matrices(gltf: dict[str, Any]) -> dict[int, list[list[float]]]:
    nodes = gltf.get("nodes", [])
    parent_of: dict[int, int] = {}
    for p_idx, node in enumerate(nodes):
        for ch_idx in node.get("children", []):
            parent_of[int(ch_idx)] = p_idx
    cache: dict[int, list[list[float]]] = {}

    def _get(idx: int) -> list[list[float]]:
        if idx in cache:
            return cache[idx]
        loc = _node_mat4(nodes[idx])
        w = _mat4_mul(_get(parent_of[idx]), loc) if idx in parent_of else loc
        cache[idx] = w
        return w

    for idx in range(len(nodes)):
        _get(idx)
    return cache


def mesh_world_aabb(
    gltf: dict[str, Any],
    bin_chunk: bytes,
    mesh_idx: int,
    wmat: list[list[float]],
) -> tuple[list[float], list[float]]:
    accessors = gltf.get("accessors", [])
    bviews = gltf.get("bufferViews", [])
    lo = [float("inf"), float("inf"), float("inf")]
    hi = [float("-inf"), float("-inf"), float("-inf")]
    for prim in gltf["meshes"][mesh_idx].get("primitives", []):
        pos_idx = prim.get("attributes", {}).get("POSITION")
        if pos_idx is None:
            continue
        acc = accessors[pos_idx]
        bv = bviews[acc["bufferView"]]
        base = int(bv.get("byteOffset", 0)) + int(acc.get("byteOffset", 0))
        stride = int(bv.get("byteStride") or 12)
        for i in range(int(acc["count"])):
            x, y, z = struct.unpack_from("<fff", bin_chunk, base + i * stride)
            wx, wy, wz = _mat4_vec(wmat, (x, y, z))
            lo[0] = min(lo[0], wx)
            lo[1] = min(lo[1], wy)
            lo[2] = min(lo[2], wz)
            hi[0] = max(hi[0], wx)
            hi[1] = max(hi[1], wy)
            hi[2] = max(hi[2], wz)
    return lo, hi


def count_mesh_tris(gltf: dict[str, Any], mesh_idx: int) -> int:
    accessors = gltf.get("accessors", [])
    total = 0
    for prim in gltf["meshes"][mesh_idx].get("primitives", []):
        if "indices" in prim:
            total += int(accessors[int(prim["indices"])]["count"]) // 3
        elif "POSITION" in prim.get("attributes", {}):
            total += int(accessors[int(prim["attributes"]["POSITION"])]["count"]) // 3
    return total


# ---------------------------------------------------------------------------
# Test Steps
# ---------------------------------------------------------------------------


def test_local_3d_gen_dry_run_and_cli(tmp_dir: Path) -> None:
    print("[1/8] Testing run_local_3d_gen.py CLI, --dry-run presets, and live exit-2 guard...")
    py = sys.executable

    p1 = run_cmd([py, "-B", str(RUNNER_SCRIPT), "--backend", "hunyuan3d", "--vram", "16gb", "--dry-run"])
    assert "tencent/Hunyuan3D-2.1" in p1.stdout, "Expected Hunyuan3D-2.1 repo in dry-run output"
    assert "VRAM tier         : 16gb" in p1.stdout, "Expected 16gb VRAM tier in dry-run output"
    assert "low_vram_mode=True" in p1.stdout, "Expected low_vram_mode=True on 16gb Hunyuan3D-2.1 preset"
    assert "bash tools/ingest_ai_glb.sh" in p1.stdout, "Expected follow-up ingest_ai_glb.sh command"
    for aid in (
        "researcher_avatar",
        "robot_atlas_01",
        "robot_pocketpal_02",
        "animal_rover_01",
        "animal_clover_02",
        "offworld_fission_pod",
        "florida_pine_tree",
    ):
        assert aid in p1.stdout, f"Missing concept asset '{aid}' in dry-run plan"

    p2 = run_cmd([py, "-B", str(RUNNER_SCRIPT), "--backend", "trellis", "--vram", "16gb", "--dry-run"])
    assert "microsoft/TRELLIS-image-large" in p2.stdout, "Expected TRELLIS model repo"

    p3 = run_cmd([py, "-B", str(RUNNER_SCRIPT), "--backend", "hi3dgen", "--vram", "12gb", "--dry-run"])
    assert "Stable-X/trellis-normal-v0-1" in p3.stdout, "Expected Hi3DGen model repo"
    assert "VRAM tier         : 12gb" in p3.stdout, "Expected 12gb VRAM tier"

    p4 = run_cmd([py, "-B", str(RUNNER_SCRIPT), "--only", "researcher_avatar,robot_atlas_01", "--dry-run"])
    assert "Planned assets (2):" in p4.stdout, "Expected exactly 2 planned assets with --only"
    assert "researcher_avatar" in p4.stdout and "robot_atlas_01" in p4.stdout
    assert "animal_rover_01" not in p4.stdout, "Filtered-out asset should not appear in --only plan"

    p5 = run_cmd([py, "-B", str(RUNNER_SCRIPT), "--list-assets"])
    assert "Track B Concept Assets (26 discovered):" in p5.stdout, f"Expected 26 discovered concepts, got:\n{p5.stdout}"
    assert "3.30m" in p5.stdout, "Expected offworld_fission_pod height synced to 3.30m"
    assert "hydro_rack_4tier" in p5.stdout and "bioprinting_bench" in p5.stdout, "Expected Wave-2 concepts listed"
    assert "animal_pen_shelter" in p5.stdout and "surface_shed_module" in p5.stdout, "Expected Wave-3 concepts listed"

    p6 = run_cmd([py, "-B", str(RUNNER_SCRIPT), "--print-setup", "--backend", "hunyuan3d"])
    assert "uv pip install" in p6.stdout and "pip install" in p6.stdout and "--repo-dir" in p6.stdout

    # Live mode without CUDA / upstream repo must exit cleanly with code 2 and zero Python traceback.
    missing_repo = tmp_dir / "nonexistent_upstream_repo"
    live_proc = subprocess.run(
        [
            py,
            "-B",
            str(RUNNER_SCRIPT),
            "--backend",
            "hunyuan3d",
            "--vram",
            "16gb",
            "--only",
            "researcher_avatar",
            "--repo-dir",
            str(missing_repo),
        ],
        cwd=str(REPO_ROOT),
        capture_output=True,
        text=True,
        check=False,
    )
    assert live_proc.returncode == 2, f"Expected live missing-env exit code 2, got {live_proc.returncode}"
    assert "Traceback" not in live_proc.stderr, f"Unexpected traceback on missing CUDA/backend:\n{live_proc.stderr}"
    assert "Copy-paste setup commands" in live_proc.stderr, "Expected setup instructions on exit 2"

    print("      PASS: all run_local_3d_gen.py dry-run, --only, --list-assets, --print-setup, and live exit-2 checks succeeded.")


def generate_synthetic_highpoly_raw_glb(raw_glb: Path, tmp_dir: Path) -> None:
    """Use headless Blender 4.0.2 to create a dense multi-part raw AI .glb with camera, light, and 1024px texture."""
    print("[2/8] Synthesizing dense raw AI .glb (>= 12,000 tris, 1024px texture, Camera+Light, 5.0m floating)...")
    blender_bin = resolve_executable("BLENDER_BIN", "blender", "/usr/bin/blender")
    assert blender_bin is not None, "Blender executable not found"
    synth_script = tmp_dir / "make_synthetic_raw.py"
    synth_script.write_text(
        """
import math
import sys
import bpy
from pathlib import Path

out_path = Path(sys.argv[sys.argv.index("--") + 1])
bpy.ops.wm.read_factory_settings(use_empty=True)

# Build a 1024x1024 procedural textured material (multi-band pattern so JPEG compression is realistic)
tex_size = 1024
img = bpy.data.images.new("SyntheticAIAlbedo", width=tex_size, height=tex_size, alpha=False)
pixels = [0.0] * (tex_size * tex_size * 4)
for y in range(tex_size):
    fy = y / float(tex_size)
    row_base = y * tex_size * 4
    sy = math.sin(fy * math.pi * 16.0) * 0.15
    for x in range(tex_size):
        fx = x / float(tex_size)
        checker = 0.08 if ((x // 32 + y // 32) % 2 == 0) else -0.08
        idx = row_base + x * 4
        pixels[idx] = max(0.05, min(0.95, 0.28 + 0.35 * fx + sy + checker))
        pixels[idx + 1] = max(0.05, min(0.95, 0.38 + 0.25 * fy - sy + checker))
        pixels[idx + 2] = max(0.05, min(0.95, 0.44 + 0.20 * (1.0 - fx) + checker))
        pixels[idx + 3] = 1.0
img.pixels.foreach_set(pixels)
img.pack()

mat_body = bpy.data.materials.new("AI_Baked_PBR")
mat_body.use_nodes = True
bsdf = mat_body.node_tree.nodes.get("Principled BSDF")
tex_node = mat_body.node_tree.nodes.new("ShaderNodeTexImage")
tex_node.image = img
mat_body.node_tree.links.new(tex_node.outputs["Color"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 0.58
bsdf.inputs["Metallic"].default_value = 0.08

mat_pack = bpy.data.materials.new("AI_Backpack_PBR")
mat_pack.use_nodes = True
bsdf2 = mat_pack.node_tree.nodes.get("Principled BSDF")
bsdf2.inputs["Base Color"].default_value = (0.48, 0.16, 0.06, 1.0)
bsdf2.inputs["Roughness"].default_value = 0.65

# Construct humanoid-proportioned multi-part high-poly mesh spanning exact Z in [0.0, 5.0] m
# before floating offset (3.2, -1.7, 4.5). Total ~15,000+ triangles!
# X width ~1.60 m (scales to ~0.56 m at 1.75 m height), Y depth ~0.92 m (scales to ~0.32 m).
ox, oy, oz = 3.2, -1.7, 4.5

def add_part(name, loc, scale, segs, rings, mat):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=segs, ring_count=rings, radius=1.0, location=(ox + loc[0], oy + loc[1], oz + loc[2]))
    obj = bpy.context.active_object
    obj.name = name
    obj.scale = scale
    obj.data.materials.append(mat)
    return obj

# Legs (z=0.0 .. 2.40)
add_part("LegL", (-0.30, 0.0, 1.20), (0.22, 0.24, 1.20), 36, 24, mat_body)
add_part("LegR", (0.30, 0.0, 1.20), (0.22, 0.24, 1.20), 36, 24, mat_body)
# Torso (z=2.15 .. 4.10)
add_part("Torso", (0.0, 0.0, 3.12), (0.52, 0.34, 0.98), 48, 32, mat_body)
# Arms (z=2.30 .. 3.95)
add_part("ArmL", (-0.64, 0.04, 3.12), (0.16, 0.18, 0.82), 32, 20, mat_body)
add_part("ArmR", (0.64, 0.04, 3.12), (0.16, 0.18, 0.82), 32, 20, mat_body)
# Head (z=4.10 .. 5.00 -> top at exactly oz + 5.00!)
add_part("Head", (0.0, 0.02, 4.55), (0.30, 0.32, 0.45), 40, 28, mat_body)
# Backpack (on -Y back)
add_part("Backpack", (0.0, -0.34, 3.25), (0.34, 0.16, 0.56), 32, 20, mat_pack)

# Add unwanted Camera and Light that the ingester MUST strip
cam_data = bpy.data.cameras.new("UnwantedCamera")
cam_obj = bpy.data.objects.new("UnwantedCamera", cam_data)
cam_obj.location = (5.0, -6.0, 7.0)
bpy.context.collection.objects.link(cam_obj)

light_data = bpy.data.lights.new("UnwantedLight", type="POINT")
light_obj = bpy.data.objects.new("UnwantedLight", light_data)
light_obj.location = (1.0, 2.0, 9.0)
bpy.context.collection.objects.link(light_obj)

out_path.parent.mkdir(parents=True, exist_ok=True)
bpy.ops.export_scene.gltf(
    filepath=str(out_path),
    export_format="GLB",
    export_yup=True,
    export_apply=True,
    export_normals=True,
    export_texcoords=True,
    export_materials="EXPORT",
    export_image_format="AUTO",
    export_cameras=True,
    export_lights=True,
    export_animations=False,
)
print("SYNTH_OK")
""",
        encoding="utf-8",
    )

    env = dict(os.environ)
    env["PATH"] = f"/usr/bin:/bin:{env.get('PATH', '')}"
    run_cmd(
        [
            blender_bin,
            "--background",
            "--factory-startup",
            "--python-exit-code",
            "1",
            "--python",
            str(synth_script),
            "--",
            str(raw_glb),
        ],
        env=env,
    )

    # Verify the synthetic raw .glb really meets all dense/dirty preconditions!
    gltf, bin_chunk, raw_bytes = parse_glb(raw_glb)
    raw_tris = sum(count_mesh_tris(gltf, i) for i in range(len(gltf.get("meshes", []))))
    assert raw_tris >= 12000, f"Synthetic raw GLB must have >= 12,000 tris, got {raw_tris}"
    assert len(gltf.get("cameras", [])) >= 1, "Synthetic raw GLB should include an unwanted camera"
    raw_lights = gltf.get("extensions", {}).get("KHR_lights_punctual", {}).get("lights", [])
    assert len(raw_lights) >= 1, "Synthetic raw GLB should include an unwanted light"

    bviews = gltf.get("bufferViews", [])
    raw_images = gltf.get("images", [])
    assert len(raw_images) >= 1, "Synthetic raw GLB should include an embedded 1024x1024 image"
    bv0 = bviews[raw_images[0]["bufferView"]]
    iw, ih = parse_image_dimensions(bin_chunk[int(bv0.get("byteOffset", 0)) : int(bv0.get("byteOffset", 0)) + int(bv0["byteLength"])])
    assert (iw, ih) == (1024, 1024), f"Expected 1024x1024 raw embedded image, got {iw}x{ih}"

    wmats = compute_gltf_world_matrices(gltf)
    all_lo = [float("inf")] * 3
    all_hi = [float("-inf")] * 3
    for n_idx, node in enumerate(gltf.get("nodes", [])):
        if "mesh" not in node:
            continue
        lo, hi = mesh_world_aabb(gltf, bin_chunk, int(node["mesh"]), wmats[n_idx])
        for k in range(3):
            all_lo[k] = min(all_lo[k], lo[k])
            all_hi[k] = max(all_hi[k], hi[k])
    raw_h = all_hi[1] - all_lo[1]
    assert abs(raw_h - 5.0) <= 0.15, f"Expected raw synthetic height ~5.0m, got {raw_h:.3f}m"
    assert abs(all_lo[1]) > 1.0, f"Expected floating off-ground raw mesh, got min_y={all_lo[1]:.3f}m"
    print(
        f"      PASS: synthetic raw GLB verified ({raw_tris} tris, {raw_bytes / 1024.0:.1f} KiB, "
        f"{iw}x{ih} texture, height={raw_h:.2f}m, min_y={all_lo[1]:.2f}m, cameras={len(gltf['cameras'])}, lights={len(raw_lights)})."
    )


def mesh_world_z_centroid(
    gltf: dict[str, Any],
    bin_chunk: bytes,
    mesh_idx: int,
    wmat: list[list[float]],
) -> float:
    accessors = gltf.get("accessors", [])
    bviews = gltf.get("bufferViews", [])
    z_sum = 0.0
    n_verts = 0
    for prim in gltf["meshes"][mesh_idx].get("primitives", []):
        pos_idx = prim.get("attributes", {}).get("POSITION")
        if pos_idx is None:
            continue
        acc = accessors[pos_idx]
        bv = bviews[acc["bufferView"]]
        base = int(bv.get("byteOffset", 0)) + int(acc.get("byteOffset", 0))
        stride = int(bv.get("byteStride") or 12)
        for i in range(int(acc["count"])):
            x, y, z = struct.unpack_from("<fff", bin_chunk, base + i * stride)
            _wx, _wy, wz = _mat4_vec(wmat, (x, y, z))
            z_sum += wz
            n_verts += 1
    assert n_verts > 0
    return z_sum / float(n_verts)


def assert_ingested_glb_contract(
    ingested_glb: Path,
    expected_height_m: float = 1.75,
    require_image: bool = True,
) -> dict[str, Any]:
    gltf, bin_chunk, size_bytes = parse_glb(ingested_glb)

    assert size_bytes <= MAX_BYTES, f"Ingested GLB {size_bytes} B exceeds {MAX_BYTES} B (450 KiB)"
    assert not gltf.get("cameras"), f"Cameras not stripped: {gltf.get('cameras')}"
    lights = gltf.get("extensions", {}).get("KHR_lights_punctual", {}).get("lights", [])
    assert not lights, f"Lights not stripped: {lights}"

    nodes = gltf.get("nodes", [])
    meshes = gltf.get("meshes", [])
    lod_nodes: dict[str, tuple[int, int]] = {}
    for n_idx, node in enumerate(nodes):
        if "mesh" not in node:
            continue
        n_name = str(node.get("name", ""))
        m_idx = int(node["mesh"])
        m_name = str(meshes[m_idx].get("name", ""))
        for target in ("LOD0_High", "LOD1_Medium", "LOD2_Low"):
            if n_name == target or m_name == target:
                lod_nodes[target] = (n_idx, m_idx)

    assert set(lod_nodes.keys()) == {"LOD0_High", "LOD1_Medium", "LOD2_Low"}, f"Missing LODs: {lod_nodes.keys()}"
    assert len([n for n in nodes if "mesh" in n]) == 3, "Expected exact 3 mesh nodes (LOD0/1/2)"

    lod_tris: dict[str, int] = {}
    total_prims = 0
    for key, name in (("lod0", "LOD0_High"), ("lod1", "LOD1_Medium"), ("lod2", "LOD2_Low")):
        _n_idx, m_idx = lod_nodes[name]
        prims = meshes[m_idx].get("primitives", [])
        assert len(prims) >= 1, f"{name} has no primitives"
        for p in prims:
            total_prims += 1
            assert "COLOR_0" in p.get("attributes", {}), f"Missing COLOR_0 on {name}"
        lod_tris[key] = count_mesh_tris(gltf, m_idx)

    t0, t1, t2 = lod_tris["lod0"], lod_tris["lod1"], lod_tris["lod2"]
    assert 0 < t2 <= LOD2_MAX, f"LOD2 tris out of range: {t2}"
    assert t2 < t1 <= LOD1_MAX, f"LOD1 tris out of range or non-monotonic: {t1} vs {t2}"
    assert t1 < t0 <= LOD0_MAX, f"LOD0 tris out of range or non-monotonic: {t0} vs {t1}"

    images = gltf.get("images", [])
    if require_image:
        assert len(images) >= 1, "Expected embedded texture to be preserved cleanly"
    bviews = gltf.get("bufferViews", [])
    img_dims: list[tuple[int, int]] = []
    for im in images:
        bv = bviews[int(im["bufferView"])]
        off = int(bv.get("byteOffset", 0))
        raw_img = bin_chunk[off : off + int(bv["byteLength"])]
        iw, ih = parse_image_dimensions(raw_img, str(im.get("mimeType", "")))
        assert max(iw, ih) <= MAX_TEX_SIZE, f"Embedded image {iw}x{ih} exceeds {MAX_TEX_SIZE}px"
        img_dims.append((iw, ih))

    wmats = compute_gltf_world_matrices(gltf)
    lod0_n_idx, lod0_m_idx = lod_nodes["LOD0_High"]
    lo, hi = mesh_world_aabb(gltf, bin_chunk, lod0_m_idx, wmats[lod0_n_idx])
    z_centroid = mesh_world_z_centroid(gltf, bin_chunk, lod0_m_idx, wmats[lod0_n_idx])
    min_y = lo[1]
    height = hi[1] - lo[1]
    center_x = 0.5 * (lo[0] + hi[0])
    center_z = 0.5 * (lo[2] + hi[2])

    assert abs(min_y) <= 0.02, f"min_y={min_y:.4f} exceeds 0.02m"
    assert abs(center_x) <= 0.02, f"center_x={center_x:.4f} exceeds 0.02m"
    assert abs(center_z) <= 0.02, f"center_z={center_z:.4f} exceeds 0.02m"
    assert abs(height - expected_height_m) <= 0.05, f"height={height:.4f}m != {expected_height_m:.4f}m"

    # Verify LOD1_Medium and LOD2_Low preserve LOD0_High bounding envelope (0.80x..1.15x per axis, |min_y| <= 0.08m)
    dims0 = [hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]]
    for lod_name in ("LOD1_Medium", "LOD2_Low"):
        ln_idx, lm_idx = lod_nodes[lod_name]
        l_lo, l_hi = mesh_world_aabb(gltf, bin_chunk, lm_idx, wmats[ln_idx])
        assert abs(l_lo[1]) <= 0.08, f"{lod_name} min_y={l_lo[1]:.4f} exceeds +/-0.08m"
        l_dims = [l_hi[0] - l_lo[0], l_hi[1] - l_lo[1], l_hi[2] - l_lo[2]]
        for ax_i, ax_lbl in ((0, "x"), (1, "y"), (2, "z")):
            if dims0[ax_i] > 1e-4:
                ratio = l_dims[ax_i] / dims0[ax_i]
                assert 0.80 <= ratio <= 1.15, (
                    f"{ingested_glb.name} {lod_name} axis {ax_lbl} AABB ratio={ratio:.3f} "
                    f"({l_dims[ax_i]:.4f} vs LOD0 {dims0[ax_i]:.4f}) outside [0.80, 1.15]"
                )

    return {
        "bytes": size_bytes,
        "sha256": sha256_file(ingested_glb),
        "lod_tris": lod_tris,
        "primitives": total_prims,
        "materials": [str(m.get("name", "")) for m in gltf.get("materials", [])],
        "img_dims": img_dims,
        "height": height,
        "min_y": min_y,
        "center_x": center_x,
        "center_z": center_z,
        "z_centroid": z_centroid,
    }


def test_single_file_ingest(raw_glb: Path, tmp_dir: Path) -> Path:
    print("[3/8] Running tools/ingest_ai_glb.sh --dry-run and single-file ingest (--no-update-manifests)...")
    out_dir = tmp_dir / "out_single"
    dry_proc = run_cmd(
        [
            "bash",
            str(INGEST_WRAPPER),
            "--input",
            str(raw_glb),
            "--asset-id",
            "researcher_avatar",
            "--out-dir",
            str(out_dir),
            "--no-update-manifests",
            "--dry-run",
        ]
    )
    assert "DRY-RUN INGEST PLAN" in dry_proc.stdout, "Expected DRY-RUN INGEST PLAN output"
    assert not (out_dir / "researcher_avatar.glb").exists(), "--dry-run must not write output GLB"

    run_cmd(
        [
            "bash",
            str(INGEST_WRAPPER),
            "--input",
            str(raw_glb),
            "--asset-id",
            "researcher_avatar",
            "--out-dir",
            str(out_dir),
            "--no-update-manifests",
        ]
    )
    ingested_glb = out_dir / "researcher_avatar.glb"
    assert ingested_glb.is_file(), "Ingested researcher_avatar.glb was not created"

    print("[4/8] Asserting binary GLB, 3-tier LODs, COLOR_0 AO, image downscale, and grounding...")
    stats = assert_ingested_glb_contract(ingested_glb, expected_height_m=1.75)
    lt = stats["lod_tris"]
    print(
        f"      PASS: {stats['bytes'] / 1024.0:.1f} KiB <= 450 KiB | "
        f"LODs={lt['lod0']}/{lt['lod1']}/{lt['lod2']} | COLOR_0={stats['primitives']}/{stats['primitives']} | "
        f"tex={stats['img_dims']} | height={stats['height']:.3f}m | "
        f"min_y={stats['min_y']:.4f}m | center_xz=({stats['center_x']:.4f}, {stats['center_z']:.4f})"
    )
    return ingested_glb


def test_manifest_and_report_isolation(raw_dir: Path, tmp_dir: Path) -> None:
    print("[5/8] Testing batch manifest & build-report isolation on temp copies...")
    temp_manifest = tmp_dir / "assets-manifest.json"
    temp_report = tmp_dir / "tier1-build-report.json"
    out_batch = tmp_dir / "out_batch"

    orig_manifest_data = json.loads(COMMITTED_MANIFEST.read_text(encoding="utf-8"))
    orig_report_data = json.loads(COMMITTED_REPORT.read_text(encoding="utf-8"))
    shutil.copy2(COMMITTED_MANIFEST, temp_manifest)
    shutil.copy2(COMMITTED_REPORT, temp_report)

    run_cmd(
        [
            "bash",
            str(INGEST_WRAPPER),
            "--in-dir",
            str(raw_dir),
            "--out-dir",
            str(out_batch),
            "--manifest",
            str(temp_manifest),
            "--report",
            str(temp_report),
        ]
    )

    batch_glb = out_batch / "researcher_avatar.glb"
    assert batch_glb.is_file(), "Batch ingest did not produce researcher_avatar.glb"
    stats = assert_ingested_glb_contract(batch_glb, expected_height_m=1.75)

    new_manifest_text = temp_manifest.read_text(encoding="utf-8")
    new_report_text = temp_report.read_text(encoding="utf-8")
    for token in FORBIDDEN_PATH_TOKENS:
        assert token not in new_manifest_text, f"Host path leak {token!r} in temp manifest"
        assert token not in new_report_text, f"Host path leak {token!r} in temp report"

    new_manifest = json.loads(new_manifest_text)
    new_report = json.loads(new_report_text)

    # Assert researcher_avatar updated cleanly in manifest
    m_entry = new_manifest["assets"]["researcher_avatar"]
    assert m_entry["tier1_sha256"] == stats["sha256"], "Manifest sha256 mismatch"
    assert m_entry["tier1_bytes"] == stats["bytes"], "Manifest bytes mismatch"
    assert m_entry["lod_tris"] == stats["lod_tris"], "Manifest lod_tris mismatch"
    assert m_entry["source_provenance"] == "ai_ingested", f"Unexpected source_provenance: {m_entry.get('source_provenance')}"
    assert m_entry["source_kind"] == "ai_ingested", f"Unexpected source_kind: {m_entry.get('source_kind')}"

    # Assert ALL other 54 assets (including the other 28 Tier-1 assets) are 100% untouched!
    assert set(new_manifest["assets"].keys()) == set(orig_manifest_data["assets"].keys())
    untouched_manifest_count = 0
    for aid, orig_val in orig_manifest_data["assets"].items():
        if aid == "researcher_avatar":
            continue
        assert new_manifest["assets"][aid] == orig_val, f"Manifest entry unexpectedly modified: {aid}"
        untouched_manifest_count += 1

    # Assert researcher_avatar updated cleanly in tier1-build-report.json
    r_entry = new_report["assets"]["researcher_avatar"]
    assert r_entry["sha256"] == stats["sha256"], "Report sha256 mismatch"
    assert r_entry["bytes"] == stats["bytes"], "Report bytes mismatch"
    assert r_entry["lod_tris"] == stats["lod_tris"], "Report lod_tris mismatch"
    assert r_entry["source_provenance"] == "ai_ingested"
    assert r_entry["source_kind"] == "ai_ingested"
    assert new_report["asset_count"] == len(new_report["assets"])
    assert new_report["total_bytes"] == sum(int(v["bytes"]) for v in new_report["assets"].values())

    untouched_report_count = 0
    for aid, orig_val in orig_report_data["assets"].items():
        if aid == "researcher_avatar":
            continue
        assert new_report["assets"][aid] == orig_val, f"Build report entry unexpectedly modified: {aid}"
        untouched_report_count += 1

    print(
        f"      PASS: researcher_avatar updated cleanly; {untouched_manifest_count} other manifest entries "
        f"and {untouched_report_count} other build-report entries 100% untouched, zero host paths."
    )


def test_edge_cases(tmp_dir: Path) -> None:
    """Test low-poly strict LODs, untextured fallback PBR + COLOR_0, --yaw-deg 180, --out-dir guard, and --help."""
    print("[6/8] Testing edge cases (low-poly ~400 tris, untextured fallback PBR, --yaw-deg 180, guards)...")
    blender_bin = resolve_executable("BLENDER_BIN", "blender", "/usr/bin/blender")
    assert blender_bin is not None, "Blender executable not found"

    low_raw = tmp_dir / "edge_raw" / "lowpoly_untextured.glb"
    maker = tmp_dir / "make_edge_raw.py"
    maker.write_text(
        """
import sys
import bpy
from pathlib import Path

out_path = Path(sys.argv[sys.argv.index("--") + 1])
bpy.ops.wm.read_factory_settings(use_empty=True)

# Material-less, asymmetric ~400-tri mesh (dense tall pillar at y=0 plus slim protruding visor fin at y=+0.30).
# Because the dense pillar sits off-center from the midpoint of the overall Y bounds, vertex Z centroid is nonzero!
bpy.ops.mesh.primitive_uv_sphere_add(segments=14, ring_count=10, radius=1.0, location=(0.0, 0.0, 1.0))
body = bpy.context.active_object
body.scale = (0.28, 0.16, 1.0)
body.data.materials.clear()

bpy.ops.mesh.primitive_uv_sphere_add(segments=8, ring_count=6, radius=1.0, location=(0.0, 0.28, 1.4))
nose = bpy.context.active_object
nose.scale = (0.08, 0.12, 0.12)
nose.data.materials.clear()

out_path.parent.mkdir(parents=True, exist_ok=True)
bpy.ops.export_scene.gltf(
    filepath=str(out_path),
    export_format="GLB",
    export_yup=True,
    export_apply=True,
    export_materials="EXPORT",
    export_animations=False,
)
""",
        encoding="utf-8",
    )

    env = dict(os.environ)
    env["PATH"] = f"/usr/bin:/bin:{env.get('PATH', '')}"
    run_cmd(
        [
            blender_bin,
            "--background",
            "--factory-startup",
            "--python-exit-code",
            "1",
            "--python",
            str(maker),
            "--",
            str(low_raw),
        ],
        env=env,
    )

    # Confirm raw mesh really is low-poly (~350-500 tris) and has zero materials
    raw_g, _raw_b, _raw_sz = parse_glb(low_raw)
    low_raw_tris = sum(count_mesh_tris(raw_g, i) for i in range(len(raw_g.get("meshes", []))))
    assert 200 <= low_raw_tris <= 650, f"Expected low-poly input (~400 tris), got {low_raw_tris}"

    out_yaw0 = tmp_dir / "edge_yaw0"
    out_yaw180 = tmp_dir / "edge_yaw180"

    run_cmd(
        [
            "bash",
            str(INGEST_WRAPPER),
            "--input",
            str(low_raw),
            "--asset-id",
            "researcher_avatar",
            "--out-dir",
            str(out_yaw0),
            "--yaw-deg",
            "0",
            "--no-update-manifests",
        ]
    )
    run_cmd(
        [
            "bash",
            str(INGEST_WRAPPER),
            "--input",
            str(low_raw),
            "--asset-id",
            "researcher_avatar",
            "--out-dir",
            str(out_yaw180),
            "--yaw-deg",
            "180",
            "--no-update-manifests",
        ]
    )

    s0 = assert_ingested_glb_contract(out_yaw0 / "researcher_avatar.glb", expected_height_m=1.75, require_image=False)
    s180 = assert_ingested_glb_contract(out_yaw180 / "researcher_avatar.glb", expected_height_m=1.75, require_image=False)

    # Verify strict LOD monotonicity on already-low-poly input
    lt = s0["lod_tris"]
    assert 0 < lt["lod2"] < lt["lod1"] < lt["lod0"] <= low_raw_tris, f"Non-strict low-poly LODs: {lt}"
    # Verify fallback PBR material attached to untextured mesh
    assert len(s0["materials"]) >= 1 and any("Ingest_PBR_Default" in m for m in s0["materials"]), (
        f"Expected Ingest_PBR_Default fallback material, got {s0['materials']}"
    )
    # Verify --yaw-deg 180 actually flipped the asymmetric mesh around +Y
    z0, z180 = s0["z_centroid"], s180["z_centroid"]
    assert abs(z0) > 0.01, f"Asymmetric test mesh should have nonzero Z centroid, got {z0:.5f}"
    assert z0 * z180 < 0.0 and abs(z0 + z180) < 0.015, (
        f"--yaw-deg 180 did not invert Z centroid around +Y: z0={z0:.5f}, z180={z180:.5f}"
    )

    # Verify custom --out-dir without --no-update-manifests refuses to desync committed manifests
    guard_proc = subprocess.run(
        [
            "bash",
            str(INGEST_WRAPPER),
            "--input",
            str(low_raw),
            "--asset-id",
            "researcher_avatar",
            "--out-dir",
            str(tmp_dir / "unguarded_out"),
        ],
        cwd=str(REPO_ROOT),
        capture_output=True,
        text=True,
        check=False,
    )
    assert guard_proc.returncode != 0, "Expected custom --out-dir without --no-update-manifests to fail safely"

    # Verify --help short-circuits Godot import reminder cleanly
    help_proc = run_cmd(["bash", str(INGEST_WRAPPER), "--help"])
    assert "Reminder: run Godot import" not in help_proc.stdout, "--help should not print Godot import reminder"

    print(
        f"      PASS: low-poly strict LODs ({low_raw_tris} -> {lt['lod0']}/{lt['lod1']}/{lt['lod2']}), "
        f"fallback PBR={s0['materials']}, yaw180 flip ({z0:+.4f} -> {z180:+.4f}), --out-dir & --help guards OK."
    )


def test_hydro_rack_live_slots(tmp_dir: Path) -> None:
    """Verify hydro_rack_4tier extracts & preserves PBR_foliage_green + PBR_led_grow_emissive across all 3 LODs."""
    print("[7/8] Testing hydro_rack_4tier live material slot extraction (PBR_foliage_green + PBR_led_grow_emissive)...")
    blender_bin = resolve_executable("BLENDER_BIN", "blender", "/usr/bin/blender")
    assert blender_bin is not None, "Blender executable not found"

    hydro_raw = tmp_dir / "hydro_raw" / "hydro_rack_4tier.glb"
    maker = tmp_dir / "make_hydro_raw.py"
    maker.write_text(
        """
import sys
import bpy
from pathlib import Path

out_path = Path(sys.argv[sys.argv.index("--") + 1])
bpy.ops.wm.read_factory_settings(use_empty=True)

# 256x256 3-band UV atlas:
#   v in [0.00, 0.33): neutral aluminum grey (0.55, 0.57, 0.60)
#   v in [0.33, 0.67): vivid leafy green     (0.18, 0.65, 0.16)
#   v in [0.67, 1.00]: magenta-pink grow LED (0.92, 0.18, 0.94)
tex_size = 256
img = bpy.data.images.new("SyntheticHydroAtlas", width=tex_size, height=tex_size, alpha=False)
pixels = [0.0] * (tex_size * tex_size * 4)
for y in range(tex_size):
    fv = y / float(tex_size)
    if fv < 0.33:
        r, g, b = 0.55, 0.57, 0.60
    elif fv < 0.67:
        r, g, b = 0.18, 0.65, 0.16
    else:
        r, g, b = 0.92, 0.18, 0.94
    row = y * tex_size * 4
    for x in range(tex_size):
        idx = row + x * 4
        pixels[idx] = r
        pixels[idx + 1] = g
        pixels[idx + 2] = b
        pixels[idx + 3] = 1.0
img.pixels.foreach_set(pixels)
img.pack()

mat = bpy.data.materials.new("Tripo_Hydro_Baked")
mat.use_nodes = True
bsdf = mat.node_tree.nodes.get("Principled BSDF")
tex_node = mat.node_tree.nodes.new("ShaderNodeTexImage")
tex_node.image = img
mat.node_tree.links.new(tex_node.outputs["Color"], bsdf.inputs["Base Color"])

def add_uv_box(name, loc, scale, v_target):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=16, ring_count=10, radius=0.5, location=loc)
    obj = bpy.context.active_object
    obj.name = name
    obj.scale = scale
    obj.data.materials.append(mat)
    uv_layer = obj.data.uv_layers.active or obj.data.uv_layers.new(name="UVMap")
    for loop_uv in uv_layer.data:
        loop_uv.uv = (0.5, v_target)
    return obj

# Frame + reservoir (z in [0.0, 2.3], grey band v=0.15)
add_uv_box("Reservoir", (0.0, 0.0, 0.15), (1.8, 0.7, 0.30), 0.15)
add_uv_box("PostL", (-0.95, 0.0, 1.15), (0.12, 0.72, 2.30), 0.15)
add_uv_box("PostR", (0.95, 0.0, 1.15), (0.12, 0.72, 2.30), 0.15)
# 4 tiers of leafy green canopies (v=0.50) + 4 magenta LED bars (v=0.85)
for tz in (0.50, 0.98, 1.46, 1.94):
    add_uv_box(f"Foliage_{tz:.2f}", (0.0, 0.0, tz), (1.70, 0.62, 0.22), 0.50)
    add_uv_box(f"GrowLed_{tz:.2f}", (0.0, 0.0, tz + 0.24), (1.66, 0.18, 0.06), 0.85)

out_path.parent.mkdir(parents=True, exist_ok=True)
bpy.ops.export_scene.gltf(
    filepath=str(out_path),
    export_format="GLB",
    export_yup=True,
    export_apply=True,
    export_normals=True,
    export_texcoords=True,
    export_materials="EXPORT",
    export_animations=False,
)
""",
        encoding="utf-8",
    )

    env = dict(os.environ)
    env["PATH"] = f"/usr/bin:/bin:{env.get('PATH', '')}"
    run_cmd(
        [
            blender_bin,
            "--background",
            "--factory-startup",
            "--python-exit-code",
            "1",
            "--python",
            str(maker),
            "--",
            str(hydro_raw),
        ],
        env=env,
    )

    hydro_out = tmp_dir / "hydro_out"
    run_cmd(
        [
            "bash",
            str(INGEST_WRAPPER),
            "--input",
            str(hydro_raw),
            "--asset-id",
            "hydro_rack_4tier",
            "--out-dir",
            str(hydro_out),
            "--no-update-manifests",
        ]
    )

    ingested_hydro = hydro_out / "hydro_rack_4tier.glb"
    assert ingested_hydro.is_file(), "Ingested hydro_rack_4tier.glb was not created"
    stats = assert_ingested_glb_contract(ingested_hydro, expected_height_m=2.30, require_image=True)

    gltf, _bin, _sz = parse_glb(ingested_hydro)
    mats = [str(m.get("name", "")).strip() for m in gltf.get("materials", [])]
    assert "PBR_foliage_green" in mats, f"Missing PBR_foliage_green in {mats}"
    assert "PBR_led_grow_emissive" in mats, f"Missing PBR_led_grow_emissive in {mats}"

    nodes = gltf.get("nodes", [])
    meshes = gltf.get("meshes", [])
    accessors = gltf.get("accessors", [])
    lod_mesh_idx: dict[str, int] = {}
    for node in nodes:
        if "mesh" not in node:
            continue
        mi = int(node["mesh"])
        for lod_name in ("LOD0_High", "LOD1_Medium", "LOD2_Low"):
            if str(node.get("name", "")) == lod_name or str(meshes[mi].get("name", "")) == lod_name:
                lod_mesh_idx[lod_name] = mi
    for lod_name in ("LOD0_High", "LOD1_Medium", "LOD2_Low"):
        mi = lod_mesh_idx[lod_name]
        slot_tris: dict[str, int] = {"PBR_foliage_green": 0, "PBR_led_grow_emissive": 0}
        for p in meshes[mi].get("primitives", []):
            if "material" not in p:
                continue
            m_i = int(p["material"])
            if 0 <= m_i < len(mats) and mats[m_i] in slot_tris:
                if "indices" in p:
                    ptris = int(accessors[int(p["indices"])]["count"]) // 3
                elif "POSITION" in p.get("attributes", {}):
                    ptris = int(accessors[int(p["attributes"]["POSITION"])]["count"]) // 3
                else:
                    ptris = 0
                slot_tris[mats[m_i]] += ptris
        assert slot_tris["PBR_foliage_green"] > 0, f"{lod_name} PBR_foliage_green tri count == 0 ({slot_tris})"
        assert slot_tris["PBR_led_grow_emissive"] > 0, f"{lod_name} PBR_led_grow_emissive tri count == 0 ({slot_tris})"

    # Also verify committed walkthrough structures (surface_hatch_house & offworld_airlock_collar)
    # pass strict per-LOD AABB retention (0.80x..1.15x) AND zero raycast obstructions through the
    # open central ladder shaft (< 2.2 m) and North (-Z) entryway doorway on all 3 LODs.
    def _vec_sub(a: tuple[float, float, float], b: tuple[float, float, float]) -> tuple[float, float, float]:
        return (a[0] - b[0], a[1] - b[1], a[2] - b[2])

    def _vec_cross(a: tuple[float, float, float], b: tuple[float, float, float]) -> tuple[float, float, float]:
        return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])

    def _vec_dot(a: tuple[float, float, float], b: tuple[float, float, float]) -> float:
        return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]

    def _ray_tri(
        o: tuple[float, float, float],
        d: tuple[float, float, float],
        v0: tuple[float, float, float],
        v1: tuple[float, float, float],
        v2: tuple[float, float, float],
        t_lo: float,
        t_hi: float,
    ) -> float | None:
        e1 = _vec_sub(v1, v0)
        e2 = _vec_sub(v2, v0)
        h = _vec_cross(d, e2)
        a = _vec_dot(e1, h)
        if -1e-7 < a < 1e-7:
            return None
        f = 1.0 / a
        s = _vec_sub(o, v0)
        u = f * _vec_dot(s, h)
        if u < -1e-6 or u > 1.0 + 1e-6:
            return None
        q = _vec_cross(s, e1)
        v = f * _vec_dot(d, q)
        if v < -1e-6 or u + v > 1.0 + 1e-6:
            return None
        t = f * _vec_dot(e2, q)
        return t if (t_lo <= t <= t_hi) else None

    def _mesh_tris_world(g: dict[str, Any], b: bytes, m_i: int, wm: list[list[float]]) -> list[tuple[tuple[float, float, float], tuple[float, float, float], tuple[float, float, float]]]:
        accs = g["accessors"]
        bvs = g["bufferViews"]
        out: list[tuple[tuple[float, float, float], tuple[float, float, float], tuple[float, float, float]]] = []
        for pr in g["meshes"][m_i].get("primitives", []):
            pa = accs[int(pr["attributes"]["POSITION"])]
            pbv = bvs[int(pa["bufferView"])]
            pbase = int(pbv.get("byteOffset", 0)) + int(pa.get("byteOffset", 0))
            pstride = int(pbv.get("byteStride") or 12)
            verts = [
                _mat4_vec(wm, struct.unpack_from("<fff", b, pbase + vi * pstride))
                for vi in range(int(pa["count"]))
            ]
            if "indices" in pr:
                ia = accs[int(pr["indices"])]
                ibv = bvs[int(ia["bufferView"])]
                ibase = int(ibv.get("byteOffset", 0)) + int(ia.get("byteOffset", 0))
                fmt_m = {5121: ("<B", 1), 5123: ("<H", 2), 5125: ("<I", 4)}
                ifmt, isz = fmt_m[int(ia["componentType"])]
                istride = int(ibv.get("byteStride") or isz)
                idxs = [int(struct.unpack_from(ifmt, b, ibase + k * istride)[0]) for k in range(int(ia["count"]))]
            else:
                idxs = list(range(len(verts)))
            for k in range(0, len(idxs) - 2, 3):
                out.append((verts[idxs[k]], verts[idxs[k + 1]], verts[idxs[k + 2]]))
        return out

    shaft_probes = [
        ("shaft_center", (0.0, -0.5, 0.0), (0.0, 1.0, 0.0), 0.0, 2.7),
        ("ladder_col", (0.66, -0.5, 0.0), (0.0, 1.0, 0.0), 0.0, 2.7),
        ("door_center", (0.0, 1.2, -5.0), (0.0, 0.0, 1.0), 0.0, 5.2),
        ("door_west", (-0.45, 1.2, -5.0), (0.0, 0.0, 1.0), 0.0, 5.2),
        ("door_east", (0.45, 1.2, -5.0), (0.0, 0.0, 1.0), 0.0, 5.2),
    ]
    pen_probes = [
        ("pen_entry_center_low", (0.0, 0.08, 4.0), (0.0, 0.0, -1.0), 0.0, 4.45),
        ("pen_entry_left_low", (-0.55, 0.08, 4.0), (0.0, 0.0, -1.0), 0.0, 4.45),
        ("pen_entry_right_low", (0.55, 0.08, 4.0), (0.0, 0.0, -1.0), 0.0, 4.45),
        ("pen_entry_center_mid", (0.0, 0.85, 4.0), (0.0, 0.0, -1.0), 0.0, 4.45),
        ("pen_entry_left_mid", (-0.55, 0.85, 4.0), (0.0, 0.0, -1.0), 0.0, 4.45),
        ("pen_entry_right_mid", (0.55, 0.85, 4.0), (0.0, 0.0, -1.0), 0.0, 4.45),
        ("pen_floor_center", (0.0, -0.4, 0.0), (0.0, 1.0, 0.0), 0.0, 1.75),
        ("pen_floor_rover", (-0.55, -0.4, 0.25), (0.0, 1.0, 0.0), 0.0, 1.75),
        ("pen_floor_clover", (0.55, -0.4, -0.25), (0.0, 1.0, 0.0), 0.0, 1.75),
    ]
    for wt_id, wt_h, wt_probes in (
        ("surface_hatch_house", 3.20, shaft_probes),
        ("offworld_airlock_collar", 3.60, shaft_probes),
        ("animal_pen_shelter", 2.20, pen_probes),
    ):
        wt_path = REPO_ROOT / "project" / "assets" / "tier1" / f"{wt_id}.glb"
        assert wt_path.is_file(), f"Missing committed walkthrough GLB: {wt_path.name}"
        assert_ingested_glb_contract(wt_path, expected_height_m=wt_h, require_image=True)
        wg, wb, _wsz = parse_glb(wt_path)
        wwmats = compute_gltf_world_matrices(wg)
        wnodes = wg.get("nodes", [])
        wmeshes = wg.get("meshes", [])
        wlods: dict[str, tuple[int, int]] = {}
        for ni, nd in enumerate(wnodes):
            if "mesh" not in nd:
                continue
            mi = int(nd["mesh"])
            for ln in ("LOD0_High", "LOD1_Medium", "LOD2_Low"):
                if str(nd.get("name", "")) == ln or str(wmeshes[mi].get("name", "")) == ln:
                    wlods[ln] = (ni, mi)
        for ln in ("LOD0_High", "LOD1_Medium", "LOD2_Low"):
            ni, mi = wlods[ln]
            tris = _mesh_tris_world(wg, wb, mi, wwmats[ni])
            for plbl, po, pd, t0, t1 in wt_probes:
                hits = [t for v0, v1, v2 in tris if (t := _ray_tri(po, pd, v0, v1, v2, t0, t1)) is not None]
                assert not hits, f"{wt_id}.glb {ln} probe '{plbl}' hit {len(hits)} triangle(s) (first t={min(hits):.3f})"

    lt = stats["lod_tris"]
    print(
        f"      PASS: hydro_rack_4tier preserved PBR_foliage_green + PBR_led_grow_emissive (>0 tris) across all 3 LODs "
        f"(LODs={lt['lod0']}/{lt['lod1']}/{lt['lod2']}, {stats['bytes'] / 1024.0:.1f} KiB) "
        "and walkthrough raycasts passed on surface_hatch_house, offworld_airlock_collar & animal_pen_shelter."
    )


def test_godot_runtime_gltf_load(ingested_glb: Path, tmp_dir: Path) -> None:
    godot_bin = resolve_executable("GODOT_BIN", "godot")
    if not godot_bin:
        print("[8/8] SKIP: Godot binary not found (set GODOT_BIN or put `godot` on PATH to run runtime glTF check).")
        return

    print(f"[8/8] Verifying Godot runtime GLTFDocument load via {Path(godot_bin).name}...")
    godot_dir = tmp_dir / "godot_probe"
    godot_dir.mkdir(parents=True, exist_ok=True)
    (godot_dir / "project.godot").write_text(
        'config_version=5\n\n[application]\nconfig/name="GLBProbe"\n',
        encoding="utf-8",
    )
    gd_script = godot_dir / "verify_ingested_glb.gd"
    gd_script.write_text(
        """extends SceneTree

var _ran: bool = false

func _process(_delta: float) -> bool:
\tif _ran:
\t\treturn true
\t_ran = true
\t_verify()
\treturn true

func _verify() -> void:
\tvar args := OS.get_cmdline_user_args()
\tif args.size() < 1:
\t\tprinterr("FAIL: missing GLB path argument")
\t\tquit(1)
\t\treturn

\tvar glb_path := args[0]
\tvar doc := GLTFDocument.new()
\tvar state := GLTFState.new()
\tvar err := doc.append_from_file(glb_path, state)
\tif err != OK:
\t\tprinterr("FAIL: GLTFDocument.append_from_file failed with code %d" % err)
\t\tquit(1)
\t\treturn

\tvar scene := doc.generate_scene(state)
\tif scene == null or not (scene is Node3D):
\t\tprinterr("FAIL: GLTFDocument.generate_scene returned null or non-Node3D")
\t\tquit(1)
\t\treturn

\tvar root_3d := scene as Node3D
\tvar lod0 := _find_mesh(root_3d, "LOD0_High")
\tvar lod1 := _find_mesh(root_3d, "LOD1_Medium")
\tvar lod2 := _find_mesh(root_3d, "LOD2_Low")
\tif lod0 == null or lod1 == null or lod2 == null:
\t\tprinterr("FAIL: Missing required LOD MeshInstance3D nodes (lod0=%s lod1=%s lod2=%s)" % [lod0 != null, lod1 != null, lod2 != null])
\t\troot_3d.free()
\t\tquit(1)
\t\treturn

\tvar tris: Array[int] = []
\tfor pair in [["LOD0_High", lod0], ["LOD1_Medium", lod1], ["LOD2_Low", lod2]]:
\t\tvar label := str(pair[0])
\t\tvar mi := pair[1] as MeshInstance3D
\t\tif mi.mesh == null or mi.mesh.get_surface_count() < 1:
\t\t\tprinterr("FAIL: %s has empty mesh" % label)
\t\t\troot_3d.free()
\t\t\tquit(1)
\t\t\treturn
\t\tvar t_sum := 0
\t\tfor s_idx in range(mi.mesh.get_surface_count()):
\t\t\tvar arr := mi.mesh.surface_get_arrays(s_idx)
\t\t\tif arr.size() <= Mesh.ARRAY_COLOR or arr[Mesh.ARRAY_COLOR] == null or (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() == 0:
\t\t\t\tprinterr("FAIL: %s surface %d missing Mesh.ARRAY_COLOR" % [label, s_idx])
\t\t\t\troot_3d.free()
\t\t\t\tquit(1)
\t\t\t\treturn
\t\t\tvar idx_arr: Variant = arr[Mesh.ARRAY_INDEX] if arr.size() > Mesh.ARRAY_INDEX else null
\t\t\tif idx_arr is PackedInt32Array and (idx_arr as PackedInt32Array).size() > 0:
\t\t\t\tt_sum += (idx_arr as PackedInt32Array).size() / 3
\t\t\telif arr.size() > Mesh.ARRAY_VERTEX and arr[Mesh.ARRAY_VERTEX] is PackedVector3Array:
\t\t\t\tt_sum += (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
\t\ttris.append(t_sum)

\tif not (tris[0] > tris[1] and tris[1] > tris[2] and tris[2] > 0 and tris[0] <= 4000 and tris[1] <= 1600 and tris[2] <= 650):
\t\tprinterr("FAIL: Invalid Godot LOD tri counts: %s" % [tris])
\t\troot_3d.free()
\t\tquit(1)
\t\treturn

\tvar aabb := _transformed_aabb(root_3d, lod0)
\tvar center := aabb.position + aabb.size * 0.5
\tif absf(aabb.position.y) > 0.02 or absf(center.x) > 0.02 or absf(center.z) > 0.02 or absf(aabb.size.y - 1.75) > 0.05:
\t\tprinterr("FAIL: Godot AABB out of bounds: pos=%s size=%s center=%s" % [aabb.position, aabb.size, center])
\t\troot_3d.free()
\t\tquit(1)
\t\treturn

\tprint("GODOT_GLTF_OK tris=%d/%d/%d height=%.3f min_y=%.4f" % [tris[0], tris[1], tris[2], aabb.size.y, aabb.position.y])
\troot_3d.free()
\tquit(0)

func _find_mesh(node: Node, target: String) -> MeshInstance3D:
\tif node is MeshInstance3D and node.name == target:
\t\treturn node as MeshInstance3D
\tfor ch in node.get_children():
\t\tvar found := _find_mesh(ch, target)
\t\tif found != null:
\t\t\treturn found
\treturn null

func _transformed_aabb(root_3d: Node3D, mi: MeshInstance3D) -> AABB:
\tvar xf := Transform3D.IDENTITY
\tvar cur: Node = mi
\twhile cur != null and cur != root_3d:
\t\tif cur is Node3D:
\t\t\txf = (cur as Node3D).transform * xf
\t\tcur = cur.get_parent()
\tvar la := mi.mesh.get_aabb()
\tvar corners: Array[Vector3] = []
\tfor ix in [0.0, 1.0]:
\t\tfor iy in [0.0, 1.0]:
\t\t\tfor iz in [0.0, 1.0]:
\t\t\t\tcorners.append(xf * (la.position + Vector3(la.size.x * ix, la.size.y * iy, la.size.z * iz)))
\tvar min_p := corners[0]
\tvar max_p := corners[0]
\tfor p in corners:
\t\tmin_p = min_p.min(p)
\t\tmax_p = max_p.max(p)
\treturn AABB(min_p, max_p - min_p)
""",
        encoding="utf-8",
    )

    proc = run_cmd(
        [
            godot_bin,
            "--headless",
            "--path",
            str(godot_dir),
            "--script",
            "res://verify_ingested_glb.gd",
            "--",
            str(ingested_glb),
        ],
        cwd=godot_dir,
    )
    combined = proc.stdout + "\n" + proc.stderr
    assert "GODOT_GLTF_OK" in proc.stdout, f"Godot script did not report GODOT_GLTF_OK:\n{combined}"
    assert "ERROR:" not in combined and "SCRIPT ERROR:" not in combined, f"Godot emitted runtime errors:\n{combined}"
    ok_line = [ln for ln in proc.stdout.splitlines() if "GODOT_GLTF_OK" in ln][-1]
    print(f"      PASS: {ok_line}")


def main() -> int:
    pre_manifest_sha = sha256_file(COMMITTED_MANIFEST)
    pre_report_sha = sha256_file(COMMITTED_REPORT)

    with tempfile.TemporaryDirectory(prefix="lss_ingest_test_") as tmp_str:
        tmp_dir = Path(tmp_str)
        raw_dir = tmp_dir / "raw"
        raw_glb = raw_dir / "researcher_avatar.glb"

        test_local_3d_gen_dry_run_and_cli(tmp_dir)
        generate_synthetic_highpoly_raw_glb(raw_glb, tmp_dir)
        ingested_glb = test_single_file_ingest(raw_glb, tmp_dir)
        test_manifest_and_report_isolation(raw_dir, tmp_dir)
        test_edge_cases(tmp_dir)
        test_hydro_rack_live_slots(tmp_dir)
        test_godot_runtime_gltf_load(ingested_glb, tmp_dir)

    assert sha256_file(COMMITTED_MANIFEST) == pre_manifest_sha, "Committed assets-manifest.json was mutated!"
    assert sha256_file(COMMITTED_REPORT) == pre_report_sha, "Committed tier1-build-report.json was mutated!"

    print("")
    print("ALL TRACK B TESTS PASSED (zero committed files mutated).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
