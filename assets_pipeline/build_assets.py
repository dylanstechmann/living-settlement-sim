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

MAX_TOTAL_PACK_BYTES = int(10.0 * 1024 * 1024)
LOD_DISTANCES_M = [0.0, 14.0, 28.0]

# Ordered list of all 29 Milestone 3 + Milestone 5 Tier-1 PBR assets.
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
    "researcher_avatar",
    "robot_atlas_01",
    "robot_pocketpal_02",
    "animal_rover_01",
    "animal_clover_02",
    "offworld_fission_pod",
    "offworld_airlock_collar",
    "surface_hatch_house",
    "florida_pine_tree",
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
    "researcher_avatar": [0.58, 1.75, 0.34],
    "robot_atlas_01": [0.68, 1.65, 0.38],
    "robot_pocketpal_02": [0.58, 1.44, 0.36],
    "animal_rover_01": [0.36, 0.78, 0.94],
    "animal_clover_02": [0.38, 0.85, 0.88],
    "offworld_fission_pod": [2.4, 3.3, 2.4],
    "offworld_airlock_collar": [4.8, 3.6, 4.8],
    "surface_hatch_house": [4.2, 3.2, 4.2],
    "florida_pine_tree": [3.2, 6.2, 3.2],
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
    # Milestone 5 sculpted character, robot, animal & off-world PBR palette
    "skin_warm": ("#d9ad8e", 0.0, 0.58, None, 0.0, 1.0),
    "hair_dark": ("#2b231e", 0.02, 0.62, None, 0.0, 1.0),
    "ar_visor_glass": ("#1c242b", 0.40, 0.15, None, 0.0, 1.0),
    "jacket_teal": ("#46646e", 0.04, 0.64, None, 0.0, 1.0),
    "shirt_charcoal": ("#2a3036", 0.02, 0.72, None, 0.0, 1.0),
    "backpack_rust": ("#b85b2c", 0.04, 0.66, None, 0.0, 1.0),
    "trousers_slate": ("#363c42", 0.02, 0.70, None, 0.0, 1.0),
    "boot_olive": ("#4a483a", 0.04, 0.68, None, 0.0, 1.0),
    "titanium_brushed": ("#9ea6b0", 0.72, 0.32, None, 0.0, 1.0),
    "armor_cobalt": ("#2d4d7c", 0.36, 0.34, None, 0.0, 1.0),
    "servo_charcoal": ("#30353b", 0.62, 0.40, None, 0.0, 1.0),
    "visor_dark_gloss": ("#151e26", 0.25, 0.12, None, 0.0, 1.0),
    "robot_visor_emissive": ("#2ce8ff", 0.05, 0.16, "#3cf2ff", 1.85, 1.0),
    "polymer_pearl": ("#e4e8ec", 0.08, 0.30, None, 0.0, 1.0),
    "polymer_teal": ("#4b858d", 0.12, 0.36, None, 0.0, 1.0),
    "coat_collie_black": ("#1e2329", 0.0, 0.68, None, 0.0, 1.0),
    "coat_collie_white": ("#eef1f5", 0.0, 0.74, None, 0.0, 1.0),
    "collar_teal": ("#2b7f82", 0.04, 0.52, None, 0.0, 1.0),
    "nose_dark": ("#14171a", 0.04, 0.28, None, 0.0, 1.0),
    "coat_goat_cream": ("#e8dfd1", 0.0, 0.76, None, 0.0, 1.0),
    "coat_goat_tan": ("#c5965f", 0.0, 0.76, None, 0.0, 1.0),
    "goat_horn": ("#6e6254", 0.06, 0.52, None, 0.0, 1.0),
    "ear_pink": ("#d99890", 0.0, 0.68, None, 0.0, 1.0),
    "hoof_dark": ("#3a322a", 0.06, 0.48, None, 0.0, 1.0),
    "kapton_gold": ("#d4a22a", 0.82, 0.28, None, 0.0, 1.0),
    "titanium_vessel": ("#a2aab4", 0.78, 0.34, None, 0.0, 1.0),
    "fission_beacon_emissive": ("#38e8ff", 0.05, 0.18, "#45f0ff", 1.75, 1.0),
    "pine_bark": ("#5a4230", 0.0, 0.88, None, 0.0, 1.0),
    "pine_needles_dark": ("#2e5430", 0.0, 0.76, None, 0.0, 1.0),
    "pine_needles_mid": ("#3d683b", 0.0, 0.76, None, 0.0, 1.0),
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

    def _set_smooth(self, faces: list[bmesh.types.BMFace], smooth: bool) -> None:
        for f in faces:
            if f.is_valid:
                f.smooth = smooth

    def add_ellipsoid(
        self,
        center: tuple[float, float, float],
        radii: tuple[float, float, float],
        spec_key: str,
        segs: int = 14,
        rings: int = 8,
        rot_euler: tuple[float, float, float] = (0.0, 0.0, 0.0),
        smooth: bool = True,
        deform_fn: Callable[[Vector], Vector] | None = None,
    ) -> None:
        rx, ry, rz = radii
        if rx <= 1e-6 or ry <= 1e-6 or rz <= 1e-6:
            return
        mat_idx = self.mat(spec_key)
        ret = bmesh.ops.create_uvsphere(
            self.bm,
            u_segments=max(6, segs),
            v_segments=max(4, rings),
            radius=1.0,
        )
        verts = ret["verts"]
        for v in verts:
            p = Vector((v.co.x * rx, v.co.y * ry, v.co.z * rz))
            if deform_fn is not None:
                p = deform_fn(p)
            v.co = p
        faces = list({f for v in verts for f in v.link_faces})
        rot_m = Euler(rot_euler, "XYZ").to_matrix().to_4x4()
        trans_m = Matrix.Translation(Vector(center))
        bmesh.ops.transform(self.bm, matrix=trans_m @ rot_m, verts=verts)
        self._set_smooth(faces, smooth)
        self._assign_mat(faces, mat_idx)

    def add_loft(
        self,
        rings_spec: list[tuple[tuple[float, float, float], float, float, tuple[float, float, float], Callable[[float, Vector], Vector] | None]],
        spec_key: str,
        segs: int = 14,
        cap_start: bool | float = True,
        cap_end: bool | float = True,
        smooth: bool = True,
    ) -> None:
        """Build a closed smooth-shaded sculpted lofted shell through arbitrary elliptical/shaped rings."""
        if len(rings_spec) < 2:
            return
        n_seg = max(5, segs)
        mat_idx = self.mat(spec_key)
        ring_verts: list[list[bmesh.types.BMVert]] = []
        centers: list[Vector] = []
        for center, rx, ry, rot_euler, shape_fn in rings_spec:
            cvec = Vector(center)
            centers.append(cvec)
            rot_m = Euler(rot_euler, "XYZ").to_matrix()
            rv: list[bmesh.types.BMVert] = []
            for i in range(n_seg):
                theta = (2.0 * math.pi * i) / n_seg
                p = Vector((math.cos(theta) * max(rx, 1e-5), math.sin(theta) * max(ry, 1e-5), 0.0))
                if shape_fn is not None:
                    p = shape_fn(theta, p)
                rv.append(self.bm.verts.new(cvec + (rot_m @ p)))
            ring_verts.append(rv)

        faces: list[bmesh.types.BMFace] = []
        cap_faces: list[bmesh.types.BMFace] = []
        for r_idx in range(len(ring_verts) - 1):
            r0 = ring_verts[r_idx]
            r1 = ring_verts[r_idx + 1]
            for i in range(n_seg):
                j = (i + 1) % n_seg
                try:
                    f = self.bm.faces.new((r0[i], r0[j], r1[j], r1[i]))
                    faces.append(f)
                except ValueError:
                    pass

        if cap_start is not False:
            t_start = (centers[0] - centers[1])
            dome = float(cap_start) if isinstance(cap_start, (int, float)) and not isinstance(cap_start, bool) else 0.0
            apex_co = centers[0] + (t_start.normalized() * dome if dome > 1e-6 and t_start.length > 1e-6 else Vector((0.0, 0.0, 0.0)))
            apex = self.bm.verts.new(apex_co)
            r0 = ring_verts[0]
            for i in range(n_seg):
                j = (i + 1) % n_seg
                try:
                    f = self.bm.faces.new((apex, r0[j], r0[i]))
                    (faces if dome > 1e-6 else cap_faces).append(f)
                except ValueError:
                    pass

        if cap_end is not False:
            t_end = (centers[-1] - centers[-2])
            dome = float(cap_end) if isinstance(cap_end, (int, float)) and not isinstance(cap_end, bool) else 0.0
            apex_co = centers[-1] + (t_end.normalized() * dome if dome > 1e-6 and t_end.length > 1e-6 else Vector((0.0, 0.0, 0.0)))
            apex = self.bm.verts.new(apex_co)
            rn = ring_verts[-1]
            for i in range(n_seg):
                j = (i + 1) % n_seg
                try:
                    f = self.bm.faces.new((apex, rn[i], rn[j]))
                    (faces if dome > 1e-6 else cap_faces).append(f)
                except ValueError:
                    pass

        self._set_smooth(faces, smooth)
        self._set_smooth(cap_faces, False)
        self._assign_mat(faces + cap_faces, mat_idx)

    def add_capsule(
        self,
        p0: tuple[float, float, float],
        p1: tuple[float, float, float],
        r0: float,
        r1: float,
        spec_key: str,
        segs: int = 12,
        cap_rings: int = 2,
        smooth: bool = True,
        scale_xy: tuple[float, float] = (1.0, 1.0),
    ) -> None:
        """Build a smooth tapered elliptical capsule from hemisphere center p0 to p1."""
        v0 = Vector(p0)
        v1 = Vector(p1)
        delta = v1 - v0
        length = delta.length
        if r0 <= 1e-6 or r1 <= 1e-6:
            return
        if length < 1e-6:
            self.add_ellipsoid(p0, (r0 * scale_xy[0], r0 * scale_xy[1], r0), spec_key, segs=segs, rings=max(4, cap_rings * 2), smooth=smooth)
            return
        n_seg = max(5, segs)
        c_rings = max(1, cap_rings)
        mat_idx = self.mat(spec_key)
        d_axis = delta / length
        ref = Vector((0.0, 1.0, 0.0)) if abs(d_axis.y) < 0.90 else Vector((1.0, 0.0, 0.0))
        u_axis = ref.cross(d_axis).normalized()
        v_axis = d_axis.cross(u_axis).normalized()
        sx, sy = scale_xy

        # Profile rings as (along_d_offset, radius)
        profile: list[tuple[float, float]] = []
        for k in range(1, c_rings + 1):
            phi = -math.pi * 0.5 + (math.pi * 0.5) * (k / float(c_rings))
            profile.append((r0 * math.sin(phi), max(1e-5, r0 * math.cos(phi))))
        profile.append((length * 0.5, 0.5 * (r0 + r1)))
        for k in range(0, c_rings):
            phi = (math.pi * 0.5) * (k / float(c_rings))
            profile.append((length + r1 * math.sin(phi), max(1e-5, r1 * math.cos(phi))))

        s_pole = self.bm.verts.new(v0 - d_axis * r0)
        e_pole = self.bm.verts.new(v1 + d_axis * r1)
        ring_verts: list[list[bmesh.types.BMVert]] = []
        for z_off, rad in profile:
            center = v0 + d_axis * z_off
            rv: list[bmesh.types.BMVert] = []
            for i in range(n_seg):
                theta = (2.0 * math.pi * i) / n_seg
                pos = center + u_axis * (math.cos(theta) * rad * sx) + v_axis * (math.sin(theta) * rad * sy)
                rv.append(self.bm.verts.new(pos))
            ring_verts.append(rv)

        faces: list[bmesh.types.BMFace] = []
        first_r = ring_verts[0]
        last_r = ring_verts[-1]
        for i in range(n_seg):
            j = (i + 1) % n_seg
            try:
                faces.append(self.bm.faces.new((s_pole, first_r[j], first_r[i])))
            except ValueError:
                pass
            try:
                faces.append(self.bm.faces.new((e_pole, last_r[i], last_r[j])))
            except ValueError:
                pass
        for r_idx in range(len(ring_verts) - 1):
            ra = ring_verts[r_idx]
            rb = ring_verts[r_idx + 1]
            for i in range(n_seg):
                j = (i + 1) % n_seg
                try:
                    faces.append(self.bm.faces.new((ra[i], ra[j], rb[j], rb[i])))
                except ValueError:
                    pass
        self._set_smooth(faces, smooth)
        self._assign_mat(faces, mat_idx)

    def add_smooth_box(
        self,
        center: tuple[float, float, float],
        size: tuple[float, float, float],
        spec_key: str,
        bevel: float = 0.015,
        segments: int = 2,
        rot_euler: tuple[float, float, float] = (0.0, 0.0, 0.0),
        smooth: bool = False,
    ) -> None:
        sx, sy, sz = size
        if sx <= 1e-6 or sy <= 1e-6 or sz <= 1e-6:
            return
        mat_idx = self.mat(spec_key)
        ret = bmesh.ops.create_cube(self.bm, size=1.0)
        verts = ret["verts"]
        bmesh.ops.transform(self.bm, matrix=Matrix.Diagonal((sx, sy, sz, 1.0)), verts=verts)
        faces_set = {f for v in verts for f in v.link_faces}
        edges_set = {e for v in verts for e in v.link_edges}
        all_verts = list(verts)
        if bevel > 1e-5:
            bw = min(bevel, min(sx, sy, sz) * 0.38)
            if bw > 1e-5:
                bev = bmesh.ops.bevel(
                    self.bm,
                    geom=list(edges_set),
                    offset=bw,
                    offset_type="OFFSET",
                    segments=max(1, segments),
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
        valid_faces = list({f for v in valid_verts for f in v.link_faces if f.is_valid})
        bmesh.ops.transform(self.bm, matrix=trans_m @ rot_m, verts=valid_verts)
        self._set_smooth(valid_faces, smooth)
        self._assign_mat(valid_faces, mat_idx)

    def add_smooth_cylinder(
        self,
        center: tuple[float, float, float],
        radius: float,
        height: float,
        segs: int,
        spec_key: str,
        axis: str = "Z",
        r_top: float | None = None,
        bevel_cap: float = 0.0,
        rot_euler: tuple[float, float, float] | None = None,
        smooth_sides: bool = True,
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
        faces_set = {f for v in verts for f in v.link_faces}
        all_verts = list(verts)
        half_h = height * 0.5
        cap_faces = [f for f in faces_set if all(abs(abs(v.co.z) - half_h) < 1e-4 for v in f.verts)]
        side_faces = [f for f in faces_set if f not in cap_faces]

        if bevel_cap > 1e-5:
            rim_edges = [
                e for e in {e for f in cap_faces for e in f.edges}
                if len(e.link_faces) == 2
            ]
            bw = min(bevel_cap, min(radius, r2, height) * 0.28)
            if bw > 1e-5 and rim_edges:
                bev = bmesh.ops.bevel(
                    self.bm,
                    geom=rim_edges,
                    offset=bw,
                    offset_type="OFFSET",
                    segments=1,
                    profile=0.5,
                    affect="EDGES",
                    clamp_overlap=True,
                )
                for f in bev.get("faces", []):
                    side_faces.append(f)
                    faces_set.add(f)
                for v in bev.get("verts", []):
                    all_verts.append(v)

        if rot_euler is not None:
            rot_m = Euler(rot_euler, "XYZ").to_matrix().to_4x4()
        elif axis == "X":
            rot_m = Matrix.Rotation(math.pi * 0.5, 4, "Y")
        elif axis == "Y":
            rot_m = Matrix.Rotation(math.pi * 0.5, 4, "X")
        else:
            rot_m = Matrix.Identity(4)
        trans_m = Matrix.Translation(Vector(center))
        valid_verts = [v for v in set(all_verts) if v.is_valid]
        valid_side = [f for f in set(side_faces) if f.is_valid]
        valid_cap = [f for f in set(cap_faces) if f.is_valid]
        bmesh.ops.transform(self.bm, matrix=trans_m @ rot_m, verts=valid_verts)
        self._set_smooth(valid_side, smooth_sides)
        self._set_smooth(valid_cap, False)
        self._assign_mat(valid_side + valid_cap, mat_idx)

    def add_curved_strip(
        self,
        center: tuple[float, float, float],
        radius: float,
        arc_rad: float,
        height: float,
        thickness: float,
        segs: int,
        spec_key: str,
        rot_euler: tuple[float, float, float] = (0.0, 0.0, 0.0),
        smooth: bool = True,
    ) -> None:
        """Build a watertight curved arc band facing +Y (Godot -Z) around local Z."""
        n_seg = max(3, segs)
        r_out = max(radius, 1e-4)
        r_in = max(1e-4, r_out - max(thickness, 1e-4))
        hz = height * 0.5
        mat_idx = self.mat(spec_key)
        rot_m = Euler(rot_euler, "XYZ").to_matrix()
        cvec = Vector(center)

        slices: list[tuple[bmesh.types.BMVert, bmesh.types.BMVert, bmesh.types.BMVert, bmesh.types.BMVert]] = []
        for i in range(n_seg + 1):
            a = -arc_rad * 0.5 + arc_rad * (i / float(n_seg))
            sa, ca = math.sin(a), math.cos(a)
            pts = (
                Vector((sa * r_in, ca * r_in, -hz)),
                Vector((sa * r_out, ca * r_out, -hz)),
                Vector((sa * r_out, ca * r_out, hz)),
                Vector((sa * r_in, ca * r_in, hz)),
            )
            slices.append(tuple(self.bm.verts.new(cvec + (rot_m @ p)) for p in pts))  # type: ignore[arg-type]

        curved_faces: list[bmesh.types.BMFace] = []
        flat_faces: list[bmesh.types.BMFace] = []
        for i in range(n_seg):
            a0, a1, a2, a3 = slices[i]
            b0, b1, b2, b3 = slices[i + 1]
            curved_faces.append(self.bm.faces.new((a1, b1, b2, a2)))  # outer
            curved_faces.append(self.bm.faces.new((b0, a0, a3, b3)))  # inner
            flat_faces.append(self.bm.faces.new((a2, b2, b3, a3)))    # top
            flat_faces.append(self.bm.faces.new((b1, a1, a0, b0)))    # bottom
        # End caps
        s0 = slices[0]
        s1 = slices[-1]
        flat_faces.append(self.bm.faces.new((s0[0], s0[1], s0[2], s0[3])))
        flat_faces.append(self.bm.faces.new((s1[1], s1[0], s1[3], s1[2])))
        self._set_smooth(curved_faces, smooth)
        self._set_smooth(flat_faces, False)
        self._assign_mat(curved_faces + flat_faces, mat_idx)

    def add_organic_cluster(
        self,
        center: tuple[float, float, float],
        radii: tuple[float, float, float],
        spec_key: str,
        subdiv: int = 2,
        seed: float = 0.0,
        droop: float = 0.14,
        flat_bottom: float = 0.38,
        smooth: bool = True,
    ) -> None:
        """Build a deterministic smooth-shaded organic foliage bough cluster (non-conical)."""
        rx, ry, rz = radii
        if rx <= 1e-6 or ry <= 1e-6 or rz <= 1e-6:
            return
        mat_idx = self.mat(spec_key)
        ret = bmesh.ops.create_icosphere(self.bm, subdivisions=max(1, subdiv), radius=1.0)
        verts = ret["verts"]
        for v in verts:
            u = v.co.normalized()
            theta = math.atan2(u.y, u.x)
            phi = math.asin(max(-1.0, min(1.0, u.z)))
            # Deterministic multi-harmonic pine needle bough modulation
            mod = (
                1.0
                + 0.14 * math.sin(3.0 * theta + seed) * math.cos(phi)
                + 0.09 * math.cos(5.0 * theta - seed * 1.7) * (math.cos(phi) ** 2)
                + 0.07 * math.sin(2.0 * theta + 3.0 * phi + seed * 0.9)
            )
            px = u.x * rx * mod
            py = u.y * ry * mod
            pz = u.z * rz * (0.94 + 0.08 * math.cos(4.0 * theta + seed))
            # Flatten underside gently & droop outer pine needle tips
            if pz < 0.0:
                pz *= (1.0 - flat_bottom)
            r_horiz = math.sqrt((u.x * u.x) + (u.y * u.y))
            pz -= droop * rz * (r_horiz ** 2) * (0.6 + 0.4 * math.sin(4.0 * theta + seed))
            v.co = Vector((px, py, pz)) + Vector(center)
        faces = list({f for v in verts for f in v.link_faces})
        self._set_smooth(faces, smooth)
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


# ---------------------------------------------------------------------------
# Milestone 5 Sculpted Smooth-Shaded Character, Robot, Animal & Hero Prop Builders
# (All face Blender +Y -> Godot -Z, bottom-center normalized, 3-tier LODs)
# ---------------------------------------------------------------------------


# 21. researcher_avatar ([0.58, 1.75, 0.34])
def build_researcher_avatar(size_m: list[float], _sibling_root: Path):
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"researcher_avatar_{lname}")
        seg_hi = (14, 9, 6)[detail]
        seg_md = (10, 6, 5)[detail]
        rings_hd = (10, 7, 5)[detail]
        cap_r = (2, 1, 1)[detail]
        bev_seg = 1
        bev_k = 1.0 if detail == 0 else 0.0

        # 1) Sculpted olive-brown hiking boots with snug contoured dark rubber lug soles (z=0.00..0.14)
        for side in (-1.0, 1.0):
            bx = side * 0.105
            # Contoured rounded rubber sole tucked snugly under boot upper (flush at z=0.0)
            mb.add_loft(
                [
                    ((bx, 0.022, 0.000), 0.047, 0.106, (0.0, 0.0, 0.0), None),
                    ((bx, 0.022, 0.028), 0.049, 0.108, (0.0, 0.0, 0.0), None),
                ],
                "rubber_black",
                segs=seg_md,
                cap_start=True,
                cap_end=True,
                smooth=True,
            )
            # Sculpted olive boot upper + rounded toe dome
            mb.add_loft(
                [
                    ((bx, 0.020, 0.026), 0.046, 0.100, (0.0, 0.0, 0.0), None),
                    ((bx, 0.015, 0.068), 0.044, 0.088, (0.0, 0.0, 0.0), None),
                    ((bx, -0.008, 0.112), 0.043, 0.056, (0.0, 0.0, 0.0), None),
                    ((bx, -0.010, 0.145), 0.046, 0.052, (0.0, 0.0, 0.0), None),
                ],
                "boot_olive",
                segs=seg_md,
                cap_start=0.006,
                cap_end=0.008,
            )
            mb.add_ellipsoid((bx, 0.082, 0.048), (0.043, 0.048, 0.030), "boot_olive", segs=seg_md, rings=max(4, rings_hd - 3))
            if detail == 0:
                mb.add_smooth_box((bx, 0.044, 0.090), (0.042, 0.032, 0.048), "rubber_black", bevel=0.006, segments=1, rot_euler=(math.radians(-22.0), 0.0, 0.0))

        # 2) Tailored dark slate trousers (sculpted lofted legs + pelvis + belt)
        for side in (-1.0, 1.0):
            lx = side * 0.102
            mb.add_loft(
                [
                    ((lx, -0.008, 0.130), 0.054, 0.060, (0.0, 0.0, 0.0), None),
                    ((lx, -0.012, 0.310), 0.060, 0.066, (0.0, 0.0, 0.0), None),
                    ((lx, 0.004, 0.495), 0.064, 0.070, (0.0, 0.0, 0.0), None),
                    ((lx * 0.96, -0.002, 0.700), 0.078, 0.086, (0.0, 0.0, 0.0), None),
                    ((lx * 0.88, -0.005, 0.880), 0.084, 0.094, (0.0, 0.0, 0.0), None),
                ],
                "trousers_slate",
                segs=seg_hi,
                cap_start=0.008,
                cap_end=0.014,
            )
        mb.add_loft(
            [
                ((0.0, -0.006, 0.790), 0.168, 0.102, (0.0, 0.0, 0.0), None),
                ((0.0, -0.004, 0.890), 0.174, 0.108, (0.0, 0.0, 0.0), None),
                ((0.0, -0.002, 0.975), 0.158, 0.098, (0.0, 0.0, 0.0), None),
            ],
            "trousers_slate",
            segs=seg_hi,
            cap_start=0.018,
            cap_end=0.010,
        )
        if detail <= 1:
            mb.add_loft(
                [
                    ((0.0, -0.002, 0.945), 0.162, 0.101, (0.0, 0.0, 0.0), None),
                    ((0.0, -0.002, 0.980), 0.162, 0.101, (0.0, 0.0, 0.0), None),
                ],
                "rubber_black",
                segs=seg_md,
                cap_start=False,
                cap_end=False,
            )
            mb.add_smooth_box((0.0, 0.103, 0.962), (0.044, 0.014, 0.034), "stainless_steel", bevel=0.004, segments=1)

        # 3) Dark charcoal inner shirt torso (visible down open center V of lab jacket)
        mb.add_loft(
            [
                ((0.0, -0.004, 0.940), 0.138, 0.092, (0.0, 0.0, 0.0), None),
                ((0.0, 0.002, 1.120), 0.146, 0.100, (0.0, 0.0, 0.0), None),
                ((0.0, 0.006, 1.300), 0.158, 0.102, (0.0, 0.0, 0.0), None),
                ((0.0, 0.000, 1.435), 0.132, 0.084, (0.0, 0.0, 0.0), None),
            ],
            "shirt_charcoal",
            segs=seg_hi,
            cap_start=0.010,
            cap_end=0.014,
        )

        # 4) Tailored slate-teal lab utility jacket (#46646e) wrapping back, sides & proud front panels
        def _jacket_back_shape(theta: float, p: Vector) -> Vector:
            if p.y > 0.0 and abs(p.x) < 0.068:
                t = 1.0 - (abs(p.x) / 0.068)
                p = Vector((p.x, p.y - 0.026 * t, p.z))
            return p

        mb.add_loft(
            [
                ((0.0, -0.008, 0.835), 0.184, 0.114, (0.0, 0.0, 0.0), _jacket_back_shape),
                ((0.0, -0.006, 1.030), 0.172, 0.110, (0.0, 0.0, 0.0), _jacket_back_shape),
                ((0.0, -0.002, 1.240), 0.194, 0.118, (0.0, 0.0, 0.0), _jacket_back_shape),
                ((0.0, -0.004, 1.385), 0.212, 0.112, (0.0, 0.0, 0.0), _jacket_back_shape),
                ((0.0, -0.006, 1.455), 0.154, 0.088, (0.0, 0.0, 0.0), None),
            ],
            "jacket_teal",
            segs=seg_hi,
            cap_start=0.010,
            cap_end=0.012,
        )
        # Left & right sculpted jacket front panels & lapels cleanly proud of the shirt reveal
        for side in (-1.0, 1.0):
            mb.add_smooth_box(
                (side * 0.116, 0.086, 1.125),
                (0.110, 0.056, 0.560),
                "jacket_teal",
                bevel=0.014 * bev_k,
                segments=bev_seg,
                rot_euler=(0.0, 0.0, side * math.radians(-10.0)),
            )
            mb.add_smooth_box(
                (side * 0.086, 0.092, 1.375),
                (0.056, 0.036, 0.145),
                "jacket_teal",
                bevel=0.009 * bev_k,
                segments=1,
                rot_euler=(math.radians(-8.0), side * math.radians(16.0), side * math.radians(-18.0)),
            )
            if detail <= 1:
                mb.add_smooth_box(
                    (side * 0.118, 0.112, 0.945),
                    (0.082, 0.018, 0.108),
                    "jacket_teal",
                    bevel=0.006 * bev_k,
                    segments=1,
                    rot_euler=(0.0, 0.0, side * math.radians(-10.0)),
                )
        mb.add_curved_strip(
            (0.0, -0.004, 1.452),
            0.082,
            math.radians(210.0),
            0.048,
            0.018,
            seg_md,
            "jacket_teal",
            rot_euler=(0.0, 0.0, math.pi),
        )
        if detail == 0:
            mb.add_smooth_box((-0.108, 0.114, 1.255), (0.062, 0.016, 0.076), "jacket_teal", bevel=0.005, segments=1, rot_euler=(0.0, 0.0, math.radians(8.0)))
            for bz in (1.03, 1.14, 1.25):
                mb.add_ellipsoid((0.064, 0.118, bz), (0.009, 0.006, 0.009), "dark_steel", segs=8, rings=4)

        # 5) Sculpted tapered arms, elbows & hands in clean athletic stance (span X = +-0.29 m)
        for side in (-1.0, 1.0):
            mb.add_ellipsoid((side * 0.198, -0.004, 1.385), (0.060, 0.058, 0.062), "jacket_teal", segs=seg_md, rings=max(5, rings_hd - 2))
            mb.add_capsule((side * 0.204, -0.004, 1.365), (side * 0.240, -0.014, 1.135), 0.053, 0.044, "jacket_teal", segs=seg_md, cap_rings=cap_r)
            mb.add_capsule((side * 0.240, -0.014, 1.135), (side * 0.255, 0.032, 0.905), 0.043, 0.035, "jacket_teal", segs=seg_md, cap_rings=cap_r)
            mb.add_ellipsoid(
                (side * 0.260, 0.046, 0.835),
                (0.028, 0.042, 0.055),
                "skin_warm",
                segs=seg_md,
                rings=max(4, rings_hd - 3),
                rot_euler=(math.radians(10.0), side * math.radians(-8.0), 0.0),
            )
            if detail <= 1:
                mb.add_capsule((side * 0.246, 0.072, 0.855), (side * 0.240, 0.088, 0.818), 0.012, 0.010, "skin_warm", segs=max(5, seg_md - 3), cap_rings=1)

        # 6) Burnt-orange rounded field instrument backpack (#b85b2c) on -Y back (Godot +Z)
        mb.add_smooth_box((0.0, -0.158, 1.225), (0.275, 0.120, 0.370), "backpack_rust", bevel=0.028 * bev_k, segments=bev_seg)
        mb.add_capsule((-0.105, -0.152, 1.425), (0.105, -0.152, 1.425), 0.048, 0.048, "backpack_rust", segs=seg_md, cap_rings=cap_r)
        if detail <= 1:
            for side in (-1.0, 1.0):
                mb.add_smooth_box((side * 0.152, -0.154, 1.135), (0.048, 0.086, 0.165), "backpack_rust", bevel=0.012, segments=1)
                # Routed shoulder straps clearly proud over shoulders & down the front jacket chest
                mb.add_capsule(
                    (side * 0.122, -0.105, 1.430),
                    (side * 0.138, 0.055, 1.448),
                    0.020,
                    0.020,
                    "backpack_rust",
                    segs=max(6, seg_md - 2),
                    cap_rings=1,
                    scale_xy=(1.25, 0.55),
                )
                mb.add_capsule(
                    (side * 0.138, 0.055, 1.448),
                    (side * 0.148, 0.118, 1.340),
                    0.020,
                    0.020,
                    "backpack_rust",
                    segs=max(6, seg_md - 2),
                    cap_rings=1,
                    scale_xy=(1.25, 0.55),
                )
                mb.add_capsule(
                    (side * 0.148, 0.118, 1.340),
                    (side * 0.156, 0.116, 1.155),
                    0.020,
                    0.018,
                    "backpack_rust",
                    segs=max(6, seg_md - 2),
                    cap_rings=1,
                    scale_xy=(1.25, 0.55),
                )
                if detail == 0:
                    mb.add_smooth_box((side * 0.148, 0.128, 1.325), (0.036, 0.012, 0.024), "stainless_steel", bevel=0.003, segments=1)
                    mb.add_smooth_box((side * 0.072, -0.217, 1.260), (0.024, 0.012, 0.340), "timber_dark", bevel=0.004, segments=1)

        # 7) Neck, sculpted oval head, dark hair crown & curved glossy AR visor glasses (z=1.43..1.75)
        mb.add_capsule((0.0, 0.0, 1.435), (0.0, 0.006, 1.525), 0.052, 0.046, "skin_warm", segs=seg_md, cap_rings=1)

        def _head_sculpt(p: Vector) -> Vector:
            if p.z < 0.0:
                t = min(1.0, abs(p.z) / 0.112)
                p = Vector((p.x * (1.0 - 0.24 * t), p.y * (1.0 - 0.10 * t), p.z))
            if p.y > 0.04 and abs(p.z) < 0.04:
                p = Vector((p.x * 0.96, p.y, p.z))
            return p

        mb.add_ellipsoid((0.0, 0.012, 1.615), (0.088, 0.102, 0.112), "skin_warm", segs=seg_hi, rings=rings_hd, deform_fn=_head_sculpt)
        if detail <= 1:
            mb.add_ellipsoid((0.0, 0.106, 1.608), (0.014, 0.020, 0.022), "skin_warm", segs=8, rings=5)
            for side in (-1.0, 1.0):
                mb.add_ellipsoid((side * 0.088, 0.004, 1.612), (0.014, 0.022, 0.028), "skin_warm", segs=8, rings=5)

        def _hair_sculpt(p: Vector) -> Vector:
            if p.z < -0.02 and p.y > 0.02:
                p = Vector((p.x, p.y - 0.032, p.z))
            if p.z > 0.02 and p.y > 0.0:
                p = Vector((p.x, p.y + 0.010, p.z + 0.010 * math.cos(p.x * 12.0)))
            return p

        mb.add_ellipsoid((0.0, -0.004, 1.662), (0.095, 0.108, 0.082), "hair_dark", segs=seg_hi, rings=max(5, rings_hd - 2), deform_fn=_hair_sculpt)
        mb.add_curved_strip((0.0, 0.026, 1.632), 0.096, math.radians(118.0), 0.044, 0.014, seg_md, "ar_visor_glass", smooth=True)
        if detail <= 1:
            for side in (-1.0, 1.0):
                mb.add_capsule((side * 0.084, 0.072, 1.635), (side * 0.088, 0.004, 1.632), 0.007, 0.006, "ar_visor_glass", segs=6, cap_rings=1)

        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 22. robot_atlas_01 ([0.68, 1.65, 0.38])
def build_robot_atlas_01(size_m: list[float], _sibling_root: Path):
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"robot_atlas_01_{lname}")
        seg_hi = (14, 9, 6)[detail]
        seg_md = (10, 6, 5)[detail]
        rings_hd = (10, 7, 5)[detail]
        cap_r = (2, 1, 1)[detail]
        bev_seg = 1
        bev_k = 1.0 if detail == 0 else 0.0

        # 1) Sculpted articulated titanium & charcoal metal feet (snug athletic sole, z=0.00..0.115)
        for side in (-1.0, 1.0):
            fx = side * 0.122
            mb.add_smooth_box((fx, 0.024, 0.014), (0.096, 0.212, 0.028), "servo_charcoal", bevel=0.008 * bev_k, segments=bev_seg)
            mb.add_smooth_box((fx, 0.028, 0.046), (0.090, 0.188, 0.040), "titanium_brushed", bevel=0.012 * bev_k, segments=bev_seg)
            mb.add_smooth_cylinder((fx, -0.008, 0.096), 0.036, 0.072, seg_md, "servo_charcoal", axis="X", bevel_cap=0.004 if detail == 0 else 0.0)

        # 2) Sculpted legs: titanium cores + cobalt shin/thigh armor + charcoal knee servo drums
        for side in (-1.0, 1.0):
            lx = side * 0.122
            mb.add_loft(
                [
                    ((lx, -0.008, 0.112), 0.044, 0.052, (0.0, 0.0, 0.0), None),
                    ((lx, -0.006, 0.280), 0.054, 0.062, (0.0, 0.0, 0.0), None),
                    ((lx, -0.002, 0.445), 0.056, 0.064, (0.0, 0.0, 0.0), None),
                ],
                "titanium_brushed",
                segs=seg_md,
                cap_start=0.008,
                cap_end=0.010,
            )
            mb.add_curved_strip((lx, -0.006, 0.285), 0.072, math.radians(125.0), 0.290, 0.018, seg_md, "armor_cobalt", smooth=True)
            mb.add_smooth_cylinder((lx, 0.0, 0.478), 0.055, 0.100, seg_md, "servo_charcoal", axis="X", bevel_cap=0.005 if detail == 0 else 0.0)
            if detail <= 1:
                mb.add_smooth_box((lx, 0.052, 0.482), (0.068, 0.032, 0.084), "servo_charcoal", bevel=0.010, segments=bev_seg)

            mb.add_loft(
                [
                    ((lx, 0.0, 0.515), 0.058, 0.068, (0.0, 0.0, 0.0), None),
                    ((lx, -0.004, 0.670), 0.070, 0.080, (0.0, 0.0, 0.0), None),
                    ((lx * 0.94, -0.006, 0.825), 0.072, 0.082, (0.0, 0.0, 0.0), None),
                ],
                "titanium_brushed",
                segs=seg_hi,
                cap_start=0.010,
                cap_end=0.014,
            )
            mb.add_curved_strip(
                (lx, -0.004, 0.680),
                0.084,
                math.radians(135.0),
                0.275,
                0.018,
                seg_md,
                "armor_cobalt",
                rot_euler=(0.0, 0.0, side * math.radians(-22.0)),
                smooth=True,
            )

        # 3) Pelvis chassis & ribbed mechanical waist core (z=0.79..1.11)
        mb.add_loft(
            [
                ((0.0, -0.005, 0.785), 0.125, 0.092, (0.0, 0.0, 0.0), None),
                ((0.0, -0.005, 0.875), 0.165, 0.108, (0.0, 0.0, 0.0), None),
                ((0.0, -0.004, 0.930), 0.142, 0.098, (0.0, 0.0, 0.0), None),
            ],
            "titanium_brushed",
            segs=seg_hi,
            cap_start=0.012,
            cap_end=0.010,
        )
        mb.add_smooth_box((0.0, 0.088, 0.835), (0.094, 0.044, 0.116), "armor_cobalt", bevel=0.012 * bev_k, segments=bev_seg)
        mb.add_loft(
            [
                ((0.0, -0.006, 0.915), 0.108, 0.086, (0.0, 0.0, 0.0), None),
                ((0.0, -0.004, 1.015), 0.116, 0.092, (0.0, 0.0, 0.0), None),
                ((0.0, -0.002, 1.110), 0.132, 0.102, (0.0, 0.0, 0.0), None),
            ],
            "servo_charcoal",
            segs=seg_md,
            cap_start=0.008,
            cap_end=0.010,
        )
        if detail <= 1:
            for rz in (0.955, 1.010, 1.065):
                mb.add_smooth_box((0.0, 0.072, rz), (0.126, 0.042, 0.032), "titanium_brushed", bevel=0.007, segments=1)

        # 4) Chamfered brushed-titanium chest cuirass & rear aerospace power pack (depth = 0.37 m)
        def _cuirass_shape(theta: float, p: Vector) -> Vector:
            if p.y > 0.0:
                p = Vector((p.x, p.y * (1.06 - 0.12 * abs(math.cos(theta))), p.z))
            return p

        mb.add_loft(
            [
                ((0.0, -0.004, 1.085), 0.155, 0.112, (0.0, 0.0, 0.0), _cuirass_shape),
                ((0.0, 0.004, 1.215), 0.192, 0.134, (0.0, 0.0, 0.0), _cuirass_shape),
                ((0.0, 0.002, 1.335), 0.205, 0.128, (0.0, 0.0, 0.0), _cuirass_shape),
                ((0.0, -0.006, 1.398), 0.142, 0.096, (0.0, 0.0, 0.0), None),
            ],
            "titanium_brushed",
            segs=seg_hi,
            cap_start=0.012,
            cap_end=0.014,
        )
        mb.add_smooth_box((0.0, -0.158, 1.225), (0.215, 0.105, 0.295), "servo_charcoal", bevel=0.018 * bev_k, segments=bev_seg)
        mb.add_smooth_box((0.0, -0.185, 1.245), (0.160, 0.052, 0.220), "titanium_brushed", bevel=0.012 * bev_k, segments=1)
        if detail == 0:
            for side in (-1.0, 1.0):
                mb.add_smooth_box(
                    (side * 0.112, 0.104, 1.145),
                    (0.048, 0.018, 0.038),
                    "servo_charcoal",
                    bevel=0.004,
                    segments=1,
                    rot_euler=(math.radians(12.0), 0.0, side * math.radians(-26.0)),
                )

        # 5) Shoulder servo drums, cobalt pauldrons, arms & dual two-prong precision grippers (X = +-0.34 m)
        for side in (-1.0, 1.0):
            mb.add_smooth_cylinder((side * 0.224, 0.0, 1.320), 0.052, 0.086, seg_md, "servo_charcoal", axis="Y", bevel_cap=0.005 if detail == 0 else 0.0)
            mb.add_ellipsoid(
                (side * 0.236, 0.0, 1.352),
                (0.066, 0.070, 0.050),
                "armor_cobalt",
                segs=seg_md,
                rings=max(5, rings_hd - 3),
                rot_euler=(0.0, side * math.radians(24.0), 0.0),
            )
            mb.add_capsule((side * 0.240, 0.0, 1.300), (side * 0.270, -0.008, 1.065), 0.045, 0.041, "titanium_brushed", segs=seg_md, cap_rings=cap_r)
            mb.add_smooth_cylinder((side * 0.272, -0.008, 1.050), 0.045, 0.076, seg_md, "servo_charcoal", axis="X", bevel_cap=0.004 if detail == 0 else 0.0)
            mb.add_capsule((side * 0.272, -0.008, 1.030), (side * 0.292, 0.032, 0.830), 0.041, 0.033, "titanium_brushed", segs=seg_md, cap_rings=cap_r)
            mb.add_curved_strip(
                (side * 0.284, 0.012, 0.930),
                0.049,
                math.radians(150.0),
                0.170,
                0.014,
                max(5, seg_md - 2),
                "armor_cobalt",
                rot_euler=(math.radians(-10.0), side * math.radians(6.0), side * math.radians(-85.0)),
                smooth=True,
            )
            mb.add_smooth_box((side * 0.294, 0.038, 0.805), (0.048, 0.046, 0.048), "titanium_brushed", bevel=0.008, segments=1)
            if detail <= 1:
                for prong in (-1.0, 1.0):
                    px_mid = side * (0.294 + prong * 0.026)
                    px_tip = side * (0.294 + prong * 0.014)
                    mb.add_capsule((side * 0.294, 0.038, 0.785), (px_mid, 0.052, 0.742), 0.011, 0.010, "servo_charcoal", segs=6 if detail == 0 else 5, cap_rings=1)
                    mb.add_capsule((px_mid, 0.052, 0.742), (px_tip, 0.064, 0.698), 0.010, 0.008, "servo_charcoal", segs=6 if detail == 0 else 5, cap_rings=1)
            else:
                mb.add_box((side * 0.294, 0.048, 0.742), (0.056, 0.038, 0.095), "servo_charcoal")

        # 6) Neck & rounded titanium helmet with cobalt crown/cheek armor & glowing cyan visor (z=1.38..1.65)
        mb.add_smooth_cylinder((0.0, 0.0, 1.422), 0.044, 0.090, seg_md, "servo_charcoal")
        if detail == 0:
            for side in (-1.0, 1.0):
                mb.add_capsule((side * 0.052, 0.010, 1.390), (side * 0.042, 0.014, 1.460), 0.010, 0.009, "titanium_brushed", segs=6, cap_rings=1)

        def _helmet_sculpt(p: Vector) -> Vector:
            if p.z < 0.0:
                t = min(1.0, abs(p.z) / 0.110)
                p = Vector((p.x * (1.0 - 0.18 * t), p.y * (1.0 - 0.08 * t), p.z))
            return p

        mb.add_ellipsoid((0.0, 0.010, 1.540), (0.100, 0.118, 0.106), "titanium_brushed", segs=seg_hi, rings=rings_hd, deform_fn=_helmet_sculpt)
        mb.add_ellipsoid((0.0, 0.006, 1.608), (0.064, 0.098, 0.042), "armor_cobalt", segs=seg_md, rings=max(4, rings_hd - 4))
        for side in (-1.0, 1.0):
            mb.add_ellipsoid((side * 0.082, 0.022, 1.495), (0.028, 0.054, 0.042), "armor_cobalt", segs=max(5, seg_md - 2), rings=4)
        mb.add_curved_strip((0.0, 0.018, 1.552), 0.116, math.radians(82.0), 0.044, 0.016, seg_md, "visor_dark_gloss", smooth=True)
        mb.add_curved_strip((0.0, 0.024, 1.552), 0.118, math.radians(68.0), 0.020, 0.010, seg_md, "robot_visor_emissive", smooth=True)

        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 23. robot_pocketpal_02 ([0.58, 1.44, 0.36])
