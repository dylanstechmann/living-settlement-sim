#!/usr/bin/env python3
"""Headless Blender 4.0.2 automated drop-in ingester for AI-generated .glb assets.

Normalizes raw high-poly .glb/.gltf outputs from local open-weight models
(Hunyuan3D-2.1, TRELLIS, Hi3DGen) or free-tier web generators into lean,
Godot 4.7.2 + WebGL 2 ready Tier-1 assets:
  - Strips cameras, lights, armatures, empties, and non-mesh objects
  - Evaluates deformed/curve/meta geometry via depsgraph & bakes transforms
  - Normalizes orientation (+Y up, -Z forward in glTF; optional --yaw-deg override)
  - Uniformly scales to target height from project/data/assets-manifest.json
    (with 2.15x footprint safety clamp for A-pose arms) and grounds bottom-center
    (min_y=0, center_xz=0)
  - Extracts dedicated live-consequence material slots via UV Base Color sampling
    (PBR_robot_visor_emissive / PBR_fission_beacon_emissive on hero robot/fission assets;
    PBR_foliage_green + PBR_led_grow_emissive on hydro_rack_4tier) and preserves them
    across all 3 LODs
  - Generates 3 strict monotonic LOD meshes (LOD0_High, LOD1_Medium, LOD2_Low)
  - Applies smooth shading and bakes 16-ray Fibonacci BVHTree + floor-contact
    vertex AO into glTF COLOR_0 on 100% of vertices across all 3 LODs
  - Downscales embedded textures to <= 512px and adaptively tunes JPEG quality
    (and fallback resolution 512 -> 384 -> 256 if needed) to stay <= 450 KiB
  - Self-verifies the exported .glb binary directly (LODs, tris, COLOR_0,
    bounds, zero cameras/lights, embedded image dimensions, byte budget)
  - Atomically updates project/data/tier1-build-report.json and
    project/data/assets-manifest.json for ONLY the ingested asset(s)
    (unless --no-update-manifests is passed)

Usage:
  blender --background --factory-startup --python-exit-code 1 \
    --python assets_pipeline/ingest_ai_glb.py -- [options]
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import struct
import sys
import tempfile
from pathlib import Path
from typing import Any

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_IN_DIR = REPO_ROOT / "assets_pipeline" / "raw_ai_glb"
DEFAULT_OUT_DIR = REPO_ROOT / "project" / "assets" / "tier1"
DEFAULT_MANIFEST = REPO_ROOT / "project" / "data" / "assets-manifest.json"
DEFAULT_REPORT = REPO_ROOT / "project" / "data" / "tier1-build-report.json"
DEFAULT_PROMPTS = REPO_ROOT / "assets_pipeline" / "concepts" / "prompts.json"

DEFAULT_MAX_BYTES = 460800  # 450 KiB
DEFAULT_TOTAL_PACK_BUDGET = int(8.0 * 1024 * 1024)  # 8.0 MiB (8,388,608 B)
DEFAULT_MAX_TEX_SIZE = 512
DEFAULT_LOD0_MAX = 4000
DEFAULT_LOD1_MAX = 1600
DEFAULT_LOD2_MAX = 650
LOD_DISTANCES_M = [0.0, 14.0, 28.0]
MAX_FOOTPRINT_RATIO = 2.15

EMISSIVE_SLOT_SPECS: dict[str, dict[str, Any]] = {
    "robot_atlas_01": {
        "material_name": "PBR_robot_visor_emissive",
        "kind": "visor",
        "z_min_frac": 0.90,
        "z_max_frac": 0.945,
        "emission_strength": 1.6,
    },
    "robot_pocketpal_02": {
        "material_name": "PBR_robot_visor_emissive",
        "kind": "visor",
        "z_min_frac": 0.84,
        "z_max_frac": 0.915,
        "min_gb": 0.65,
        "emission_strength": 1.6,
    },
    "offworld_fission_pod": {
        "material_name": "PBR_fission_beacon_emissive",
        "kind": "beacon",
        "z_min_frac": 0.85,
        "z_max_frac": 1.01,
        "max_radial_frac": 0.38,
        "fallback_z_min_frac": 0.90,
        "fallback_radial_frac": 0.22,
        "emission_strength": 1.8,
    },
}

HYDRO_RACK_SLOT_SPECS: dict[str, list[dict[str, Any]]] = {
    "hydro_rack_4tier": [
        {
            "material_name": "PBR_led_grow_emissive",
            "kind": "hydro_led",
            "z_min_frac": 0.22,
            "z_max_frac": 1.01,
            "fallback_z_min_frac": 0.90,
            "fallback_z_max_frac": 0.99,
            "emission_strength": 1.8,
        },
        {
            "material_name": "PBR_foliage_green",
            "kind": "hydro_foliage",
            "z_min_frac": 0.20,
            "z_max_frac": 0.94,
            "fallback_z_min_frac": 0.30,
            "fallback_z_max_frac": 0.86,
            "emission_strength": 0.0,
        },
    ],
}

FORBIDDEN_PATH_TOKENS = (
    "/" + "workspace/",
    "/" + "home/",
    "/" + "Users/",
    "C:\\",
)

MESH_CONVERTIBLE_TYPES = {"MESH", "CURVE", "SURFACE", "FONT", "META"}


def _build_hemisphere_dirs(n: int = 16) -> list[Vector]:
    dirs: list[Vector] = []
    golden_angle = math.pi * (3.0 - math.sqrt(5.0))
    for i in range(n):
        z = (i + 0.5) / n
        z = 0.15 + 0.85 * z
        r = math.sqrt(max(0.0, 1.0 - z * z))
        theta = golden_angle * i
        dirs.append(Vector((math.cos(theta) * r, math.sin(theta) * r, z)).normalized())
    return dirs


HEMISPHERE_DIRS: list[Vector] = _build_hemisphere_dirs(16)


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def safe_source_label(path: Path) -> str:
    """Return a sanitized relative source path string guaranteed free of host path prefixes."""
    resolved = path.resolve()
    try:
        return resolved.relative_to(REPO_ROOT).as_posix()
    except ValueError:
        return f"raw_ai_glb/{resolved.name}"


def assert_no_host_path_leaks(text: str, label: str) -> None:
    for token in FORBIDDEN_PATH_TOKENS:
        if token in text:
            raise RuntimeError(f"Forbidden host path token {token!r} found while serializing {label}")


def parse_only_filter(only_args: list[str] | None) -> list[str]:
    if not only_args:
        return []
    out: list[str] = []
    seen: set[str] = set()
    for raw in only_args:
        for tok in raw.split(","):
            s = tok.strip()
            if s and s not in seen:
                seen.add(s)
                out.append(s)
    return out


def load_manifest_sizes(manifest_path: Path) -> dict[str, list[float]]:
    if not manifest_path.is_file():
        return {}
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
    sizes: dict[str, list[float]] = {}
    for aid, entry in data.get("assets", {}).items():
        if not isinstance(entry, dict):
            continue
        t0 = entry.get("tier0_procedural", {})
        if isinstance(t0, dict) and isinstance(t0.get("size_m"), list) and len(t0["size_m"]) == 3:
            sizes[str(aid)] = [float(x) for x in t0["size_m"]]
    return sizes


def load_prompt_yaw_overrides(prompts_path: Path) -> dict[str, float]:
    if not prompts_path.is_file():
        return {}
    try:
        data = json.loads(prompts_path.read_text(encoding="utf-8"))
    except Exception:
        return {}
    overrides: dict[str, float] = {}
    for item in data.get("concepts", []):
        if isinstance(item, dict) and item.get("asset_id") and item.get("yaw_deg") is not None:
            overrides[str(item["asset_id"])] = float(item["yaw_deg"])
    return overrides


# ---------------------------------------------------------------------------
# Pure-Python Binary GLB + Image Header Verification (Zero External Deps)
# ---------------------------------------------------------------------------


def parse_image_dimensions(raw: bytes, mime_type: str = "") -> tuple[int, int]:
    """Decode (width, height) from raw PNG, JPEG, or WebP bytes using stdlib only."""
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
            # SOF0..SOF3, SOF5..SOF7, SOF9..SOF11, SOF13..SOF15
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
        raise ValueError(f"Could not locate JPEG SOF header (mime={mime_type!r}, bytes={len(raw)})")

    if len(raw) >= 30 and raw[:4] == b"RIFF" and raw[8:12] == b"WEBP":
        chunk = raw[12:16]
        if chunk == b"VP8X" and len(raw) >= 30:
            w = 1 + int.from_bytes(raw[24:27], "little")
            h = 1 + int.from_bytes(raw[27:30], "little")
            return w, h
        if chunk == b"VP8 " and len(raw) >= 30:
            w = struct.unpack("<H", raw[26:28])[0] & 0x3FFF
            h = struct.unpack("<H", raw[28:30])[0] & 0x3FFF
            return int(w), int(h)
        if chunk == b"VP8L" and len(raw) >= 25:
            bits = struct.unpack("<I", raw[21:25])[0]
            w = (bits & 0x3FFF) + 1
            h = ((bits >> 14) & 0x3FFF) + 1
            return int(w), int(h)

    raise ValueError(f"Unsupported or corrupt embedded image format (mime={mime_type!r}, bytes={len(raw)})")


def parse_glb_chunks(glb_path: Path) -> tuple[dict[str, Any], bytes, int]:
    """Read a binary .glb file and return (gltf_json_dict, bin_bytes, file_size_bytes)."""
    raw = glb_path.read_bytes()
    if len(raw) < 20:
        raise ValueError(f"GLB file too small ({len(raw)} bytes): {glb_path.name}")
    magic, version, total_len = struct.unpack_from("<4sII", raw, 0)
    if magic != b"glTF" or version != 2:
        raise ValueError(f"Invalid GLB header (magic={magic!r}, version={version}): {glb_path.name}")
    if total_len != len(raw):
        raise ValueError(f"GLB length header mismatch ({total_len} != {len(raw)}): {glb_path.name}")

    offset = 12
    gltf_json: dict[str, Any] | None = None
    bin_chunk = b""
    while offset + 8 <= len(raw):
        chunk_len, chunk_type = struct.unpack_from("<II", raw, offset)
        offset += 8
        chunk_data = raw[offset : offset + chunk_len]
        offset += chunk_len
        if chunk_type == 0x4E4F534A:  # JSON
            gltf_json = json.loads(chunk_data.decode("utf-8"))
        elif chunk_type == 0x004E4942:  # BIN
            bin_chunk = chunk_data

    if gltf_json is None:
        raise ValueError(f"Missing JSON chunk in GLB: {glb_path.name}")
    return gltf_json, bin_chunk, len(raw)


def _node_local_matrix(node: dict[str, Any]) -> Matrix:
    if "matrix" in node and len(node["matrix"]) == 16:
        m = node["matrix"]
        # glTF matrices are column-major
        return Matrix(
            (
                (m[0], m[4], m[8], m[12]),
                (m[1], m[5], m[9], m[13]),
                (m[2], m[6], m[10], m[14]),
                (m[3], m[7], m[11], m[15]),
            )
        )
    t = node.get("translation", [0.0, 0.0, 0.0])
    r = node.get("rotation", [0.0, 0.0, 0.0, 1.0])
    s = node.get("scale", [1.0, 1.0, 1.0])
    from mathutils import Quaternion

    q = Quaternion((float(r[3]), float(r[0]), float(r[1]), float(r[2])))
    mat_t = Matrix.Translation((float(t[0]), float(t[1]), float(t[2])))
    mat_r = q.to_matrix().to_4x4()
    mat_s = Matrix.Diagonal((float(s[0]), float(s[1]), float(s[2]), 1.0))
    return mat_t @ mat_r @ mat_s


def _compute_world_matrices(gltf: dict[str, Any]) -> dict[int, Matrix]:
    nodes = gltf.get("nodes", [])
    parent_of: dict[int, int] = {}
    for p_idx, node in enumerate(nodes):
        for ch_idx in node.get("children", []):
            parent_of[int(ch_idx)] = p_idx

    world: dict[int, Matrix] = {}

    def _get(idx: int) -> Matrix:
        if idx in world:
            return world[idx]
        local = _node_local_matrix(nodes[idx])
        if idx in parent_of:
            w = _get(parent_of[idx]) @ local
        else:
            w = local
        world[idx] = w
        return w

    for i in range(len(nodes)):
        _get(i)
    return world


def _extract_mesh_world_bounds(
    gltf: dict[str, Any],
    bin_chunk: bytes,
    mesh_idx: int,
    world_mat: Matrix,
) -> tuple[Vector, Vector]:
    mesh_def = gltf["meshes"][mesh_idx]
    accessors = gltf.get("accessors", [])
    bviews = gltf.get("bufferViews", [])

    min_p = Vector((float("inf"), float("inf"), float("inf")))
    max_p = Vector((float("-inf"), float("-inf"), float("-inf")))
    found_any = False

    for prim in mesh_def.get("primitives", []):
        pos_acc_idx = prim.get("attributes", {}).get("POSITION")
        if pos_acc_idx is None:
            continue
        acc = accessors[pos_acc_idx]
        bv_idx = acc.get("bufferView")
        if bv_idx is not None:
            bv = bviews[bv_idx]
            base_off = int(bv.get("byteOffset", 0)) + int(acc.get("byteOffset", 0))
            stride = int(bv.get("byteStride") or 12)
            count = int(acc.get("count", 0))
            for i in range(count):
                off = base_off + i * stride
                x, y, z = struct.unpack_from("<fff", bin_chunk, off)
                p = world_mat @ Vector((x, y, z))
                min_p.x = min(min_p.x, p.x)
                min_p.y = min(min_p.y, p.y)
                min_p.z = min(min_p.z, p.z)
                max_p.x = max(max_p.x, p.x)
                max_p.y = max(max_p.y, p.y)
                max_p.z = max(max_p.z, p.z)
                found_any = True
        elif "min" in acc and "max" in acc:
            lo = acc["min"]
            hi = acc["max"]
            for ix in (lo[0], hi[0]):
                for iy in (lo[1], hi[1]):
                    for iz in (lo[2], hi[2]):
                        p = world_mat @ Vector((ix, iy, iz))
                        min_p.x = min(min_p.x, p.x)
                        min_p.y = min(min_p.y, p.y)
                        min_p.z = min(min_p.z, p.z)
                        max_p.x = max(max_p.x, p.x)
                        max_p.y = max(max_p.y, p.y)
                        max_p.z = max(max_p.z, p.z)
                        found_any = True

    if not found_any:
        raise ValueError(f"Mesh index {mesh_idx} has no POSITION vertices")
    return min_p, max_p


def verify_exported_glb(
    glb_path: Path,
    expected_height_m: float,
    max_bytes: int,
    max_tex_size: int,
    lod0_max: int,
    lod1_max: int,
    lod2_max: int,
    expected_emissive_material: str | list[str] | None = None,
) -> dict[str, Any]:
    """Self-verify an exported .glb binary for strict Godot 4.7.2 + WebGL 2 compliance."""
    if isinstance(expected_emissive_material, str):
        required_materials = [expected_emissive_material]
    elif isinstance(expected_emissive_material, list):
        required_materials = [str(m) for m in expected_emissive_material if m]
    else:
        required_materials = []
    gltf, bin_chunk, file_bytes = parse_glb_chunks(glb_path)

    if file_bytes > max_bytes:
        raise ValueError(f"{glb_path.name}: size {file_bytes} B exceeds max budget {max_bytes} B")

    if gltf.get("cameras"):
        raise ValueError(f"{glb_path.name}: unexpected cameras present in glTF JSON")
    ext_lights = gltf.get("extensions", {}).get("KHR_lights_punctual", {}).get("lights", [])
    if ext_lights:
        raise ValueError(f"{glb_path.name}: unexpected KHR_lights_punctual lights present")

    nodes = gltf.get("nodes", [])
    meshes = gltf.get("meshes", [])
    accessors = gltf.get("accessors", [])
    world_mats = _compute_world_matrices(gltf)

    mesh_node_count = 0
    lod_nodes: dict[str, tuple[int, int]] = {}
    for n_idx, node in enumerate(nodes):
        if "mesh" not in node:
            continue
        mesh_node_count += 1
        name = str(node.get("name", ""))
        m_idx = int(node["mesh"])
        m_name = str(meshes[m_idx].get("name", ""))
        for target_lod in ("LOD0_High", "LOD1_Medium", "LOD2_Low"):
            if name == target_lod or m_name == target_lod:
                lod_nodes[target_lod] = (n_idx, m_idx)

    if mesh_node_count != 3:
        raise ValueError(
            f"{glb_path.name}: expected exactly 3 mesh nodes (LOD0_High, LOD1_Medium, LOD2_Low), found {mesh_node_count}"
        )

    for req_lod in ("LOD0_High", "LOD1_Medium", "LOD2_Low"):
        if req_lod not in lod_nodes:
            raise ValueError(f"{glb_path.name}: missing required LOD node/mesh {req_lod}")

    lod_tris: dict[str, int] = {}
    total_prims = 0
    color0_prims = 0
    gltf_materials = gltf.get("materials", [])
    emissive_lod_counts: dict[str, dict[str, int]] = {}
    for lod_key, lod_name in (("lod0", "LOD0_High"), ("lod1", "LOD1_Medium"), ("lod2", "LOD2_Low")):
        _n_idx, m_idx = lod_nodes[lod_name]
        prims = meshes[m_idx].get("primitives", [])
        if not prims:
            raise ValueError(f"{glb_path.name}: {lod_name} has zero primitives")
        tri_sum = 0
        slot_counts_here: dict[str, int] = {req_m: 0 for req_m in required_materials}
        for prim in prims:
            total_prims += 1
            attrs = prim.get("attributes", {})
            if "COLOR_0" in attrs:
                color0_prims += 1
            if "indices" in prim:
                tri_sum += int(accessors[int(prim["indices"])]["count"]) // 3
            elif "POSITION" in attrs:
                tri_sum += int(accessors[int(attrs["POSITION"])]["count"]) // 3
            if required_materials and "material" in prim:
                mat_idx = int(prim["material"])
                if 0 <= mat_idx < len(gltf_materials):
                    m_name = str(gltf_materials[mat_idx].get("name", "")).strip()
                    if m_name in slot_counts_here:
                        slot_counts_here[m_name] += 1
        lod_tris[lod_key] = tri_sum
        emissive_lod_counts[lod_key] = slot_counts_here
        for req_m, cnt_here in slot_counts_here.items():
            if cnt_here < 1:
                raise ValueError(
                    f"{glb_path.name}: {lod_name} missing required live material slot '{req_m}'"
                )

    if color0_prims != total_prims:
        raise ValueError(
            f"{glb_path.name}: COLOR_0 missing on some primitives ({color0_prims}/{total_prims})"
        )

    t0, t1, t2 = lod_tris["lod0"], lod_tris["lod1"], lod_tris["lod2"]
    if not (0 < t2 <= lod2_max and t2 < t1 <= lod1_max and t1 < t0 <= lod0_max):
        raise ValueError(
            f"{glb_path.name}: LOD tri counts must strictly decrease within budget "
            f"(0 < lod2 < lod1 < lod0): lod0={t0} (<= {lod0_max}), "
            f"lod1={t1} (<= {lod1_max}), lod2={t2} (<= {lod2_max})"
        )

    lod0_n_idx, lod0_m_idx = lod_nodes["LOD0_High"]
    min_p, max_p = _extract_mesh_world_bounds(gltf, bin_chunk, lod0_m_idx, world_mats[lod0_n_idx])
    dims = max_p - min_p
    center_x = 0.5 * (min_p.x + max_p.x)
    center_z = 0.5 * (min_p.z + max_p.z)
    min_y = min_p.y
    height = dims.y

    if abs(min_y) > 0.02:
        raise ValueError(f"{glb_path.name}: LOD0_High min_y={min_y:.4f} exceeds 0.02 m tolerance")
    if abs(center_x) > 0.02:
        raise ValueError(f"{glb_path.name}: LOD0_High center_x={center_x:.4f} exceeds 0.02 m tolerance")
    if abs(center_z) > 0.02:
        raise ValueError(f"{glb_path.name}: LOD0_High center_z={center_z:.4f} exceeds 0.02 m tolerance")
    height_tol = min(0.05, max(0.005, expected_height_m * 0.08))
    if abs(height - expected_height_m) > height_tol:
        raise ValueError(
            f"{glb_path.name}: LOD0_High height={height:.4f} m deviates > {height_tol:.4f} m from expected {expected_height_m:.4f} m"
        )

    # Verify all embedded image dimensions <= max_tex_size
    bviews = gltf.get("bufferViews", [])
    image_dims: list[tuple[int, int, str]] = []
    for img_def in gltf.get("images", []):
        if "bufferView" not in img_def:
            raise ValueError(f"{glb_path.name}: external/non-embedded image found in GLB")
        bv = bviews[int(img_def["bufferView"])]
        off = int(bv.get("byteOffset", 0))
        length = int(bv["byteLength"])
        img_bytes = bin_chunk[off : off + length]
        mime = str(img_def.get("mimeType", ""))
        iw, ih = parse_image_dimensions(img_bytes, mime)
        if max(iw, ih) > max_tex_size:
            raise ValueError(
                f"{glb_path.name}: embedded image {iw}x{ih} exceeds max_tex_size={max_tex_size}"
            )
        image_dims.append((iw, ih, mime))

    return {
        "bytes": file_bytes,
        "lod_tris": lod_tris,
        "primitives": total_prims,
        "color0_primitives": color0_prims,
        "emissive_lod_counts": emissive_lod_counts,
        "aabb_m": [round(float(dims.x), 4), round(float(dims.y), 4), round(float(dims.z), 4)],
        "min_y": round(float(min_y), 5),
        "center_xz": [round(float(center_x), 5), round(float(center_z), 5)],
        "images": image_dims,
    }


# ---------------------------------------------------------------------------
# Blender Processing Pipeline
# ---------------------------------------------------------------------------


def reset_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)


def purge_non_mesh_datablocks() -> None:
    for block_coll in (
        bpy.data.cameras,
        bpy.data.lights,
        bpy.data.armatures,
        bpy.data.speakers,
        bpy.data.actions,
        bpy.data.curves,
        bpy.data.metaballs,
    ):
        for item in list(block_coll):
            block_coll.remove(item, do_unlink=True)


def _get_or_create_fallback_material() -> bpy.types.Material:
    existing = bpy.data.materials.get("Ingest_PBR_Default")
    if existing is not None:
        return existing
    mat = bpy.data.materials.new(name="Ingest_PBR_Default")
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf is not None:
        bsdf.inputs["Base Color"].default_value = (0.62, 0.65, 0.68, 1.0)
        bsdf.inputs["Metallic"].default_value = 0.05
        bsdf.inputs["Roughness"].default_value = 0.55
    return mat


def import_and_bake_single_mesh(input_path: Path) -> bpy.types.Object:
    """Import raw .glb/.gltf, bake evaluated geometry + transforms, strip non-mesh objects, and join."""
    reset_scene()
    bpy.ops.import_scene.gltf(filepath=str(input_path))
    bpy.context.view_layer.update()
    depsgraph = bpy.context.evaluated_depsgraph_get()

    imported_objs = list(bpy.data.objects)
    baked_objs: list[bpy.types.Object] = []

    for idx, src in enumerate(imported_objs):
        if src.type not in MESH_CONVERTIBLE_TYPES:
            continue
        eval_obj = src.evaluated_get(depsgraph)
        try:
            me = bpy.data.meshes.new_from_object(
                eval_obj,
                preserve_all_data_layers=True,
                depsgraph=depsgraph,
            )
        except RuntimeError:
            continue
        if me is None or len(me.polygons) == 0:
            if me is not None:
                bpy.data.meshes.remove(me, do_unlink=True)
            continue

        world_mat = eval_obj.matrix_world.copy()
        me.transform(world_mat)
        if world_mat.determinant() < 0.0:
            me.flip_normals()

        # Standardize primary UV layer name so multi-part join keeps all UVs on one map.
        if len(me.uv_layers) > 0:
            active_uv = me.uv_layers.active or me.uv_layers[0]
            for uv_i, uv_layer in enumerate(me.uv_layers):
                if uv_layer != active_uv and uv_layer.name == "UVMap":
                    uv_layer.name = f"UVMap_alt_{uv_i}"
            active_uv.name = "UVMap"

        # Assign fallback PBR material per untextured/empty-slot part BEFORE join
        # so untextured parts never inherit another part's textured material.
        if len(me.materials) == 0:
            me.materials.append(_get_or_create_fallback_material())
        else:
            for m_idx, mat_slot in enumerate(me.materials):
                if mat_slot is None:
                    me.materials[m_idx] = _get_or_create_fallback_material()

        # Strip stale color attributes; fresh COLOR_0 AO will be baked onto all 3 LODs.
        while len(me.color_attributes) > 0:
            me.color_attributes.remove(me.color_attributes[0])

        part_obj = bpy.data.objects.new(f"IngestPart_{idx}", me)
        bpy.context.collection.objects.link(part_obj)
        baked_objs.append(part_obj)

    for orig in imported_objs:
        if orig.name in bpy.data.objects:
            bpy.data.objects.remove(orig, do_unlink=True)
    purge_non_mesh_datablocks()

    if not baked_objs:
        raise RuntimeError(f"No valid mesh geometry found in raw input: {input_path.name}")

    bpy.ops.object.select_all(action="DESELECT")
    for o in baked_objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = baked_objs[0]
    if len(baked_objs) > 1:
        bpy.ops.object.join()

    joined = bpy.context.view_layer.objects.active
    joined.name = "IngestBase"
    joined.data.name = "IngestBase"
    joined.location = (0.0, 0.0, 0.0)
    joined.rotation_euler = (0.0, 0.0, 0.0)
    joined.scale = (1.0, 1.0, 1.0)

    # Remove orphan meshes left over from original import / join.
    for me in list(bpy.data.meshes):
        if me.users == 0:
            bpy.data.meshes.remove(me, do_unlink=True)

    # Defensive check in case joined object still lacks a material.
    if len(joined.data.materials) == 0:
        joined.data.materials.append(_get_or_create_fallback_material())

    clear_custom_split_normals(joined)
    return joined


def clear_custom_split_normals(obj: bpy.types.Object) -> None:
    """Clear imported custom split normals so smooth shading shares glTF vertices compactly."""
    mesh = obj.data
    if hasattr(mesh, "use_auto_smooth"):
        mesh.use_auto_smooth = False
    if getattr(mesh, "has_custom_normals", False):
        bpy.ops.object.select_all(action="DESELECT")
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
        try:
            bpy.ops.mesh.customdata_custom_splitnormals_clear()
        except Exception:
            pass


def normalize_base_mesh(
    obj: bpy.types.Object,
    target_size_m: list[float] | None,
    target_height_override: float | None,
    yaw_deg: float,
    max_footprint_ratio: float = MAX_FOOTPRINT_RATIO,
) -> tuple[int, float, tuple[float, float, float]]:
    """Weld triangle soups (preserving loop UVs), apply yaw, scale uniformly, and ground at bottom-center."""
    bm = bmesh.new()
    bm.from_mesh(obj.data)

    if len(bm.verts) == 0 or len(bm.faces) == 0:
        bm.free()
        raise RuntimeError("Imported mesh has no vertices or faces")

    # Weld coincident vertices from glTF flat-shaded/split-vertex exports (loop UVs remain intact).
    pre_min = Vector((min(v.co.x for v in bm.verts), min(v.co.y for v in bm.verts), min(v.co.z for v in bm.verts)))
    pre_max = Vector((max(v.co.x for v in bm.verts), max(v.co.y for v in bm.verts), max(v.co.z for v in bm.verts)))
    pre_span = max((pre_max - pre_min).x, (pre_max - pre_min).y, (pre_max - pre_min).z, 1e-3)
    weld_dist = max(1e-6, pre_span * 1e-4)
    bmesh.ops.remove_doubles(bm, verts=list(bm.verts), dist=weld_dist)

    # Clean degenerate edges/faces & loose vertices, then triangulate cleanly (preserving UVs).
    bmesh.ops.dissolve_degenerate(bm, dist=1e-6, edges=list(bm.edges))
    loose_verts = [v for v in bm.verts if len(v.link_faces) == 0]
    if loose_verts:
        bmesh.ops.delete(bm, geom=loose_verts, context="VERTS")
    bmesh.ops.triangulate(bm, faces=list(bm.faces))

    raw_tris = len(bm.faces)
    if raw_tris == 0 or len(bm.verts) == 0:
        bm.free()
        raise RuntimeError("Mesh collapsed to zero triangles after geometry cleanup")

    # Apply optional yaw rotation around Blender +Z (= Godot +Y)
    if abs(yaw_deg) > 1e-6:
        bmesh.ops.transform(bm, matrix=Matrix.Rotation(math.radians(yaw_deg), 4, "Z"), verts=bm.verts)

    min_v = Vector((min(v.co.x for v in bm.verts), min(v.co.y for v in bm.verts), min(v.co.z for v in bm.verts)))
    max_v = Vector((max(v.co.x for v in bm.verts), max(v.co.y for v in bm.verts), max(v.co.z for v in bm.verts)))
    dims = max_v - min_v
    raw_w = max(dims.x, 1e-6)
    raw_d = max(dims.y, 1e-6)
    raw_h = max(dims.z, 1e-6)

    if target_height_override is not None:
        target_h = float(target_height_override)
    elif target_size_m is not None:
        target_h = float(target_size_m[1])
    else:
        raise ValueError("Target height is required when asset is not in manifest")

    scale = target_h / raw_h
    if target_size_m is not None:
        target_w = float(target_size_m[0])
        target_d = float(target_size_m[2])
        fp_ratio = max(1.0, float(max_footprint_ratio))
        max_w = target_w * fp_ratio
        max_d = target_d * fp_ratio
        if raw_w * scale > max_w or raw_d * scale > max_d:
            scale = min(scale, max_w / raw_w, max_d / raw_d)

    expected_height = raw_h * scale

    cx = 0.5 * (min_v.x + max_v.x)
    cy = 0.5 * (min_v.y + max_v.y)
    z0 = min_v.z
    offset = Vector((-cx * scale, -cy * scale, -z0 * scale))
    xform = Matrix.Translation(offset) @ Matrix.Diagonal((scale, scale, scale, 1.0))
    bmesh.ops.transform(bm, matrix=xform, verts=bm.verts)

    min_f = Vector((min(v.co.x for v in bm.verts), min(v.co.y for v in bm.verts), min(v.co.z for v in bm.verts)))
    max_f = Vector((max(v.co.x for v in bm.verts), max(v.co.y for v in bm.verts), max(v.co.z for v in bm.verts)))
    final_dims = max_f - min_f

    bm.to_mesh(obj.data)
    bm.free()
    obj.data.validate(verbose=False, clean_customdata=False)
    obj.location = (0.0, 0.0, 0.0)
    obj.rotation_euler = (0.0, 0.0, 0.0)
    obj.scale = (1.0, 1.0, 1.0)

    # Return Godot Y-up [W, H, D] = Blender [X, Z, Y]
    return raw_tris, expected_height, (round(final_dims.x, 4), round(final_dims.z, 4), round(final_dims.y, 4))


def _find_base_color_image(mesh: bpy.types.Mesh) -> bpy.types.Image | None:
    """Locate the Base Color texture image on a mesh (Principled BSDF Base Color link or 'Color' name match)."""
    visited: set[int] = set()

    def _trace_image(socket: Any, depth: int = 0) -> bpy.types.Image | None:
        if depth > 4 or not getattr(socket, "is_linked", False):
            return None
        for link in socket.links:
            src_node = link.from_node
            if src_node is None:
                continue
            ptr = src_node.as_pointer()
            if ptr in visited:
                continue
            visited.add(ptr)
            if src_node.type == "TEX_IMAGE" and getattr(src_node, "image", None) is not None:
                return src_node.image
            for inp in getattr(src_node, "inputs", []):
                found = _trace_image(inp, depth + 1)
                if found is not None:
                    return found
        return None

    for mat in mesh.materials:
        if mat is None or not mat.use_nodes or mat.node_tree is None:
            continue
        for node in mat.node_tree.nodes:
            if node.type == "BSDF_PRINCIPLED":
                bc_inp = node.inputs.get("Base Color")
                if bc_inp is not None:
                    found = _trace_image(bc_inp)
                    if found is not None:
                        return found

    # Fallback: match any TEX_IMAGE whose image name contains "Color" or "Albedo"
    fallback_srgb: bpy.types.Image | None = None
    for mat in mesh.materials:
        if mat is None or not mat.use_nodes or mat.node_tree is None:
            continue
        for node in mat.node_tree.nodes:
            if node.type == "TEX_IMAGE" and getattr(node, "image", None) is not None:
                img = node.image
                low = img.name.lower()
                if "color" in low or "albedo" in low or "basecolor" in low:
                    return img
                if fallback_srgb is None and getattr(img.colorspace_settings, "name", "") == "sRGB":
                    fallback_srgb = img
    return fallback_srgb


def _create_emissive_material(mat_name: str, emission_strength: float) -> bpy.types.Material:
    """Create or retrieve a clean Principled BSDF live-consequence material for Godot slot binding."""
    mat = bpy.data.materials.get(mat_name)
    if mat is None:
        mat = bpy.data.materials.new(name=mat_name)
    mat.use_nodes = True
    bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
    if bsdf is not None:
        if mat_name == "PBR_foliage_green":
            # Clean vibrant leafy green (overridden live by WorldBuilder plant_canopy_material)
            bsdf.inputs["Base Color"].default_value = (0.055, 0.285, 0.065, 1.0)
            bsdf.inputs["Roughness"].default_value = 0.66
            bsdf.inputs["Metallic"].default_value = 0.0
            if "Emission Strength" in bsdf.inputs:
                bsdf.inputs["Emission Strength"].default_value = 0.0
        elif mat_name == "PBR_led_grow_emissive":
            # Glowing magenta-pink grow-LED tube (overridden live by WorldBuilder grow_led_material)
            bsdf.inputs["Base Color"].default_value = (0.95, 0.44, 0.98, 1.0)
            bsdf.inputs["Roughness"].default_value = 0.22
            bsdf.inputs["Metallic"].default_value = 0.0
            if "Emission Color" in bsdf.inputs:
                bsdf.inputs["Emission Color"].default_value = (0.96, 0.34, 1.0, 1.0)
            elif "Emission" in bsdf.inputs:
                bsdf.inputs["Emission"].default_value = (0.96, 0.34, 1.0, 1.0)
            if "Emission Strength" in bsdf.inputs:
                bsdf.inputs["Emission Strength"].default_value = float(emission_strength)
        else:
            bsdf.inputs["Base Color"].default_value = (0.17, 0.91, 1.0, 1.0)
            bsdf.inputs["Roughness"].default_value = 0.16
            bsdf.inputs["Metallic"].default_value = 0.05
            if "Emission Color" in bsdf.inputs:
                bsdf.inputs["Emission Color"].default_value = (0.24, 0.95, 1.0, 1.0)
            elif "Emission" in bsdf.inputs:
                bsdf.inputs["Emission"].default_value = (0.24, 0.95, 1.0, 1.0)
            if "Emission Strength" in bsdf.inputs:
                bsdf.inputs["Emission Strength"].default_value = float(emission_strength)
    return mat


def _is_cyan_dominant(r: float, g: float, b: float, min_gb: float = 0.35) -> bool:
    return b > min_gb and g > min_gb and ((b + g) - 2.0 * r) > 0.25


def _is_foliage_green(r: float, g: float, b: float) -> bool:
    return g > (r + 0.06) and g > (b + 0.06) and g > 0.18


def _is_grow_led_magenta(r: float, g: float, b: float) -> bool:
    return r > 0.30 and b > 0.30 and (r + b) > (2.0 * g + 0.20)


def extract_live_material_slots(obj: bpy.types.Object, asset_id: str) -> list[tuple[str, int]]:
    """Extract live-consequence material slots (visor, beacon, or hydro foliage+LED) BEFORE decimation.

    Returns list of (material_name, tagged_poly_count) pairs.
    """
    if asset_id in HYDRO_RACK_SLOT_SPECS:
        return _extract_hydro_rack_slots(obj, HYDRO_RACK_SLOT_SPECS[asset_id])
    em_name, em_cnt = extract_emissive_slot(obj, asset_id)
    if em_name:
        return [(em_name, em_cnt)]
    return []


def _extract_hydro_rack_slots(
    obj: bpy.types.Object,
    slot_specs: list[dict[str, Any]],
) -> list[tuple[str, int]]:
    """Separate PBR_led_grow_emissive and PBR_foliage_green on hydro_rack_4tier via UV Base Color sampling."""
    mesh = obj.data
    mesh.update()
    if len(mesh.vertices) == 0 or len(mesh.polygons) == 0:
        return []

    existing_by_name: dict[str, int] = {}
    for idx, mat in enumerate(mesh.materials):
        if mat is not None:
            existing_by_name[mat.name.strip()] = idx

    results: list[tuple[str, int]] = []
    pending_specs: list[dict[str, Any]] = []
    for spec in slot_specs:
        mname = str(spec["material_name"])
        if mname in existing_by_name:
            cnt = sum(1 for p in mesh.polygons if p.material_index == existing_by_name[mname])
            results.append((mname, cnt))
        else:
            pending_specs.append(spec)

    if not pending_specs:
        return results

    zs = [v.co.z for v in mesh.vertices]
    min_z = min(zs)
    max_z = max(zs)
    height = max(max_z - min_z, 1e-6)

    base_img = _find_base_color_image(mesh)
    uv_layer = mesh.uv_layers.active or (mesh.uv_layers[0] if len(mesh.uv_layers) > 0 else None)

    selected_by_name: dict[str, list[int]] = {str(s["material_name"]): [] for s in pending_specs}
    claimed: set[int] = set()

    if base_img is not None and uv_layer is not None and int(base_img.size[0]) > 0 and int(base_img.size[1]) > 0:
        w, h = int(base_img.size[0]), int(base_img.size[1])
        pix = np.empty(w * h * 4, dtype=np.float32)
        base_img.pixels.foreach_get(pix)
        pix_2d = pix.reshape((h, w, 4))
        uv_data = uv_layer.data

        # Order: LED bars checked BEFORE foliage so glowing pink LED tubes never get swallowed.
        for poly in mesh.polygons:
            loops = poly.loop_indices
            if not loops:
                continue
            zn = (poly.center.z - min_z) / height
            u_sum = 0.0
            v_sum = 0.0
            for li in loops:
                uv = uv_data[li].uv
                u_sum += float(uv.x)
                v_sum += float(uv.y)
            u = (u_sum / float(len(loops))) % 1.0
            v = (v_sum / float(len(loops))) % 1.0
            px = int(max(0, min(w - 1, round(u * (w - 1)))))
            py = int(max(0, min(h - 1, round(v * (h - 1)))))
            r, g, b, _a = pix_2d[py, px]
            rf, gf, bf = float(r), float(g), float(b)

            for spec in pending_specs:
                mname = str(spec["material_name"])
                kind = str(spec["kind"])
                if not (float(spec["z_min_frac"]) <= zn <= float(spec["z_max_frac"])):
                    continue
                matched = False
                if kind == "hydro_led":
                    matched = _is_grow_led_magenta(rf, gf, bf)
                elif kind == "hydro_foliage":
                    matched = _is_foliage_green(rf, gf, bf)
                if matched:
                    selected_by_name[mname].append(poly.index)
                    claimed.add(poly.index)
                    break

    # Pure geometric fallback if textureless or a slot had zero UV matches
    total_polys = len(mesh.polygons)
    for spec in pending_specs:
        mname = str(spec["material_name"])
        if selected_by_name[mname]:
            continue
        fb_lo = float(spec.get("fallback_z_min_frac", 0.30))
        fb_hi = float(spec.get("fallback_z_max_frac", 0.90))
        cands = [
            p for p in mesh.polygons
            if p.index not in claimed and fb_lo <= (p.center.z - min_z) / height <= fb_hi
        ]
        if not cands:
            cands = [p for p in mesh.polygons if p.index not in claimed]
        if cands:
            pick_n = max(4, min(24, len(cands) // 6))
            pick_n = min(pick_n, max(1, len(cands) - 2))
            for p in cands[:pick_n]:
                selected_by_name[mname].append(p.index)
                claimed.add(p.index)

    # Guard against tagging 100% of polygons so the base aluminum rack frame retains >= 2 polygons
    total_tagged = sum(len(v) for v in selected_by_name.values())
    if total_tagged >= max(1, total_polys - 2):
        excess = total_tagged - max(1, total_polys - 2)
        for spec in reversed(pending_specs):
            mname = str(spec["material_name"])
            if excess <= 0:
                break
            lst = selected_by_name[mname]
            trim = min(excess, max(0, len(lst) - 2))
            if trim > 0:
                del lst[-trim:]
                excess -= trim

    for spec in pending_specs:
        mname = str(spec["material_name"])
        indices = selected_by_name[mname]
        if not indices:
            continue
        mat = _create_emissive_material(mname, float(spec.get("emission_strength", 0.0)))
        mesh.materials.append(mat)
        slot_idx = len(mesh.materials) - 1
        for p_idx in indices:
            mesh.polygons[p_idx].material_index = slot_idx
        results.append((mname, len(indices)))

    mesh.update()
    return results


def extract_emissive_slot(obj: bpy.types.Object, asset_id: str) -> tuple[str | None, int]:
    """Extract cyan visor/beacon polygons into a dedicated emissive material slot BEFORE decimation.

    Assumes obj has already been normalized in Blender space (+Y front = Godot -Z, Z in [0, H]).
    Returns (emissive_material_name, tagged_poly_count).
    """
    spec = EMISSIVE_SLOT_SPECS.get(asset_id)
    if spec is None:
        return None, 0

    mesh = obj.data
    mesh.update()
    mat_name = str(spec["material_name"])

    # Preserve existing emissive material slot if the source asset already provides one.
    for existing_idx, existing_mat in enumerate(mesh.materials):
        if existing_mat is not None and existing_mat.name.strip() == mat_name:
            cnt = sum(1 for p in mesh.polygons if p.material_index == existing_idx)
            return mat_name, cnt

    if len(mesh.vertices) == 0 or len(mesh.polygons) == 0:
        return None, 0

    zs = [v.co.z for v in mesh.vertices]
    min_z = min(zs)
    max_z = max(zs)
    height = max(max_z - min_z, 1e-6)

    kind = str(spec["kind"])
    z_min_frac = float(spec["z_min_frac"])
    z_max_frac = float(spec["z_max_frac"])
    max_radial_frac = float(spec.get("max_radial_frac", 0.38))
    min_gb = float(spec.get("min_gb", 0.35))

    base_img = _find_base_color_image(mesh)
    uv_layer = mesh.uv_layers.active or (mesh.uv_layers[0] if len(mesh.uv_layers) > 0 else None)

    selected_indices: list[int] = []
    if base_img is not None and uv_layer is not None and int(base_img.size[0]) > 0 and int(base_img.size[1]) > 0:
        w, h = int(base_img.size[0]), int(base_img.size[1])
        pix = np.empty(w * h * 4, dtype=np.float32)
        base_img.pixels.foreach_get(pix)
        pix_2d = pix.reshape((h, w, 4))
        uv_data = uv_layer.data

        for poly in mesh.polygons:
            c = poly.center
            zn = (c.z - min_z) / height
            if not (z_min_frac <= zn <= z_max_frac):
                continue
            if kind == "visor":
                if c.y <= 0.0:
                    continue
            else:
                if math.hypot(c.x, c.y) > max_radial_frac * height:
                    continue

            loops = poly.loop_indices
            if not loops:
                continue
            u_sum = 0.0
            v_sum = 0.0
            for li in loops:
                uv = uv_data[li].uv
                u_sum += float(uv.x)
                v_sum += float(uv.y)
            u = (u_sum / float(len(loops))) % 1.0
            v = (v_sum / float(len(loops))) % 1.0
            px = int(max(0, min(w - 1, round(u * (w - 1)))))
            py = int(max(0, min(h - 1, round(v * (h - 1)))))
            r, g, b, _a = pix_2d[py, px]
            if _is_cyan_dominant(float(r), float(g), float(b), min_gb=min_gb):
                selected_indices.append(poly.index)

    # Pure geometric fallback if textureless (or no cyan pixels matched)
    if not selected_indices:
        if kind == "beacon":
            fb_z = float(spec.get("fallback_z_min_frac", 0.90))
            fb_r = float(spec.get("fallback_radial_frac", 0.22))
            for poly in mesh.polygons:
                c = poly.center
                zn = (c.z - min_z) / height
                if zn >= fb_z and math.hypot(c.x, c.y) <= fb_r * height:
                    selected_indices.append(poly.index)
            if not selected_indices:
                ranked = sorted(
                    mesh.polygons,
                    key=lambda p: (-(p.center.z - min_z) / height, math.hypot(p.center.x, p.center.y)),
                )
                selected_indices = [p.index for p in ranked[: max(4, min(16, len(ranked) // 20))]]
        else:
            band = [
                p for p in mesh.polygons
                if p.center.y > 0.0 and z_min_frac <= (p.center.z - min_z) / height <= z_max_frac
            ]
            if band:
                max_y = max(p.center.y for p in band)
                mid_z = min_z + 0.5 * (z_min_frac + z_max_frac) * height
                ranked = sorted(
                    band,
                    key=lambda p: (
                        (p.center.x * 0.7) ** 2
                        + (p.center.y - max_y) ** 2
                        + ((p.center.z - mid_z) * 1.4) ** 2
                    ),
                )
                selected_indices = [p.index for p in ranked[: max(4, min(24, len(ranked) // 6))]]

    # Guard against tagging the entire mesh on tiny synthetic inputs
    max_tag = max(1, len(mesh.polygons) - 2)
    if len(selected_indices) > max_tag:
        selected_indices = selected_indices[:max_tag]

    if not selected_indices:
        return None, 0

    em_mat = _create_emissive_material(mat_name, float(spec["emission_strength"]))
    mesh.materials.append(em_mat)
    slot_idx = len(mesh.materials) - 1
    for p_idx in selected_indices:
        mesh.polygons[p_idx].material_index = slot_idx
    mesh.update()
    return mat_name, len(selected_indices)


def ensure_emissive_slot_present(
    obj: bpy.types.Object,
    asset_id: str,
    expected_mat_name: str | list[str] | None,
) -> int:
    """Safeguard: guarantee >= 1 polygon uses every required live material slot on every LOD."""
    if not expected_mat_name:
        return 0
    required_names = [expected_mat_name] if isinstance(expected_mat_name, str) else [str(m) for m in expected_mat_name if m]
    if not required_names:
        return 0

    mesh = obj.data
    slot_idx_by_name: dict[str, int] = {}
    for idx, mat in enumerate(mesh.materials):
        if mat is not None:
            mname = mat.name.strip()
            if mname in required_names:
                slot_idx_by_name[mname] = idx

    protected_indices = set(slot_idx_by_name.values())
    total_restored = 0

    zs = [v.co.z for v in mesh.vertices]
    min_z = min(zs) if zs else 0.0
    max_z = max(zs) if zs else 1.0
    height = max(max_z - min_z, 1e-6)

    for req_name in required_names:
        em_idx = slot_idx_by_name.get(req_name)
        if em_idx is None:
            continue
        cur_count = sum(1 for p in mesh.polygons if p.material_index == em_idx)
        if cur_count > 0 or len(mesh.polygons) < 2:
            total_restored += cur_count
            continue

        # Prefer reassigning from unprotected base-mesh polygons first so we never steal another live slot
        free_polys = [p for p in mesh.polygons if p.material_index not in protected_indices]
        if not free_polys:
            free_polys = list(mesh.polygons)

        if req_name in ("PBR_led_grow_emissive", "PBR_foliage_green"):
            z_lo, z_hi = (0.86, 0.99) if req_name == "PBR_led_grow_emissive" else (0.30, 0.85)
            cands = [p for p in free_polys if z_lo <= (p.center.z - min_z) / height <= z_hi]
            if not cands:
                cands = free_polys
            mid_z = min_z + 0.5 * (z_lo + z_hi) * height
            ranked = sorted(cands, key=lambda p: abs(p.center.z - mid_z))
            pick_n = min(max(2, min(8, len(ranked))), max(1, len(free_polys) - 1))
        else:
            spec = EMISSIVE_SLOT_SPECS.get(asset_id, {})
            kind = str(spec.get("kind", "beacon" if "beacon" in req_name else "visor"))
            z_min_frac = float(spec.get("z_min_frac", 0.85))
            z_max_frac = float(spec.get("z_max_frac", 0.98))
            max_radial_frac = float(spec.get("max_radial_frac", 0.38))

            if kind == "beacon":
                cands = [
                    p for p in free_polys
                    if (p.center.z - min_z) / height >= z_min_frac and math.hypot(p.center.x, p.center.y) <= max_radial_frac * height
                ]
                if not cands:
                    cands = free_polys
                ranked = sorted(
                    cands,
                    key=lambda p: (-(p.center.z - min_z) / height, math.hypot(p.center.x, p.center.y)),
                )
                pick_n = min(max(4, min(10, len(ranked))), max(1, len(mesh.polygons) - 2))
            else:
                cands = [
                    p for p in free_polys
                    if p.center.y > 0.0 and z_min_frac <= (p.center.z - min_z) / height <= z_max_frac
                ]
                if not cands:
                    cands = [p for p in free_polys if p.center.y > 0.0] or free_polys
                max_y = max(p.center.y for p in cands)
                mid_z = min_z + 0.5 * (z_min_frac + z_max_frac) * height
                ranked = sorted(
                    cands,
                    key=lambda p: (
                        (p.center.x * 0.7) ** 2
                        + (p.center.y - max_y) ** 2
                        + ((p.center.z - mid_z) * 1.4) ** 2
                    ),
                )
                pick_n = min(max(2, min(6, len(ranked))), max(1, len(mesh.polygons) - 2))

        for p in ranked[:pick_n]:
            p.material_index = em_idx
        total_restored += pick_n

    mesh.update()
    return total_restored


def _refresh_protect_vertex_group(
    obj: bpy.types.Object,
    asset_id: str,
    expected_emissive_material: str | list[str] | None,
    target_max: int,
) -> str | None:
    """Populate a temporary 'IngestProtect' vertex group for crisp visor bars, grow LEDs & pine trunks across LODs."""
    group_name = "IngestProtect"
    existing = obj.vertex_groups.get(group_name)
    if existing is not None:
        obj.vertex_groups.remove(existing)

    mesh = obj.data
    if len(mesh.vertices) == 0 or len(mesh.polygons) == 0:
        return None

    protected_verts: set[int] = set()
    req_set = (
        {expected_emissive_material}
        if isinstance(expected_emissive_material, str)
        else (set(expected_emissive_material) if isinstance(expected_emissive_material, list) else set())
    )

    # 1) Protect compact emissive visor / grow-LED bar vertices on high-detail LODs so thin strips stay sharp
    # without starving body triangles on medium/far LODs (which still use delimit={'MATERIAL'}).
    for compact_em_name, min_target in (
        ("PBR_robot_visor_emissive", 800),
        ("PBR_led_grow_emissive", 2000),
    ):
        if compact_em_name in req_set and target_max >= min_target:
            em_idx: int | None = None
            for idx, mat in enumerate(mesh.materials):
                if mat is not None and mat.name.strip() == compact_em_name:
                    em_idx = idx
                    break
            if em_idx is not None:
                em_verts: set[int] = set()
                for poly in mesh.polygons:
                    if poly.material_index == em_idx:
                        for vi in poly.vertices:
                            em_verts.add(int(vi))
                if em_verts and len(em_verts) <= max(16, target_max // 4):
                    protected_verts.update(em_verts)

    # 2) Protect slim pine trunk on LOD1/LOD2 (after LOD0 has already simplified the trunk to ~60 tris).
    if asset_id == "florida_pine_tree" and len(mesh.polygons) <= 5000:
        zs = [v.co.z for v in mesh.vertices]
        min_z = min(zs)
        height = max(max(zs) - min_z, 1e-6)
        trunk_z_limit = min_z + 0.44 * height
        trunk_verts = {v.index for v in mesh.vertices if v.co.z <= trunk_z_limit}
        if trunk_verts and len(trunk_verts) <= max(24, target_max // 3):
            protected_verts.update(trunk_verts)

    if not protected_verts:
        return None

    vg = obj.vertex_groups.new(name=group_name)
    vg.add(sorted(protected_verts), 1.0, "REPLACE")
    return group_name


def _apply_decimate_pass(
    obj: bpy.types.Object,
    ratio: float,
    min_faces: int = 4,
    preserve_material_seam: bool = True,
    protect_group: str | None = None,
) -> bool:
    """Apply a single COLLAPSE decimation pass, rolling back cleanly if it empties the mesh."""
    backup = obj.data.copy()
    mod = obj.modifiers.new(name="IngestDecimate", type="DECIMATE")
    mod.decimate_type = "COLLAPSE"
    mod.ratio = max(0.01, min(0.99, float(ratio)))
    mod.use_collapse_triangulate = True
    if preserve_material_seam and len(obj.data.materials) > 1:
        mod.delimit = {"MATERIAL"}
    if protect_group and obj.vertex_groups.get(protect_group) is not None:
        mod.vertex_group = protect_group
        mod.invert_vertex_group = True
        mod.vertex_group_factor = 1.0

    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.modifier_apply(modifier=mod.name)

    bm = bmesh.new()
    bm.from_mesh(obj.data)
    loose_verts = [v for v in bm.verts if len(v.link_faces) == 0]
    if loose_verts:
        bmesh.ops.delete(bm, geom=loose_verts, context="VERTS")
    bmesh.ops.triangulate(bm, faces=list(bm.faces))
    face_count = len(bm.faces)
    bm.to_mesh(obj.data)
    bm.free()
    obj.data.validate(verbose=False, clean_customdata=False)

    if face_count < max(2, min_faces):
        bad_mesh = obj.data
        obj.data = backup
        bpy.data.meshes.remove(bad_mesh, do_unlink=True)
        return False

    bpy.data.meshes.remove(backup, do_unlink=True)
    return True


def _weld_vertices_for_decimation(
    obj: bpy.types.Object,
    rel_dist: float,
    protect_group: str | None = None,
) -> None:
    protected_indices: set[int] = set()
    if protect_group and obj.vertex_groups.get(protect_group) is not None:
        vg_idx = obj.vertex_groups[protect_group].index
        for v in obj.data.vertices:
            for g in v.groups:
                if g.group == vg_idx and g.weight > 0.5:
                    protected_indices.add(v.index)
                    break

    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bm.verts.index_update()
    if len(bm.verts) > 0:
        min_v = Vector((min(v.co.x for v in bm.verts), min(v.co.y for v in bm.verts), min(v.co.z for v in bm.verts)))
        max_v = Vector((max(v.co.x for v in bm.verts), max(v.co.y for v in bm.verts), max(v.co.z for v in bm.verts)))
        span = max((max_v - min_v).x, (max_v - min_v).y, (max_v - min_v).z, 0.01)
        weld_verts = [v for v in bm.verts if v.index not in protected_indices] if protected_indices else list(bm.verts)
        if weld_verts:
            bmesh.ops.remove_doubles(bm, verts=weld_verts, dist=span * rel_dist)
        bmesh.ops.dissolve_degenerate(bm, dist=1e-6, edges=list(bm.edges))
        loose_verts = [v for v in bm.verts if len(v.link_faces) == 0]
        if loose_verts:
            bmesh.ops.delete(bm, geom=loose_verts, context="VERTS")
        bmesh.ops.triangulate(bm, faces=list(bm.faces))
    bm.to_mesh(obj.data)
    bm.free()
    obj.data.validate(verbose=False, clean_customdata=False)


def _prune_tiny_components_if_needed(
    obj: bpy.types.Object,
    target_max: int,
    protected_mat_indices: set[int] | None = None,
) -> bool:
    """When many disconnected micro-islands hit COLLAPSE's topological floor, prune smallest-area islands."""
    mesh = obj.data
    if len(mesh.polygons) <= target_max:
        return False

    bm = bmesh.new()
    bm.from_mesh(mesh)
    bm.faces.ensure_lookup_table()
    bm.faces.index_update()
    if len(bm.faces) <= target_max:
        bm.free()
        return False

    protected = protected_mat_indices or set()
    visited: set[int] = set()
    components: list[tuple[float, bool, list[bmesh.types.BMFace]]] = []
    min_z_all = min(v.co.z for v in bm.verts)
    max_z_all = max(v.co.z for v in bm.verts)

    for face in bm.faces:
        if face.index in visited:
            continue
        stack = [face]
        visited.add(face.index)
        comp_faces: list[bmesh.types.BMFace] = []
        area = 0.0
        has_protected = False
        c_min_z = float("inf")
        c_max_z = float("-inf")
        while stack:
            cur = stack.pop()
            comp_faces.append(cur)
            area += cur.calc_area()
            if cur.material_index in protected:
                has_protected = True
            for v in cur.verts:
                if v.co.z < c_min_z:
                    c_min_z = v.co.z
                if v.co.z > c_max_z:
                    c_max_z = v.co.z
            for e in cur.edges:
                for lf in e.link_faces:
                    if lf.index not in visited:
                        visited.add(lf.index)
                        stack.append(lf)
        # Preserve extreme vertical anchor components so bounding height never collapses.
        if c_min_z <= min_z_all + 1e-4 or c_max_z >= max_z_all - 1e-4:
            has_protected = True
        components.append((area, has_protected, comp_faces))

    if len(components) <= 1:
        bm.free()
        return False

    # Sort smallest-area unprotected islands first.
    components.sort(key=lambda item: (item[1], item[0]))
    cur_count = len(bm.faces)
    to_delete: list[bmesh.types.BMFace] = []
    for _area, is_prot, comp_faces in components:
        if cur_count <= target_max:
            break
        if is_prot:
            continue
        if cur_count - len(comp_faces) < max(4, target_max // 4):
            continue
        to_delete.extend(comp_faces)
        cur_count -= len(comp_faces)

    if not to_delete:
        bm.free()
        return False

    bmesh.ops.delete(bm, geom=to_delete, context="FACES")
    loose_verts = [v for v in bm.verts if len(v.link_faces) == 0]
    if loose_verts:
        bmesh.ops.delete(bm, geom=loose_verts, context="VERTS")
    bmesh.ops.triangulate(bm, faces=list(bm.faces))
    bm.to_mesh(mesh)
    bm.free()
    mesh.validate(verbose=False, clean_customdata=False)
    return True


def build_decimated_lod(
    src_obj: bpy.types.Object,
    target_max: int,
    lod_name: str,
    protected_mat_indices: set[int] | None = None,
    asset_id: str = "",
    expected_emissive_material: str | list[str] | None = None,
) -> bpy.types.Object:
    """Duplicate src_obj and iteratively decimate until 0 < tris <= target_max without ever collapsing to 0."""
    mesh_copy = src_obj.data.copy()
    mesh_copy.name = lod_name
    obj = bpy.data.objects.new(lod_name, mesh_copy)
    bpy.context.collection.objects.link(obj)
    obj.location = (0.0, 0.0, 0.0)
    obj.rotation_euler = (0.0, 0.0, 0.0)
    obj.scale = (1.0, 1.0, 1.0)

    cur_tris = len(obj.data.polygons)
    min_faces = 2 if target_max < 8 else 4
    if cur_tris <= target_max or cur_tris <= min_faces:
        return obj

    stall_count = 0
    for attempt in range(14):
        cur_tris = len(obj.data.polygons)
        if cur_tris <= target_max:
            break
        protect_group = (
            _refresh_protect_vertex_group(obj, asset_id, expected_emissive_material, target_max)
            if attempt < 5
            else None
        )
        safety = 0.98 if attempt == 0 else 0.92
        ratio = max(0.015, min(0.96, (float(target_max) * safety) / float(cur_tris)))
        prev_tris = cur_tris
        preserve_seam = attempt < 5
        ok = _apply_decimate_pass(
            obj,
            ratio,
            min_faces=min_faces,
            preserve_material_seam=preserve_seam,
            protect_group=protect_group,
        )
        if not ok:
            gentler = 0.5 * (ratio + 1.0)
            _apply_decimate_pass(
                obj,
                gentler,
                min_faces=min_faces,
                preserve_material_seam=preserve_seam,
                protect_group=protect_group,
            )
        new_tris = len(obj.data.polygons)
        if new_tris > target_max and (new_tris >= prev_tris or attempt >= 7):
            stall_count += 1
            # Progressive weld merges high-genus foliage/lattice loops cleanly while sparing protected trunk/visor verts.
            rel_dist = min(0.06, 0.004 * (1.45 ** (stall_count - 1)))
            protect_group = (
                _refresh_protect_vertex_group(obj, asset_id, expected_emissive_material, target_max)
                if attempt < 5
                else None
            )
            _weld_vertices_for_decimation(obj, rel_dist=rel_dist, protect_group=protect_group)

    # Fallback for high-island-count meshes (e.g., dense foliage clusters) where COLLAPSE hits component floor.
    if len(obj.data.polygons) > target_max:
        if _prune_tiny_components_if_needed(obj, target_max, protected_mat_indices=protected_mat_indices):
            if len(obj.data.polygons) > target_max:
                ratio = max(0.05, min(0.96, (float(target_max) * 0.96) / float(len(obj.data.polygons))))
                _apply_decimate_pass(obj, ratio, min_faces=min_faces, preserve_material_seam=False)

    obj.vertex_groups.clear()
    obj.data.name = lod_name
    return obj


def _clone_material_subset(
    src_obj: bpy.types.Object,
    keep_mat_indices: set[int],
    invert: bool,
    name: str,
) -> bpy.types.Object:
    """Clone src_obj keeping only faces whose material_index is (or is not) in keep_mat_indices."""
    me = src_obj.data.copy()
    me.name = name
    bm = bmesh.new()
    bm.from_mesh(me)
    del_faces = [
        f for f in bm.faces
        if (f.material_index in keep_mat_indices) == invert
    ]
    if del_faces:
        bmesh.ops.delete(bm, geom=del_faces, context="FACES")
    loose = [v for v in bm.verts if len(v.link_faces) == 0]
    if loose:
        bmesh.ops.delete(bm, geom=loose, context="VERTS")
    bmesh.ops.triangulate(bm, faces=list(bm.faces))
    bm.to_mesh(me)
    bm.free()
    me.validate(verbose=False, clean_customdata=False)
    o = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(o)
    o.location = (0.0, 0.0, 0.0)
    o.rotation_euler = (0.0, 0.0, 0.0)
    o.scale = (1.0, 1.0, 1.0)
    return o


def _join_objects_list(objs: list[bpy.types.Object], out_name: str) -> bpy.types.Object:
    """Join a non-empty list of objects cleanly into a single mesh object named out_name."""
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    if len(objs) > 1:
        bpy.ops.object.join()
    joined = bpy.context.view_layer.objects.active
    joined.name = out_name
    joined.data.name = out_name
    for me in list(bpy.data.meshes):
        if me.users == 0:
            bpy.data.meshes.remove(me, do_unlink=True)
    return joined


def _decimate_hydro_frame(
    src_obj: bpy.types.Object,
    planar_deg: float,
    target_max: int,
    name: str,
) -> bpy.types.Object:
    """Simplify hydro_rack_4tier structural frame + reservoir with gentle planar dissolve before collapse."""
    me = src_obj.data.copy()
    me.name = name
    o = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(o)
    o.location = (0.0, 0.0, 0.0)
    o.rotation_euler = (0.0, 0.0, 0.0)
    o.scale = (1.0, 1.0, 1.0)
    if planar_deg > 0.0 and len(o.data.polygons) > target_max:
        mod = o.modifiers.new(name="HydroPlanar", type="DECIMATE")
        mod.decimate_type = "DISSOLVE"
        mod.angle_limit = math.radians(planar_deg)
        mod.delimit = {"UV"}
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.modifier_apply(modifier=mod.name)
        bm = bmesh.new()
        bm.from_mesh(o.data)
        bmesh.ops.triangulate(bm, faces=list(bm.faces))
        bm.to_mesh(o.data)
        bm.free()
        o.data.validate(verbose=False, clean_customdata=False)
    for _ in range(6):
        cur = len(o.data.polygons)
        if cur <= target_max:
            break
        ratio = max(0.02, min(0.96, (float(target_max) * 0.98) / float(cur)))
        _apply_decimate_pass(o, ratio, min_faces=4, preserve_material_seam=False, protect_group=None)
    if len(o.data.polygons) > target_max:
        fb = build_decimated_lod(o, target_max, f"{name}_fb")
        old_me = o.data
        bpy.data.objects.remove(o, do_unlink=True)
        if old_me is not None and old_me.users == 0:
            bpy.data.meshes.remove(old_me, do_unlink=True)
        o = fb
        o.name = name
        o.data.name = name
    return o


def _build_lush_hydro_foliage_lod(
    src_obj: bpy.types.Object,
    fol_slot_idx: int,
    voxel_size: float,
    solidify_m: float,
    target_max: int,
    name: str,
) -> bpy.types.Object:
    """Solidify + voxel-remesh + decimate hydro_rack_4tier foliage into plump, clean canopy rows."""
    me = src_obj.data.copy()
    me.name = name
    o = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(o)
    o.location = (0.0, 0.0, 0.0)
    o.rotation_euler = (0.0, 0.0, 0.0)
    o.scale = (1.0, 1.0, 1.0)
    if len(o.data.polygons) > max(target_max, 120):
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        sol = o.modifiers.new(name="HydroSolidify", type="SOLIDIFY")
        sol.thickness = float(solidify_m)
        sol.offset = 0.0
        bpy.ops.object.modifier_apply(modifier=sol.name)
        rm = o.modifiers.new(name="HydroVoxel", type="REMESH")
        rm.mode = "VOXEL"
        rm.voxel_size = float(voxel_size)
        bpy.ops.object.modifier_apply(modifier=rm.name)
        bm = bmesh.new()
        bm.from_mesh(o.data)
        bmesh.ops.triangulate(bm, faces=list(bm.faces))
        bm.to_mesh(o.data)
        bm.free()
        o.data.validate(verbose=False, clean_customdata=False)
    for p in o.data.polygons:
        p.material_index = fol_slot_idx
    if len(o.data.polygons) > target_max:
        fb = build_decimated_lod(o, target_max, f"{name}_dec")
        old_me = o.data
        bpy.data.objects.remove(o, do_unlink=True)
        if old_me is not None and old_me.users == 0:
            bpy.data.meshes.remove(old_me, do_unlink=True)
        o = fb
        o.name = name
        o.data.name = name
    for p in o.data.polygons:
        p.material_index = fol_slot_idx
    return o


def generate_three_lods(
    base_obj: bpy.types.Object,
    lod0_max: int,
    lod1_max: int,
    lod2_max: int,
    asset_id: str = "",
    expected_emissive_material: str | list[str] | None = None,
    keep_base: bool = False,
) -> list[bpy.types.Object]:
    """Produce strict monotonic LOD0_High > LOD1_Medium > LOD2_Low > 0 meshes within tri budgets."""
    protected_mats: set[int] = set()
    req_mat_names = (
        {expected_emissive_material}
        if isinstance(expected_emissive_material, str)
        else (set(expected_emissive_material) if isinstance(expected_emissive_material, list) else set())
    )
    led_slot_idx: int | None = None
    fol_slot_idx: int | None = None
    if req_mat_names:
        for idx, mat in enumerate(base_obj.data.materials):
            if mat is not None:
                mname = mat.name.strip()
                if mname in req_mat_names:
                    protected_mats.add(idx)
                if mname == "PBR_led_grow_emissive":
                    led_slot_idx = idx
                elif mname == "PBR_foliage_green":
                    fol_slot_idx = idx

    # For hydro_rack_4tier, semantically split structural frame, leafy foliage canopies, and
    # thin grow-LED bars before decimation so all 4 tiers stay crisp and reservoir never collapses.
    use_hydro_3way = False
    if led_slot_idx is not None and fol_slot_idx is not None:
        led_poly_cnt = sum(1 for p in base_obj.data.polygons if p.material_index == led_slot_idx)
        fol_poly_cnt = sum(1 for p in base_obj.data.polygons if p.material_index == fol_slot_idx)
        frame_poly_cnt = len(base_obj.data.polygons) - led_poly_cnt - fol_poly_cnt
        if led_poly_cnt >= 12 and fol_poly_cnt >= 24 and frame_poly_cnt >= 24 and lod2_max >= 64:
            use_hydro_3way = True

    if use_hydro_3way and led_slot_idx is not None and fol_slot_idx is not None:
        frame_base = _clone_material_subset(base_obj, {led_slot_idx, fol_slot_idx}, invert=True, name="HydroFrameBase")
        fol_base = _clone_material_subset(base_obj, {fol_slot_idx}, invert=False, name="HydroFolBase")
        led_base = _clone_material_subset(base_obj, {led_slot_idx}, invert=False, name="HydroLedBase")

        # Proportional 3-part triangle budgets per LOD:
        # LOD0: ~48% frame, ~46% foliage, ~6% LEDs
        # LOD1: ~68% frame (keeps 4-tier rack + reservoir rock-solid!), ~26% lush foliage, ~6% LEDs
        # LOD2: ~63% frame, ~29% foliage, ~8% LEDs
        e0_cap = max(12, min(185, int(lod0_max * 0.06)))
        e1_cap = max(8, min(e0_cap - 1, min(98, int(lod1_max * 0.065))))
        e2_cap = max(4, min(e1_cap - 1, min(48, int(lod2_max * 0.08))))

        f0_cap = max(24, int((lod0_max - e0_cap) * 0.51))
        g0_cap = max(24, lod0_max - e0_cap - f0_cap)

        f1_cap = max(16, min(f0_cap - 1, int((lod1_max - e1_cap) * 0.72)))
        g1_cap = max(16, min(g0_cap - 1, lod1_max - e1_cap - f1_cap))

        f2_cap = max(12, min(f1_cap - 1, int((lod2_max - e2_cap) * 0.68)))
        g2_cap = max(8, min(g1_cap - 1, lod2_max - e2_cap - f2_cap))

        f0 = _decimate_hydro_frame(frame_base, 8.0, f0_cap, "HydroF0")
        f1 = _decimate_hydro_frame(frame_base, 14.0, f1_cap, "HydroF1")
        f2 = _decimate_hydro_frame(frame_base, 22.0, f2_cap, "HydroF2")

        g0 = _build_lush_hydro_foliage_lod(fol_base, fol_slot_idx, 0.026, 0.028, g0_cap, "HydroG0")
        g1 = _build_lush_hydro_foliage_lod(fol_base, fol_slot_idx, 0.042, 0.036, g1_cap, "HydroG1")
        g2 = _build_lush_hydro_foliage_lod(fol_base, fol_slot_idx, 0.066, 0.048, g2_cap, "HydroG2")

        e0 = build_decimated_lod(led_base, e0_cap, "HydroE0", asset_id=asset_id)
        e1 = build_decimated_lod(e0, min(e1_cap, max(4, len(e0.data.polygons) - 1)), "HydroE1", asset_id=asset_id)
        e2 = build_decimated_lod(e1, min(e2_cap, max(2, len(e1.data.polygons) - 1)), "HydroE2", asset_id=asset_id)

        for tmp_o in (frame_base, fol_base, led_base):
            tmp_m = tmp_o.data
            bpy.data.objects.remove(tmp_o, do_unlink=True)
            if tmp_m is not None and tmp_m.users == 0:
                bpy.data.meshes.remove(tmp_m, do_unlink=True)

        lod0 = _join_objects_list([f0, g0, e0], "LOD0_High")
        lod1 = _join_objects_list([f1, g1, e1], "LOD1_Medium")
        lod2 = _join_objects_list([f2, g2, e2], "LOD2_Low")

        t0, t1, t2 = len(lod0.data.polygons), len(lod1.data.polygons), len(lod2.data.polygons)
        if not (0 < t2 < t1 < t0 and t0 <= lod0_max and t1 <= lod1_max and t2 <= lod2_max):
            raise ValueError(
                f"Hydro 3-way LOD decimation failed monotonicity/budget: "
                f"lod0={t0} (<={lod0_max}), lod1={t1} (<={lod1_max}), lod2={t2} (<={lod2_max})."
            )
    else:
        lod0 = build_decimated_lod(
            base_obj,
            lod0_max,
            "LOD0_High",
            protected_mat_indices=protected_mats,
            asset_id=asset_id,
            expected_emissive_material=expected_emissive_material,
        )
        t0 = len(lod0.data.polygons)
        if t0 < 6:
            raise ValueError(
                f"Input mesh has too few triangles after LOD0 normalization ({t0} tris; need >= 6) "
                "to form 3 strictly decreasing LOD meshes (LOD0 > LOD1 > LOD2 > 0)."
            )

        lod1_cap = min(lod1_max, t0 - 1)
        if t0 <= lod1_max:
            lod1_cap = min(lod1_cap, max(4, int(t0 * 0.65)))
        lod1 = build_decimated_lod(
            lod0,
            lod1_cap,
            "LOD1_Medium",
            protected_mat_indices=protected_mats,
            asset_id=asset_id,
            expected_emissive_material=expected_emissive_material,
        )
        t1 = len(lod1.data.polygons)
        if not (0 < t1 < t0 and t1 <= lod1_max):
            raise ValueError(
                f"Could not decimate LOD1_Medium strictly below LOD0_High "
                f"(lod0={t0}, lod1={t1}, lod1_max={lod1_max})."
            )

        lod2_cap = min(lod2_max, t1 - 1)
        if t1 <= lod2_max:
            lod2_cap = min(lod2_cap, max(2, int(t1 * 0.55)))
        lod2 = build_decimated_lod(
            lod1,
            lod2_cap,
            "LOD2_Low",
            protected_mat_indices=protected_mats,
            asset_id=asset_id,
            expected_emissive_material=expected_emissive_material,
        )
        t2 = len(lod2.data.polygons)
        if not (0 < t2 < t1 and t2 <= lod2_max):
            raise ValueError(
                f"Could not decimate LOD2_Low strictly below LOD1_Medium "
                f"(lod1={t1}, lod2={t2}, lod2_max={lod2_max})."
            )

    lods = [lod0, lod1, lod2]
    # Remove any loose vertices, re-ground each LOD strictly on face-referenced verts,
    # clear custom split normals, and enable compact smooth shading.
    for obj in lods:
        bm = bmesh.new()
        bm.from_mesh(obj.data)
        loose_verts = [v for v in bm.verts if len(v.link_faces) == 0]
        if loose_verts:
            bmesh.ops.delete(bm, geom=loose_verts, context="VERTS")
        if len(bm.verts) > 0:
            min_v = Vector((min(v.co.x for v in bm.verts), min(v.co.y for v in bm.verts), min(v.co.z for v in bm.verts)))
            max_v = Vector((max(v.co.x for v in bm.verts), max(v.co.y for v in bm.verts), max(v.co.z for v in bm.verts)))
            shift = Vector((-(min_v.x + max_v.x) * 0.5, -(min_v.y + max_v.y) * 0.5, -min_v.z))
            if shift.length > 1e-6:
                bmesh.ops.transform(bm, matrix=Matrix.Translation(shift), verts=bm.verts)
        bmesh.ops.triangulate(bm, faces=list(bm.faces))
        bm.to_mesh(obj.data)
        bm.free()
        obj.data.validate(verbose=False, clean_customdata=False)
        clear_custom_split_normals(obj)
        poly_count = len(obj.data.polygons)
        if poly_count > 0:
            obj.data.polygons.foreach_set("use_smooth", [True] * poly_count)
        obj.data.update()
        ensure_emissive_slot_present(obj, asset_id, expected_emissive_material)

    if not keep_base:
        # Remove intermediate base mesh object.
        base_mesh = base_obj.data
        bpy.data.objects.remove(base_obj, do_unlink=True)
        if base_mesh is not None and base_mesh.users == 0:
            bpy.data.meshes.remove(base_mesh, do_unlink=True)

    return lods


def bake_vertex_ao(obj: bpy.types.Object) -> None:
    """Bake deterministic 16-ray Fibonacci hemisphere BVHTree + floor-contact AO into glTF COLOR_0."""
    mesh = obj.data
    mesh.validate(verbose=False, clean_customdata=False)
    bm = bmesh.new()
    bm.from_mesh(mesh)
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()
    bm.normal_update()

    if len(bm.verts) == 0 or len(bm.faces) == 0:
        bm.free()
        return

    min_v = Vector((min(v.co.x for v in bm.verts), min(v.co.y for v in bm.verts), min(v.co.z for v in bm.verts)))
    max_v = Vector((max(v.co.x for v in bm.verts), max(v.co.y for v in bm.verts), max(v.co.z for v in bm.verts)))
    dims = max_v - min_v
    max_dim = max(dims.x, dims.y, dims.z, 0.02)
    height = max(dims.z, 0.01)

    bvh = BVHTree.FromBMesh(bm)
    ray_dist = min(0.50, max_dim * 0.42)
    eps = max(0.0004, max_dim * 0.0025)

    vert_sum = [0.0] * len(bm.verts)
    vert_cnt = [0] * len(bm.verts)
    z_axis = Vector((0.0, 0.0, 1.0))
    x_axis = Vector((1.0, 0.0, 0.0))

    for face in bm.faces:
        n = face.normal.normalized()
        if n.length_squared < 1e-8:
            n = z_axis
        ref = x_axis if abs(n.dot(z_axis)) > 0.92 else z_axis
        tangent = ref.cross(n).normalized()
        bitangent = n.cross(tangent).normalized()
        f_center = face.calc_center_median()

        world_dirs = [
            (tangent * d.x + bitangent * d.y + n * d.z).normalized()
            for d in HEMISPHERE_DIRS
        ]

        for loop in face.loops:
            v = loop.vert
            vco = v.co
            inward = f_center - vco
            in_len = inward.length
            nudge = inward * (min(eps * 0.8, in_len * 0.15) / in_len) if in_len > 1e-6 else Vector((0.0, 0.0, 0.0))
            origin = vco + n * eps + nudge

            hits = 0
            for rdir in world_dirs:
                loc, _norm, _idx, _dist = bvh.ray_cast(origin, rdir, ray_dist)
                if loc is not None:
                    hits += 1

            ray_open = 1.0 - (hits / float(len(world_dirs)))
            z_norm = max(0.0, min(1.0, (vco.z - min_v.z) / max(0.01, height * 0.25)))
            ao = 0.56 + 0.44 * (0.72 * ray_open + 0.28 * z_norm)
            ao = max(0.55, min(1.0, ao))
            vert_sum[v.index] += ao
            vert_cnt[v.index] += 1

    bm.free()

    while len(mesh.color_attributes) > 0:
        mesh.color_attributes.remove(mesh.color_attributes[0])
    col_attr = mesh.color_attributes.new(name="Col", type="BYTE_COLOR", domain="POINT")
    mesh.color_attributes.active_color = col_attr
    mesh.color_attributes.render_color_index = 0
    for i in range(len(mesh.vertices)):
        ao = (vert_sum[i] / vert_cnt[i]) if vert_cnt[i] > 0 else 0.85
        col_attr.data[i].color = (ao, ao, ao, 1.0)


def _walk_node_tree_for_images(
    node_tree: bpy.types.NodeTree,
    visited_trees: set[int],
    seen_names: set[str],
    used_imgs: list[bpy.types.Image],
) -> None:
    tree_id = node_tree.as_pointer()
    if tree_id in visited_trees:
        return
    visited_trees.add(tree_id)
    for node in node_tree.nodes:
        if node.type == "TEX_IMAGE" and node.image is not None:
            img = node.image
            if img.name not in seen_names:
                seen_names.add(img.name)
                used_imgs.append(img)
        elif node.type == "GROUP" and getattr(node, "node_tree", None) is not None:
            _walk_node_tree_for_images(node.node_tree, visited_trees, seen_names, used_imgs)


def collect_used_images(lods: list[bpy.types.Object]) -> list[bpy.types.Image]:
    """Return all bpy.types.Image datablocks referenced by materials (including nested ShaderNodeGroups)."""
    used_mats: set[bpy.types.Material] = set()
    for obj in lods:
        for mat in obj.data.materials:
            if mat is not None:
                used_mats.add(mat)

    used_imgs: list[bpy.types.Image] = []
    seen: set[str] = set()
    visited_trees: set[int] = set()
    for mat in used_mats:
        if not mat.use_nodes or mat.node_tree is None:
            continue
        _walk_node_tree_for_images(mat.node_tree, visited_trees, seen, used_imgs)

    # Purge unused images so they cannot bloat the GLB export.
    for img in list(bpy.data.images):
        if img.name not in seen and img.users == 0:
            bpy.data.images.remove(img, do_unlink=True)
    return used_imgs


def snapshot_images(
    images: list[bpy.types.Image],
    max_tex_size: int,
) -> dict[str, tuple[int, int, np.ndarray]]:
    """Downscale any oversized (> max_tex_size) image upfront, then snapshot float32 pixels via NumPy."""
    snaps: dict[str, tuple[int, int, np.ndarray]] = {}
    for img in images:
        w, h = int(img.size[0]), int(img.size[1])
        if w <= 0 or h <= 0:
            continue
        # Downscale 4K/2K inputs BEFORE reading pixels to avoid multi-GB RAM spikes.
        if max(w, h) > max_tex_size:
            ratio = float(max_tex_size) / float(max(w, h))
            nw = max(2, int(round(w * ratio)))
            nh = max(2, int(round(h * ratio)))
            img.scale(nw, nh)
            w, h = int(img.size[0]), int(img.size[1])
        buf = np.empty(w * h * 4, dtype=np.float32)
        img.pixels.foreach_get(buf)
        snaps[img.name] = (w, h, buf)
    return snaps


def resize_images_to_cap(
    images: list[bpy.types.Image],
    snaps: dict[str, tuple[int, int, np.ndarray]],
    max_dim: int,
    force_repack: bool = True,
) -> None:
    """Scale images from their compact NumPy snapshot and force repack so JPEG quality retries take effect."""
    for img in images:
        if img.name not in snaps:
            w, h = int(img.size[0]), int(img.size[1])
            if max(w, h) > max_dim and w > 0 and h > 0:
                ratio = float(max_dim) / float(max(w, h))
                nw = max(2, int(round(w * ratio)))
                nh = max(2, int(round(h * ratio)))
                img.scale(nw, nh)
                img.pack()
            elif force_repack:
                img.pack()
            continue

        orig_w, orig_h, orig_buf = snaps[img.name]
        cur_w, cur_h = int(img.size[0]), int(img.size[1])
        if max(orig_w, orig_h) <= max_dim:
            target_w, target_h = orig_w, orig_h
        else:
            ratio = float(max_dim) / float(max(orig_w, orig_h))
            target_w = max(2, int(round(orig_w * ratio)))
            target_h = max(2, int(round(orig_h * ratio)))

        if (cur_w, cur_h) != (target_w, target_h) or force_repack:
            if (cur_w, cur_h) != (orig_w, orig_h):
                img.scale(orig_w, orig_h)
            img.pixels.foreach_set(orig_buf)
            if (target_w, target_h) != (orig_w, orig_h):
                img.scale(target_w, target_h)
            # Re-packing dirty float pixels clears raw pre-packed JPEG bytes so
            # Blender 4.0.2's glTF exporter re-encodes cleanly at export_image_quality.
            img.pack()


def build_export_kwargs(out_path: Path, image_quality: int) -> dict[str, Any]:
    """Construct Blender 4.0.2+ glTF exporter kwargs dynamically for forward compatibility."""
    props = set(bpy.ops.export_scene.gltf.get_rna_type().properties.keys())
    kwargs: dict[str, Any] = {
        "filepath": str(out_path),
        "export_format": "GLB",
        "use_selection": True,
        "export_yup": True,
        "export_apply": True,
        "export_normals": True,
        "export_texcoords": True,
        "export_materials": "EXPORT",
        "export_animations": False,
        "export_cameras": False,
        "export_lights": False,
        "export_draco_mesh_compression_enable": False,
    }
    if "export_colors" in props:
        kwargs["export_colors"] = True
    if "export_all_vertex_colors" in props:
        kwargs["export_all_vertex_colors"] = True
    if "export_image_format" in props:
        kwargs["export_image_format"] = "JPEG"
    if "export_image_quality" in props:
        kwargs["export_image_quality"] = int(image_quality)
    return kwargs


def _build_texture_retry_schedule(max_tex_size: int) -> list[tuple[int, int]]:
    raw_schedule: list[tuple[int, int]] = [
        (max_tex_size, 82),
        (max_tex_size, 68),
        (max_tex_size, 52),
    ]
    for fallback_cap in (1024, 768, 512, 384, 256):
        if fallback_cap < max_tex_size:
            raw_schedule.append((fallback_cap, 68))
            raw_schedule.append((fallback_cap, 52))
    lowest_cap = min(max_tex_size, 256)
    raw_schedule.append((lowest_cap, 45))

    schedule: list[tuple[int, int]] = []
    seen_pairs: set[tuple[int, int]] = set()
    for pair in raw_schedule:
        if pair not in seen_pairs:
            seen_pairs.add(pair)
            schedule.append(pair)
    return schedule


def export_with_budget_retry(
    lods: list[bpy.types.Object],
    out_path: Path,
    max_bytes: int,
    max_tex_size: int,
    *,
    used_images: list[bpy.types.Image] | None = None,
    snaps: dict[str, tuple[int, int, np.ndarray]] | None = None,
    schedule: list[tuple[int, int]] | None = None,
    raise_on_over_budget: bool = True,
) -> tuple[int, int, int]:
    """Export LODs to GLB with adaptive JPEG quality and fallback texture downscale if > max_bytes."""
    if used_images is None:
        used_images = collect_used_images(lods)
    if snaps is None:
        snaps = snapshot_images(used_images, max_tex_size=max_tex_size)
    if schedule is None:
        schedule = _build_texture_retry_schedule(max_tex_size)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    last_bytes = 0
    chosen_tex = schedule[0][0]
    chosen_q = schedule[0][1]

    for tex_cap, quality in schedule:
        if used_images:
            resize_images_to_cap(used_images, snaps, tex_cap, force_repack=True)

        bpy.ops.object.select_all(action="DESELECT")
        for obj in lods:
            obj.select_set(True)
        bpy.context.view_layer.objects.active = lods[0]

        bpy.ops.export_scene.gltf(**build_export_kwargs(out_path, image_quality=quality))
        last_bytes = out_path.stat().st_size
        chosen_tex, chosen_q = tex_cap, quality
        if last_bytes <= max_bytes:
            return last_bytes, chosen_tex, chosen_q
        if not used_images:
            break

    if not raise_on_over_budget:
        return last_bytes, chosen_tex, chosen_q

    raise RuntimeError(
        f"Exported GLB {out_path.name} ({last_bytes} B) still exceeds budget {max_bytes} B "
        f"after adaptive retries (final tex_cap={chosen_tex}px, jpeg_q={chosen_q})."
    )


# ---------------------------------------------------------------------------
# Manifest & Build Report Updaters (Atomic Write + Pack Budget Validation)
# ---------------------------------------------------------------------------


def _atomic_write_text(dest: Path, content: str) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp_path: Path | None = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w",
            encoding="utf-8",
            dir=dest.parent,
            prefix=f".{dest.name}.",
            suffix=".tmp",
            delete=False,
        ) as fh:
            tmp_path = Path(fh.name)
            fh.write(content)
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp_path, dest)
    except Exception:
        if tmp_path is not None and tmp_path.exists():
            try:
                tmp_path.unlink()
            except OSError:
                pass
        raise


