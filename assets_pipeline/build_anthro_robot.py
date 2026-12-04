#!/usr/bin/env python3
"""Headless Blender 4.0.2 Anthro-01 endoskeleton bone GLB builder.

Reads `project/data/anthro/rig-manifest.json` and the 258 body-local decimated
`.obj` bone meshes from the companion `humanoid-robotics` repository and builds
`project/assets/anthro/anthro01_endoskeleton.glb`:
  - Exact 104-body MuJoCo parent hierarchy at rest (pos, quat) in Blender Z-up
    space so glTF `export_yup=True` applies C = R_x(-90 deg) uniformly to both
    body transforms and body-local vertices.
  - Exact 3-tier LOD Mesh children (`<body>__LOD0`, `<body>__LOD1`, `<body>__LOD2`)
    under every visual body (86 visual bodies -> 258 LOD meshes).
  - Orbital cyan optical sensor lenses (`PBR_endo_skull_sensor`) seated inside
    the left and right eye sockets on `head__LOD0`, `head__LOD1`, `head__LOD2`.
  - Pure procedural PBR materials (`PBR_endo_titanium`, `PBR_endo_carbon`,
    `PBR_endo_skull_sensor`) with zero embedded textures or UVs.
  - Smooth vertex normals + deterministic 16-ray Fibonacci hemisphere BVH vertex
    ambient occlusion baked against the assembled standing skeleton into POINT
    domain `BYTE_COLOR` (`COLOR_0`) on 100% of primitives for shared-vertex
    compactness (<= 2.0 MiB strict budget).
  - Writes `project/data/anthro/anthro-glb-report.json` with SHA-256, byte count,
    triangle/vertex stats, and zero host path leaks (leaving Tier-1
    `project/data/assets-manifest.json` untouched).

Usage:
  PATH="/usr/bin:/bin:${PATH}" blender --background --factory-startup \\
    --python-exit-code 1 --python assets_pipeline/build_anthro_robot.py -- \\
    [--source ../humanoid-robotics] \\
    [--rig-manifest project/data/anthro/rig-manifest.json] \\
    [--out project/assets/anthro/anthro01_endoskeleton.glb] \\
    [--report-out project/data/anthro/anthro-glb-report.json] \\
    [--renders-dir /tmp/m7_t3_anthro_renders]
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import struct
import sys
from pathlib import Path
from typing import Any

import bmesh
import bpy
from mathutils import Euler, Matrix, Quaternion, Vector
from mathutils.bvhtree import BVHTree

REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_SOURCE_ROOT = REPO_ROOT.parent / "humanoid-robotics"
DEFAULT_RIG_MANIFEST = REPO_ROOT / "project" / "data" / "anthro" / "rig-manifest.json"
DEFAULT_BUILD_MANIFEST = REPO_ROOT / "project" / "data" / "anthro" / "build-manifest.json"
DEFAULT_OUT_GLB = REPO_ROOT / "project" / "assets" / "anthro" / "anthro01_endoskeleton.glb"
DEFAULT_REPORT_OUT = REPO_ROOT / "project" / "data" / "anthro" / "anthro-glb-report.json"

MAX_GLB_BYTES = 2 * 1024 * 1024  # 2,097,152 bytes (2.0 MiB strict budget)
REPORT_SCHEMA = "living-settlement-sim/anthro-glb-report/1"

# Endoskeleton PBR palette: (hex_srgb, metallic, roughness, emission_hex_or_None, emission_strength)
MATERIAL_SPECS: dict[str, tuple[str, float, float, str | None, float]] = {
    "PBR_endo_titanium": ("#c6ced6", 0.86, 0.28, None, 0.0),
    "PBR_endo_carbon": ("#343a42", 0.18, 0.42, None, 0.0),
    "PBR_endo_skull_sensor": ("#2ce8ff", 0.08, 0.18, "#2ce8ff", 1.6),
}

# Orbital optical sensor lens parameters in `head`-local MuJoCo coordinates
# (+X = face forward, +Y = skull up, +Z = right side, -Z = left side).
SKULL_EYE_CENTERS: tuple[tuple[float, float, float], tuple[float, float, float]] = (
    (0.0600, 0.0555, 0.0305),   # Right eye socket (+Z)
    (0.0600, 0.0555, -0.0305),  # Left eye socket (-Z)
)
SKULL_EYE_RADII: tuple[float, float, float] = (0.0080, 0.0102, 0.0115)
SKULL_EYE_LOD_SEGS: dict[str, tuple[int, int]] = {
    "lod0": (12, 6),
    "lod1": (8, 4),
    "lod2": (6, 4),
}

FORBIDDEN_HOST_TOKENS: tuple[str, ...] = (
    "/" + "workspace/",
    "/" + "home/",
    "/" + "Users/",
    "C:" + "\\",
)


def _build_hemisphere_dirs(n: int = 16) -> list[Vector]:
    dirs: list[Vector] = []
    golden_angle = math.pi * (3.0 - math.sqrt(5.0))
    for i in range(n):
        z = (i + 0.5) / n
        z = 0.16 + 0.84 * z
        r = math.sqrt(max(0.0, 1.0 - z * z))
        theta = golden_angle * i
        dirs.append(Vector((math.cos(theta) * r, math.sin(theta) * r, z)).normalized())
    return dirs


HEMISPHERE_DIRS: list[Vector] = _build_hemisphere_dirs(16)


def srgb_to_linear(c: float) -> float:
    if c <= 0.04045:
        return c / 12.92
    return ((c + 0.055) / 1.055) ** 2.4


def hex_to_linear_rgba(hex_str: str, alpha: float = 1.0) -> tuple[float, float, float, float]:
    h = hex_str.lstrip("#")
    r = srgb_to_linear(int(h[0:2], 16) / 255.0)
    g = srgb_to_linear(int(h[2:4], 16) / 255.0)
    b = srgb_to_linear(int(h[4:6], 16) / 255.0)
    return (r, g, b, alpha)


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def write_bytes_atomic(path: Path, payload: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".{path.name}.tmp.{os.getpid()}")
    try:
        tmp.write_bytes(payload)
        os.replace(tmp, path)
    except BaseException:
        tmp.unlink(missing_ok=True)
        raise


def reset_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)


def create_endoskeleton_materials() -> dict[str, bpy.types.Material]:
    mats: dict[str, bpy.types.Material] = {}
    for name, (hex_col, metallic, roughness, em_hex, em_str) in MATERIAL_SPECS.items():
        mat = bpy.data.materials.new(name=name)
        mat.use_nodes = True
        bsdf = mat.node_tree.nodes.get("Principled BSDF")
        if bsdf is not None:
            bsdf.inputs["Base Color"].default_value = hex_to_linear_rgba(hex_col, 1.0)
            bsdf.inputs["Metallic"].default_value = metallic
            bsdf.inputs["Roughness"].default_value = roughness
            bsdf.inputs["Alpha"].default_value = 1.0
            if em_hex is not None and em_str > 0.0:
                bsdf.inputs["Emission Color"].default_value = hex_to_linear_rgba(em_hex, 1.0)
                bsdf.inputs["Emission Strength"].default_value = em_str
        # Double-sided ensures thin anatomical ribs and open skull eye-socket walls never show backface holes.
        mat.use_backface_culling = False
        mats[name] = mat
    return mats


def resolve_meshes_dir(source_arg: Path) -> Path:
    candidates = [
        source_arg / "robots" / "anthro-01" / "model" / "meshes",
        source_arg / "model" / "meshes",
        source_arg / "meshes",
        source_arg,
    ]
    for cand in candidates:
        if cand.is_dir() and (cand / "head_lod0.obj").is_file():
            return cand
    raise FileNotFoundError(
        f"Unable to locate Anthro-01 OBJ meshes directory under source '{source_arg.name}'"
    )


def load_obj_geometry(obj_path: Path) -> tuple[list[tuple[float, float, float]], list[tuple[int, int, int]]]:
    """Parse minimal body-local triangle OBJ directly without any axis swizzle."""
    verts: list[tuple[float, float, float]] = []
    faces: list[tuple[int, int, int]] = []
    with obj_path.open("r", encoding="ascii") as fh:
        for line in fh:
            if line.startswith("v "):
                parts = line.split()
                verts.append((float(parts[1]), float(parts[2]), float(parts[3])))
            elif line.startswith("f "):
                parts = line.split()[1:]
                idxs = [int(tok.split("/")[0]) - 1 for tok in parts]
                if len(idxs) == 3:
                    faces.append((idxs[0], idxs[1], idxs[2]))
                elif len(idxs) > 3:
                    for k in range(1, len(idxs) - 1):
                        faces.append((idxs[0], idxs[k], idxs[k + 1]))
    if not verts or not faces:
        raise ValueError(f"Empty OBJ geometry in {obj_path.name}")
    return verts, faces


def load_pinned_obj_digests(build_manifest_path: Path) -> dict[str, tuple[int, str]]:
    if not build_manifest_path.is_file():
        return {}
    data = json.loads(build_manifest_path.read_text(encoding="ascii"))
    out: dict[str, tuple[int, str]] = {}
    for entry in data.get("files", []):
        rel = str(entry.get("path", ""))
        if rel.startswith("meshes/") and rel.endswith(".obj"):
            out[Path(rel).name] = (int(entry["bytes"]), str(entry["sha256"]))
    return out


def build_lod_mesh_object(
    mesh_name: str,
    obj_path: Path,
    bone_mat: bpy.types.Material,
    sensor_mat: bpy.types.Material | None,
    lod_key: str,
    add_skull_sensors: bool,
    ref_pos: list[float],
    ref_quat: list[float],
) -> tuple[bpy.types.Object, int]:
    """Create a smooth-shaded body-local mesh object and return (obj, bone_vert_count)."""
    verts, faces = load_obj_geometry(obj_path)
    bm = bmesh.new()
    bm_verts = [bm.verts.new(co) for co in verts]
    bm.verts.ensure_lookup_table()
    for a, b, c in faces:
        try:
            f = bm.faces.new((bm_verts[a], bm_verts[b], bm_verts[c]))
            f.material_index = 0
            f.smooth = True
        except ValueError:
            pass

    # Apply non-identity mesh_ref offset if ever present in rig-manifest
    if ref_pos != [0.0, 0.0, 0.0] or ref_quat != [1.0, 0.0, 0.0, 0.0]:
        q = Quaternion((ref_quat[0], ref_quat[1], ref_quat[2], ref_quat[3])).normalized()
        m_ref = Matrix.Translation(Vector(ref_pos)) @ q.to_matrix().to_4x4()
        bmesh.ops.transform(bm, matrix=m_ref, verts=bm.verts)

    bone_vert_count = len(bm.verts)

    # Add left and right orbital optical sensor lenses inside the skull eye sockets
    if add_skull_sensors:
        if sensor_mat is None:
            raise ValueError("sensor_mat is required when add_skull_sensors=True")
        u_segs, v_segs = SKULL_EYE_LOD_SEGS[lod_key]
        rx, ry, rz = SKULL_EYE_RADII
        for eye_center in SKULL_EYE_CENTERS:
            ret = bmesh.ops.create_uvsphere(
                bm,
                u_segments=u_segs,
                v_segments=v_segs,
                radius=1.0,
            )
            e_verts = ret["verts"]
            cx, cy, cz = eye_center
            for v in e_verts:
                v.co = Vector((cx + v.co.x * rx, cy + v.co.y * ry, cz + v.co.z * rz))
            e_faces = list({f for v in e_verts for f in v.link_faces})
            for f in e_faces:
                f.material_index = 1
                f.smooth = True

    bmesh.ops.triangulate(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(mesh_name)
    bm.to_mesh(mesh)
    bm.free()

    mesh.materials.append(bone_mat)
    if add_skull_sensors and sensor_mat is not None:
        mesh.materials.append(sensor_mat)

    # Smooth shading on all polygons keeps vertices 100% shared on glTF export
    if len(mesh.polygons) > 0:
        mesh.polygons.foreach_set("use_smooth", [True] * len(mesh.polygons))
    while len(mesh.uv_layers) > 0:
        mesh.uv_layers.remove(mesh.uv_layers[0])
    mesh.validate(verbose=False, clean_customdata=False)
    mesh.update()

    obj = bpy.data.objects.new(mesh_name, mesh)
    bpy.context.collection.objects.link(obj)
    return obj, bone_vert_count


def build_standing_skeleton_bvh(
    lod0_objs: list[bpy.types.Object],
) -> tuple[BVHTree, float, float, tuple[float, float, float]]:
    """Build a single world-space BVHTree across all 86 LOD0 visual bodies."""
    all_verts: list[Vector] = []
    all_tris: list[tuple[int, int, int]] = []
    min_v = Vector((1e9, 1e9, 1e9))
    max_v = Vector((-1e9, -1e9, -1e9))

    for obj in lod0_objs:
        mw = obj.matrix_world
        mesh = obj.data
        base_idx = len(all_verts)
        for v in mesh.vertices:
            wp = mw @ v.co
            all_verts.append(wp)
            min_v.x = min(min_v.x, wp.x)
            min_v.y = min(min_v.y, wp.y)
            min_v.z = min(min_v.z, wp.z)
            max_v.x = max(max_v.x, wp.x)
            max_v.y = max(max_v.y, wp.y)
            max_v.z = max(max_v.z, wp.z)
        for poly in mesh.polygons:
            if len(poly.vertices) == 3:
                a, b, c = poly.vertices
                all_tris.append((base_idx + a, base_idx + b, base_idx + c))

    bvh = BVHTree.FromPolygons(all_verts, all_tris)
    dims = max_v - min_v
    # Convert Blender Z-up span (X, Y, Z) -> Godot Y-up span (X, Z, Y)
    godot_span = (round(dims.x, 4), round(dims.z, 4), round(dims.y, 4))
    return bvh, min_v.z, max_v.z, godot_span


def bake_assembled_skeleton_ao(
    obj: bpy.types.Object,
    bone_vert_count: int,
    has_skull_sensors: bool,
    skeleton_bvh: BVHTree,
    skel_min_z: float,
    skel_max_z: float,
) -> None:
    """Bake assembled-skeleton raycast + height-gradient AO into POINT BYTE_COLOR (COLOR_0)."""
    mesh = obj.data
    n_verts = len(mesh.vertices)
    if n_verts == 0:
        return

    mw = obj.matrix_world
    rot_m = mw.to_3x3()
    z_axis = Vector((0.0, 0.0, 1.0))
    x_axis = Vector((1.0, 0.0, 0.0))

    # Measure local body scale to choose a safe ray offset for small carpal/phalanx bones
    xs = [v.co.x for v in mesh.vertices]
    ys = [v.co.y for v in mesh.vertices]
    zs = [v.co.z for v in mesh.vertices]
    body_max_dim = max(max(xs) - min(xs), max(ys) - min(ys), max(zs) - min(zs), 0.008)
    eps = max(0.00035, min(0.0014, body_max_dim * 0.015))
    ray_dist = 0.14
    skel_height = max(0.1, skel_max_z - skel_min_z)

    while len(mesh.color_attributes) > 0:
        mesh.color_attributes.remove(mesh.color_attributes[0])
    col_attr = mesh.color_attributes.new(name="Col", type="BYTE_COLOR", domain="POINT")
    mesh.color_attributes.active_color = col_attr
    mesh.color_attributes.render_color_index = 0

    inv_rays = 1.0 / float(len(HEMISPHERE_DIRS))
    for i, v in enumerate(mesh.vertices):
        if has_skull_sensors and i >= bone_vert_count:
            # Keep emissive orbital sensor lenses bright with subtle spherical shading
            nx = max(0.0, v.normal.x)
            ao = 0.88 + 0.12 * nx
            col_attr.data[i].color = (ao, ao, ao, 1.0)
            continue

        wp = mw @ v.co
        wn = (rot_m @ v.normal)
        if wn.length_squared < 1e-10:
            wn = z_axis
        else:
            wn.normalize()

        ref = x_axis if abs(wn.dot(z_axis)) > 0.92 else z_axis
        tangent = ref.cross(wn).normalized()
        bitangent = wn.cross(tangent).normalized()

        origin = wp + wn * eps
        hits = 0
        for d in HEMISPHERE_DIRS:
            rdir = tangent * d.x + bitangent * d.y + wn * d.z
            loc, _norm, _idx, _dist = skeleton_bvh.ray_cast(origin, rdir, ray_dist)
            if loc is not None:
                hits += 1

        ray_open = 1.0 - (hits * inv_rays)
        z_norm = max(0.0, min(1.0, (wp.z - skel_min_z) / skel_height))
        # Preserve rich crevice contrast on ribs, spine, and finger joints while keeping titanium crisp
        ao = 0.56 + 0.44 * (0.82 * ray_open + 0.18 * (0.35 + 0.65 * z_norm))
        ao = max(0.55, min(1.0, ao))
        col_attr.data[i].color = (ao, ao, ao, 1.0)


def inspect_glb_binary(glb_path: Path) -> dict[str, Any]:
    """Read glTF 2.0 JSON chunk from exported GLB to verify nodes, primitives, COLOR_0, and byte breakdown."""
    raw = glb_path.read_bytes()
    if len(raw) < 20 or raw[:4] != b"glTF":
        raise ValueError(f"Invalid GLB header in {glb_path.name}")
    version, total_len = struct.unpack_from("<II", raw, 4)
    if version != 2 or total_len != len(raw):
        raise ValueError(f"Unexpected GLB v{version} length {total_len} != {len(raw)}")

    json_len, json_type = struct.unpack_from("<II", raw, 12)
    if json_type != 0x4E4F534A:  # JSON
        raise ValueError("Missing JSON chunk in GLB")
    gltf = json.loads(raw[20 : 20 + json_len].decode("utf-8"))

    bin_offset = 20 + json_len
    bin_len = 0
    if bin_offset + 8 <= len(raw):
        bin_len, bin_type = struct.unpack_from("<II", raw, bin_offset)
        if bin_type != 0x004E4942:
            bin_len = 0

    prim_count = 0
    missing_color = []
    attr_bytes: dict[str, int] = {}
    for m_idx, m in enumerate(gltf.get("meshes", [])):
        m_name = m.get("name", f"mesh_{m_idx}")
        for p_idx, prim in enumerate(m.get("primitives", [])):
            prim_count += 1
            attrs = prim.get("attributes", {})
            if "COLOR_0" not in attrs:
                missing_color.append(f"{m_name}[{p_idx}]")
            for attr_name, acc_idx in attrs.items():
                acc = gltf["accessors"][acc_idx]
                bv = gltf["bufferViews"][acc["bufferView"]]
                attr_bytes[attr_name] = attr_bytes.get(attr_name, 0) + int(bv["byteLength"])
            if "indices" in prim:
                acc = gltf["accessors"][prim["indices"]]
                bv = gltf["bufferViews"][acc["bufferView"]]
                attr_bytes["INDICES"] = attr_bytes.get("INDICES", 0) + int(bv["byteLength"])

    return {
        "total_bytes": len(raw),
        "json_chunk_bytes": json_len,
        "bin_chunk_bytes": bin_len,
        "node_count": len(gltf.get("nodes", [])),
        "mesh_count": len(gltf.get("meshes", [])),
        "primitive_count": prim_count,
        "material_names": sorted(m.get("name", "") for m in gltf.get("materials", [])),
        "image_count": len(gltf.get("images", [])),
        "missing_color_primitives": missing_color,
        "attr_bytes": attr_bytes,
    }


def render_cycles_sanity_views(glb_path: Path, renders_dir: Path) -> None:
    """Re-import exported GLB into a clean Cycles studio scene and render 4 inspection PNGs."""
    renders_dir.mkdir(parents=True, exist_ok=True)
    reset_scene()

    bpy.ops.import_scene.gltf(filepath=str(glb_path))
    bpy.context.view_layer.update()

    # Show only LOD0 meshes (hide LOD1/LOD2 so we inspect full-detail anatomical geometry cleanly)
    for obj in bpy.data.objects:
        if obj.type == "MESH":
            is_lod0 = obj.name.endswith("__LOD0")
            obj.hide_render = not is_lod0
            obj.hide_viewport = not is_lod0

    # Blender's glTF importer already links baseColorFactor * COLOR_0 into Principled BSDF.
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 24
    scene.cycles.use_denoising = False
    scene.render.resolution_x = 960
    scene.render.resolution_y = 960
    scene.render.image_settings.file_format = "PNG"

    # Dark studio background so machined titanium, satin carbon, and cyan eye sensors pop clearly
    world = bpy.data.worlds.new("AnthroStudioWorld")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg is not None:
        bg.inputs["Color"].default_value = (0.045, 0.055, 0.070, 1.0)
        bg.inputs["Strength"].default_value = 0.75

    # Studio 3-point area lighting (robot faces -Y in Blender Z-up space!)
    lights = [
        ("KeyLight", (-1.5, -2.4, 2.3), (1.15, 0.0, -0.55), 320.0, 1.4, (1.0, 0.98, 0.95)),
        ("FillLight", (1.8, -1.8, 1.5), (1.35, 0.0, 0.72), 140.0, 1.8, (0.85, 0.92, 1.0)),
        ("RimLight", (0.2, 2.4, 2.2), (1.10, 0.0, 3.05), 220.0, 1.5, (0.82, 0.94, 1.0)),
        ("BackFill", (-1.2, 2.0, 1.2), (1.35, 0.0, -2.55), 110.0, 1.6, (0.95, 0.97, 1.0)),
    ]
    for lname, loc, rot, energy, size, color in lights:
        ld = bpy.data.lights.new(name=lname, type="AREA")
        ld.energy = energy
        ld.size = size
        ld.color = color
        lo = bpy.data.objects.new(name=lname, object_data=ld)
        bpy.context.collection.objects.link(lo)
        lo.location = loc
        lo.rotation_euler = rot

    # Subtle matte floor disc under feet
    bpy.ops.mesh.primitive_cylinder_add(vertices=48, radius=0.95, depth=0.02, location=(-0.025, 0.13, 0.05))
    floor_obj = bpy.context.active_object
    floor_mat = bpy.data.materials.new("StudioFloor")
    floor_mat.use_nodes = True
    f_bsdf = floor_mat.node_tree.nodes.get("Principled BSDF")
    if f_bsdf is not None:
        f_bsdf.inputs["Base Color"].default_value = (0.08, 0.09, 0.11, 1.0)
        f_bsdf.inputs["Roughness"].default_value = 0.72
    floor_obj.data.materials.append(floor_mat)

    cam_data = bpy.data.cameras.new("StudioCam")
    cam_obj = bpy.data.objects.new("StudioCam", cam_data)
    bpy.context.collection.objects.link(cam_obj)
    scene.camera = cam_obj

    def look_at(cam: bpy.types.Object, eye: Vector, target: Vector, lens: float) -> None:
        cam.location = eye
        direction = (target - eye).normalized()
        cam.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
        cam.data.lens = lens

    # Compute exact world centroids for skull and right hand from imported GLB nodes
    def _body_world_pos(name: str, fallback: tuple[float, float, float]) -> Vector:
        o = bpy.data.objects.get(name)
        return o.matrix_world.translation.copy() if o is not None else Vector(fallback)

    head_pos = _body_world_pos("head", (-0.025, 0.21, 1.60))
    torso_pos = _body_world_pos("torso", (-0.025, 0.20, 1.25))
    # Right hand center around thirdmc_r / 3proxph_r
    hand_r_pos = _body_world_pos("3proxph_r", (-0.21, 0.22, 0.87))

    shots = [
        # 1. Full standing front view (robot faces -Y in Blender Z-up)
        ("anthro_front.png", Vector((-0.38, -2.55, 1.08)), Vector((-0.025, 0.14, 0.92)), 52.0),
        # 2. Full standing rear view (scapulae, spine, ribs, pelvis)
        ("anthro_back.png", Vector((0.38, 2.75, 1.08)), Vector((-0.025, 0.14, 0.92)), 52.0),
        # 3. Torso + skull close-up (full skull + cyan orbital sensors + cervical spine + ribcage)
        (
            "anthro_skull_torso.png",
            head_pos + Vector((-0.16, -0.82, -0.02)),
            Vector((head_pos.x, head_pos.y, head_pos.z - 0.13)),
            56.0,
        ),
        # 4. Close-up of 5-finger articulated right hand (all 5 digits + carpals in frame)
        (
            "anthro_hand_closeup.png",
            hand_r_pos + Vector((-0.34, -0.26, 0.03)),
            hand_r_pos + Vector((0.01, -0.01, -0.005)),
            72.0,
        ),
    ]

    for fname, eye, target, lens in shots:
        look_at(cam_obj, eye, target, lens)
        out_png = renders_dir / fname
        scene.render.filepath = str(out_png)
        bpy.ops.render.render(write_still=True)
        print(f"[anthro-render] wrote {fname}")


def parse_args(argv: list[str]) -> argparse.Namespace:
    if "--" in argv:
        argv = argv[argv.index("--") + 1 :]
    else:
        argv = []
    parser = argparse.ArgumentParser(description="Build Anthro-01 endoskeleton .glb via headless Blender.")
    parser.add_argument("--source", type=Path, default=DEFAULT_SOURCE_ROOT)
    parser.add_argument("--rig-manifest", type=Path, default=DEFAULT_RIG_MANIFEST)
    parser.add_argument("--build-manifest", type=Path, default=DEFAULT_BUILD_MANIFEST)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT_GLB)
    parser.add_argument("--report-out", type=Path, default=DEFAULT_REPORT_OUT)
    parser.add_argument("--renders-dir", type=Path, default=None)
    return parser.parse_args(argv)


def main() -> int:
    args = parse_args(sys.argv)
    rig_manifest_path: Path = args.rig_manifest.resolve()
    build_manifest_path: Path = args.build_manifest.resolve()
    out_glb: Path = args.out.resolve()
    report_out: Path = args.report_out.resolve()
    meshes_dir = resolve_meshes_dir(args.source.resolve())

    if not rig_manifest_path.is_file():
        raise FileNotFoundError(f"Missing rig-manifest.json: {rig_manifest_path.name}")

    rig = json.loads(rig_manifest_path.read_text(encoding="ascii"))
    bodies: list[dict[str, Any]] = rig["bodies"]
    pinned_objs = load_pinned_obj_digests(build_manifest_path)

    reset_scene()
    mats = create_endoskeleton_materials()

    # 1. Create all 104 body Empties in exact MuJoCo parent hierarchy at rest (pos, quat)
    body_objs: dict[str, bpy.types.Object] = {}
    for body in bodies:
        bname = str(body["name"])
        empty = bpy.data.objects.new(bname, None)
        empty.empty_display_type = "PLAIN_AXES"
        empty.empty_display_size = 0.02
        bpy.context.collection.objects.link(empty)
        body_objs[bname] = empty

    for body in bodies:
        bname = str(body["name"])
        parent_name = body.get("parent")
        obj = body_objs[bname]
        if parent_name is not None:
            if parent_name not in body_objs:
                raise KeyError(f"Body '{bname}' references unknown parent '{parent_name}'")
            obj.parent = body_objs[parent_name]
            obj.matrix_parent_inverse = Matrix.Identity(4)
        pos = body["pos"]
        quat = body["quat"]  # MuJoCo [w, x, y, z] == Blender Quaternion((w, x, y, z))
        obj.location = Vector((float(pos[0]), float(pos[1]), float(pos[2])))
        obj.rotation_mode = "QUATERNION"
        obj.rotation_quaternion = Quaternion(
            (float(quat[0]), float(quat[1]), float(quat[2]), float(quat[3]))
        ).normalized()
        obj.scale = (1.0, 1.0, 1.0)

    # 2. Attach 3 body-local LOD Mesh children (`<body>__LOD0`, `<body>__LOD1`, `<body>__LOD2`) per visual body
    visual_body_count = 0
    lod_objs_meta: list[tuple[bpy.types.Object, int, bool]] = []
    lod0_objs: list[bpy.types.Object] = []
    lod_total_tris = {"lod0": 0, "lod1": 0, "lod2": 0}
    lod_total_verts = {"lod0": 0, "lod1": 0, "lod2": 0}

    for body in bodies:
        mesh_refs = body.get("mesh_refs", [])
        if not mesh_refs:
            continue
        if len(mesh_refs) != 1:
            raise ValueError(f"Expected 1 mesh_ref on visual body '{body['name']}', got {len(mesh_refs)}")

        visual_body_count += 1
        bname = str(body["name"])
        mref = mesh_refs[0]
        mat_class = str(body.get("material_class", "titanium"))
        if mat_class == "carbon":
            bone_mat = mats["PBR_endo_carbon"]
        else:
            # Long bones, pelvis, hands/feet, and skull bone use machined Ti-6Al-4V
            bone_mat = mats["PBR_endo_titanium"]

        is_head_sensor = (bname == "head") or (mat_class == "skull_sensor")
        sensor_mat = mats["PBR_endo_skull_sensor"] if is_head_sensor else None
        parent_empty = body_objs[bname]

        for lod_idx, lod_key in enumerate(("lod0", "lod1", "lod2")):
            obj_filename = Path(str(mref[lod_key])).name
            obj_path = meshes_dir / obj_filename
            if not obj_path.is_file():
                raise FileNotFoundError(f"Missing bone mesh OBJ: {obj_filename}")
            if obj_filename in pinned_objs:
                exp_bytes, exp_sha = pinned_objs[obj_filename]
                act_bytes = obj_path.stat().st_size
                act_sha = sha256_file(obj_path)
                if act_bytes != exp_bytes or act_sha != exp_sha:
                    raise ValueError(
                        f"OBJ digest mismatch for {obj_filename}: "
                        f"got ({act_bytes}, {act_sha[:12]}) != pinned ({exp_bytes}, {exp_sha[:12]})"
                    )

            child_name = f"{bname}__LOD{lod_idx}"
            mesh_obj, bone_vcount = build_lod_mesh_object(
                mesh_name=child_name,
                obj_path=obj_path,
                bone_mat=bone_mat,
                sensor_mat=sensor_mat,
                lod_key=lod_key,
                add_skull_sensors=is_head_sensor,
                ref_pos=list(mref.get("pos", [0.0, 0.0, 0.0])),
                ref_quat=list(mref.get("quat", [1.0, 0.0, 0.0, 0.0])),
            )
            mesh_obj.parent = parent_empty
            mesh_obj.matrix_parent_inverse = Matrix.Identity(4)
            mesh_obj.location = (0.0, 0.0, 0.0)
            mesh_obj.rotation_mode = "QUATERNION"
            mesh_obj.rotation_quaternion = Quaternion((1.0, 0.0, 0.0, 0.0))
            mesh_obj.scale = (1.0, 1.0, 1.0)

            lod_total_tris[lod_key] += len(mesh_obj.data.polygons)
            lod_total_verts[lod_key] += len(mesh_obj.data.vertices)
            lod_objs_meta.append((mesh_obj, bone_vcount, is_head_sensor))
            if lod_key == "lod0":
                lod0_objs.append(mesh_obj)

    bpy.context.view_layer.update()

    # 3. Bake standing assembled-skeleton BVH contact AO into POINT BYTE_COLOR (COLOR_0)
    skeleton_bvh, skel_min_z, skel_max_z, godot_aabb_span = build_standing_skeleton_bvh(lod0_objs)
    for mesh_obj, bone_vcount, has_sensors in lod_objs_meta:
        bake_assembled_skeleton_ao(
            obj=mesh_obj,
            bone_vert_count=bone_vcount,
            has_skull_sensors=has_sensors,
            skeleton_bvh=skeleton_bvh,
            skel_min_z=skel_min_z,
            skel_max_z=skel_max_z,
        )

    # 4. Export full hierarchy + all 258 LOD meshes cleanly to binary GLB
    out_glb.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(
        filepath=str(out_glb),
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=False,
        export_normals=True,
        export_colors=True,
        export_texcoords=False,
        export_materials="EXPORT",
        export_animations=False,
        export_draco_mesh_compression_enable=False,
    )

    # 5. Binary GLB inspection & strict 2.0 MiB budget enforcement
    stats = inspect_glb_binary(out_glb)
    glb_bytes = stats["total_bytes"]
    glb_sha = sha256_file(out_glb)

    print(
        f"[anthro-glb] bodies={len(bodies)} visual={visual_body_count} "
        f"lod_meshes={len(lod_objs_meta)} | tris={lod_total_tris['lod0']}/"
        f"{lod_total_tris['lod1']}/{lod_total_tris['lod2']} | "
        f"verts={lod_total_verts['lod0']}/{lod_total_verts['lod1']}/{lod_total_verts['lod2']}"
    )
    print(
        f"[anthro-glb] size={glb_bytes} B ({glb_bytes / (1024.0 * 1024.0):.3f} MiB / "
        f"2.000 MiB) | json={stats['json_chunk_bytes']} B | bin={stats['bin_chunk_bytes']} B | "
        f"attrs={stats['attr_bytes']}"
    )
    print(
        f"[anthro-glb] materials={stats['material_names']} | images={stats['image_count']} | "
        f"primitives={stats['primitive_count']} | missing_color={len(stats['missing_color_primitives'])}"
    )

    if stats["missing_color_primitives"]:
        raise RuntimeError(f"Primitives missing COLOR_0: {stats['missing_color_primitives'][:10]}")
    if stats["image_count"] != 0:
        raise RuntimeError(f"Unexpected embedded images in endoskeleton GLB: {stats['image_count']}")
    if glb_bytes > MAX_GLB_BYTES:
        print(
            f"ERROR: anthro01_endoskeleton.glb ({glb_bytes} B) exceeds 2.0 MiB budget ({MAX_GLB_BYTES} B)!",
            file=sys.stderr,
        )
        return 1

    # 6. Write deterministic build report (zero host paths, pure ASCII, sorted keys)
    report: dict[str, Any] = {
        "blender_version": bpy.app.version_string.split()[0],
        "body_count": len(bodies),
        "budget_bytes": MAX_GLB_BYTES,
        "bytes": glb_bytes,
        "glb_res_path": "res://assets/anthro/anthro01_endoskeleton.glb",
        "lod_mesh_count": len(lod_objs_meta),
        "lod_total_tris": lod_total_tris,
        "lod_total_verts": lod_total_verts,
        "materials": stats["material_names"],
        "primitive_count": stats["primitive_count"],
        "rig_manifest_sha256": sha256_file(rig_manifest_path),
        "schema": REPORT_SCHEMA,
        "sha256": glb_sha,
        "standing_aabb_godot_m": list(godot_aabb_span),
        "visual_body_count": visual_body_count,
    }
    report_text = json.dumps(report, indent=2, sort_keys=True, ensure_ascii=True) + "\n"
    for token in FORBIDDEN_HOST_TOKENS:
        if token in report_text:
            raise ValueError(f"Forbidden host path token {token!r} found in anthro-glb-report.json")
    write_bytes_atomic(report_out, report_text.encode("ascii"))
    print(f"[anthro-glb] wrote {report_out.name} (sha256={glb_sha[:12]}...)")

    # 7. Optional Cycles studio sanity renders directly from re-imported GLB
    if args.renders_dir is not None:
        render_cycles_sanity_views(out_glb, args.renders_dir.resolve())

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