def build_robot_pocketpal_02(size_m: list[float], _sibling_root: Path):
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"robot_pocketpal_02_{lname}")
        seg_hi = (14, 9, 6)[detail]
        seg_md = (10, 6, 5)[detail]
        rings_hd = (10, 7, 5)[detail]
        cap_r = (2, 1, 1)[detail]

        # 1) Sturdy cushioned rounded feet (snug oval sole matching rounded pearl shell, z=0.00..0.10)
        for side in (-1.0, 1.0):
            fx = side * 0.110
            mb.add_loft(
                [
                    ((fx, 0.022, 0.000), 0.056, 0.102, (0.0, 0.0, 0.0), None),
                    ((fx, 0.022, 0.026), 0.058, 0.104, (0.0, 0.0, 0.0), None),
                ],
                "servo_charcoal",
                segs=seg_md,
                cap_start=True,
                cap_end=True,
                smooth=True,
            )
            mb.add_ellipsoid((fx, 0.024, 0.048), (0.056, 0.100, 0.036), "polymer_pearl", segs=seg_md, rings=max(4, rings_hd - 4))
            mb.add_curved_strip((fx, 0.015, 0.072), 0.057, math.radians(200.0), 0.030, 0.013, seg_md, "polymer_teal", smooth=True)

        # 2) Curved pearl-white thigh & shin pods with muted-teal accents & dark knee servos (z=0.08..0.72)
        for side in (-1.0, 1.0):
            lx = side * 0.110
            mb.add_loft(
                [
                    ((lx, 0.0, 0.095), 0.046, 0.052, (0.0, 0.0, 0.0), None),
                    ((lx, 0.004, 0.220), 0.064, 0.072, (0.0, 0.0, 0.0), None),
                    ((lx, 0.006, 0.345), 0.068, 0.074, (0.0, 0.0, 0.0), None),
                    ((lx, 0.002, 0.388), 0.052, 0.058, (0.0, 0.0, 0.0), None),
                ],
                "polymer_pearl",
                segs=seg_md,
                cap_start=0.008,
                cap_end=0.010,
            )
            mb.add_smooth_cylinder((lx, -0.004, 0.405), 0.049, 0.092, seg_md, "servo_charcoal", axis="X")
            mb.add_ellipsoid((lx, 0.046, 0.410), (0.045, 0.033, 0.050), "polymer_pearl", segs=seg_md, rings=max(4, rings_hd - 4))
            mb.add_capsule((lx * 0.96, 0.0, 0.440), (lx * 0.90, 0.0, 0.680), 0.056, 0.064, "polymer_teal", segs=seg_md, cap_rings=1)
            mb.add_ellipsoid(
                (lx * 1.12, 0.008, 0.580),
                (0.066, 0.086, 0.145),
                "polymer_pearl",
                segs=seg_hi,
                rings=max(5, rings_hd - 2),
                rot_euler=(0.0, side * math.radians(-8.0), 0.0),
            )

        # 3) Compact rounded pelvis, muted-teal ribbed abdomen & smooth pearl-white chest shell (z=0.65..1.11)
        mb.add_ellipsoid((0.0, 0.0, 0.725), (0.144, 0.105, 0.082), "polymer_pearl", segs=seg_hi, rings=max(5, rings_hd - 3))
        mb.add_loft(
            [
                ((0.0, -0.002, 0.765), 0.106, 0.088, (0.0, 0.0, 0.0), None),
                ((0.0, 0.004, 0.835), 0.118, 0.098, (0.0, 0.0, 0.0), None),
                ((0.0, 0.004, 0.905), 0.134, 0.106, (0.0, 0.0, 0.0), None),
            ],
            "polymer_teal",
            segs=seg_md,
            cap_start=0.008,
            cap_end=0.010,
        )
        mb.add_loft(
            [
                ((0.0, 0.002, 0.885), 0.148, 0.118, (0.0, 0.0, 0.0), None),
                ((0.0, 0.010, 0.985), 0.170, 0.136, (0.0, 0.0, 0.0), None),
                ((0.0, 0.004, 1.070), 0.158, 0.122, (0.0, 0.0, 0.0), None),
                ((0.0, 0.0, 1.115), 0.110, 0.092, (0.0, 0.0, 0.0), None),
            ],
            "polymer_pearl",
            segs=seg_hi,
            cap_start=0.014,
            cap_end=0.014,
        )
        for side in (-1.0, 1.0):
            mb.add_ellipsoid((side * 0.154, 0.004, 0.990), (0.028, 0.072, 0.078), "polymer_teal", segs=seg_md, rings=5)
        mb.add_ellipsoid((0.0, -0.112, 0.990), (0.125, 0.068, 0.115), "polymer_pearl", segs=seg_md, rings=5)

        # 4) Compact rounded shoulder caps, teal upper arms, pearl forearm pods & utility hands (X = +-0.29 m)
        for side in (-1.0, 1.0):
            mb.add_ellipsoid((side * 0.206, 0.0, 1.040), (0.064, 0.066, 0.062), "polymer_pearl", segs=seg_md, rings=max(5, rings_hd - 3))
            mb.add_capsule((side * 0.214, 0.0, 0.995), (side * 0.236, -0.004, 0.840), 0.045, 0.039, "polymer_teal", segs=seg_md, cap_rings=cap_r)
            mb.add_smooth_cylinder((side * 0.238, -0.004, 0.822), 0.041, 0.070, seg_md, "servo_charcoal", axis="X")
            mb.add_capsule((side * 0.240, -0.002, 0.798), (side * 0.258, 0.028, 0.635), 0.046, 0.037, "polymer_pearl", segs=seg_md, cap_rings=cap_r)
            if detail <= 1:
                mb.add_smooth_cylinder((side * 0.258, 0.028, 0.625), 0.037, 0.022, seg_md, "polymer_teal")
            mb.add_ellipsoid((side * 0.260, 0.038, 0.580), (0.028, 0.038, 0.042), "polymer_pearl", segs=seg_md, rings=4)
            if detail <= 1:
                mb.add_capsule((side * 0.258, 0.048, 0.555), (side * 0.250, 0.060, 0.525), 0.015, 0.013, "polymer_teal", segs=5, cap_rings=1)
                mb.add_capsule((side * 0.242, 0.064, 0.585), (side * 0.236, 0.078, 0.556), 0.011, 0.009, "polymer_teal", segs=5, cap_rings=1)

        # 5) Oversized curved glossy dark face visor dome head + glowing cyan status bar (z=1.10..1.44)
        mb.add_smooth_cylinder((0.0, 0.0, 1.132), 0.052, 0.072, seg_md, "servo_charcoal")
        mb.add_ellipsoid((0.0, -0.008, 1.288), (0.152, 0.156, 0.152), "polymer_pearl", segs=seg_hi, rings=rings_hd)
        for side in (-1.0, 1.0):
            mb.add_smooth_cylinder((side * 0.152, -0.004, 1.288), 0.056, 0.026, seg_md, "polymer_pearl", axis="X", bevel_cap=0.005 if detail == 0 else 0.0)
            if detail <= 1:
                mb.add_smooth_cylinder((side * 0.162, -0.004, 1.288), 0.034, 0.014, seg_md, "polymer_teal", axis="X")
        # Clean non-grazing glossy dark visor dome bulging forward (+Y to +0.180 m)
        mb.add_ellipsoid((0.0, 0.052, 1.286), (0.126, 0.128, 0.118), "visor_dark_gloss", segs=seg_hi, rings=rings_hd)
        mb.add_curved_strip((0.0, 0.050, 1.292), 0.132, math.radians(66.0), 0.024, 0.012, seg_md, "robot_visor_emissive", smooth=True)

        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 24. animal_rover_01 ([0.36, 0.78, 0.94], facing +Y Blender -> -Z Godot)