def update_report_and_manifest(
    ingested_records: dict[str, dict[str, Any]],
    manifest_path: Path,
    report_path: Path,
) -> None:
    """Validate total pack budget, serialize both JSONs, and atomically update ONLY ingested entries."""
    if not ingested_records:
        return

    if not manifest_path.is_file():
        raise FileNotFoundError(f"Manifest file not found: {manifest_path.name}")

    # 1. Prepare tier1-build-report.json in memory first
    if report_path.is_file():
        report = json.loads(report_path.read_text(encoding="utf-8"))
    else:
        report = {
            "schema": "living-settlement-sim/tier1-build-report/1",
            "blender_version": bpy.app.version_string.split()[0],
            "asset_count": 0,
            "total_bytes": 0,
            "budget_bytes": DEFAULT_TOTAL_PACK_BUDGET,
            "lod_distances_m": list(LOD_DISTANCES_M),
            "assets": {},
        }

    rep_assets = dict(report.get("assets", {}))
    for aid, rec in ingested_records.items():
        rep_assets[aid] = {
            "aabb_m": list(rec["aabb_m"]),
            "bytes": int(rec["bytes"]),
            "glb_res_path": f"res://assets/tier1/{aid}.glb",
            "lod_distances_m": list(LOD_DISTANCES_M),
            "lod_tris": dict(rec["lod_tris"]),
            "sha256": str(rec["sha256"]),
            "source_inputs": list(rec["source_inputs"]),
            "source_kind": "ai_ingested",
            "source_provenance": "ai_ingested",
            "target_size_m": list(rec["target_size_m"]),
        }

    ordered_rep_assets = {k: rep_assets[k] for k in sorted(rep_assets.keys())}
    new_total_bytes = sum(int(v["bytes"]) for v in ordered_rep_assets.values())
    budget_bytes = max(int(report.get("budget_bytes", DEFAULT_TOTAL_PACK_BUDGET)), DEFAULT_TOTAL_PACK_BUDGET)
    if new_total_bytes > budget_bytes:
        over_kib = (new_total_bytes - budget_bytes) / 1024.0
        raise RuntimeError(
            f"Total Tier-1 pack size ({new_total_bytes} B = {new_total_bytes / (1024.0 * 1024.0):.2f} MiB) "
            f"would exceed the {budget_bytes} B ({budget_bytes / (1024.0 * 1024.0):.2f} MiB) pack budget "
            f"by {over_kib:.1f} KiB. Re-run with a tighter --max-bytes (e.g. --max-bytes 300000) "
            "or lower --lod0-max so the full pack remains within budget."
        )

    report["blender_version"] = bpy.app.version_string.split()[0]
    report["asset_count"] = len(ordered_rep_assets)
    report["total_bytes"] = new_total_bytes
    report["budget_bytes"] = budget_bytes
    report["assets"] = ordered_rep_assets

    # 2. Prepare assets-manifest.json in memory (touching ONLY ingested asset entries)
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    assets = manifest.get("assets", {})
    for aid, rec in ingested_records.items():
        if aid not in assets:
            assets[aid] = {
                "tier0_procedural": {
                    "size_m": list(rec["target_size_m"]),
                    "albedo_hex": "#8c96a0",
                    "roughness": 0.55,
                    "ao_strength": 0.36,
                    "category": "ai_ingested",
                },
                "tier1_glb": None,
            }
        entry = assets[aid]
        entry["tier1_glb"] = f"res://assets/tier1/{aid}.glb"
        entry["tier1_sha256"] = str(rec["sha256"])
        entry["tier1_bytes"] = int(rec["bytes"])
        entry["lod_distances_m"] = list(LOD_DISTANCES_M)
        entry["lod_tris"] = dict(rec["lod_tris"])
        entry["source_provenance"] = "ai_ingested"
        entry["source_kind"] = "ai_ingested"

    # 3. Serialize and validate BOTH files BEFORE touching disk
    report_text = json.dumps(report, indent=2, sort_keys=True, ensure_ascii=True) + "\n"
    manifest_text = json.dumps(manifest, indent=2, ensure_ascii=True) + "\n"
    assert_no_host_path_leaks(report_text, report_path.name)
    assert_no_host_path_leaks(manifest_text, manifest_path.name)

    # 4. Atomic temp-file + os.replace() writes
    _atomic_write_text(report_path, report_text)
    _atomic_write_text(manifest_path, manifest_text)


