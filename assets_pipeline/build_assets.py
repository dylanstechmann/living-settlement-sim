#!/usr/bin/env python3
"""Headless Blender 4.0.2 PBR .glb asset pipeline for living-settlement-sim.

Ingests read-only sibling-repository CAD .glb models (when present) and builds
bespoke PBR architectural/industrial/lab modules with:
  - Exact metric bottom-center normalization (Godot Y-up: min_y = 0, centered X/Z)
  - Per-module deterministic raycast + floor-contact baked vertex AO (glTF COLOR_0)
  - 3-tier explicit LOD Mesh children inside every .glb:
      LOD0_High, LOD1_Medium, LOD2_Low
  - Deterministic build report (`project/data/tier1-build-report.json`) with
    SHA-256 checksums, byte counts, LOD triangle counts, and zero host paths.

Usage:
  blender --background --factory-startup --python assets_pipeline/build_assets.py -- \
    [--out-dir project/assets/tier1] \
    [--report-out project/data/tier1-build-report.json] \
    [--sibling-root ..] \
    [--only asset_id1,asset_id2]
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import sys
from pathlib import Path
from typing import Any, Callable

import bmesh
import bpy
from mathutils import Euler, Matrix, Vector
from mathutils.bvhtree import BVHTree

REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_SIBLING_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_CATALOG = REPO_ROOT / "project" / "data" / "catalog.json"
DEFAULT_MANIFEST = REPO_ROOT / "project" / "data" / "assets-manifest.json"
DEFAULT_OUT_DIR = REPO_ROOT / "project" / "assets" / "tier1"
DEFAULT_REPORT_OUT = REPO_ROOT / "project" / "data" / "tier1-build-report.json"

MAX_TOTAL_PACK_BYTES = int(3.5 * 1024 * 1024)
LOD_DISTANCES_M = [0.0, 14.0, 28.0]

# Ordered list of all 20 Milestone 3 Tier-1 PBR assets.
TIER1_ASSET_IDS: list[str] = [
    "bioprinting_bench",
    "regen_incubator_bench",
    "artificial_womb_bench",
    "diaper_machine_m01_gantry",
    "lab_workbench",
    "drone_printer_r2",
    "hydro_rack_4tier",
    "battery_cabinet_20kwh",
    "solar_panel_row_5kw",
    "water_cistern_200l",
    "kitchen_galley",
    "robot_charger_pad",
    "air_scrubber_unit",
    "surface_shed_module",
    "storage_shelf",
    "partition_wall_4m",
    "grow_led_bar",
    "weightlifting_rack",
    "animal_pen_shelter",
    "drone_part_tag_enclosure",
]

DEFAULT_SIZE_M: dict[str, list[float]] = {
    "bioprinting_bench": [2.4, 1.35, 1.1],
    "regen_incubator_bench": [2.2, 1.45, 1.0],
    "artificial_womb_bench": [2.6, 1.5, 1.2],
    "diaper_machine_m01_gantry": [1.8, 1.3, 1.0],
    "lab_workbench": [2.2, 0.95, 1.0],
    "drone_printer_r2": [0.8, 1.4, 0.8],
    "hydro_rack_4tier": [2.4, 2.3, 0.9],
    "battery_cabinet_20kwh": [1.0, 2.0, 0.8],
    "solar_panel_row_5kw": [4.8, 1.3, 2.2],
    "water_cistern_200l": [1.1, 1.4, 1.1],
    "kitchen_galley": [3.2, 1.1, 1.2],
    "robot_charger_pad": [1.4, 0.18, 1.4],
    "air_scrubber_unit": [1.0, 1.8, 0.9],
    "surface_shed_module": [4.5, 3.2, 3.8],
    "storage_shelf": [1.8, 2.1, 0.7],
    "partition_wall_4m": [4.0, 3.6, 0.25],
    "grow_led_bar": [2.2, 0.15, 0.4],
    "weightlifting_rack": [1.6, 2.2, 1.3],
    "animal_pen_shelter": [4.2, 2.2, 3.0],
    "drone_part_tag_enclosure": [0.051, 0.016, 0.091],
}

# Material palette: (hex_srgb, metallic, roughness, emission_hex_or_None, emission_strength, alpha)
MATERIAL_SPECS: dict[str, tuple[str, float, float, str | None, float, float]] = {
    "stainless_steel": ("#b8c2cc", 0.82, 0.30, None, 0.0, 1.0),
    "dark_steel": ("#2f3740", 0.76, 0.42, None, 0.0, 1.0),
    "anodized_aluminum": ("#c4ccd4", 0.80, 0.32, None, 0.0, 1.0),
    "galvanized_steel": ("#8e9aa4", 0.72, 0.44, None, 0.0, 1.0),
    "powder_slate": ("#33475c", 0.28, 0.46, None, 0.0, 1.0),
    "powder_light": ("#cfd7df", 0.12, 0.42, None, 0.0, 1.0),
    "powder_olive": ("#566750", 0.16, 0.68, None, 0.0, 1.0),
    "roof_slate": ("#3d493c", 0.24, 0.62, None, 0.0, 1.0),
    "copper_bus": ("#ca7642", 0.90, 0.26, None, 0.0, 1.0),
    "brass_valve": ("#cca43e", 0.86, 0.30, None, 0.0, 1.0),
    "hdpe_blue": ("#2c6f90", 0.02, 0.42, None, 0.0, 1.0),
    "pvc_white": ("#dee5eb", 0.0, 0.38, None, 0.0, 1.0),
    "panel_warm": ("#d0d6dc", 0.02, 0.62, None, 0.0, 1.0),
    "foliage_green": ("#388644", 0.0, 0.68, None, 0.0, 1.0),
    "foliage_dark": ("#296934", 0.0, 0.72, None, 0.0, 1.0),
    "silicon_cell": ("#15273e", 0.34, 0.20, None, 0.0, 1.0),
    "glass_tinted": ("#5c7c8a", 0.10, 0.12, None, 0.0, 0.42),
    "safety_amber": ("#d99224", 0.10, 0.42, None, 0.0, 1.0),
    "hazard_red": ("#c23b2b", 0.08, 0.44, None, 0.0, 1.0),
    "timber_warm": ("#7d6144", 0.0, 0.78, None, 0.0, 1.0),
    "timber_dark": ("#5c4631", 0.0, 0.82, None, 0.0, 1.0),
    "pla_cobalt": ("#1f4bb8", 0.0, 0.45, None, 0.0, 1.0),
    "petg_teal": ("#1d6b7d", 0.0, 0.36, None, 0.0, 1.0),
    "led_grow_emissive": ("#f6e8ff", 0.0, 0.25, "#f2d8ff", 1.5, 1.0),
    "screen_teal_emissive": ("#16444c", 0.05, 0.22, "#24c6b5", 0.85, 1.0),
    "bin_blue": ("#33628a", 0.04, 0.48, None, 0.0, 1.0),
    "bin_orange": ("#c8742b", 0.04, 0.48, None, 0.0, 1.0),
    "bin_grey": ("#6c7782", 0.08, 0.50, None, 0.0, 1.0),
    "rubber_black": ("#1e2329", 0.05, 0.58, None, 0.0, 1.0),
    "induction_glass": ("#192026", 0.08, 0.16, None, 0.0, 1.0),
    "concrete_curb": ("#7b8288", 0.0, 0.84, None, 0.0, 1.0),
}

# Precomputed deterministic 16-ray Fibonacci hemisphere directions (normal = +Z).
def _build_hemisphere_dirs(n: int = 16) -> list[Vector]:
    dirs: list[Vector] = []
    golden_angle = math.pi * (3.0 - math.sqrt(5.0))
    for i in range(n):
        z = (i + 0.5) / n
        z = 0.15 + 0.85 * z  # keep rays above tangent plane to avoid grazing self-hits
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


def reset_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)


def create_material(name: str, spec_key: str) -> bpy.types.Material:
    if name in bpy.data.materials:
        return bpy.data.materials[name]
    hex_col, metallic, roughness, em_hex, em_str, alpha = MATERIAL_SPECS[spec_key]
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf is not None:
        bsdf.inputs["Base Color"].default_value = hex_to_linear_rgba(hex_col, 1.0)
        bsdf.inputs["Metallic"].default_value = metallic
        bsdf.inputs["Roughness"].default_value = roughness
        bsdf.inputs["Alpha"].default_value = alpha
        if em_hex is not None and em_str > 0.0:
            bsdf.inputs["Emission Color"].default_value = hex_to_linear_rgba(em_hex, 1.0)
            bsdf.inputs["Emission Strength"].default_value = em_str
    if alpha < 0.99:
        mat.blend_method = "BLEND"
        mat.use_backface_culling = False
    else:
        mat.use_backface_culling = True
    return mat


class MeshBuilder:
    """Deterministic multi-material bmesh builder for a single LOD mesh."""

    def __init__(self, name: str) -> None:
        self.name = name
        self.bm = bmesh.new()
        self.materials: list[bpy.types.Material] = []
        self._mat_index: dict[str, int] = {}

    def mat(self, spec_key: str) -> int:
        if spec_key not in self._mat_index:
            m = create_material(f"PBR_{spec_key}", spec_key)
            self._mat_index[spec_key] = len(self.materials)
            self.materials.append(m)
        return self._mat_index[spec_key]

    def _assign_mat(self, faces: list[bmesh.types.BMFace], mat_idx: int) -> None:
        for f in faces:
            f.material_index = mat_idx

    def add_box(
        self,
        center: tuple[float, float, float],
        size: tuple[float, float, float],
        spec_key: str,
        bevel: float = 0.0,
        rot_euler: tuple[float, float, float] = (0.0, 0.0, 0.0),
    ) -> None:
        sx, sy, sz = size
        if sx <= 1e-6 or sy <= 1e-6 or sz <= 1e-6:
            return
        mat_idx = self.mat(spec_key)
        ret = bmesh.ops.create_cube(self.bm, size=1.0)
        verts = ret["verts"]
        # Scale to exact box dimensions first so bevel width is isotropic in meters
        scale_m = Matrix.Diagonal((sx, sy, sz, 1.0))
        bmesh.ops.transform(self.bm, matrix=scale_m, verts=verts)

        faces_set = {f for v in verts for f in v.link_faces}
        edges_set = {e for v in verts for e in v.link_edges}
        all_verts = list(verts)

        if bevel > 1e-5:
            max_b = min(sx, sy, sz) * 0.24
            bw = min(bevel, max_b)
            if bw > 1e-5:
                bev = bmesh.ops.bevel(
                    self.bm,
                    geom=list(edges_set),
                    offset=bw,
                    offset_type="OFFSET",
                    segments=1,
                    profile=0.5,
                    affect="EDGES",
                    clamp_overlap=True,
                )
                for f in bev.get("faces", []):
                    faces_set.add(f)
                for v in bev.get("verts", []):
                    all_verts.append(v)

        rot_m = Euler(rot_euler, "XYZ").to_matrix().to_4x4()
        trans_m = Matrix.Translation(Vector(center))
        valid_verts = [v for v in set(all_verts) if v.is_valid]
        valid_faces = [f for f in faces_set if f.is_valid]
        bmesh.ops.transform(self.bm, matrix=trans_m @ rot_m, verts=valid_verts)
        self._assign_mat(valid_faces, mat_idx)

    def add_cylinder(
        self,
        center: tuple[float, float, float],
        radius: float,
        height: float,
        segs: int,
        spec_key: str,
        axis: str = "Z",
        r_top: float | None = None,
    ) -> None:
        if radius <= 1e-6 or height <= 1e-6:
            return
        mat_idx = self.mat(spec_key)
        r2 = radius if r_top is None else r_top
        ret = bmesh.ops.create_cone(
            self.bm,
            cap_ends=True,
            cap_tris=False,
            segments=max(5, segs),
            radius1=radius,
            radius2=r2,
            depth=height,
        )
        verts = ret["verts"]
        faces = list({f for v in verts for f in v.link_faces})
        rot_m = Matrix.Identity(4)
        if axis == "X":
            rot_m = Matrix.Rotation(math.pi * 0.5, 4, "Y")
        elif axis == "Y":
            rot_m = Matrix.Rotation(math.pi * 0.5, 4, "X")
        trans_m = Matrix.Translation(Vector(center))
        bmesh.ops.transform(self.bm, matrix=trans_m @ rot_m, verts=verts)
        self._assign_mat(faces, mat_idx)

    def add_beveled_pad(
        self,
        center: tuple[float, float, float],
        bottom_size: tuple[float, float],
        top_size: tuple[float, float],
        height: float,
        spec_key: str,
    ) -> None:
        mat_idx = self.mat(spec_key)
        bw, bd = bottom_size[0] * 0.5, bottom_size[1] * 0.5
        tw, td = top_size[0] * 0.5, top_size[1] * 0.5
        cx, cy, cz = center
        z0 = cz - height * 0.5
        z1 = cz + height * 0.5
        v0 = self.bm.verts.new((cx - bw, cy - bd, z0))
        v1 = self.bm.verts.new((cx + bw, cy - bd, z0))
        v2 = self.bm.verts.new((cx + bw, cy + bd, z0))
        v3 = self.bm.verts.new((cx - bw, cy + bd, z0))
        v4 = self.bm.verts.new((cx - tw, cy - td, z1))
        v5 = self.bm.verts.new((cx + tw, cy - td, z1))
        v6 = self.bm.verts.new((cx + tw, cy + td, z1))
        v7 = self.bm.verts.new((cx - tw, cy + td, z1))
        faces = [
            self.bm.faces.new((v3, v2, v1, v0)),
            self.bm.faces.new((v4, v5, v6, v7)),
            self.bm.faces.new((v0, v1, v5, v4)),
            self.bm.faces.new((v1, v2, v6, v5)),
            self.bm.faces.new((v2, v3, v7, v6)),
            self.bm.faces.new((v3, v0, v4, v7)),
        ]
        self._assign_mat(faces, mat_idx)

    def to_object(self, obj_name: str) -> bpy.types.Object:
        bmesh.ops.recalc_face_normals(self.bm, faces=self.bm.faces)
        bmesh.ops.triangulate(self.bm, faces=self.bm.faces)
        mesh = bpy.data.meshes.new(obj_name)
        self.bm.to_mesh(mesh)
        self.bm.free()
        for m in self.materials:
            mesh.materials.append(m)
        obj = bpy.data.objects.new(obj_name, mesh)
        bpy.context.collection.objects.link(obj)
        return obj


def load_size_map() -> dict[str, list[float]]:
    sizes = {k: list(v) for k, v in DEFAULT_SIZE_M.items()}
    if DEFAULT_MANIFEST.is_file():
        data = json.loads(DEFAULT_MANIFEST.read_text(encoding="utf-8"))
        for aid, entry in data.get("assets", {}).items():
            t0 = entry.get("tier0_procedural", {})
            if "size_m" in t0 and len(t0["size_m"]) == 3:
                sizes[aid] = [float(x) for x in t0["size_m"]]
    if DEFAULT_CATALOG.is_file():
        cat = json.loads(DEFAULT_CATALOG.read_text(encoding="utf-8"))
        for group in ("buildables", "lab_benches"):
            for item in cat.get(group, []):
                if "id" in item and "size_m" in item and len(item["size_m"]) == 3:
                    sizes[item["id"]] = [float(x) for x in item["size_m"]]
    return sizes


# ---------------------------------------------------------------------------
# Sibling CAD Import, Recalibration, Decimation & Joining
# ---------------------------------------------------------------------------


def recalibrate_cad_materials(obj: bpy.types.Object, force_pbr_fix: bool = False, override_spec: str | None = None) -> None:
    if override_spec is not None:
        mat = create_material(f"PBR_{override_spec}", override_spec)
        obj.data.materials.clear()
        obj.data.materials.append(mat)
        for poly in obj.data.polygons:
            poly.material_index = 0
        return

    for idx, mat in enumerate(obj.data.materials):
        if mat is None:
            continue
        if not mat.use_nodes:
            mat.use_nodes = True
        bsdf = mat.node_tree.nodes.get("Principled BSDF")
        if bsdf is None:
            continue
        met = float(bsdf.inputs["Metallic"].default_value)
        rgh = float(bsdf.inputs["Roughness"].default_value)
        alpha = float(bsdf.inputs["Alpha"].default_value)
        # Fix CAD-exported materials that defaulted to metallic=1.0, roughness=1.0
        if force_pbr_fix and met >= 0.98 and rgh >= 0.98:
            bc = bsdf.inputs["Base Color"].default_value
            lum = 0.2126 * bc[0] + 0.7152 * bc[1] + 0.0722 * bc[2]
            if lum > 0.35:
                bsdf.inputs["Metallic"].default_value = 0.65
                bsdf.inputs["Roughness"].default_value = 0.34
            else:
                bsdf.inputs["Metallic"].default_value = 0.22
                bsdf.inputs["Roughness"].default_value = 0.44
        if alpha < 0.99:
            mat.blend_method = "BLEND"
            mat.use_backface_culling = False
        else:
            mat.use_backface_culling = False  # keep safe for CAD thin shells


def import_sibling_cad_mesh(
    glb_path: Path,
    fit_box_xyz: tuple[float, float, float] | None,
    z_base: float,
    center_xy: tuple[float, float] = (0.0, 0.0),
    uniform_scale: float | None = None,
    rot_z_rad: float = 0.0,
    force_pbr_fix: bool = False,
    override_spec: str | None = None,
    name_prefix: str = "CAD",
) -> bpy.types.Object:
    """Import a sibling .glb, bake transforms, join into one mesh, and normalize."""
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=str(glb_path))
    imported = [o for o in bpy.data.objects if o not in before]
    mesh_objs = [o for o in imported if o.type == "MESH" and len(o.data.polygons) > 0]
    if not mesh_objs:
        raise RuntimeError(f"No mesh geometry found in sibling GLB: {glb_path.name}")

    # Bake world transforms directly into vertex coordinates and drop non-mesh empties
    depsgraph = bpy.context.evaluated_depsgraph_get()
    temp_objs: list[bpy.types.Object] = []
    for idx, src in enumerate(mesh_objs):
        eval_obj = src.evaluated_get(depsgraph)
        me = bpy.data.meshes.new_from_object(eval_obj)
        me.transform(src.matrix_world)
        # Remove existing color attributes / UV layers so merged mesh is clean
        while len(me.color_attributes) > 0:
            me.color_attributes.remove(me.color_attributes[0])
        while len(me.uv_layers) > 0:
            me.uv_layers.remove(me.uv_layers[0])
        dup = bpy.data.objects.new(f"{name_prefix}_part_{idx}", me)
        bpy.context.collection.objects.link(dup)
        temp_objs.append(dup)

    for orig in imported:
        bpy.data.objects.remove(orig, do_unlink=True)

    # Join all parts into a single multi-material object
    bpy.ops.object.select_all(action="DESELECT")
    for o in temp_objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = temp_objs[0]
    if len(temp_objs) > 1:
        bpy.ops.object.join()
    joined = bpy.context.view_layer.objects.active
    joined.name = f"{name_prefix}_Joined"

    # Triangulate & weld coincident vertices cleanly so decimation works smoothly
    bm = bmesh.new()
    bm.from_mesh(joined.data)
    min_v = Vector((min(v.co.x for v in bm.verts), min(v.co.y for v in bm.verts), min(v.co.z for v in bm.verts)))
    max_v = Vector((max(v.co.x for v in bm.verts), max(v.co.y for v in bm.verts), max(v.co.z for v in bm.verts)))
    raw_span = max_v - min_v
    weld_dist = max(1e-6, max(raw_span.x, raw_span.y, raw_span.z) * 1e-4)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=weld_dist)
    bmesh.ops.triangulate(bm, faces=bm.faces)

    if abs(rot_z_rad) > 1e-6:
        bmesh.ops.transform(bm, matrix=Matrix.Rotation(rot_z_rad, 4, "Z"), verts=bm.verts)

    # Recompute bounds after rotation
    min_v = Vector((min(v.co.x for v in bm.verts), min(v.co.y for v in bm.verts), min(v.co.z for v in bm.verts)))
    max_v = Vector((max(v.co.x for v in bm.verts), max(v.co.y for v in bm.verts), max(v.co.z for v in bm.verts)))
    dims = max_v - min_v

    if uniform_scale is not None:
        scale = uniform_scale
    elif fit_box_xyz is not None:
        fx, fy, fz = fit_box_xyz
        sx = fx / max(dims.x, 1e-6)
        sy = fy / max(dims.y, 1e-6)
        sz = fz / max(dims.z, 1e-6)
        scale = min(sx, sy, sz)
    else:
        scale = 1.0

    cx = (min_v.x + max_v.x) * 0.5
    cy = (min_v.y + max_v.y) * 0.5
    z0 = min_v.z
    offset = Vector((center_xy[0] - cx * scale, center_xy[1] - cy * scale, z_base - z0 * scale))
    xform = Matrix.Translation(offset) @ Matrix.Diagonal((scale, scale, scale, 1.0))
    bmesh.ops.transform(bm, matrix=xform, verts=bm.verts)
    bm.to_mesh(joined.data)
    bm.free()

    recalibrate_cad_materials(joined, force_pbr_fix=force_pbr_fix, override_spec=override_spec)
    return joined


def decimate_copy(src_obj: bpy.types.Object, target_tris: int, new_name: str) -> bpy.types.Object:
    """Duplicate a mesh object and decimate cleanly down to <= target_tris."""
    mesh_copy = src_obj.data.copy()
    mesh_copy.name = new_name
    obj = bpy.data.objects.new(new_name, mesh_copy)
    bpy.context.collection.objects.link(obj)

    cur_tris = len(obj.data.polygons)
    if cur_tris > target_tris and target_tris >= 12:
        ratio = max(0.06, min(0.98, float(target_tris) / float(cur_tris)))
        mod = obj.modifiers.new(name="Decimate", type="DECIMATE")
        mod.decimate_type = "COLLAPSE"
        mod.ratio = ratio
        mod.use_collapse_triangulate = True
        bpy.ops.object.select_all(action="DESELECT")
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.modifier_apply(modifier=mod.name)

    # Ensure strictly triangulated and topologically valid
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.to_mesh(obj.data)
    bm.free()
    obj.data.validate(verbose=False, clean_customdata=False)
    return obj


def join_objects(objs: list[bpy.types.Object], out_name: str) -> bpy.types.Object:
    objs = [o for o in objs if o is not None and o.type == "MESH" and len(o.data.polygons) > 0]
    if not objs:
        raise RuntimeError(f"No mesh objects to join for {out_name}")
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    if len(objs) > 1:
        bpy.ops.object.join()
    res = bpy.context.view_layer.objects.active
    res.name = out_name
    res.data.name = out_name
    # Strip any UVs so export stays lean
    while len(res.data.uv_layers) > 0:
        res.data.uv_layers.remove(res.data.uv_layers[0])
    return res


def bake_vertex_ao(obj: bpy.types.Object) -> None:
    """Compute deterministic raycast + ground-contact vertex AO into glTF COLOR_0."""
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

    # Accumulate per-corner raycast AO onto POINT domain so smooth meshes keep shared vertices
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


def measure_bounds_blender(obj: bpy.types.Object) -> tuple[Vector, Vector]:
    verts = obj.data.vertices
    min_v = Vector((min(v.co.x for v in verts), min(v.co.y for v in verts), min(v.co.z for v in verts)))
    max_v = Vector((max(v.co.x for v in verts), max(v.co.y for v in verts), max(v.co.z for v in verts)))
    return min_v, max_v


def normalize_lods_bottom_center(lods: list[bpy.types.Object]) -> tuple[float, float, float]:
    """Normalize LOD0 to bottom-center (min_z=0, center_xy=0) and shift LOD1/LOD2 to match."""
    min0, max0 = measure_bounds_blender(lods[0])
    shift0 = Vector((-(min0.x + max0.x) * 0.5, -(min0.y + max0.y) * 0.5, -min0.z))
    for i, obj in enumerate(lods):
        bm = bmesh.new()
        bm.from_mesh(obj.data)
        if i == 0:
            s = shift0
        else:
            mi, ma = measure_bounds_blender(obj)
            s = Vector((-(mi.x + ma.x) * 0.5, -(mi.y + ma.y) * 0.5, -mi.z))
        bmesh.ops.transform(bm, matrix=Matrix.Translation(s), verts=bm.verts)
        bmesh.ops.triangulate(bm, faces=bm.faces)
        bm.to_mesh(obj.data)
        bm.free()
        obj.data.validate(verbose=False, clean_customdata=False)
        obj.location = (0.0, 0.0, 0.0)
        obj.rotation_euler = (0.0, 0.0, 0.0)
        obj.scale = (1.0, 1.0, 1.0)

    min_f, max_f = measure_bounds_blender(lods[0])
    dims = max_f - min_f
    # Return Godot Y-up [W, H, D] = Blender [X, Z, Y]
    return (round(dims.x, 4), round(dims.z, 4), round(dims.y, 4))


def enforce_lod_monotonicity(lods: list[bpy.types.Object]) -> list[bpy.types.Object]:
    """Ensure tri(LOD0) >= tri(LOD1) >= tri(LOD2) > 0."""
    t0 = len(lods[0].data.polygons)
    t1 = len(lods[1].data.polygons)
    t2 = len(lods[2].data.polygons)
    if t1 > t0:
        old = lods[1]
        old_mesh = old.data
        bpy.data.objects.remove(old, do_unlink=True)
        if old_mesh is not None and old_mesh.users == 0:
            bpy.data.meshes.remove(old_mesh)
        lods[1] = decimate_copy(lods[0], max(12, int(t0 * 0.55)), "LOD1_Medium")
        t1 = len(lods[1].data.polygons)
    if t2 > t1:
        old = lods[2]
        old_mesh = old.data
        bpy.data.objects.remove(old, do_unlink=True)
        if old_mesh is not None and old_mesh.users == 0:
            bpy.data.meshes.remove(old_mesh)
        lods[2] = decimate_copy(lods[1], max(12, int(t1 * 0.45)), "LOD2_Low")
    return lods


# ---------------------------------------------------------------------------
# Reusable Architectural Plinths / Lab Bench Sub-Assemblies
# ---------------------------------------------------------------------------


def build_lab_bench_plinth(
    mb: MeshBuilder,
    w: float,
    d: float,
    top_z: float,
    detail: int,
    frame_mat: str = "dark_steel",
    top_mat: str = "stainless_steel",
    cabinet_mat: str | None = None,
) -> None:
    """Build a crisp lab workbench or cabinet base from z=0 up to z=top_z."""
    bev = 0.008 if detail == 0 else 0.0
    top_t = 0.055
    # Worktop slab
    mb.add_box((0.0, 0.0, top_z - top_t * 0.5), (w, d, top_t), top_mat, bevel=bev)

    if cabinet_mat is not None:
        # Enclosed cleanroom cabinet with recessed toe-kick & front drawers
        kick_h = 0.09
        mb.add_box((0.0, 0.02, kick_h * 0.5), (w - 0.08, d - 0.10, kick_h), frame_mat)
        cab_h = top_z - top_t - kick_h
        mb.add_box((0.0, 0.0, kick_h + cab_h * 0.5), (w - 0.04, d - 0.04, cab_h), cabinet_mat, bevel=bev * 0.6)
        if detail <= 1:
            n_bays = 3 if w >= 2.0 else 2
            bay_w = (w - 0.16) / n_bays
            for i in range(n_bays):
                bx = -((n_bays - 1) * 0.5) * bay_w + i * bay_w
                # Drawer/door faces on front (-Y in Blender -> +Z in Godot)
                mb.add_box(
                    (bx, -(d * 0.5 - 0.01), kick_h + cab_h * 0.52),
                    (bay_w - 0.04, 0.024, cab_h - 0.08),
                    "powder_light",
                    bevel=bev * 0.4,
                )
                if detail == 0:
                    mb.add_box(
                        (bx, -(d * 0.5 + 0.012), kick_h + cab_h * 0.78),
                        (bay_w * 0.42, 0.02, 0.022),
                        "stainless_steel",
                    )
    else:
        # Open 4-leg stainless lab frame with lower utility shelf
        leg_s = 0.055
        leg_h = top_z - top_t
        lx = w * 0.5 - leg_s * 0.75
        ly = d * 0.5 - leg_s * 0.75
        for sx in (-lx, lx):
            for sy in (-ly, ly):
                mb.add_box((sx, sy, leg_h * 0.5), (leg_s, leg_s, leg_h), frame_mat)
                if detail == 0:
                    mb.add_box((sx, sy, 0.012), (leg_s * 1.45, leg_s * 1.45, 0.024), "rubber_black")
        # Lower shelf & upper apron rails
        shelf_z = 0.18
        mb.add_box((0.0, 0.0, shelf_z), (w - 0.08, d - 0.08, 0.035), top_mat)
        if detail <= 1:
            apron_z = top_z - top_t - 0.035
            mb.add_box((0.0, -ly, apron_z), (w - leg_s * 2.0, 0.035, 0.06), frame_mat)
            mb.add_box((0.0, ly, apron_z), (w - leg_s * 2.0, 0.035, 0.06), frame_mat)


# ---------------------------------------------------------------------------
# Asset Builders (All 20 Tier-1 Assets)
# ---------------------------------------------------------------------------


def build_cad_bench_asset(
    asset_id: str,
    size_m: list[float],
    sibling_root: Path,
    cad_entries: list[dict[str, Any]],
    plinth_fn: Callable[[MeshBuilder, float, float, float, int], None],
    fallback_top_fn: Callable[[MeshBuilder, float, float, float, int], None],
    lod_budgets: tuple[int, int, int] = (3200, 1400, 560),
) -> tuple[list[bpy.types.Object], str, list[str]]:
    w, h, d = size_m[0], size_m[1], size_m[2]
    all_exist = all((sibling_root / entry["rel_path"]).is_file() for entry in cad_entries)
    imported_sources: list[str] = []

    if all_exist:
        cad_base_objs: list[bpy.types.Object] = []
        for idx, entry in enumerate(cad_entries):
            p = sibling_root / entry["rel_path"]
            imported_sources.append(entry["rel_path"])
            cad_obj = import_sibling_cad_mesh(
                glb_path=p,
                fit_box_xyz=entry.get("fit_box_xyz"),
                z_base=entry["z_base"],
                center_xy=entry.get("center_xy", (0.0, 0.0)),
                uniform_scale=entry.get("uniform_scale"),
                rot_z_rad=entry.get("rot_z_rad", 0.0),
                force_pbr_fix=entry.get("force_pbr_fix", False),
                override_spec=entry.get("override_spec"),
                name_prefix=f"{asset_id}_cad{idx}",
            )
            cad_base_objs.append(cad_obj)

        cad_merged = join_objects(cad_base_objs, f"{asset_id}_CAD_Full")
        lods: list[bpy.types.Object] = []
        lod_names = ("LOD0_High", "LOD1_Medium", "LOD2_Low")
        for detail, (lname, budget) in enumerate(zip(lod_names, lod_budgets)):
            cad_lod = decimate_copy(cad_merged, budget, f"{asset_id}_cad_lod{detail}")
            mb = MeshBuilder(f"{asset_id}_plinth_lod{detail}")
            plinth_fn(mb, w, d, h, detail)
            if len(mb.bm.faces) > 0:
                plinth_obj = mb.to_object(f"{asset_id}_plinth_{detail}")
                merged = join_objects([plinth_obj, cad_lod], lname)
            else:
                mb.bm.free()
                cad_lod.name = lname
                cad_lod.data.name = lname
                merged = cad_lod
            lods.append(merged)
        bpy.data.objects.remove(cad_merged, do_unlink=True)
        return lods, "sibling_cad_import", imported_sources

    # Clean procedural fallback when sibling repos are absent
    lods = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"{asset_id}_{lname}")
        plinth_fn(mb, w, d, h, detail)
        fallback_top_fn(mb, w, d, h, detail)
        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 1. bioprinting_bench
def build_bioprinting_bench(size_m: list[float], sibling_root: Path):
    w, h, d = size_m
    top_z = 0.68

    def plinth(mb: MeshBuilder, bw: float, bd: float, bh: float, detail: int) -> None:
        build_lab_bench_plinth(mb, bw, bd, top_z, detail, frame_mat="dark_steel", top_mat="stainless_steel")
        # Side reagent tray & specimen dish caddy on right & left bench edges
        if detail <= 1:
            mb.add_box((bw * 0.36, 0.0, top_z + 0.03), (0.36, 0.56, 0.06), "powder_light", bevel=0.004 if detail == 0 else 0.0)
            mb.add_box((-bw * 0.36, -0.10, top_z + 0.09), (0.34, 0.32, 0.18), "powder_slate", bevel=0.005 if detail == 0 else 0.0)
            mb.add_box((-bw * 0.36, -0.265, top_z + 0.11), (0.26, 0.012, 0.10), "screen_teal_emissive")
        if detail == 0:
            for vy in (-0.16, 0.0, 0.16):
                mb.add_cylinder((bw * 0.36, vy, top_z + 0.10), 0.032, 0.09, 10, "glass_tinted")

    def fallback_top(mb: MeshBuilder, bw: float, bd: float, bh: float, detail: int) -> None:
        top_h = bh - top_z
        mb.add_box((0.0, 0.0, top_z + top_h * 0.5), (bw * 0.52, bd * 0.72, top_h), "powder_light")
        mb.add_box((0.0, 0.0, top_z + top_h * 0.65), (bw * 0.42, 0.08, 0.08), "anodized_aluminum")

    return build_cad_bench_asset(
        "bioprinting_bench",
        size_m,
        sibling_root,
        cad_entries=[
            {
                "rel_path": "bioprinting-workbench/assets/bioprinter.glb",
                "fit_box_xyz": (1.15, 0.92, h - top_z),
                "z_base": top_z,
                "center_xy": (0.0, 0.02),
            }
        ],
        plinth_fn=plinth,
        fallback_top_fn=fallback_top,
        lod_budgets=(2400, 1050, 440),
    )


# 2. regen_incubator_bench
def build_regen_incubator_bench(size_m: list[float], sibling_root: Path):
    w, h, d = size_m
    top_z = 0.72

    def plinth(mb: MeshBuilder, bw: float, bd: float, bh: float, detail: int) -> None:
        build_lab_bench_plinth(mb, bw, bd, top_z, detail, frame_mat="dark_steel", top_mat="stainless_steel", cabinet_mat="powder_slate")
        # Assay workstation monitor on right countertop
        if detail <= 1:
            mb.add_box((bw * 0.30, 0.08, top_z + 0.03), (0.38, 0.28, 0.06), "dark_steel")
            mb.add_box((bw * 0.30, 0.10, top_z + 0.16), (0.06, 0.06, 0.20), "anodized_aluminum")
            mb.add_box((bw * 0.30, 0.06, top_z + 0.30), (0.48, 0.04, 0.30), "dark_steel", bevel=0.005 if detail == 0 else 0.0)
            mb.add_box((bw * 0.30, 0.038, top_z + 0.30), (0.43, 0.01, 0.25), "screen_teal_emissive")

    def fallback_top(mb: MeshBuilder, bw: float, bd: float, bh: float, detail: int) -> None:
        top_h = bh - top_z
        mb.add_box((-bw * 0.18, 0.0, top_z + top_h * 0.5), (bw * 0.45, bd * 0.78, top_h), "powder_light")

    return build_cad_bench_asset(
        "regen_incubator_bench",
        size_m,
        sibling_root,
        cad_entries=[
            {
                "rel_path": "bioprinting-workbench/assets/incubator.glb",
                "fit_box_xyz": (1.05, 0.86, h - top_z),
                "z_base": top_z,
                "center_xy": (-0.28, 0.0),
            }
        ],
        plinth_fn=plinth,
        fallback_top_fn=fallback_top,
        lod_budgets=(2000, 880, 360),
    )


# 3. artificial_womb_bench
def build_artificial_womb_bench(size_m: list[float], sibling_root: Path):
    w, h, d = size_m
    top_z = 0.78

    def plinth(mb: MeshBuilder, bw: float, bd: float, bh: float, detail: int) -> None:
        build_lab_bench_plinth(mb, bw, bd, top_z, detail, frame_mat="dark_steel", top_mat="stainless_steel")
        # Redundant Bus-A & Bus-B transient failover power enclosures under bench
        bus_h = 0.42
        for sx in (-bw * 0.31, bw * 0.31):
            mb.add_box((sx, 0.0, 0.20 + bus_h * 0.5), (0.52, bd * 0.64, bus_h), "powder_slate", bevel=0.006 if detail == 0 else 0.0)
            if detail <= 1:
                mb.add_box((sx, -(bd * 0.32 + 0.008), 0.20 + bus_h * 0.72), (0.34, 0.012, 0.07), "screen_teal_emissive")
                mb.add_box((sx, -(bd * 0.32 + 0.01), 0.20 + bus_h * 0.35), (0.14, 0.02, 0.05), "copper_bus")
        # Overhead rear fluid manifold arch linking perfusion chamber & pump
        if detail <= 1:
            mb.add_box((0.0, bd * 0.38, top_z + 0.34), (0.05, 0.05, 0.68), "anodized_aluminum")
            mb.add_box((0.0, bd * 0.38, bh - 0.04), (1.45, 0.06, 0.06), "anodized_aluminum")
            mb.add_box((0.0, bd * 0.35, bh - 0.04), (0.65, 0.02, 0.04), "screen_teal_emissive")

    def fallback_top(mb: MeshBuilder, bw: float, bd: float, bh: float, detail: int) -> None:
        top_h = bh - top_z
        mb.add_box((-0.35, 0.0, top_z + top_h * 0.45), (1.1, 0.82, top_h * 0.9), "glass_tinted")
        mb.add_box((0.72, 0.0, top_z + top_h * 0.34), (0.62, 0.52, top_h * 0.68), "powder_light")

    return build_cad_bench_asset(
        "artificial_womb_bench",
        size_m,
        sibling_root,
        cad_entries=[
            {
                "rel_path": "bioprinting-workbench/assets/perfusion_chamber.glb",
                "fit_box_xyz": (1.28, 0.94, h - top_z),
                "z_base": top_z,
                "center_xy": (-0.36, -0.02),
            },
            {
                "rel_path": "bioprinting-workbench/assets/perfusion_pump.glb",
                "fit_box_xyz": (0.88, 0.72, (h - top_z) * 0.78),
                "z_base": top_z,
                "center_xy": (0.72, -0.02),
            },
        ],
        plinth_fn=plinth,
        fallback_top_fn=fallback_top,
        lod_budgets=(2600, 1150, 480),
    )


# 4. diaper_machine_m01_gantry
def build_diaper_machine_m01_gantry(size_m: list[float], sibling_root: Path):
    w, h, d = size_m
    top_z = 0.62

    def plinth(mb: MeshBuilder, bw: float, bd: float, bh: float, detail: int) -> None:
        build_lab_bench_plinth(mb, bw, bd, top_z, detail, frame_mat="dark_steel", top_mat="powder_light", cabinet_mat="powder_slate")
        # Side supply cartridge bin on right end
        if detail <= 1:
            mb.add_box((bw * 0.40, 0.0, top_z + 0.14), (0.28, 0.42, 0.28), "pvc_white", bevel=0.005 if detail == 0 else 0.0)
            mb.add_box((bw * 0.40, -(0.21 + 0.006), top_z + 0.16), (0.18, 0.012, 0.06), "safety_amber")

    def fallback_top(mb: MeshBuilder, bw: float, bd: float, bh: float, detail: int) -> None:
        top_h = bh - top_z
        mb.add_box((-0.65, 0.0, top_z + top_h * 0.5), (0.09, 0.09, top_h), "anodized_aluminum")
        mb.add_box((0.55, 0.0, top_z + top_h * 0.5), (0.09, 0.09, top_h), "anodized_aluminum")
        mb.add_box((-0.05, 0.0, bh - 0.06), (1.30, 0.14, 0.12), "anodized_aluminum")

    return build_cad_bench_asset(
        "diaper_machine_m01_gantry",
        size_m,
        sibling_root,
        cad_entries=[
            {
                "rel_path": "diaper-changing-machines/cad-studies/m01-gantry/builds/baseline-e9dbe12ab861/assembly.glb",
                "fit_box_xyz": (1.18, 0.88, h - top_z),
                "z_base": top_z,
                "center_xy": (-0.12, 0.0),
                "force_pbr_fix": True,
            }
        ],
        plinth_fn=plinth,
        fallback_top_fn=fallback_top,
        lod_budgets=(2600, 1150, 480),
    )


# 5. lab_workbench
def build_lab_workbench(size_m: list[float], sibling_root: Path):
    w, h, d = size_m
    top_z = 0.62

    def plinth(mb: MeshBuilder, bw: float, bd: float, bh: float, detail: int) -> None:
        build_lab_bench_plinth(mb, bw, bd, top_z, detail, frame_mat="stainless_steel", top_mat="stainless_steel")
        # Rear stainless backsplash lip
        mb.add_box((0.0, bd * 0.5 - 0.025, top_z + 0.06), (bw, 0.04, 0.12), "stainless_steel")
        # Left assay tray & glassware stand
        if detail <= 1:
            mb.add_box((-bw * 0.28, -0.05, top_z + 0.02), (0.62, 0.44, 0.04), "powder_slate")
            mb.add_box((-bw * 0.02, 0.12, top_z + 0.09), (0.32, 0.24, 0.18), "powder_light")
            mb.add_box((-bw * 0.02, 0.0, top_z + 0.11), (0.22, 0.01, 0.08), "screen_teal_emissive")
        if detail == 0:
            for bx in (-bw * 0.38, -bw * 0.28, -bw * 0.18):
                mb.add_cylinder((bx, -0.06, top_z + 0.11), 0.038, 0.14, 10, "glass_tinted")

    def fallback_top(mb: MeshBuilder, bw: float, bd: float, bh: float, detail: int) -> None:
        top_h = bh - top_z
        mb.add_box((bw * 0.28, 0.0, top_z + 0.03), (0.24, 0.28, 0.06), "dark_steel")
        mb.add_box((bw * 0.28, 0.08, top_z + top_h * 0.55), (0.08, 0.10, top_h * 0.85), "powder_light")

    return build_cad_bench_asset(
        "lab_workbench",
        size_m,
        sibling_root,
        cad_entries=[
            {
                "rel_path": "bioprinting-workbench/assets/microscope.glb",
                "fit_box_xyz": (0.48, 0.48, h - top_z),
                "z_base": top_z,
                "center_xy": (0.58, -0.04),
            }
        ],
        plinth_fn=plinth,
        fallback_top_fn=fallback_top,
        lod_budgets=(1800, 800, 340),
    )


# 6. drone_printer_r2
def build_drone_printer_r2(size_m: list[float], sibling_root: Path):
    w, h, d = size_m
    bed_z = 0.72
    shelf_z = 0.50

    def plinth(mb: MeshBuilder, bw: float, bd: float, bh: float, detail: int) -> None:
        bev = 0.006 if detail == 0 else 0.0
        post = 0.042
        # Lower electronics base cabinet (z=0..0.48)
        mb.add_box((0.0, 0.0, 0.24), (bw, bd, 0.48), "dark_steel", bevel=bev)
        # Front status screen & safety orange accent strip
        mb.add_box((0.0, -(bd * 0.5 + 0.004), 0.42), (bw * 0.82, 0.012, 0.05), "safety_amber")
        if detail <= 1:
            mb.add_box((-0.14, -(bd * 0.5 + 0.006), 0.30), (0.24, 0.014, 0.13), "screen_teal_emissive")
            # Lower inspection tray shelf at z=0.48..0.50
            mb.add_box((0.0, 0.0, 0.49), (bw - 0.06, bd - 0.06, 0.02), "stainless_steel")
        # 4 CoreXY anodized aluminum vertical corner extrusions (z=0.48..bh)
        frame_h = bh - 0.48
        px = bw * 0.5 - post * 0.5
        py = bd * 0.5 - post * 0.5
        for sx in (-px, px):
            for sy in (-py, py):
                mb.add_box((sx, sy, 0.48 + frame_h * 0.5), (post, post, frame_h), "anodized_aluminum")
        # Top perimeter header box & gantry cap
        mb.add_box((0.0, 0.0, bh - 0.045), (bw, bd, 0.09), "dark_steel", bevel=bev)
        mb.add_box((0.0, -(bd * 0.5 + 0.004), bh - 0.045), (bw * 0.86, 0.01, 0.03), "safety_amber")
        # Heated 220mm PEI build plate + Z-carriage platform
        mb.add_box((0.0, 0.0, bed_z - 0.025), (0.34, 0.34, 0.03), "dark_steel")
        mb.add_box((0.0, 0.0, bed_z - 0.006), (0.30, 0.30, 0.012), "copper_bus")
        # CoreXY gantry rails + extruder toolhead above print bed
        mb.add_box((0.0, 0.0, 1.12), (bw - 0.10, 0.045, 0.045), "anodized_aluminum")
        mb.add_box((-0.02, 0.0, 1.04), (0.11, 0.11, 0.14), "safety_amber", bevel=bev * 0.5)
        if detail <= 1:
            # Side/back tinted acrylic enclosure panels
            mb.add_box((0.0, bd * 0.5 - 0.015, 0.90), (bw - 0.10, 0.014, 0.78), "glass_tinted")
            mb.add_box((-(bw * 0.5 - 0.015), 0.0, 0.90), (0.014, bd - 0.10, 0.78), "glass_tinted")
            mb.add_box((bw * 0.5 - 0.015, 0.0, 0.90), (0.014, bd - 0.10, 0.78), "glass_tinted")
            # Z-axis vertical lead screws & filament spool on left side
            for sx in (-0.22, 0.22):
                mb.add_cylinder((sx, 0.0, 0.88), 0.01, 0.78, 8 if detail == 0 else 6, "stainless_steel")
            segs = 14 if detail == 0 else 8
            mb.add_cylinder((bw * 0.5 - 0.09, 0.18, 0.30), 0.11, 0.06, segs, "pla_cobalt", axis="X")

    def fallback_top(mb: MeshBuilder, bw: float, bd: float, bh: float, detail: int) -> None:
        mb.add_box((0.0, 0.0, bed_z + 0.02), (0.12, 0.18, 0.04), "pla_cobalt")

    return build_cad_bench_asset(
        "drone_printer_r2",
        size_m,
        sibling_root,
        cad_entries=[
            {
                "rel_path": "follow-me-drone-agent/_site/parts/tag_enclosure.glb",
                "fit_box_xyz": (0.14, 0.22, 0.05),
                "z_base": bed_z,
                "center_xy": (0.0, 0.0),
                "override_spec": "pla_cobalt",
            },
            {
                "rel_path": "follow-me-drone-agent/_site/parts/thrust_stand.glb",
                "fit_box_xyz": (0.20, 0.16, 0.05),
                "z_base": shelf_z,
                "center_xy": (0.18, -0.14),
                "override_spec": "petg_teal",
            },
        ],
        plinth_fn=plinth,
        fallback_top_fn=fallback_top,
        lod_budgets=(1800, 820, 340),
    )


# 7. hydro_rack_4tier
def build_hydro_rack_4tier(size_m: list[float], _sibling_root: Path):
    w, h, d = size_m
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"hydro_rack_4tier_{lname}")
        bev = 0.005 if detail == 0 else 0.0
        post = 0.055
        px = w * 0.5 - post * 0.5
        py = d * 0.5 - post * 0.5
        # 4 anodized aluminum corner posts
        for sx in (-px, px):
            for sy in (-py, py):
                mb.add_box((sx, sy, h * 0.5), (post, post, h), "anodized_aluminum")
        # Top perimeter frame rails
        mb.add_box((0.0, -py, h - 0.03), (w, post, 0.06), "anodized_aluminum")
        mb.add_box((0.0, py, h - 0.03), (w, post, 0.06), "anodized_aluminum")
        mb.add_box((-px, 0.0, h - 0.03), (post, d, 0.06), "anodized_aluminum")
        mb.add_box((px, 0.0, h - 0.03), (post, d, 0.06), "anodized_aluminum")
        # Lower nutrient reservoir sump tank
        mb.add_box((0.0, 0.0, 0.11), (w - 0.14, d - 0.12, 0.22), "hdpe_blue", bevel=bev)
        # 4 hydroponic grow tiers
        tier_zs = (0.42, 0.90, 1.38, 1.86)
        for tz in tier_zs:
            # Structural shelf rail
            mb.add_box((0.0, 0.0, tz), (w - 0.06, d - 0.04, 0.04), "anodized_aluminum")
            if detail == 0:
                # 3 white NFT PVC grow channels + lush staggered crop clusters
                for cy in (-0.24, 0.0, 0.24):
                    mb.add_box((0.0, cy, tz + 0.055), (w - 0.16, 0.17, 0.075), "pvc_white")
                for ix in range(5):
                    gx = -w * 0.36 + ix * (w * 0.72 / 4.0)
                    mb.add_box((gx, -0.18, tz + 0.15), (0.34, 0.26, 0.14), "foliage_green")
                    mb.add_box((gx, 0.18, tz + 0.14), (0.34, 0.24, 0.13), "foliage_dark")
            elif detail == 1:
                mb.add_box((0.0, 0.0, tz + 0.055), (w - 0.16, d - 0.16, 0.075), "pvc_white")
                mb.add_box((0.0, 0.0, tz + 0.15), (w - 0.22, d - 0.22, 0.14), "foliage_green")
            else:
                mb.add_box((0.0, 0.0, tz + 0.10), (w - 0.18, d - 0.18, 0.16), "foliage_green")
            # Overhead LED grow strip under next shelf (or top bar)
            led_z = tz + 0.40
            if detail <= 1:
                mb.add_box((0.0, 0.0, led_z), (w - 0.20, 0.24, 0.03), "anodized_aluminum")
                mb.add_box((0.0, 0.0, led_z - 0.018), (w - 0.24, 0.16, 0.012), "led_grow_emissive")
            else:
                mb.add_box((0.0, 0.0, led_z), (w - 0.24, 0.18, 0.024), "led_grow_emissive")
        # Vertical nutrient supply riser pipe on right end
        if detail <= 1:
            mb.add_cylinder((w * 0.5 - 0.06, 0.0, h * 0.48), 0.024, h * 0.86, 10 if detail == 0 else 6, "pvc_white")
        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 8. battery_cabinet_20kwh
def build_battery_cabinet_20kwh(size_m: list[float], _sibling_root: Path):
    w, h, d = size_m
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"battery_cabinet_20kwh_{lname}")
        bev = 0.008 if detail == 0 else 0.0
        # Steel base plinth
        mb.add_box((0.0, 0.0, 0.05), (w, d, 0.10), "dark_steel")
        # Main powder-coated LiFePO4 enclosure body
        body_h = h - 0.22
        mb.add_box((0.0, 0.0, 0.10 + body_h * 0.5), (w, d - 0.04, body_h), "powder_slate", bevel=bev)
        # Top copper busbar terminal block & cover
        mb.add_box((0.0, 0.0, h - 0.09), (w * 0.72, d * 0.52, 0.06), "dark_steel")
        for sx in (-0.20, 0.20):
            mb.add_box((sx, 0.0, h - 0.03), (0.14, 0.12, 0.06), "copper_bus")
        # Front 4 modular LiFePO4 battery module bays + top breaker compartment
        if detail <= 1:
            for i in range(4):
                mz = 0.28 + i * 0.34
                mb.add_box((0.0, -(d * 0.5 - 0.01), mz), (w - 0.12, 0.035, 0.28), "dark_steel", bevel=bev * 0.5)
                mb.add_box((-w * 0.34, -(d * 0.5 + 0.012), mz), (0.04, 0.015, 0.16), "anodized_aluminum")
                mb.add_box((w * 0.34, -(d * 0.5 + 0.012), mz), (0.04, 0.015, 0.16), "anodized_aluminum")
                if detail == 0:
                    mb.add_box((0.0, -(d * 0.5 + 0.012), mz + 0.06), (0.34, 0.01, 0.03), "screen_teal_emissive")
            # Upper breaker door & red disconnect switch
            mb.add_box((0.0, -(d * 0.5 - 0.01), 1.66), (w - 0.12, 0.035, 0.26), "powder_light")
            mb.add_box((0.24, -(d * 0.5 + 0.018), 1.66), (0.10, 0.03, 0.10), "hazard_red")
            mb.add_box((-0.14, -(d * 0.5 + 0.012), 1.66), (0.36, 0.012, 0.05), "safety_amber")
            if detail == 0:
                # Side cooling louvers
                for lz in (0.45, 0.65, 0.85, 1.05, 1.25):
                    mb.add_box((w * 0.5, 0.0, lz), (0.015, d * 0.55, 0.04), "dark_steel")
                    mb.add_box((-w * 0.5, 0.0, lz), (0.015, d * 0.55, 0.04), "dark_steel")
        else:
            mb.add_box((0.0, -(d * 0.5 - 0.01), 1.66), (w - 0.16, 0.03, 0.20), "safety_amber")
        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 9. solar_panel_row_5kw
def build_solar_panel_row_5kw(size_m: list[float], _sibling_root: Path):
    w, h, d = size_m
    lods: list[bpy.types.Object] = []
    tilt = math.radians(22.0)
    panel_depth = d / math.cos(tilt) * 0.99
    panel_center_z = h - (panel_depth * 0.5 * math.sin(tilt)) - 0.04
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"solar_panel_row_5kw_{lname}")
        # Ground mounting rail & galvanized stanchions
        n_legs = 5 if detail <= 1 else 3
        for i in range(n_legs):
            lx = -w * 0.44 + i * (w * 0.88 / max(1, n_legs - 1))
            # Ground footpad
            mb.add_box((lx, 0.0, 0.025), (0.12, d * 0.78, 0.05), "galvanized_steel")
            # Front low stanchion & rear tall stanchion
            mb.add_box((lx, -d * 0.30, 0.22), (0.06, 0.06, 0.44), "galvanized_steel")
            mb.add_box((lx, d * 0.30, 0.52), (0.06, 0.06, 1.04), "galvanized_steel")
            if detail == 0:
                mb.add_box((lx, 0.0, 0.42), (0.045, d * 0.62, 0.045), "galvanized_steel", rot_euler=(tilt, 0.0, 0.0))
        # Horizontal torque purlins
        mb.add_box((0.0, -d * 0.24, 0.44), (w * 0.94, 0.06, 0.06), "galvanized_steel")
        mb.add_box((0.0, d * 0.24, 0.88), (w * 0.94, 0.06, 0.06), "galvanized_steel")
        # 4 monocrystalline dark silicon panels in anodized aluminum frames
        n_panels = 4 if detail <= 1 else 1
        pw = (w - (n_panels - 1) * 0.04) / n_panels
        for i in range(n_panels):
            px = -w * 0.5 + pw * 0.5 + i * (pw + 0.04)
            # Aluminum perimeter frame
            mb.add_box((px, 0.0, panel_center_z), (pw, panel_depth, 0.055), "anodized_aluminum", rot_euler=(tilt, 0.0, 0.0))
            # Recessed dark silicon glass surface on top
            n_off = Vector((0.0, -math.sin(tilt) * 0.022, math.cos(tilt) * 0.022))
            mb.add_box(
                (px + n_off.x, n_off.y, panel_center_z + n_off.z),
                (pw - 0.07, panel_depth - 0.07, 0.022),
                "silicon_cell",
                rot_euler=(tilt, 0.0, 0.0),
            )
            if detail == 0:
                # Subtle silver cell bus-bar grid dividers
                for gy in (-panel_depth * 0.24, 0.0, panel_depth * 0.24):
                    local = Euler((tilt, 0.0, 0.0), "XYZ").to_matrix() @ Vector((0.0, gy, 0.036))
                    mb.add_box((px + local.x, local.y, panel_center_z + local.z), (pw - 0.08, 0.016, 0.008), "anodized_aluminum", rot_euler=(tilt, 0.0, 0.0))
        # Rear combiner junction box
        if detail <= 1:
            mb.add_box((0.0, d * 0.34, 0.42), (0.34, 0.16, 0.28), "powder_slate")
        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 10. water_cistern_200l
def build_water_cistern_200l(size_m: list[float], _sibling_root: Path):
    w, h, d = size_m
    r_main = min(w, d) * 0.47
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"water_cistern_200l_{lname}")
        segs = 20 if detail == 0 else (12 if detail == 1 else 8)
        # Main vertical cylindrical HDPE tank body (z=0..1.14)
        body_h = h * 0.80
        mb.add_cylinder((0.0, 0.0, body_h * 0.5), r_main, body_h, segs, "hdpe_blue")
        # Conical shoulder dome (z=body_h..h-0.11)
        dome_h = h * 0.12
        mb.add_cylinder((0.0, 0.0, body_h + dome_h * 0.5), r_main, dome_h, segs, "hdpe_blue", r_top=r_main * 0.65)
        # Top screw-on inspection hatch lid
        hatch_h = h - (body_h + dome_h)
        mb.add_cylinder((0.0, 0.0, body_h + dome_h + hatch_h * 0.5), r_main * 0.32, hatch_h, max(8, segs - 4), "dark_steel")
        # Circumferential stiffening ribs
        if detail <= 1:
            rib_zs = (0.16, 0.42, 0.68, 0.94) if detail == 0 else (0.30, 0.78)
            for rz in rib_zs:
                mb.add_cylinder((0.0, 0.0, rz), r_main + 0.025, 0.045, segs, "hdpe_blue")
        # Front brass manifold outlet + shutoff valve handle
        mb.add_cylinder((0.0, -(r_main + 0.04), 0.16), 0.032, 0.10, max(6, segs // 2), "brass_valve", axis="Y")
        if detail <= 1:
            mb.add_box((0.0, -(r_main + 0.06), 0.21), (0.12, 0.024, 0.022), "hazard_red")
            # Side translucent sight-level tube
            mb.add_cylinder((r_main + 0.02, 0.0, body_h * 0.52), 0.018, body_h * 0.72, 8 if detail == 0 else 6, "pvc_white")
            mb.add_box((r_main, 0.0, body_h * 0.18), (0.06, 0.05, 0.04), "brass_valve")
            mb.add_box((r_main, 0.0, body_h * 0.86), (0.06, 0.05, 0.04), "brass_valve")
        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 11. kitchen_galley
def build_kitchen_galley(size_m: list[float], _sibling_root: Path):
    w, h, d = size_m
    counter_z = 0.88
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"kitchen_galley_{lname}")
        bev = 0.008 if detail == 0 else 0.0
        # Recessed kickplate
        mb.add_box((0.0, 0.03, 0.045), (w - 0.06, d - 0.10, 0.09), "dark_steel")
        # Lower galley cabinetry + cold-chain chiller section on left
        cab_h = counter_z - 0.09 - 0.055
        mb.add_box((0.0, 0.0, 0.09 + cab_h * 0.5), (w, d - 0.04, cab_h), "powder_light", bevel=bev)
        # Brushed stainless prep countertop
        mb.add_box((0.0, 0.0, counter_z - 0.028), (w, d, 0.056), "stainless_steel", bevel=bev)
        # Rear stainless backsplash
        mb.add_box((0.0, d * 0.5 - 0.02, counter_z + 0.08), (w, 0.04, 0.16), "stainless_steel")
        # Left under-counter cold-chain chiller door & display
        mb.add_box((-w * 0.34, -(d * 0.5 - 0.01), 0.46), (0.86, 0.035, 0.68), "stainless_steel", bevel=bev * 0.5)
        mb.add_box((-w * 0.34, -(d * 0.5 + 0.012), 0.72), (0.28, 0.012, 0.06), "screen_teal_emissive")
        # Right cabinet doors & drawer handles
        if detail <= 1:
            for cx in (-0.18, 0.48, 1.14):
                mb.add_box((cx, -(d * 0.5 - 0.01), 0.46), (0.60, 0.03, 0.66), "panel_warm")
                if detail == 0:
                    mb.add_box((cx, -(d * 0.5 + 0.014), 0.68), (0.24, 0.018, 0.02), "dark_steel")
        # Center recessed sink bezel + stainless faucet rising to exact height h (1.10 m)
        mb.add_box((0.02, 0.02, counter_z + 0.012), (0.66, 0.52, 0.024), "dark_steel")
        mb.add_box((0.02, 0.24, counter_z + (h - counter_z) * 0.5), (0.04, 0.04, h - counter_z), "stainless_steel")
        mb.add_box((0.02, 0.14, h - 0.02), (0.04, 0.22, 0.04), "stainless_steel")
        if detail == 0:
            mb.add_box((0.02, 0.04, h - 0.055), (0.035, 0.035, 0.05), "stainless_steel")
        # Right 2-zone dark ceramic induction cooktop
        mb.add_box((w * 0.30, -0.02, counter_z + 0.014), (0.82, 0.58, 0.028), "induction_glass")
        if detail == 0:
            for bx in (w * 0.30 - 0.18, w * 0.30 + 0.18):
                mb.add_cylinder((bx, -0.02, counter_z + 0.030), 0.12, 0.006, 12, "dark_steel")
        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 12. robot_charger_pad
def build_robot_charger_pad(size_m: list[float], _sibling_root: Path):
    w, h, d = size_m
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"robot_charger_pad_{lname}")
        # Beveled drive-on steel deck base
        mb.add_beveled_pad((0.0, 0.0, 0.045), (w, d), (w - 0.14, d - 0.14), 0.09, "dark_steel")
        # Top anti-slip rubber docking mat
        mb.add_box((0.0, -0.05, 0.096), (w - 0.28, d - 0.34, 0.014), "rubber_black")
        # Twin inlaid high-current copper contact rails
        for sx in (-0.22, 0.22):
            mb.add_box((sx, -0.05, 0.108), (0.08, d - 0.50, 0.014), "copper_bus")
        # Rear low-profile power terminal bar reaching z = h (0.18 m)
        mb.add_box((0.0, d * 0.5 - 0.12, h * 0.5), (w - 0.16, 0.20, h), "powder_slate", bevel=0.008 if detail == 0 else 0.0)
        mb.add_box((0.0, d * 0.5 - 0.225, h * 0.72), (w * 0.45, 0.014, 0.04), "screen_teal_emissive")
        # Yellow-amber side alignment guide kerbs
        if detail <= 1:
            for sx in (-(w * 0.5 - 0.10), w * 0.5 - 0.10):
                mb.add_box((sx, -0.06, 0.115), (0.065, d - 0.36, 0.05), "safety_amber")
        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 13. air_scrubber_unit
def build_air_scrubber_unit(size_m: list[float], _sibling_root: Path):
    w, h, d = size_m
    body_h = h * 0.84
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"air_scrubber_unit_{lname}")
        bev = 0.008 if detail == 0 else 0.0
        segs = 18 if detail == 0 else (10 if detail == 1 else 6)
        # Galvanized tower cabinet
        mb.add_box((0.0, 0.0, 0.04), (w, d, 0.08), "dark_steel")
        mb.add_box((0.0, 0.0, 0.08 + (body_h - 0.08) * 0.5), (w, d, body_h - 0.08), "galvanized_steel", bevel=bev)
        # Top cylindrical exhaust duct collar & flange reaching z = h
        duct_h = h - body_h
        mb.add_cylinder((0.0, 0.0, body_h + duct_h * 0.5), min(w, d) * 0.26, duct_h, segs, "stainless_steel")
        if detail <= 1:
            mb.add_cylinder((0.0, 0.0, h - 0.02), min(w, d) * 0.31, 0.03, segs, "dark_steel")
        # Front recessed HEPA intake louver grille slats
        if detail == 0:
            for i in range(7):
                lz = 0.24 + i * 0.10
                mb.add_box((0.0, -(d * 0.5 + 0.005), lz), (w * 0.76, 0.03, 0.04), "dark_steel", rot_euler=(math.radians(24.0), 0.0, 0.0))
        elif detail == 1:
            for i in range(3):
                lz = 0.30 + i * 0.24
                mb.add_box((0.0, -(d * 0.5 + 0.005), lz), (w * 0.76, 0.025, 0.08), "dark_steel")
        else:
            mb.add_box((0.0, -(d * 0.5 + 0.005), 0.54), (w * 0.74, 0.02, 0.56), "dark_steel")
        # Front upper control panel fascia & status readout
        mb.add_box((0.0, -(d * 0.5 + 0.008), 1.24), (w * 0.74, 0.024, 0.28), "powder_slate")
        mb.add_box((0.0, -(d * 0.5 + 0.022), 1.26), (w * 0.42, 0.01, 0.12), "screen_teal_emissive")
        if detail == 0:
            # Side HEPA filter access latches
            for sx in (-w * 0.5, w * 0.5):
                for lz in (0.55, 1.05):
                    mb.add_box((sx, 0.0, lz), (0.024, 0.14, 0.05), "safety_amber")
        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 14. surface_shed_module
def build_surface_shed_module(size_m: list[float], _sibling_root: Path):
    w, h, d = size_m
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"surface_shed_module_{lname}")
        # Concrete perimeter curb
        mb.add_box((0.0, 0.0, 0.06), (w, d, 0.12), "concrete_curb")
        # Main camouflaged steel utility shed hull
        wall_h = h - 0.24
        mb.add_box((0.0, 0.0, 0.12 + wall_h * 0.5), (w - 0.06, d - 0.06, wall_h), "powder_olive")
        # Flat climbable roof deck + low perimeter parapet trim reaching z = h
        mb.add_box((0.0, 0.0, h - 0.09), (w, d, 0.10), "roof_slate")
        parapet_z = h - 0.02
        mb.add_box((0.0, -d * 0.5 + 0.04, parapet_z), (w, 0.08, 0.04), "dark_steel")
        mb.add_box((0.0, d * 0.5 - 0.04, parapet_z), (w, 0.08, 0.04), "dark_steel")
        mb.add_box((-w * 0.5 + 0.04, 0.0, parapet_z), (0.08, d, 0.04), "dark_steel")
        mb.add_box((w * 0.5 - 0.04, 0.0, parapet_z), (0.08, d, 0.04), "dark_steel")
        # Recessed roof hatch
        mb.add_box((w * 0.22, -d * 0.14, h - 0.03), (0.95, 0.95, 0.06), "galvanized_steel")
        # Front framed doorway (-Y in Blender -> +Z in Godot)
        mb.add_box((0.0, -(d * 0.5 - 0.01), 1.15), (1.16, 0.08, 2.16), "dark_steel")
        mb.add_box((0.0, -(d * 0.5 - 0.02), 1.13), (0.98, 0.06, 2.02), "roof_slate")
        if detail <= 1:
            mb.add_box((0.36, -(d * 0.5 + 0.02), 1.05), (0.06, 0.04, 0.18), "stainless_steel")
            # Side louvered vent
            mb.add_box((w * 0.5 - 0.01, 0.0, 2.25), (0.06, 0.90, 0.45), "dark_steel")
        if detail == 0:
            # Corrugated vertical steel ribs along front/back & side walls
            for ix in range(9):
                rx = -w * 0.44 + ix * (w * 0.88 / 8.0)
                if abs(rx) > 0.68:
                    mb.add_box((rx, -(d * 0.5 - 0.02), 0.12 + wall_h * 0.5), (0.05, 0.035, wall_h - 0.06), "roof_slate")
                mb.add_box((rx, d * 0.5 - 0.02, 0.12 + wall_h * 0.5), (0.05, 0.035, wall_h - 0.06), "roof_slate")
            for iy in range(7):
                ry = -d * 0.42 + iy * (d * 0.84 / 6.0)
                mb.add_box((-(w * 0.5 - 0.02), ry, 0.12 + wall_h * 0.5), (0.035, 0.05, wall_h - 0.06), "roof_slate")
                mb.add_box((w * 0.5 - 0.02, ry, 0.12 + wall_h * 0.5), (0.035, 0.05, wall_h - 0.06), "roof_slate")
        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 15. storage_shelf
def build_storage_shelf(size_m: list[float], _sibling_root: Path):
    w, h, d = size_m
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"storage_shelf_{lname}")
        post = 0.05
        px = w * 0.5 - post * 0.5
        py = d * 0.5 - post * 0.5
        for sx in (-px, px):
            for sy in (-py, py):
                mb.add_box((sx, sy, h * 0.5), (post, post, h), "dark_steel")
        # 4 steel deck shelves
        shelf_zs = (0.14, 0.72, 1.30, h - 0.025)
        for sz in shelf_zs:
            mb.add_box((0.0, 0.0, sz), (w, d, 0.05), "powder_slate")
        # Color-coded industrial storage bins on levels 1..3
        bin_specs = ("bin_blue", "bin_orange", "bin_grey")
        if detail == 0:
            for lvl_i, sz in enumerate(shelf_zs[:3]):
                for bi in range(3):
                    bx = -w * 0.30 + bi * (w * 0.30)
                    mat_k = bin_specs[(lvl_i + bi) % len(bin_specs)]
                    mb.add_box((bx, 0.0, sz + 0.17), (0.44, d - 0.12, 0.28), mat_k, bevel=0.008)
                    mb.add_box((bx, -(d * 0.5 - 0.055), sz + 0.20), (0.18, 0.012, 0.06), "pvc_white")
            # Rear cross-brace bars
            mb.add_box((0.0, py, h * 0.5), (w - 0.10, 0.02, 0.04), "dark_steel")
        elif detail == 1:
            for lvl_i, sz in enumerate(shelf_zs[:3]):
                mat_k = bin_specs[lvl_i % len(bin_specs)]
                mb.add_box((-w * 0.22, 0.0, sz + 0.17), (0.64, d - 0.14, 0.28), mat_k)
                mb.add_box((w * 0.22, 0.0, sz + 0.17), (0.64, d - 0.14, 0.28), bin_specs[(lvl_i + 1) % 3])
        else:
            for lvl_i, sz in enumerate(shelf_zs[:3]):
                mb.add_box((0.0, 0.0, sz + 0.16), (w - 0.16, d - 0.16, 0.26), bin_specs[lvl_i % 3])
        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 16. partition_wall_4m
def build_partition_wall_4m(size_m: list[float], _sibling_root: Path):
    w, h, d = size_m
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"partition_wall_4m_{lname}")
        # Lower stainless kickplate & top header channel
        mb.add_box((0.0, 0.0, 0.09), (w, d, 0.18), "stainless_steel")
        mb.add_box((0.0, 0.0, h - 0.06), (w, d, 0.12), "anodized_aluminum")
        # Core insulated cleanroom acoustic panel
        core_h = h - 0.30
        mb.add_box((0.0, 0.0, 0.18 + core_h * 0.5), (w - 0.02, d - 0.04, core_h), "panel_warm")
        if detail <= 1:
            # 5 vertical anodized aluminum seam mullions (4 panel bays)
            n_mull = 5 if detail == 0 else 3
            for i in range(n_mull):
                mx = -w * 0.5 + 0.03 + i * ((w - 0.06) / (n_mull - 1))
                mb.add_box((mx, 0.0, h * 0.5), (0.06, d, h), "anodized_aluminum")
            # Mid-height bumper rail on both faces
            mb.add_box((0.0, 0.0, 1.10), (w, d, 0.09), "anodized_aluminum")
        if detail == 0:
            # Upper acoustic panel reveal bands
            mb.add_box((0.0, 0.0, 2.55), (w - 0.04, d - 0.015, 0.06), "powder_slate")
        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 17. grow_led_bar
def build_grow_led_bar(size_m: list[float], _sibling_root: Path):
    w, h, d = size_m
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"grow_led_bar_{lname}")
        # Underside full-spectrum emissive LED strip diffuser
        mb.add_box((0.0, 0.0, 0.018), (w - 0.16, d * 0.72, 0.036), "led_grow_emissive")
        # Extruded anodized aluminum main housing
        mb.add_box((0.0, 0.0, 0.065), (w - 0.12, d, 0.065), "anodized_aluminum")
        # Driver end-caps
        for sx in (-(w * 0.5 - 0.04), w * 0.5 - 0.04):
            mb.add_box((sx, 0.0, 0.065), (0.08, d, 0.085), "dark_steel")
        # Longitudinal top heatsink fins + top mounting brackets reaching z = h
        if detail == 0:
            for fi in range(7):
                fy = -d * 0.42 + fi * (d * 0.84 / 6.0)
                mb.add_box((0.0, fy, 0.115), (w - 0.18, 0.018, 0.045), "anodized_aluminum")
            for sx in (-w * 0.36, w * 0.36):
                mb.add_box((sx, 0.0, h - 0.015), (0.06, 0.06, 0.03), "stainless_steel")
        elif detail == 1:
            for fy in (-d * 0.30, 0.0, d * 0.30):
                mb.add_box((0.0, fy, 0.115), (w - 0.18, 0.03, 0.045), "anodized_aluminum")
            mb.add_box((0.0, 0.0, h - 0.012), (w * 0.72, 0.04, 0.024), "stainless_steel")
        else:
            mb.add_box((0.0, 0.0, 0.12), (w - 0.18, d * 0.65, 0.06), "anodized_aluminum")
        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 18. weightlifting_rack
def build_weightlifting_rack(size_m: list[float], _sibling_root: Path):
    w, h, d = size_m
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"weightlifting_rack_{lname}")
        post = 0.08
        px = w * 0.5 - post * 0.5 - 0.14
        py = d * 0.5 - 0.28
        # Bolted steel base rails
        mb.add_box((-px, 0.0, 0.03), (0.14, d, 0.06), "dark_steel")
        mb.add_box((px, 0.0, 0.03), (0.14, d, 0.06), "dark_steel")
        mb.add_box((0.0, py, 0.03), (px * 2.0, 0.10, 0.06), "dark_steel")
        # 4 square steel vertical posts
        for sx in (-px, px):
            for sy in (-py, py):
                mb.add_box((sx, sy, h * 0.5), (post, post, h), "dark_steel")
        # Upper perimeter beams + knurled front pull-up bar
        mb.add_box((-px, 0.0, h - 0.05), (post, py * 2.0 + post, 0.10), "dark_steel")
        mb.add_box((px, 0.0, h - 0.05), (post, py * 2.0 + post, 0.10), "dark_steel")
        mb.add_box((0.0, py, h - 0.05), (px * 2.0, post, 0.10), "dark_steel")
        segs = 14 if detail == 0 else (8 if detail == 1 else 6)
        mb.add_cylinder((0.0, -py, h - 0.06), 0.022, px * 2.0, segs, "stainless_steel", axis="X")
        # Safety spotter bars
        for sx in (-px, px):
            mb.add_box((sx, 0.0, 0.86), (0.055, py * 2.0 - post, 0.055), "safety_amber")
        # J-cups + racked chrome barbell fitting cleanly inside w x d
        bar_y = -py - 0.06
        for sx in (-px, px):
            mb.add_box((sx, bar_y + 0.01, 1.32), (0.09, 0.11, 0.12), "hazard_red")
        mb.add_cylinder((0.0, bar_y, 1.36), 0.020, w, segs, "stainless_steel", axis="X")
        if detail <= 1:
            # Bumper plates on barbell ends + rear storage pegs (all within d=1.30m)
            for sx in (-(w * 0.5 - 0.07), w * 0.5 - 0.07):
                mb.add_cylinder((sx, bar_y, 1.36), 0.20, 0.045, segs, "rubber_black", axis="X")
            if detail == 0:
                for sx in (-px, px):
                    for pz in (0.42, 0.96):
                        mb.add_cylinder((sx, py + 0.11, pz), 0.022, 0.16, 8, "stainless_steel", axis="Y")
                        mb.add_cylinder((sx, py + 0.13, pz), 0.16, 0.04, 12, "rubber_black", axis="Y")
        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 19. animal_pen_shelter
def build_animal_pen_shelter(size_m: list[float], _sibling_root: Path):
    w, h, d = size_m
    lods: list[bpy.types.Object] = []
    roof_slope = math.radians(6.5)
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"animal_pen_shelter_{lname}")
        post = 0.14
        px = w * 0.5 - 0.22
        py = d * 0.5 - 0.22
        front_h = h - 0.24
        back_h = h - 0.52
        # 6 timber posts (3 along front -Y, 3 along back +Y)
        post_xs = (-px, 0.0, px) if detail <= 1 else (-px, px)
        for sx in post_xs:
            mb.add_box((sx, -py, front_h * 0.5), (post, post, front_h), "timber_dark")
            mb.add_box((sx, py, back_h * 0.5), (post, post, back_h), "timber_dark")
            if detail == 0:
                mb.add_box((sx, -py, 0.04), (0.20, 0.20, 0.08), "galvanized_steel")
                mb.add_box((sx, py, 0.04), (0.20, 0.20, 0.08), "galvanized_steel")
        # Back (+Y = Godot -Z north) and West (-X) wooden windbreak plank walls
        if detail == 0:
            for pi in range(7):
                pz = 0.14 + pi * 0.22
                mb.add_box((0.0, py, pz), (px * 2.0, 0.06, 0.19), "timber_warm")
                mb.add_box((-px, 0.0, pz), (0.06, py * 2.0, 0.19), "timber_warm")
        else:
            mb.add_box((0.0, py, back_h * 0.48), (px * 2.0, 0.07, back_h * 0.92), "timber_warm")
            mb.add_box((-px, 0.0, back_h * 0.48), (0.07, py * 2.0, back_h * 0.92), "timber_warm")
        # Timber roof beams / rafters
        mb.add_box((0.0, -py, front_h - 0.06), (w - 0.20, 0.12, 0.14), "timber_dark")
        mb.add_box((0.0, py, back_h - 0.06), (w - 0.20, 0.12, 0.14), "timber_dark")
        if detail <= 1:
            n_rafters = 5 if detail == 0 else 3
            for i in range(n_rafters):
                rx = -px + i * (px * 2.0 / (n_rafters - 1))
                mb.add_box((rx, 0.0, (front_h + back_h) * 0.5), (0.09, d - 0.16, 0.11), "timber_dark", rot_euler=(-roof_slope, 0.0, 0.0))
        # Sloped corrugated galvanized metal roof reaching z = h at front eave
        roof_z = h - 0.18
        mb.add_box((0.0, 0.0, roof_z), (w, d / math.cos(roof_slope) * 0.99, 0.07), "galvanized_steel", rot_euler=(-roof_slope, 0.0, 0.0))
        if detail == 0:
            for ri in range(9):
                rx = -w * 0.46 + ri * (w * 0.92 / 8.0)
                mb.add_box((rx, 0.0, roof_z + 0.045), (0.05, d * 0.98, 0.03), "roof_slate", rot_euler=(-roof_slope, 0.0, 0.0))
        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 20. drone_part_tag_enclosure
def build_drone_part_tag_enclosure(size_m: list[float], sibling_root: Path):
    w, h, d = size_m

    def empty_plinth(_mb: MeshBuilder, _bw: float, _bd: float, _bh: float, _detail: int) -> None:
        pass

    def fallback_top(mb: MeshBuilder, bw: float, bd: float, bh: float, detail: int) -> None:
        mb.add_box((0.0, 0.0, bh * 0.5), (bw, bd, bh), "pla_cobalt", bevel=0.002 if detail == 0 else 0.0)

    return build_cad_bench_asset(
        "drone_part_tag_enclosure",
        size_m,
        sibling_root,
        cad_entries=[
            {
                "rel_path": "follow-me-drone-agent/_site/parts/tag_enclosure.glb",
                "fit_box_xyz": None,
                "uniform_scale": 1.0,
                "z_base": 0.0,
                "center_xy": (0.0, 0.0),
                "override_spec": "pla_cobalt",
            }
        ],
        plinth_fn=empty_plinth,
        fallback_top_fn=fallback_top,
        lod_budgets=(1400, 620, 260),
    )


BUILDERS: dict[str, Callable[[list[float], Path], tuple[list[bpy.types.Object], str, list[str]]]] = {
    "bioprinting_bench": build_bioprinting_bench,
    "regen_incubator_bench": build_regen_incubator_bench,
    "artificial_womb_bench": build_artificial_womb_bench,
    "diaper_machine_m01_gantry": build_diaper_machine_m01_gantry,
    "lab_workbench": build_lab_workbench,
    "drone_printer_r2": build_drone_printer_r2,
    "hydro_rack_4tier": build_hydro_rack_4tier,
    "battery_cabinet_20kwh": build_battery_cabinet_20kwh,
    "solar_panel_row_5kw": build_solar_panel_row_5kw,
    "water_cistern_200l": build_water_cistern_200l,
    "kitchen_galley": build_kitchen_galley,
    "robot_charger_pad": build_robot_charger_pad,
    "air_scrubber_unit": build_air_scrubber_unit,
    "surface_shed_module": build_surface_shed_module,
    "storage_shelf": build_storage_shelf,
    "partition_wall_4m": build_partition_wall_4m,
    "grow_led_bar": build_grow_led_bar,
    "weightlifting_rack": build_weightlifting_rack,
    "animal_pen_shelter": build_animal_pen_shelter,
    "drone_part_tag_enclosure": build_drone_part_tag_enclosure,
}


def export_asset(
    asset_id: str,
    size_m: list[float],
    sibling_root: Path,
    out_dir: Path,
) -> dict[str, Any]:
    reset_scene()
    builder = BUILDERS[asset_id]
    lods, source_provenance, source_inputs = builder(size_m, sibling_root)
    lods = enforce_lod_monotonicity(lods)
    aabb_m = normalize_lods_bottom_center(lods)

    for obj in lods:
        bake_vertex_ao(obj)

    lod_tris = {
        "lod0": len(lods[0].data.polygons),
        "lod1": len(lods[1].data.polygons),
        "lod2": len(lods[2].data.polygons),
    }

    # Export ONLY the 3 named LOD objects
    bpy.ops.object.select_all(action="DESELECT")
    for obj in lods:
        obj.select_set(True)

    out_path = out_dir / f"{asset_id}.glb"
    bpy.ops.export_scene.gltf(
        filepath=str(out_path),
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=True,
        export_normals=True,
        export_colors=True,
        export_texcoords=False,
        export_materials="EXPORT",
        export_animations=False,
        export_draco_mesh_compression_enable=False,
    )

    byte_size = out_path.stat().st_size
    digest = sha256_file(out_path)
    print(
        f"[tier1] {asset_id:26s} | {source_provenance:18s} | "
        f"{byte_size:7d} B | tris={lod_tris['lod0']}/{lod_tris['lod1']}/{lod_tris['lod2']} | "
        f"aabb={list(aabb_m)} vs target={size_m}"
    )
    return {
        "aabb_m": list(aabb_m),
        "bytes": byte_size,
        "glb_res_path": f"res://assets/tier1/{asset_id}.glb",
        "lod_distances_m": list(LOD_DISTANCES_M),
        "lod_tris": lod_tris,
        "sha256": digest,
        "source_inputs": sorted(source_inputs),
        "source_provenance": source_provenance,
        "target_size_m": [round(float(x), 4) for x in size_m],
    }


def parse_args(argv: list[str]) -> argparse.Namespace:
    if "--" in argv:
        argv = argv[argv.index("--") + 1 :]
    else:
        argv = []
    parser = argparse.ArgumentParser(description="Build Tier-1 PBR .glb assets via headless Blender.")
    parser.add_argument("--out-dir", type=Path, default=DEFAULT_OUT_DIR)
    parser.add_argument("--report-out", type=Path, default=DEFAULT_REPORT_OUT)
    parser.add_argument("--sibling-root", type=Path, default=DEFAULT_SIBLING_ROOT)
    parser.add_argument("--only", type=str, default="", help="Optional comma-separated subset of asset IDs.")
    return parser.parse_args(argv)


def main() -> int:
    args = parse_args(sys.argv)
    out_dir: Path = args.out_dir.resolve()
    report_out: Path = args.report_out.resolve()
    sibling_root: Path = args.sibling_root.resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    report_out.parent.mkdir(parents=True, exist_ok=True)

    size_map = load_size_map()
    selected = [s.strip() for s in args.only.split(",") if s.strip()] if args.only else list(TIER1_ASSET_IDS)

    results: dict[str, Any] = {}
    if args.only and report_out.is_file():
        existing = json.loads(report_out.read_text(encoding="utf-8"))
        results.update(existing.get("assets", {}))

    for aid in selected:
        if aid not in BUILDERS:
            raise ValueError(f"Unknown Tier-1 asset ID: {aid}")
        results[aid] = export_asset(aid, size_map[aid], sibling_root, out_dir)

    ordered_results = {k: results[k] for k in sorted(results.keys())}
    total_bytes = sum(int(entry["bytes"]) for entry in ordered_results.values())

    report = {
        "schema": "living-settlement-sim/tier1-build-report/1",
        "blender_version": bpy.app.version_string.split()[0],
        "asset_count": len(ordered_results),
        "total_bytes": total_bytes,
        "budget_bytes": MAX_TOTAL_PACK_BYTES,
        "lod_distances_m": list(LOD_DISTANCES_M),
        "assets": ordered_results,
    }
    report_text = json.dumps(report, indent=2, sort_keys=True) + "\n"
    report_out.write_text(report_text, encoding="utf-8")

    print(
        f"[tier1] DONE: {len(ordered_results)} assets, "
        f"total={total_bytes} bytes ({total_bytes / (1024.0 * 1024.0):.2f} MiB / "
        f"{MAX_TOTAL_PACK_BYTES / (1024.0 * 1024.0):.2f} MiB budget)"
    )
    if total_bytes > MAX_TOTAL_PACK_BYTES:
        print(f"ERROR: Total Tier-1 pack size {total_bytes} exceeds budget {MAX_TOTAL_PACK_BYTES}!", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