def build_animal_rover_01(size_m: list[float], _sibling_root: Path):
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"animal_rover_01_{lname}")
        seg_hi = (14, 9, 6)[detail]
        seg_md = (10, 6, 5)[detail]
        rings_hd = (10, 7, 5)[detail]
        cap_r = (2, 1, 1)[detail]
        rx90 = (math.pi * 0.5, 0.0, 0.0)

        # 1) Sculpted organic Border Collie torso loft + smooth muscular haunches
        mb.add_loft(
            [
                ((0.0, -0.270, 0.445), 0.092, 0.086, rx90, None),
                ((0.0, -0.190, 0.468), 0.128, 0.122, rx90, None),
                ((0.0, -0.065, 0.460), 0.112, 0.104, rx90, None),
                ((0.0, 0.065, 0.448), 0.136, 0.142, rx90, None),
                ((0.0, 0.175, 0.468), 0.138, 0.136, rx90, None),
                ((0.0, 0.232, 0.505), 0.098, 0.098, rx90, None),
            ],
            "coat_collie_black",
            segs=seg_hi,
            cap_start=0.045,
            cap_end=0.032,
        )
        # Blend muscular rear haunches seamlessly into rump
        for side in (-1.0, 1.0):
            mb.add_ellipsoid((side * 0.088, -0.185, 0.422), (0.056, 0.088, 0.092), "coat_collie_black", segs=seg_md, rings=5)

        # Fluffy white chest ruff & lower chest coat (#eef1f5)
        mb.add_ellipsoid((0.0, 0.188, 0.435), (0.134, 0.126, 0.132), "coat_collie_white", segs=seg_hi, rings=max(5, rings_hd - 2), rot_euler=(math.radians(-18.0), 0.0, 0.0))
        mb.add_ellipsoid((0.0, 0.045, 0.365), (0.094, 0.152, 0.060), "coat_collie_white", segs=seg_md, rings=5)

        # 2) Curved neck + clearly visible matte teal smart telemetry collar (#2b7f82) + silver ID tag
        mb.add_capsule((0.0, 0.170, 0.515), (0.0, 0.265, 0.625), 0.080, 0.068, "coat_collie_black", segs=seg_md, cap_rings=cap_r)
        mb.add_ellipsoid((0.0, 0.222, 0.525), (0.088, 0.078, 0.076), "coat_collie_white", segs=seg_md, rings=max(4, rings_hd - 3), rot_euler=(math.radians(-30.0), 0.0, 0.0))
        # Proud matte-teal telemetry collar clearly wrapping neck above white ruff
        mb.add_loft(
            [
                ((0.0, 0.222, 0.556), 0.104, 0.100, (math.radians(34.0), 0.0, 0.0), None),
                ((0.0, 0.244, 0.588), 0.100, 0.096, (math.radians(34.0), 0.0, 0.0), None),
            ],
            "collar_teal",
            segs=seg_hi,
            cap_start=False,
            cap_end=False,
        )
        if detail <= 1:
            mb.add_smooth_cylinder((0.0, 0.312, 0.526), 0.020, 0.009, max(8, seg_md), "stainless_steel", axis="Y")

        # 3) Sculpted Border Collie head, continuous white blaze, graceful snout, nose & folded ears
        def _dog_head_sculpt(p: Vector) -> Vector:
            if p.y > 0.0:
                t = min(1.0, p.y / 0.115)
                p = Vector((p.x * (1.0 - 0.18 * t), p.y, p.z * (1.0 - 0.10 * t)))
            return p

        mb.add_ellipsoid((0.0, 0.295, 0.655), (0.092, 0.114, 0.088), "coat_collie_black", segs=seg_hi, rings=rings_hd, deform_fn=_dog_head_sculpt)
        # Continuous proud white facial blaze running cleanly from forehead down nose bridge
        mb.add_capsule((0.0, 0.348, 0.734), (0.0, 0.398, 0.688), 0.020, 0.022, "coat_collie_white", segs=seg_md, cap_rings=1, scale_xy=(0.95, 0.55))
        mb.add_capsule((0.0, 0.398, 0.688), (0.0, 0.415, 0.648), 0.022, 0.026, "coat_collie_white", segs=seg_md, cap_rings=1, scale_xy=(0.95, 0.55))
        # Tapered graceful white snout extending forward (+Y)
        mb.add_loft(
            [
                ((0.0, 0.362, 0.630), 0.052, 0.046, rx90, None),
                ((0.0, 0.422, 0.625), 0.040, 0.036, rx90, None),
                ((0.0, 0.458, 0.624), 0.029, 0.027, rx90, None),
            ],
            "coat_collie_white",
            segs=seg_md,
            cap_start=0.012,
            cap_end=0.010,
        )
        # Glossy dark nose tip (reaching Y = +0.472 m) & naturally seated dark eyes
        mb.add_ellipsoid((0.0, 0.462, 0.634), (0.021, 0.015, 0.015), "nose_dark", segs=8, rings=5)
        if detail <= 1:
            for side in (-1.0, 1.0):
                mb.add_ellipsoid((side * 0.048, 0.368, 0.678), (0.011, 0.011, 0.011), "nose_dark", segs=8, rings=4)

        # Softer, wider perky semi-folded Border Collie ears (W ~ 0.35 m, H = 0.78 m)
        for side in (-1.0, 1.0):
            mb.add_capsule(
                (side * 0.064, 0.275, 0.710),
                (side * 0.122, 0.285, 0.768),
                0.034,
                0.026,
                "coat_collie_black",
                segs=max(6, seg_md - 2),
                cap_rings=1,
                scale_xy=(0.55, 1.30),
            )
            mb.add_capsule(
                (side * 0.122, 0.285, 0.768),
                (side * 0.168, 0.318, 0.740),
                0.026,
                0.014,
                "coat_collie_black",
                segs=max(6, seg_md - 2),
                cap_rings=1,
                scale_xy=(0.50, 1.25),
            )

        # 4) 4 Sculpted anatomically tapered legs with white socks & paws (z=0.00..0.44)
        for side in (-1.0, 1.0):
            fx = side * 0.095
            mb.add_capsule((fx, 0.162, 0.435), (fx, 0.155, 0.285), 0.052, 0.038, "coat_collie_black", segs=seg_md, cap_rings=1)
            mb.add_capsule((fx, 0.155, 0.280), (fx, 0.168, 0.038), 0.036, 0.026, "coat_collie_white", segs=seg_md, cap_rings=cap_r)
            mb.add_ellipsoid((fx, 0.188, 0.024), (0.032, 0.044, 0.024), "coat_collie_white", segs=seg_md, rings=4)

            rx = side * 0.100
            mb.add_capsule((rx, -0.175, 0.440), (rx, -0.142, 0.285), 0.060, 0.043, "coat_collie_black", segs=seg_md, cap_rings=1)
            mb.add_capsule((rx, -0.142, 0.285), (rx, -0.228, 0.175), 0.042, 0.030, "coat_collie_black", segs=seg_md, cap_rings=1)
            mb.add_capsule((rx, -0.228, 0.172), (rx, -0.205, 0.038), 0.030, 0.025, "coat_collie_white", segs=seg_md, cap_rings=cap_r)
            mb.add_ellipsoid((rx, -0.182, 0.024), (0.031, 0.044, 0.024), "coat_collie_white", segs=seg_md, rings=4)

        # 5) Curved feathered black-and-white Border Collie tail extending backward (-Y to -0.468 m)
        mb.add_loft(
            [
                ((0.0, -0.255, 0.445), 0.044, 0.044, (math.radians(52.0), 0.0, 0.0), None),
                ((0.0, -0.325, 0.390), 0.042, 0.048, (math.radians(48.0), 0.0, 0.0), None),
                ((0.0, -0.388, 0.322), 0.038, 0.046, (math.radians(65.0), 0.0, 0.0), None),
                ((0.0, -0.422, 0.298), 0.032, 0.038, (math.radians(95.0), 0.0, 0.0), None),
            ],
            "coat_collie_black",
            segs=seg_md,
            cap_start=0.015,
            cap_end=0.012,
        )
        mb.add_capsule((0.0, -0.415, 0.298), (0.0, -0.456, 0.312), 0.032, 0.016, "coat_collie_white", segs=seg_md, cap_rings=cap_r)

        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 25. animal_clover_02 ([0.38, 0.85, 0.88], facing +Y Blender -> -Z Godot)