# ---------------------------------------------------------------------------
# CLI & Main Entrypoint
# ---------------------------------------------------------------------------


def parse_args(argv: list[str]) -> argparse.Namespace:
    if "--" in argv:
        argv = argv[argv.index("--") + 1 :]
    else:
        argv = []

    parser = argparse.ArgumentParser(
        description="Automated headless Blender drop-in normalizer/decimator/LOD/AO ingester for AI .glb assets."
    )
    parser.add_argument("--in-dir", type=Path, default=DEFAULT_IN_DIR, help="Batch input directory of raw .glb/.gltf files.")
    parser.add_argument("--input", type=Path, default=None, help="Single-file input .glb/.gltf path.")
    parser.add_argument("--asset-id", type=str, default=None, help="Target asset ID for --input (defaults to file stem).")
    parser.add_argument("--only", action="append", default=None, help="Filter batch ingest to specific asset IDs (repeatable/comma-separated).")
    parser.add_argument("--out-dir", type=Path, default=DEFAULT_OUT_DIR, help="Output directory for normalized Tier-1 .glb files.")
    parser.add_argument("--manifest", type=Path, default=DEFAULT_MANIFEST, help="Path to assets-manifest.json.")
    parser.add_argument("--report", type=Path, default=DEFAULT_REPORT, help="Path to tier1-build-report.json.")
    parser.add_argument("--prompts", type=Path, default=DEFAULT_PROMPTS, help="Optional prompts.json for per-asset yaw_deg overrides.")
    parser.add_argument("--no-update-manifests", action="store_true", help="Do not mutate assets-manifest.json or tier1-build-report.json.")
    parser.add_argument("--max-bytes", type=int, default=DEFAULT_MAX_BYTES, help="Maximum allowed output GLB byte size (default: 460800 = 450 KiB).")
    parser.add_argument("--max-tex-size", type=int, default=DEFAULT_MAX_TEX_SIZE, help="Maximum embedded texture dimension in px (default: 512).")
    parser.add_argument("--lod0-max", type=int, default=DEFAULT_LOD0_MAX, help="Maximum triangles for LOD0_High (default: 4000).")
    parser.add_argument("--lod1-max", type=int, default=DEFAULT_LOD1_MAX, help="Maximum triangles for LOD1_Medium (default: 1600).")
    parser.add_argument("--lod2-max", type=int, default=DEFAULT_LOD2_MAX, help="Maximum triangles for LOD2_Low (default: 650).")
    parser.add_argument("--yaw-deg", type=float, default=None, help="Manual facing yaw override in degrees around +Y up (overrides prompts.json yaw_deg).")
    parser.add_argument(
        "--max-footprint-ratio",
        type=float,
        default=MAX_FOOTPRINT_RATIO,
        help=f"Maximum horizontal footprint ratio relative to manifest size_m before clamping height (default: {MAX_FOOTPRINT_RATIO}).",
    )
    parser.add_argument(
        "--auto-emissive-slots",
        action=argparse.BooleanOptionalAction,
        default=True,
        help="Auto-extract live material slots (visor, fission beacon, and hydro_rack_4tier foliage + grow LEDs) (default: enabled).",
    )
    parser.add_argument("--allow-unknown-asset", action="store_true", help="Allow ingesting an asset ID not yet listed in assets-manifest.json.")
    parser.add_argument("--target-height", type=float, default=None, help="Target height in meters (required with --allow-unknown-asset for unknown IDs).")
    parser.add_argument("--dry-run", action="store_true", help="Resolve inputs and print ingest plan without modifying files.")
    return parser.parse_args(argv)