def build_animal_clover_02(size_m: list[float], _sibling_root: Path):
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"animal_clover_02_{lname}")
        seg_hi = (14, 9, 6)[detail]
        seg_md = (10, 6, 5)[detail]
        rings_hd = (10, 7, 5)[detail]
        cap_r = (2, 1, 1)[detail]
        rx90 = (math.pi * 0.5, 0.0, 0.0)

        # 1) Sculpted warm-cream Nigerian Dwarf dairy goat barrel torso (#e8dfd1)
        mb.add_loft(
            [
                ((0.0, -0.295, 0.490), 0.098, 0.095, rx90, None),
                ((0.0, -0.195, 0.492), 0.138, 0.142, rx90, None),
                ((0.0, -0.045, 0.468), 0.148, 0.156, rx90, None),
                ((0.0, 0.095, 0.478), 0.136, 0.144, rx90, None),
                ((0.0, 0.195, 0.502), 0.120, 0.126, rx90, None),
            ],
            "coat_goat_cream",
            segs=seg_hi,
            cap_start=0.046,
            cap_end=0.038,
        )
        # Smooth conformal golden-tan coat patches (#c5965f)
        for side in (-1.0, 1.0):
            mb.add_ellipsoid((side * 0.086, 0.105, 0.485), (0.068, 0.115, 0.112), "coat_goat_tan", segs=seg_md, rings=max(5, rings_hd - 3))
            mb.add_ellipsoid((side * 0.086, -0.175, 0.508), (0.066, 0.110, 0.095), "coat_goat_tan", segs=seg_md, rings=max(4, rings_hd - 4))
        if detail <= 1:
            mb.add_ellipsoid((0.0, -0.135, 0.335), (0.056, 0.064, 0.048), "ear_pink", segs=seg_md, rings=4)

        # 2) Upright tapered neck (smoothly blended into chest) & gentle triangular goat head
        mb.add_capsule((0.0, 0.165, 0.520), (0.0, 0.258, 0.675), 0.092, 0.066, "coat_goat_tan", segs=seg_md, cap_rings=cap_r)
        mb.add_capsule((0.0, 0.195, 0.495), (0.0, 0.278, 0.640), 0.072, 0.048, "coat_goat_cream", segs=seg_md, cap_rings=1)

        def _goat_head_sculpt(p: Vector) -> Vector:
            if p.y > 0.0:
                t = min(1.0, p.y / 0.120)
                p = Vector((p.x * (1.0 - 0.34 * t), p.y, p.z * (1.0 - 0.22 * t) - 0.025 * t))
            return p

        mb.add_ellipsoid((0.0, 0.305, 0.695), (0.086, 0.112, 0.084), "coat_goat_tan", segs=seg_hi, rings=rings_hd, deform_fn=_goat_head_sculpt)
        mb.add_capsule((0.0, 0.340, 0.745), (0.0, 0.415, 0.640), 0.036, 0.032, "coat_goat_cream", segs=seg_md, cap_rings=cap_r, scale_xy=(0.95, 0.80))
        mb.add_ellipsoid((0.0, 0.422, 0.642), (0.026, 0.022, 0.020), "ear_pink", segs=8, rings=4)
        mb.add_capsule((0.0, 0.378, 0.618), (0.0, 0.386, 0.562), 0.020, 0.008, "coat_goat_tan", segs=max(5, seg_md - 2), cap_rings=1)
        if detail <= 1:
            for side in (-1.0, 1.0):
                mb.add_ellipsoid((side * 0.054, 0.348, 0.712), (0.012, 0.013, 0.012), "nose_dark", segs=8, rings=4)

        # Gentle leaf-shaped flared pink-lined goat ears (spanning X = +-0.190 m -> W = 0.38 m!)
        for side in (-1.0, 1.0):
            mb.add_ellipsoid(
                (side * 0.122, 0.268, 0.752),
                (0.068, 0.018, 0.032),
                "coat_goat_cream",
                segs=seg_md,
                rings=max(4, rings_hd - 4),
                rot_euler=(math.radians(14.0), side * math.radians(-22.0), side * math.radians(-12.0)),
            )
            if detail <= 1:
                mb.add_ellipsoid(
                    (side * 0.124, 0.278, 0.750),
                    (0.052, 0.012, 0.021),
                    "ear_pink",
                    segs=max(6, seg_md - 2),
                    rings=4,
                    rot_euler=(math.radians(14.0), side * math.radians(-22.0), side * math.radians(-12.0)),
                )

        # Twin smoothly curved ribbed brown-gray horns (#6e6254) sweeping up & back to z=0.85 m
        horn_segs = max(5, seg_md - 1)
        for side in (-1.0, 1.0):
            horn_pts = [
                ((side * 0.034, 0.285, 0.752), 0.022, (math.radians(-18.0), side * math.radians(10.0), 0.0)),
                ((side * 0.044, 0.268, 0.790), 0.019, (math.radians(-35.0), side * math.radians(14.0), 0.0)),
                ((side * 0.054, 0.240, 0.822), 0.017, (math.radians(-58.0), side * math.radians(16.0), 0.0)),
                ((side * 0.064, 0.205, 0.842), 0.014, (math.radians(-82.0), side * math.radians(18.0), 0.0)),
                ((side * 0.072, 0.168, 0.844), 0.011, (math.radians(-105.0), side * math.radians(18.0), 0.0)),
                ((side * 0.078, 0.132, 0.828), 0.006, (math.radians(-122.0), side * math.radians(16.0), 0.0)),
            ]
            rings_horn = []
            for h_i, (h_pos, h_r, h_rot) in enumerate(horn_pts):
                rib_mult = (1.07 if h_i % 2 == 1 else 0.96) if detail == 0 else 1.0
                rings_horn.append((h_pos, h_r * rib_mult, h_r * rib_mult, h_rot, None))
            mb.add_loft(rings_horn, "goat_horn", segs=horn_segs, cap_start=0.008, cap_end=0.012)

        # 3) 4 Slender tapered legs with dark split hooves (z=0.00..0.45)
        for side in (-1.0, 1.0):
            fx = side * 0.095
            mb.add_capsule((fx, 0.135, 0.445), (fx, 0.142, 0.225), 0.042, 0.028, "coat_goat_cream", segs=seg_md, cap_rings=1)
            mb.add_capsule((fx, 0.142, 0.225), (fx, 0.146, 0.046), 0.027, 0.022, "coat_goat_cream", segs=seg_md, cap_rings=1)
            if detail == 0:
                mb.add_ellipsoid((fx, 0.155, 0.225), (0.026, 0.022, 0.032), "coat_goat_tan", segs=8, rings=4)
            mb.add_smooth_cylinder((fx, 0.152, 0.024), 0.028, 0.048, max(5, seg_md - 2), "hoof_dark", r_top=0.023)

            rx = side * 0.100
            mb.add_capsule((rx, -0.190, 0.455), (rx, -0.165, 0.285), 0.052, 0.036, "coat_goat_cream", segs=seg_md, cap_rings=1)
            mb.add_capsule((rx, -0.165, 0.285), (rx, -0.238, 0.185), 0.034, 0.026, "coat_goat_tan", segs=seg_md, cap_rings=1)
            mb.add_capsule((rx, -0.238, 0.185), (rx, -0.212, 0.046), 0.026, 0.022, "coat_goat_cream", segs=seg_md, cap_rings=1)
            mb.add_smooth_cylinder((rx, -0.205, 0.024), 0.028, 0.048, max(5, seg_md - 2), "hoof_dark", r_top=0.023)

        # 4) Cute jaunty upturned stub tail extending backward (-Y to -0.438 m)
        mb.add_capsule((0.0, -0.305, 0.525), (0.0, -0.422, 0.625), 0.034, 0.016, "coat_goat_cream", segs=seg_md, cap_rings=cap_r)

        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 26. offworld_fission_pod ([2.4, 3.3, 2.4])
def build_offworld_fission_pod(size_m: list[float], _sibling_root: Path):
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"offworld_fission_pod_{lname}")
        seg_cyl = (22, 14, 10)[detail]
        n_feet = 8 if detail <= 1 else 4
        n_fins = (24, 12, 8)[detail]
        bev_seg = 1

        # 1) Heavy octagonal titanium mounting base + 8 radial leveling footpads (diameter = 2.40 m)
        mb.add_smooth_cylinder((0.0, 0.0, 0.22), 0.96, 0.22, 8, "titanium_vessel", r_top=0.92, bevel_cap=0.022 if detail <= 1 else 0.0, smooth_sides=False)
        mb.add_smooth_cylinder((0.0, 0.0, 0.14), 0.72, 0.14, max(8, seg_cyl // 2), "dark_steel")
        for i in range(n_feet):
            ang = (2.0 * math.pi * i) / n_feet
            ca, sa = math.cos(ang), math.sin(ang)
            fx, fy = ca * 1.08, sa * 1.08
            mb.add_smooth_box((fx, fy, 0.016), (0.23, 0.23, 0.032), "rubber_black", bevel=0.008 if detail == 0 else 0.0, segments=1, rot_euler=(0.0, 0.0, ang))
            mb.add_smooth_box((fx, fy, 0.056), (0.21, 0.21, 0.052), "titanium_vessel", bevel=0.012 if detail <= 1 else 0.0, segments=bev_seg, rot_euler=(0.0, 0.0, ang))
            mb.add_smooth_cylinder((ca * 1.00, sa * 1.00, 0.22), 0.048, 0.28, 8 if detail == 0 else 6, "anodized_aluminum")

        # 2) Crinkled faceted gold Kapton MLI thermal shield base collar (#d4a22a, metallic=0.82, roughness=0.28)
        kap_rings = 6 if detail == 0 else (4 if detail == 1 else 2)
        kap_segs = (24, 14, 10)[detail]
        rings_kap = []
        for rk in range(kap_rings):
            t = rk / float(max(1, kap_rings - 1))
            kz = 0.28 + t * 0.62
            bulge = 1.02 + 0.038 * math.sin(t * math.pi)

            def _make_crinkle(t_val: float):
                def _crinkle(theta: float, p: Vector) -> Vector:
                    if detail == 2:
                        return p
                    amp = 0.032 if detail == 0 else 0.020
                    c = (
                        math.sin(7.0 * theta + t_val * 5.8) * 0.50
                        + math.cos(13.0 * theta - t_val * 9.3) * 0.35
                        + math.sin(5.0 * theta + t_val * 12.1) * 0.15
                    )
                    scale = 1.0 + amp * c
                    return Vector((p.x * scale, p.y * scale, p.z + (amp * 0.50 * math.cos(11.0 * theta + t_val * 7.0))))
                return _crinkle

            rings_kap.append(((0.0, 0.0, kz), bulge, bulge, (0.0, 0.0, 0.0), _make_crinkle(t)))
        # Crisp faceted foil crinkles catch bright metallic Kapton highlights!
        mb.add_loft(rings_kap, "kapton_gold", segs=kap_segs, cap_start=True, cap_end=True, smooth=False)

        # 3) Ribbed brushed-titanium cylindrical pressure vessel (#a2aab4, z=0.86..2.28)
        mb.add_smooth_cylinder((0.0, 0.0, 1.56), 0.88, 1.40, seg_cyl, "titanium_vessel", bevel_cap=0.018 if detail <= 1 else 0.0)
        ring_zs = (0.94, 1.56, 2.18) if detail <= 1 else (0.96, 2.16)
        for rz in ring_zs:
            mb.add_smooth_cylinder((0.0, 0.0, rz), 0.915, 0.068, seg_cyl, "titanium_vessel")
        if detail <= 1:
            for i in range(8):
                ang = (2.0 * math.pi * i) / 8.0
                rx, ry = math.cos(ang) * 0.895, math.sin(ang) * 0.895
                mb.add_box((rx, ry, 1.56), (0.065, 0.070, 1.24), "titanium_vessel", rot_euler=(0.0, 0.0, ang))
        mb.add_smooth_cylinder((0.0, 0.0, 2.30), 0.91, 0.12, seg_cyl, "titanium_vessel", r_top=0.89)

        # 4) Radial crown of 24 razor-crisp machined aluminum heat-exchanger cooling fins (z=2.34..2.98)
        mb.add_smooth_cylinder((0.0, 0.0, 2.66), 0.50, 0.66, seg_cyl, "titanium_vessel")
        for i in range(n_fins):
            ang = (2.0 * math.pi * i) / n_fins
            r_mid = 0.695
            fx, fy = math.cos(ang) * r_mid, math.sin(ang) * r_mid
            mb.add_box(
                (fx, fy, 2.66),
                (0.45, 0.032 if detail == 0 else 0.044, 0.62),
                "anodized_aluminum",
                rot_euler=(0.0, 0.0, ang),
            )

        # 5) Stepped machined beacon bezel + central top glowing cyan status dome (PBR_fission_beacon_emissive)
        mb.add_smooth_cylinder((0.0, 0.0, 3.01), 0.44, 0.07, max(12, seg_cyl), "titanium_vessel", r_top=0.39)
        mb.add_ellipsoid(
            (0.0, 0.0, 3.02),
            (0.31, 0.31, 0.28),
            "fission_beacon_emissive",
            segs=max(10, seg_cyl - 4),
            rings=8 if detail == 0 else (6 if detail == 1 else 4),
        )

        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 27. offworld_airlock_collar ([4.8, 3.6, 4.8], open interior >= [3.8 x 3.2 x 3.8] + open +Y North portal!)
def build_offworld_airlock_collar(size_m: list[float], _sibling_root: Path):
    w, h, d = size_m
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"offworld_airlock_collar_{lname}")
        bev = 0.024 if detail == 0 else 0.0

        # Open interior cavity: X in [-1.92, +1.92] (3.84 m), Z in [0, 3.22] (3.22 m), Y in [-1.92, +2.40] (open North +Y!)
        # 1) U-shaped heavy dark-steel base anchor frame (West, East, South -- open across North +Y doorway)
        mb.add_smooth_box((-2.16, 0.0, 0.12), (0.44, 4.72, 0.24), "dark_steel", bevel=bev * 0.5, segments=1)
        mb.add_smooth_box((2.16, 0.0, 0.12), (0.44, 4.72, 0.24), "dark_steel", bevel=bev * 0.5, segments=1)
        mb.add_smooth_box((0.0, -2.16, 0.12), (4.72, 0.44, 0.24), "dark_steel", bevel=bev * 0.5, segments=1)

        # Bold amber & black hazard bumper trim proudly mounted outside base & North portal jambs
        if detail <= 1:
            b_haz = 0.006 if detail == 0 else 0.0
            for side in (-1.0, 1.0):
                for seg_i in range(4 if detail == 0 else 2):
                    by = -1.60 + seg_i * (3.20 / (3.0 if detail == 0 else 1.0))
                    mat_k = "safety_amber" if seg_i % 2 == 0 else "rubber_black"
                    mb.add_smooth_box((side * 2.38, by, 0.15), (0.04, 0.72, 0.20), mat_k, bevel=b_haz, segments=1)
                mb.add_smooth_box((side * 2.16, 2.38, 0.40), (0.40, 0.04, 0.26), "safety_amber", bevel=b_haz, segments=1)
                mb.add_smooth_box((side * 2.16, 2.38, 0.68), (0.40, 0.04, 0.26), "rubber_black", bevel=b_haz, segments=1)
                mb.add_smooth_box((side * 2.16, 2.38, 0.96), (0.40, 0.04, 0.26), "safety_amber", bevel=b_haz, segments=1)
        else:
            for side in (-1.0, 1.0):
                mb.add_box((side * 2.38, 0.0, 0.15), (0.04, 4.40, 0.20), "safety_amber")
                mb.add_box((side * 2.16, 2.38, 0.68), (0.40, 0.04, 0.80), "safety_amber")

        # 2) 4 Chamfered aerospace titanium corner bulkhead pylons (stopping cleanly at z=3.24 under header -> zero coplanar overlap!)
        for sx in (-2.16, 2.16):
            for sy in (-2.16, 2.16):
                mb.add_smooth_box((sx, sy, 1.62), (0.44, 0.44, 3.24), "titanium_vessel", bevel=bev, segments=1)

        # 3) West, East & South ribbed pressurized collar bulkheads (inner faces at +-1.94 -> 3.88 m clear)
        for side in (-1.0, 1.0):
            mb.add_smooth_box((side * 2.12, 0.0, 1.68), (0.30, 3.92, 3.08), "titanium_brushed", bevel=bev * 0.4, segments=1)
            mb.add_smooth_box((side * 2.31, 0.0, 1.66), (0.10, 3.92, 0.22), "titanium_vessel", bevel=bev * 0.4, segments=1)
        mb.add_smooth_box((0.0, -2.12, 1.68), (3.92, 0.30, 3.08), "titanium_brushed", bevel=bev * 0.4, segments=1)
        mb.add_smooth_box((0.0, -2.31, 1.66), (3.92, 0.10, 0.22), "titanium_vessel", bevel=bev * 0.4, segments=1)

        if detail <= 1:
            b_rib = 0.010 if detail == 0 else 0.0
            rib_pos = (-1.10, 0.0, 1.10) if detail == 0 else (0.0,)
            for rp in rib_pos:
                for side in (-1.0, 1.0):
                    mb.add_smooth_box((side * 2.30, rp, 1.68), (0.12, 0.18, 2.96), "titanium_vessel", bevel=b_rib, segments=1)
                mb.add_smooth_box((rp, -2.30, 1.68), (0.18, 0.12, 2.96), "titanium_vessel", bevel=b_rib, segments=1)
            strut_segs = 10 if detail == 0 else 6
            for side in (-1.0, 1.0):
                for sy_end in (-1.55, 1.55):
                    mb.add_capsule((side * 2.34, sy_end * 0.72, 2.86), (side * 2.34, sy_end, 0.32), 0.048, 0.048, "anodized_aluminum", segs=strut_segs, cap_rings=1)
            for sx_end in (-1.55, 1.55):
                mb.add_capsule((sx_end * 0.72, -2.34, 2.86), (sx_end, -2.34, 0.32), 0.048, 0.048, "anodized_aluminum", segs=strut_segs, cap_rings=1)

        # 4) Black rubber pressure gaskets lining the open North (+Y) portal arch (X=+-1.93, Z=3.24)
        b_gask = 0.010 if detail == 0 else 0.0
        for side in (-1.0, 1.0):
            mb.add_smooth_box((side * 1.93, 2.16, 1.61), (0.06, 0.32, 3.22), "rubber_black", bevel=b_gask, segments=1)
        mb.add_smooth_box((0.0, 2.16, 3.23), (3.92, 0.32, 0.06), "rubber_black", bevel=b_gask, segments=1)

        # 5) Overhead chamfered pressurized airlock header collar & crown ring (Z=3.24..3.60, open center!)
        mb.add_smooth_box((0.0, 2.16, 3.39), (4.76, 0.44, 0.30), "titanium_vessel", bevel=bev, segments=1)
        mb.add_smooth_box((0.0, -2.16, 3.39), (4.76, 0.44, 0.30), "titanium_vessel", bevel=bev, segments=1)
        mb.add_smooth_box((-2.16, 0.0, 3.39), (0.44, 3.92, 0.30), "titanium_vessel", bevel=bev, segments=1)
        mb.add_smooth_box((2.16, 0.0, 3.39), (0.44, 3.92, 0.30), "titanium_vessel", bevel=bev, segments=1)
        # Raised chamfered top pressure collar ring reaching exact Z=3.60 m
        mb.add_smooth_box((0.0, 1.92, 3.55), (4.16, 0.24, 0.10), "dark_steel", bevel=b_gask, segments=1)
        mb.add_smooth_box((0.0, -1.92, 3.55), (4.16, 0.24, 0.10), "dark_steel", bevel=b_gask, segments=1)
        mb.add_smooth_box((-1.92, 0.0, 3.55), (0.24, 3.60, 0.10), "dark_steel", bevel=b_gask, segments=1)
        mb.add_smooth_box((1.92, 0.0, 3.55), (0.24, 3.60, 0.10), "dark_steel", bevel=b_gask, segments=1)

        # North portal pressure telemetry strip + bolted flange details
        mb.add_box((0.0, 2.388, 3.39), (2.60, 0.016, 0.075), "screen_teal_emissive")
        if detail == 0:
            for side in (-1.0, 1.0):
                for bz in (1.35, 1.95, 2.55, 3.05):
                    mb.add_smooth_cylinder((side * 2.16, 2.385, bz), 0.032, 0.022, 6, "dark_steel", axis="Y")

        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 28. surface_hatch_house ([4.2, 3.2, 4.2], open +Y North entryway matching HatchHouse doorway!)
def build_surface_hatch_house(size_m: list[float], _sibling_root: Path):
    w, h, d = size_m
    lods: list[bpy.types.Object] = []
    roof_slope = math.radians(3.4)
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"surface_hatch_house_{lname}")
        bev = 0.016 if detail == 0 else 0.0

        # 1) U-shaped reinforced concrete foundation curb (open across North +Y threshold!)
        mb.add_smooth_box((-1.94, -0.04, 0.11), (0.24, 3.92, 0.22), "concrete_curb", bevel=bev * 0.4, segments=1)
        mb.add_smooth_box((1.94, -0.04, 0.11), (0.24, 3.92, 0.22), "concrete_curb", bevel=bev * 0.4, segments=1)
        mb.add_smooth_box((0.0, -1.94, 0.11), (3.92, 0.24, 0.22), "concrete_curb", bevel=bev * 0.4, segments=1)

        # 2) Concrete-and-steel chamfered corner pilasters (4 corners, exact height matched to sloped roof!)
        for sx in (-1.92, 1.92):
            for sy, top_z in ((-1.92, 2.86), (1.92, 3.06)):
                mb.add_smooth_box((sx, sy, 0.34), (0.34, 0.34, 0.68), "concrete_curb", bevel=bev * 0.6, segments=1)
                steel_h = top_z - 0.68
                mb.add_smooth_box((sx, sy, 0.68 + steel_h * 0.5), (0.30, 0.30, steel_h), "dark_steel", bevel=bev, segments=1)

        # 3) Armored camouflaged olive walls (West, East, South; North +Y doorway wide open: X in [-1.62, +1.62], Z in [0, 2.58])
        mb.add_smooth_box((-1.94, 0.0, 1.54), (0.20, 3.54, 2.66), "powder_olive", bevel=bev * 0.4, segments=1)
        mb.add_smooth_box((1.94, 0.0, 1.54), (0.20, 3.54, 2.66), "powder_olive", bevel=bev * 0.4, segments=1)
        mb.add_smooth_box((0.0, -1.94, 1.52), (3.54, 0.20, 2.62), "powder_olive", bevel=bev * 0.4, segments=1)
        # Sloped upper side-wall eave infill sealing 100% flush into sloped roof underside (slightly inset to avoid coplanar overlap!)
        for side in (-1.0, 1.0):
            mb.add_box((side * 1.94, 0.0, 2.84), (0.188, 3.54, 0.34), "powder_olive", rot_euler=(roof_slope, 0.0, 0.0))

        # North portal steel jamb returns & overhead header lintel (recessed cleanly inside corner pilasters -> zero z-fighting!)
        for side in (-1.0, 1.0):
            mb.add_smooth_box((side * 1.70, 1.90, 1.50), (0.14, 0.22, 3.00), "dark_steel", bevel=bev * 0.5, segments=1)
        mb.add_smooth_box((0.0, 1.90, 2.84), (3.50, 0.22, 0.50), "dark_steel", bevel=bev * 0.5, segments=1)
        mb.add_box((0.0, 2.02, 2.74), (1.35, 0.025, 0.065), "screen_teal_emissive")

        # Architectural wall reveal bands & recessed louvered HVAC vent panels
        b_trim = 0.008 if detail == 0 else 0.0
        if detail <= 1:
            for rz in (0.95, 2.25):
                mb.add_box((-2.045, 0.0, rz), (0.025, 3.50, 0.07), "roof_slate")
                mb.add_box((2.045, 0.0, rz), (0.025, 3.50, 0.07), "roof_slate")
                mb.add_box((0.0, -2.045, rz), (3.50, 0.025, 0.07), "roof_slate")
            for side in (-1.0, 1.0):
                mb.add_smooth_box((side * 2.04, -0.15, 1.68), (0.09, 1.12, 0.72), "dark_steel", bevel=b_trim, segments=1)
                mb.add_box((side * 2.075, -0.15, 1.68), (0.02, 0.98, 0.58), "galvanized_steel")
                n_louv = 6 if detail == 0 else 3
                for li in range(n_louv):
                    lz = 1.44 + li * (0.48 / max(1, n_louv - 1))
                    mb.add_box((side * 2.085, -0.15, lz), (0.032, 0.94, 0.036), "dark_steel", rot_euler=(0.0, side * math.radians(24.0), 0.0))
            mb.add_smooth_box((0.0, -2.04, 1.72), (1.28, 0.09, 0.64), "dark_steel", bevel=b_trim, segments=1)
            if detail == 0:
                for li in range(5):
                    lz = 1.48 + li * 0.12
                    mb.add_box((0.0, -2.085, lz), (1.10, 0.032, 0.036), "galvanized_steel", rot_euler=(math.radians(24.0), 0.0, 0.0))

        # 4) Sloped corrugated architectural roof & weather-sealed fascia (exact Z <= 3.20 m, X/Y = 4.20 x 4.20 m)
        roof_z = 2.98
        mb.add_smooth_box((0.0, 0.0, roof_z), (4.16, 4.16, 0.14), "roof_slate", bevel=bev * 0.5, segments=1, rot_euler=(roof_slope, 0.0, 0.0))
        mb.add_box((0.0, 0.0, roof_z - 0.075), (4.04, 4.04, 0.03), "galvanized_steel", rot_euler=(roof_slope, 0.0, 0.0))
        # Wrap-around weather-sealed fascia trim (flush with roof slope, zero overhang gaps!)
        mb.add_smooth_box((0.0, 2.06, roof_z + 2.06 * math.sin(roof_slope)), (4.20, 0.08, 0.18), "dark_steel", bevel=b_trim, segments=1)
        mb.add_smooth_box((0.0, -2.06, roof_z - 2.06 * math.sin(roof_slope)), (4.20, 0.08, 0.18), "dark_steel", bevel=b_trim, segments=1)
        for side in (-1.0, 1.0):
            mb.add_smooth_box((side * 2.06, 0.0, roof_z), (0.08, 4.20, 0.18), "dark_steel", bevel=b_trim, segments=1, rot_euler=(roof_slope, 0.0, 0.0))

        if detail <= 1:
            n_ribs = 9 if detail == 0 else 5
            for ri in range(n_ribs):
                rx = -1.88 + ri * (3.76 / (n_ribs - 1))
                mb.add_box((rx, 0.0, roof_z + 0.090), (0.055, 4.06, 0.040), "galvanized_steel", rot_euler=(roof_slope, 0.0, 0.0))

        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