def resolve_path(p: Path, *, prefer_cwd_file: bool = False) -> Path:
    if p.is_absolute():
        return p.resolve()
    if prefer_cwd_file:
        cwd_candidate = (Path.cwd() / p).resolve()
        if cwd_candidate.is_file():
            return cwd_candidate
    return (REPO_ROOT / p).resolve()


def main() -> int:
    args = parse_args(sys.argv)
    out_dir = resolve_path(args.out_dir)
    manifest_path = resolve_path(args.manifest)
    report_path = resolve_path(args.report)
    prompts_path = resolve_path(args.prompts)

    # Guard against mutating committed manifests/reports when writing GLBs to a custom --out-dir.
    if (
        not args.no_update_manifests
        and not args.dry_run
        and out_dir != DEFAULT_OUT_DIR.resolve()
        and (manifest_path == DEFAULT_MANIFEST.resolve() or report_path == DEFAULT_REPORT.resolve())
    ):
        print(
            "ERROR: Custom --out-dir specified while --manifest or --report still points to committed "
            "project/data/*.json. Pass --no-update-manifests (recommended for scratch runs) OR pass "
            "custom --manifest and --report paths to avoid desyncing committed manifests.",
            file=sys.stderr,
        )
        return 1

    manifest_sizes = load_manifest_sizes(manifest_path)
    prompt_yaws = load_prompt_yaw_overrides(prompts_path)

    jobs: list[tuple[str, Path]] = []
    if args.input is not None:
        in_file = resolve_path(args.input, prefer_cwd_file=True)
        if not in_file.is_file():
            print(f"ERROR: Input GLB/GLTF file not found: {in_file.name}", file=sys.stderr)
            return 1
        aid = (args.asset_id or in_file.stem).strip()
        if aid not in manifest_sizes and not args.allow_unknown_asset:
            print(
                f"ERROR: Asset ID '{aid}' is not in {manifest_path.name}. "
                "Pass --allow-unknown-asset --target-height <m> to ingest a custom asset.",
                file=sys.stderr,
            )
            return 1
        jobs.append((aid, in_file))
    else:
        in_dir = resolve_path(args.in_dir)
        only_filter = set(parse_only_filter(args.only))
        if not in_dir.is_dir():
            print(
                f"INFO: Raw AI GLB directory does not exist yet: {safe_source_label(in_dir)}. "
                "Generate or drop raw .glb files there first.",
                file=sys.stderr,
            )
            return 1

        candidates = sorted(
            p for p in in_dir.iterdir()
            if p.is_file() and p.suffix.lower() in (".glb", ".gltf")
        )
        for p in candidates:
            aid = p.stem
            if only_filter and aid not in only_filter:
                continue
            if aid not in manifest_sizes and not args.allow_unknown_asset:
                print(f"  [SKIP] Unrecognized asset stem '{aid}' ({p.name}); pass --allow-unknown-asset to include.")
                continue
            jobs.append((aid, p))

        if only_filter:
            found_ids = {aid for aid, _ in jobs}
            missing = sorted(only_filter - found_ids)
            if missing:
                print(
                    f"ERROR: Requested --only asset(s) not found in {safe_source_label(in_dir)}: {', '.join(missing)}",
                    file=sys.stderr,
                )
                return 1

    if not jobs:
        print("ERROR: No matching raw .glb/.gltf files found to ingest.", file=sys.stderr)
        return 1

    # Validate target heights upfront
    for aid, _p in jobs:
        if aid not in manifest_sizes and args.target_height is None:
            print(
                f"ERROR: Asset '{aid}' is unknown in manifest and --target-height <meters> was not provided.",
                file=sys.stderr,
            )
            return 1

    if args.dry_run:
        print("=== DRY-RUN INGEST PLAN ===")
        print(f"Blender version : {bpy.app.version_string.split()[0]}")
        print(f"Output dir      : {safe_source_label(out_dir)}")
        print(f"Budgets         : max_bytes={args.max_bytes} B, max_tex={args.max_tex_size}px, "
              f"LODs<=({args.lod0_max}, {args.lod1_max}, {args.lod2_max})")
        print(f"Update manifests: {not args.no_update_manifests}")
        for aid, in_file in jobs:
            t_size = manifest_sizes.get(aid)
            t_h = float(args.target_height) if args.target_height is not None else float(t_size[1])  # type: ignore[index]
            yaw = float(args.yaw_deg) if args.yaw_deg is not None else prompt_yaws.get(aid, 0.0)
            print(
                f"  [PLAN] {aid:24s} | height={t_h:.2f}m | yaw={yaw:+.1f} deg | "
                f"{safe_source_label(in_file)} -> {safe_source_label(out_dir / f'{aid}.glb')}"
            )
        return 0

    out_dir.mkdir(parents=True, exist_ok=True)
    ingested_records: dict[str, dict[str, Any]] = {}

    for aid, in_file in jobs:
        target_size = manifest_sizes.get(aid)
        yaw_deg = float(args.yaw_deg) if args.yaw_deg is not None else prompt_yaws.get(aid, 0.0)

        base_obj = import_and_bake_single_mesh(in_file)
        raw_tris, expected_h, _base_aabb = normalize_base_mesh(
            base_obj,
            target_size_m=target_size,
            target_height_override=args.target_height,
            yaw_deg=yaw_deg,
            max_footprint_ratio=float(args.max_footprint_ratio),
        )

        live_slots: list[tuple[str, int]] = []
        if args.auto_emissive_slots:
            live_slots = extract_live_material_slots(base_obj, aid)
        live_mat_names: list[str] = [m_name for m_name, _cnt in live_slots]

        out_path = out_dir / f"{aid}.glb"
        max_bytes = int(args.max_bytes)
        max_tex = int(args.max_tex_size)
        full_tex_schedule = _build_texture_retry_schedule(max_tex)
        used_images = collect_used_images([base_obj])
        img_snaps = snapshot_images(used_images, max_tex_size=max_tex)

        if len(base_obj.data.polygons) <= 1000:
            budget_tiers: list[tuple[float, list[tuple[int, int]]]] = [
                (1.0, full_tex_schedule),
            ]
        else:
            budget_tiers = [
                (1.0, [(max_tex, 82), (max_tex, 68)]),
                (0.78, [(max_tex, 82), (max_tex, 68)]),
                (0.62, [(max_tex, 82), (max_tex, 68), (max_tex, 52)]),
                (0.48, full_tex_schedule),
            ]

        byte_size = 0
        used_tex_cap = max_tex
        used_jpeg_q = 82
        lods: list[bpy.types.Object] = []
        for tier_idx, (lod_scale, tier_schedule) in enumerate(budget_tiers):
            for old_obj in lods:
                old_me = old_obj.data
                bpy.data.objects.remove(old_obj, do_unlink=True)
                if old_me is not None and old_me.users == 0:
                    bpy.data.meshes.remove(old_me, do_unlink=True)
            lods = []

            cur_l0 = max(24, int(round(int(args.lod0_max) * lod_scale)))
            cur_l1 = max(12, min(cur_l0 - 1, int(round(int(args.lod1_max) * lod_scale))))
            cur_l2 = max(6, min(cur_l1 - 1, int(round(int(args.lod2_max) * lod_scale))))
            is_last_tier = tier_idx == (len(budget_tiers) - 1)

            lods = generate_three_lods(
                base_obj,
                lod0_max=cur_l0,
                lod1_max=cur_l1,
                lod2_max=cur_l2,
                asset_id=aid,
                expected_emissive_material=live_mat_names or None,
                keep_base=not is_last_tier,
            )
            for obj in lods:
                bake_vertex_ao(obj)

            byte_size, used_tex_cap, used_jpeg_q = export_with_budget_retry(
                lods=lods,
                out_path=out_path,
                max_bytes=max_bytes,
                max_tex_size=max_tex,
                used_images=used_images,
                snaps=img_snaps,
                schedule=tier_schedule,
                raise_on_over_budget=is_last_tier,
            )
            if byte_size <= max_bytes:
                if not is_last_tier and base_obj.name in bpy.data.objects:
                    base_mesh = base_obj.data
                    bpy.data.objects.remove(base_obj, do_unlink=True)
                    if base_mesh is not None and base_mesh.users == 0:
                        bpy.data.meshes.remove(base_mesh, do_unlink=True)
                break

        verified = verify_exported_glb(
            glb_path=out_path,
            expected_height_m=expected_h,
            max_bytes=int(args.max_bytes),
            max_tex_size=int(args.max_tex_size),
            lod0_max=int(args.lod0_max),
            lod1_max=int(args.lod1_max),
            lod2_max=int(args.lod2_max),
            expected_emissive_material=live_mat_names or None,
        )
        digest = sha256_file(out_path)
        t_size_record = (
            [round(float(x), 4) for x in target_size]
            if target_size is not None
            else list(verified["aabb_m"])
        )
        ingested_records[aid] = {
            "aabb_m": verified["aabb_m"],
            "bytes": byte_size,
            "lod_tris": verified["lod_tris"],
            "sha256": digest,
            "source_inputs": [safe_source_label(in_file)],
            "target_size_m": t_size_record,
        }

        lt = verified["lod_tris"]
        img_summary = (
            ",".join(f"{w}x{h}" for w, h, _m in verified["images"])
            if verified["images"]
            else "none"
        )
        em_tag = (
            " | live_slots=" + ",".join(f"{m}({c})" for m, c in live_slots)
            if live_slots
            else ""
        )
        print(
            f"[ingest] {aid:24s} | raw={raw_tris:6d} -> lods={lt['lod0']}/{lt['lod1']}/{lt['lod2']} | "
            f"{byte_size:7d} B ({byte_size / 1024.0:5.1f} KiB) | tex={img_summary} (cap={used_tex_cap},q={used_jpeg_q}) | "
            f"COLOR_0={verified['color0_primitives']}/{verified['primitives']} | "
            f"aabb={verified['aabb_m']} | min_y={verified['min_y']}{em_tag}"
        )

    if not args.no_update_manifests:
        update_report_and_manifest(ingested_records, manifest_path, report_path)
        print(
            f"[ingest] Updated {report_path.name} and {manifest_path.name} "
            f"for {len(ingested_records)} asset(s) (source_provenance=ai_ingested)."
        )
    else:
        print(f"[ingest] DONE ({len(ingested_records)} asset(s)); skipped manifest/report updates (--no-update-manifests).")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