# 29. florida_pine_tree ([3.2, 6.2, 3.2])
def build_florida_pine_tree(size_m: list[float], _sibling_root: Path):
    lods: list[bpy.types.Object] = []
    for detail, lname in enumerate(("LOD0_High", "LOD1_Medium", "LOD2_Low")):
        mb = MeshBuilder(f"florida_pine_tree_{lname}")
        trunk_segs = (12, 9, 6)[detail]
        main_subdiv = (3, 2, 2)[detail]
        lobe_subdiv = (2, 1, 1)[detail]

        # 1) Gently tapered, subtly S-curved furrowed bark trunk (#5a4230, z=0.00..5.45 m)
        trunk_nodes = [
            ((0.00, 0.00, 0.00), 0.30, True),
            ((0.01, -0.01, 0.45), 0.21, False),
            ((0.05, -0.02, 1.35), 0.18, False),
            ((0.08, -0.04, 2.35), 0.155, False),
            ((0.06, -0.02, 3.35), 0.130, False),
            ((0.02, 0.01, 4.35), 0.098, False),
            ((0.00, 0.00, 5.45), 0.055, False),
        ]
        rings_trunk = []
        for t_i, (t_pos, t_r, is_root) in enumerate(trunk_nodes):
            def _make_bark_fn(idx: int, root_flare: bool):
                def _bark(theta: float, p: Vector) -> Vector:
                    if root_flare:
                        flute = 1.0 + 0.14 * math.cos(5.0 * theta + 0.4)
                        return Vector((p.x * flute, p.y * flute, p.z))
                    if detail == 0:
                        furrow = 1.0 + 0.045 * math.sin(6.0 * theta + idx * 1.1)
                        return Vector((p.x * furrow, p.y * furrow, p.z))
                    return p
                return _bark

            rings_trunk.append((t_pos, t_r, t_r, (0.0, 0.0, 0.0), _make_bark_fn(t_i, is_root)))
        mb.add_loft(rings_trunk, "pine_bark", segs=trunk_segs, cap_start=True, cap_end=0.04, smooth=True)

        # 2) Exposed lower branch stubs (iconic Florida slash pine silhouette) & upper bough limbs
        if detail <= 1:
            stubs = [
                ((0.06, -0.03, 1.65), (0.58, 0.22, 1.92), 0.052, 0.022),
                ((0.07, -0.03, 2.15), (-0.52, -0.26, 2.44), 0.050, 0.020),
                ((0.07, -0.03, 2.62), (0.18, -0.58, 2.90), 0.048, 0.020),
            ]
            use_stubs = stubs if detail == 0 else stubs[:2]
            for sp0, sp1, sr0, sr1 in use_stubs:
                mb.add_capsule(sp0, sp1, sr0, sr1, "pine_bark", segs=max(5, trunk_segs - 4), cap_rings=1)
        if detail == 0:
            for b_ang, bz0, bz1, b_rad in (
                (0.3, 3.05, 3.25, 0.92),
                (2.4, 3.25, 3.45, 0.88),
                (4.5, 3.95, 4.18, 0.78),
            ):
                mb.add_capsule(
                    (0.05, -0.02, bz0),
                    (math.cos(b_ang) * b_rad, math.sin(b_ang) * b_rad, bz1),
                    0.052,
                    0.022,
                    "pine_bark",
                    segs=6,
                    cap_rings=1,
                )

        # 3) 4 Layered organic irregular needle clusters (#2e5430 / #3d683b) -- NO primitive cones!
        # Tier 1: Broad lower slash-pine umbrella canopy (outer diameter ~3.20 x 3.20 m)
        mb.add_organic_cluster((0.04, -0.02, 3.22), (1.36, 1.36, 0.66), "pine_needles_dark", subdiv=main_subdiv, seed=1.1, droop=0.16, flat_bottom=0.42)
        if detail <= 1:
            t1_lobes = [
                ((0.88, 0.34, 3.16), (0.64, 0.60, 0.38), "pine_needles_mid", 2.3),
                ((-0.84, 0.46, 3.26), (0.66, 0.58, 0.40), "pine_needles_dark", 3.7),
                ((-0.10, -0.92, 3.12), (0.64, 0.62, 0.38), "pine_needles_mid", 5.1),
                ((0.12, 0.94, 3.20), (0.62, 0.62, 0.38), "pine_needles_mid", 6.2),
            ]
            for lc, lr, lmat, lseed in (t1_lobes if detail == 0 else t1_lobes[:3]):
                mb.add_organic_cluster(lc, lr, lmat, subdiv=lobe_subdiv, seed=lseed, droop=0.14, flat_bottom=0.38)

        # Tier 2: Mid-lower sunlit canopy tier
        mb.add_organic_cluster((-0.08, 0.06, 4.12), (1.16, 1.14, 0.60), "pine_needles_mid", subdiv=main_subdiv, seed=4.2, droop=0.14, flat_bottom=0.36)
        if detail == 0:
            mb.add_organic_cluster((0.68, -0.44, 4.06), (0.56, 0.54, 0.34), "pine_needles_dark", subdiv=lobe_subdiv, seed=6.4, droop=0.12, flat_bottom=0.35)
            mb.add_organic_cluster((-0.62, -0.48, 4.18), (0.52, 0.50, 0.32), "pine_needles_mid", subdiv=lobe_subdiv, seed=7.8, droop=0.12, flat_bottom=0.35)

        # Tier 3: Upper canopy tier
        mb.add_organic_cluster((0.06, -0.04, 4.98), (0.88, 0.86, 0.54), "pine_needles_dark", subdiv=main_subdiv, seed=8.5, droop=0.12, flat_bottom=0.32)
        if detail == 0:
            mb.add_organic_cluster((-0.34, 0.38, 5.05), (0.44, 0.42, 0.30), "pine_needles_mid", subdiv=lobe_subdiv, seed=9.9, droop=0.10, flat_bottom=0.30)

        # Tier 4: Sunlit coastal crown spire tuft reaching exact z=6.20 m
        mb.add_organic_cluster((0.0, 0.0, 5.72), (0.56, 0.54, 0.50), "pine_needles_mid", subdiv=main_subdiv, seed=11.3, droop=0.08, flat_bottom=0.26)

        lods.append(mb.to_object(lname))
    return lods, "blender_bpy_pbr", ["assets_pipeline/build_assets.py"]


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
    "researcher_avatar": build_researcher_avatar,
    "robot_atlas_01": build_robot_atlas_01,
    "robot_pocketpal_02": build_robot_pocketpal_02,
    "animal_rover_01": build_animal_rover_01,
    "animal_clover_02": build_animal_clover_02,
    "offworld_fission_pod": build_offworld_fission_pod,
    "offworld_airlock_collar": build_offworld_airlock_collar,
    "surface_hatch_house": build_surface_hatch_house,
    "florida_pine_tree": build_florida_pine_tree,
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
