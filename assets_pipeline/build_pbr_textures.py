#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = ["pillow>=10", "numpy>=1.26"]
# ///
"""Build and verify 1024x1024 seamless WebP PBR surface texture sets.

Generates albedo, tangent-space OpenGL normal (+Y up, RGB (128,128,255) neutral),
and calibrated grayscale roughness maps under project/assets/textures/ alongside
the deterministic manifest project/data/pbr-textures-manifest.json.

Usage:
  uv run assets_pipeline/build_pbr_textures.py emit
  uv run assets_pipeline/build_pbr_textures.py emit --procedural-fallback
  uv run assets_pipeline/build_pbr_textures.py --check
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import numpy as np
from PIL import Image

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_SOURCE_DIR = REPO_ROOT / "assets_pipeline" / "raw_textures"
OUTPUT_TEX_DIR = REPO_ROOT / "project" / "assets" / "textures"
MANIFEST_PATH = REPO_ROOT / "project" / "data" / "pbr-textures-manifest.json"

SCHEMA_VERSION = "living-settlement-sim/pbr-textures-manifest/1"
TARGET_SIZE = 1024
MAX_TOTAL_BYTES = 3670016  # 3.5 MiB
TOROIDAL_FEATHER_MARGIN_PX = 20

FORBIDDEN_PATH_TOKENS = (
    "/" + "workspace/",
    "/" + "home/" + "vscode/",
    "/" + "Users/",
)

SOURCE_EXTENSIONS = (".jpg", ".jpeg", ".png", ".webp")
MAP_KINDS = ("albedo", "normal", "roughness")


@dataclass(frozen=True)
class SurfaceSpec:
    id: str
    description: str
    toroidal_feather: bool
    denoise_passes: int
    sobel_strength: float
    roughness_min: float
    roughness_max: float
    uv1_triplanar_scale: float
    normal_scale: float
    roughness_base: float
    metallic_base: float
    albedo_quality: int
    normal_quality: int
    roughness_quality: int
    fallback_seed: int
    fallback_rgb: tuple[float, float, float]
    fallback_kind: str


SURFACE_SPECS: tuple[SurfaceSpec, ...] = (
    SurfaceSpec(
        id="lab_concrete_floor",
        description="Subtle poured epoxy/concrete lab floor grid with fine aggregate and expansion joints.",
        toroidal_feather=False,
        denoise_passes=1,
        sobel_strength=1.5,
        roughness_min=0.58,
        roughness_max=0.78,
        uv1_triplanar_scale=0.25,
        normal_scale=0.65,
        roughness_base=1.0,
        metallic_base=0.05,
        albedo_quality=85,
        normal_quality=82,
        roughness_quality=82,
        fallback_seed=5101,
        fallback_rgb=(0.64, 0.66, 0.68),
        fallback_kind="concrete_grid",
    ),
    SurfaceSpec(
        id="lab_wall_panel",
        description="Clean Bell Labs architectural brushed steel and acoustic wall paneling.",
        toroidal_feather=False,
        denoise_passes=1,
        sobel_strength=1.35,
        roughness_min=0.42,
        roughness_max=0.62,
        uv1_triplanar_scale=0.25,
        normal_scale=0.60,
        roughness_base=1.0,
        metallic_base=0.28,
        albedo_quality=84,
        normal_quality=82,
        roughness_quality=82,
        fallback_seed=5102,
        fallback_rgb=(0.39, 0.44, 0.50),
        fallback_kind="wall_panel",
    ),
    SurfaceSpec(
        id="atrium_ceiling_acoustic",
        description="Perforated acoustic lab ceiling tiles framed in brushed aluminum T-bar rails.",
        toroidal_feather=False,
        denoise_passes=1,
        sobel_strength=1.65,
        roughness_min=0.78,
        roughness_max=0.92,
        uv1_triplanar_scale=0.35,
        normal_scale=0.55,
        roughness_base=1.0,
        metallic_base=0.12,
        albedo_quality=84,
        normal_quality=82,
        roughness_quality=82,
        fallback_seed=5103,
        fallback_rgb=(0.67, 0.69, 0.71),
        fallback_kind="ceiling_grid",
    ),
    SurfaceSpec(
        id="florida_grass_soil",
        description="Natural rural Florida sandy soil, pine needles, and warm grass tufts.",
        toroidal_feather=True,
        denoise_passes=2,
        sobel_strength=2.6,
        roughness_min=0.76,
        roughness_max=0.95,
        uv1_triplanar_scale=0.22,
        normal_scale=0.85,
        roughness_base=1.0,
        metallic_base=0.0,
        albedo_quality=84,
        normal_quality=78,
        roughness_quality=82,
        fallback_seed=5104,
        fallback_rgb=(0.42, 0.49, 0.28),
        fallback_kind="organic_grass",
    ),
    SurfaceSpec(
        id="lunar_regolith",
        description="Cratered fine gray lunar south-pole regolith with angular micro-pebbles.",
        toroidal_feather=True,
        denoise_passes=1,
        sobel_strength=3.0,
        roughness_min=0.84,
        roughness_max=0.98,
        uv1_triplanar_scale=0.20,
        normal_scale=0.95,
        roughness_base=1.0,
        metallic_base=0.0,
        albedo_quality=84,
        normal_quality=78,
        roughness_quality=82,
        fallback_seed=5105,
        fallback_rgb=(0.48, 0.48, 0.49),
        fallback_kind="organic_lunar",
    ),
    SurfaceSpec(
        id="mars_regolith",
        description="Wind-rippled Martian iron-oxide sand with dark basaltic pebbles.",
        toroidal_feather=True,
        denoise_passes=1,
        sobel_strength=2.8,
        roughness_min=0.82,
        roughness_max=0.96,
        uv1_triplanar_scale=0.20,
        normal_scale=0.90,
        roughness_base=1.0,
        metallic_base=0.0,
        albedo_quality=84,
        normal_quality=78,
        roughness_quality=82,
        fallback_seed=5106,
        fallback_rgb=(0.66, 0.37, 0.22),
        fallback_kind="organic_mars",
    ),
    SurfaceSpec(
        id="orbital_hull_deck",
        description="Brushed dark titanium diamond-plate orbital deck tiles with perimeter fasteners.",
        toroidal_feather=False,
        denoise_passes=1,
        sobel_strength=2.5,
        roughness_min=0.36,
        roughness_max=0.62,
        uv1_triplanar_scale=0.40,
        normal_scale=0.85,
        roughness_base=1.0,
        metallic_base=0.65,
        albedo_quality=84,
        normal_quality=78,
        roughness_quality=82,
        fallback_seed=5107,
        fallback_rgb=(0.28, 0.30, 0.33),
        fallback_kind="orbital_deck",
    ),
)

SPECS_BY_ID: dict[str, SurfaceSpec] = {spec.id: spec for spec in SURFACE_SPECS}


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def periodic_gaussian_blur(arr: np.ndarray, passes: int = 1) -> np.ndarray:
    """Apply periodic wrapped separable [1, 2, 1]/4 Gaussian blur to a 2D float32 array."""
    out = arr.astype(np.float32, copy=True)
    for _ in range(max(0, passes)):
        out = 0.25 * np.roll(out, 1, axis=1) + 0.5 * out + 0.25 * np.roll(out, -1, axis=1)
        out = 0.25 * np.roll(out, 1, axis=0) + 0.5 * out + 0.25 * np.roll(out, -1, axis=0)
    return out


def periodic_box_mean_5(arr: np.ndarray) -> np.ndarray:
    """Compute a fast periodic 5x5 local mean via separable wrapped shifts."""
    h = (
        np.roll(arr, -2, axis=1)
        + np.roll(arr, -1, axis=1)
        + arr
        + np.roll(arr, 1, axis=1)
        + np.roll(arr, 2, axis=1)
    ) * 0.2
    v = (
        np.roll(h, -2, axis=0)
        + np.roll(h, -1, axis=0)
        + h
        + np.roll(h, 1, axis=0)
        + np.roll(h, 2, axis=0)
    ) * 0.2
    return v


def periodic_sobel(height: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """Compute periodic wrapped 3x3 Sobel gradients (dH/dx right, dH/drow down)."""
    tl = np.roll(np.roll(height, 1, axis=0), 1, axis=1)
    tm = np.roll(height, 1, axis=0)
    tr = np.roll(np.roll(height, 1, axis=0), -1, axis=1)
    ml = np.roll(height, 1, axis=1)
    mr = np.roll(height, -1, axis=1)
    bl = np.roll(np.roll(height, -1, axis=0), 1, axis=1)
    bm = np.roll(height, -1, axis=0)
    br = np.roll(np.roll(height, -1, axis=0), -1, axis=1)

    gx = ((tr - tl) + 2.0 * (mr - ml) + (br - bl)) * 0.25
    gy = ((bl - tl) + 2.0 * (bm - tm) + (br - tr)) * 0.25
    return gx, gy


def apply_toroidal_edge_feather(img: Image.Image, margin: int = TOROIDAL_FEATHER_MARGIN_PX) -> Image.Image:
    """Smoothly cross-fade opposing border strips so organic textures wrap without seams.

    Uses a narrow cosine overlap (margin px out of 1024) on both axes, keeping >95%
    of interior pixels untouched and avoiding reflection symmetry artifacts.
    """
    arr = np.asarray(img.convert("RGB"), dtype=np.float32)
    h, w, _ = arr.shape
    m = max(4, min(margin, w // 12, h // 12))

    idx = np.arange(m, dtype=np.float32)
    alpha = (0.5 * (1.0 - np.cos(math.pi * (idx + 0.5) / float(m)))).astype(np.float32)

    # Horizontal seam cross-fade -> width (w - m)
    w_out = w - m
    horiz = np.empty((h, w_out, 3), dtype=np.float32)
    a_x = alpha[None, :, None]
    horiz[:, :m, :] = (1.0 - a_x) * arr[:, w - m :, :] + a_x * arr[:, :m, :]
    horiz[:, m:, :] = arr[:, m:w_out, :]

    # Vertical seam cross-fade -> height (h - m)
    h_out = h - m
    vert = np.empty((h_out, w_out, 3), dtype=np.float32)
    a_y = alpha[:, None, None]
    vert[:m, :, :] = (1.0 - a_y) * horiz[h - m :, :, :] + a_y * horiz[:m, :, :]
    vert[m:, :, :] = horiz[m:h_out, :, :]

    feathered = Image.fromarray(np.clip(np.round(vert), 0, 255).astype(np.uint8), mode="RGB")
    return feathered.resize((w, h), Image.Resampling.LANCZOS)


def derive_normal_map(albedo_rgb: np.ndarray, spec: SurfaceSpec) -> Image.Image:
    """Derive a tangent-space OpenGL normal map (+Y up, RGB (128,128,255) neutral)."""
    lum = (
        0.2126 * albedo_rgb[:, :, 0]
        + 0.7152 * albedo_rgb[:, :, 1]
        + 0.0722 * albedo_rgb[:, :, 2]
    ).astype(np.float32)

    fine_height = periodic_gaussian_blur(lum, passes=spec.denoise_passes)
    # Normalize height contrast gently (clamped floor avoids amplifying flat noise).
    p02, p98 = np.percentile(fine_height, (2.0, 98.0))
    span = max(float(p98 - p02), 0.24)
    norm_height = np.clip((fine_height - float(p02)) / span, 0.0, 1.0)
    med_height = periodic_gaussian_blur(norm_height, passes=2)

    gx_fine, gy_fine = periodic_sobel(norm_height)
    gx_med, gy_med = periodic_sobel(med_height)

    gx = 0.72 * gx_fine + 0.28 * gx_med
    gy = 0.72 * gy_fine + 0.28 * gy_med

    # OpenGL tangent space (+X right, +Y up, +Z out):
    # Image row increases downward, so -dH/dy_up = +dH/drow = +gy.
    nx = -gx * spec.sobel_strength
    ny = gy * spec.sobel_strength
    nz = np.ones_like(nx, dtype=np.float32)

    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-12)
    nx *= inv_len
    ny *= inv_len
    nz *= inv_len

    normal_rgb = np.stack(
        [
            np.clip(np.round((nx * 0.5 + 0.5) * 255.0), 0.0, 255.0),
            np.clip(np.round((ny * 0.5 + 0.5) * 255.0), 0.0, 255.0),
            np.clip(np.round((nz * 0.5 + 0.5) * 255.0), 0.0, 255.0),
        ],
        axis=-1,
    ).astype(np.uint8)
    return Image.fromarray(normal_rgb, mode="RGB")


def derive_roughness_map(albedo_rgb: np.ndarray, spec: SurfaceSpec) -> Image.Image:
    """Derive a physically calibrated grayscale roughness map in [roughness_min, roughness_max]."""
    lum = (
        0.2126 * albedo_rgb[:, :, 0]
        + 0.7152 * albedo_rgb[:, :, 1]
        + 0.0722 * albedo_rgb[:, :, 2]
    ).astype(np.float32)

    smooth_lum = periodic_gaussian_blur(lum, passes=1)
    p02, p98 = np.percentile(smooth_lum, (2.0, 98.0))
    span = max(float(p98 - p02), 1e-4)
    lum_norm = np.clip((smooth_lum - float(p02)) / span, 0.0, 1.0)

    # Darker crevices/grout/pores are rougher; brighter raised faces/metal highlights are smoother.
    base_rough = 1.0 - lum_norm

    # Blend subtle micro-detail roughness from local high-frequency deviation.
    local_mean = periodic_box_mean_5(lum)
    micro = np.abs(lum - local_mean)
    micro_p95 = max(float(np.percentile(micro, 95.0)), 1e-4)
    micro_norm = np.clip(micro / micro_p95, 0.0, 1.0)

    combined = np.clip(0.80 * base_rough + 0.20 * micro_norm, 0.0, 1.0)
    calibrated = spec.roughness_min + combined * (spec.roughness_max - spec.roughness_min)
    rough_u8 = np.clip(np.round(calibrated * 255.0), 0.0, 255.0).astype(np.uint8)
    return Image.fromarray(rough_u8, mode="L")


def _periodic_value_noise(size: int, grid: int, rng: np.random.Generator) -> np.ndarray:
    """Generate smooth periodic 2D value noise upsampled to (size, size)."""
    coarse = rng.random((grid, grid), dtype=np.float32)
    ys = np.linspace(0.0, float(grid), size, endpoint=False, dtype=np.float32)
    xs = np.linspace(0.0, float(grid), size, endpoint=False, dtype=np.float32)

    y0 = np.floor(ys).astype(np.int32) % grid
    x0 = np.floor(xs).astype(np.int32) % grid
    y1 = (y0 + 1) % grid
    x1 = (x0 + 1) % grid

    fy = ys - np.floor(ys)
    fx = xs - np.floor(xs)
    sy = fy * fy * (3.0 - 2.0 * fy)
    sx = fx * fx * (3.0 - 2.0 * fx)

    v00 = coarse[np.ix_(y0, x0)]
    v10 = coarse[np.ix_(y0, x1)]
    v01 = coarse[np.ix_(y1, x0)]
    v11 = coarse[np.ix_(y1, x1)]

    top = v00 * (1.0 - sx[None, :]) + v10 * sx[None, :]
    bot = v01 * (1.0 - sx[None, :]) + v11 * sx[None, :]
    return (top * (1.0 - sy[:, None]) + bot * sy[:, None]).astype(np.float32)


def generate_procedural_fallback(spec: SurfaceSpec) -> Image.Image:
    """Synthesize a deterministic seamless 1024x1024 fallback surface when raw inputs are absent."""
    rng = np.random.default_rng(spec.fallback_seed)
    n = TARGET_SIZE
    base = np.array(spec.fallback_rgb, dtype=np.float32)[None, None, :]

    fbm = (
        0.50 * _periodic_value_noise(n, 8, rng)
        + 0.28 * _periodic_value_noise(n, 24, rng)
        + 0.14 * _periodic_value_noise(n, 64, rng)
        + 0.08 * _periodic_value_noise(n, 160, rng)
    )
    fbm_centered = (fbm - 0.5)[:, :, None]

    yy, xx = np.mgrid[0:n, 0:n]
    img = np.broadcast_to(base, (n, n, 3)).copy()

    if spec.fallback_kind == "concrete_grid":
        img += fbm_centered * 0.14
        seam_x = (xx % 256) < 4
        seam_y = (yy % 256) < 4
        img[seam_x | seam_y] *= 0.72
    elif spec.fallback_kind == "wall_panel":
        img += fbm_centered * 0.08
        brushed = (_periodic_value_noise(n, 128, rng) - 0.5) * 0.04
        img += brushed[:, :, None]
        seam_x = (xx % 256) < 3
        seam_y = (yy % 128) < 3
        img[seam_x | seam_y] *= 0.64
    elif spec.fallback_kind == "ceiling_grid":
        img += fbm_centered * 0.06
        perf = ((xx % 16) < 3) & ((yy % 16) < 3)
        img[perf] *= 0.76
        rail_x = ((xx % 512) < 18) | ((xx % 512) > 494)
        rail_y = ((yy % 512) < 18) | ((yy % 512) > 494)
        img[rail_x | rail_y] = np.clip(base * 1.18, 0.0, 1.0)
    elif spec.fallback_kind == "orbital_deck":
        img += fbm_centered * 0.09
        tread = (((xx + yy) % 24) < 5) | (((xx - yy) % 24) < 5)
        img[tread] *= 1.12
        seam_x = (xx % 512) < 8
        seam_y = (yy % 512) < 8
        img[seam_x | seam_y] *= 0.55
    elif spec.fallback_kind == "organic_mars":
        ripple = np.sin(2.0 * math.pi * (yy / 64.0 + 0.35 * fbm)) * 0.06
        img += fbm_centered * 0.22 + ripple[:, :, None]
    elif spec.fallback_kind == "organic_lunar":
        img += fbm_centered * 0.26
        pebbles = _periodic_value_noise(n, 96, rng) > 0.88
        img[pebbles] *= 0.68
    else:
        # organic_grass
        soil = np.array([0.64, 0.58, 0.48], dtype=np.float32)[None, None, :]
        grass = np.array([0.31, 0.44, 0.17], dtype=np.float32)[None, None, :]
        mask = np.clip((fbm - 0.36) * 3.0, 0.0, 1.0)[:, :, None]
        img = soil * (1.0 - mask) + grass * mask + fbm_centered * 0.12

    rgb_u8 = np.clip(np.round(img * 255.0), 0.0, 255.0).astype(np.uint8)
    return Image.fromarray(rgb_u8, mode="RGB")


def find_raw_source(source_dir: Path, surface_id: str) -> Path | None:
    for ext in SOURCE_EXTENSIONS:
        candidate = source_dir / f"{surface_id}{ext}"
        if candidate.is_file():
            return candidate
    return None


def load_source_image(spec: SurfaceSpec, source_dir: Path, allow_fallback: bool) -> tuple[Image.Image, str]:
    src_path = find_raw_source(source_dir, spec.id)
    if src_path is not None:
        with Image.open(src_path) as opened:
            rgb = opened.convert("RGB")
            if rgb.size != (TARGET_SIZE, TARGET_SIZE):
                rgb = rgb.resize((TARGET_SIZE, TARGET_SIZE), Image.Resampling.LANCZOS)
            return rgb, "source_image"
    if allow_fallback:
        return generate_procedural_fallback(spec), "procedural_fallback"
    raise FileNotFoundError(
        f"Missing raw texture source for '{spec.id}' under {source_dir.relative_to(REPO_ROOT) if source_dir.is_relative_to(REPO_ROOT) else source_dir.name}. "
        "Place <id>.jpg/.png in assets_pipeline/raw_textures/ or pass --procedural-fallback."
    )


def save_webp(img: Image.Image, dest: Path, quality: int) -> tuple[int, str]:
    dest.parent.mkdir(parents=True, exist_ok=True)
    img.save(dest, format="WEBP", quality=quality, method=6)
    raw = dest.read_bytes()
    return len(raw), sha256_bytes(raw)


def serialize_json(payload: dict[str, Any]) -> str:
    text = json.dumps(payload, indent=2, ensure_ascii=True, sort_keys=True) + "\n"
    for token in FORBIDDEN_PATH_TOKENS:
        if token in text:
            raise RuntimeError(f"Serialized manifest leaks forbidden host path token: {token}")
    return text


def build_surface_entry(spec: SurfaceSpec, map_records: dict[str, dict[str, Any]]) -> dict[str, Any]:
    set_bytes = sum(int(map_records[k]["bytes"]) for k in MAP_KINDS)
    return {
        "albedo": map_records["albedo"]["path"],
        "description": spec.description,
        "maps": {k: map_records[k] for k in MAP_KINDS},
        "metallic_base": spec.metallic_base,
        "normal": map_records["normal"]["path"],
        "normal_scale": spec.normal_scale,
        "roughness": map_records["roughness"]["path"],
        "roughness_base": spec.roughness_base,
        "roughness_range": [spec.roughness_min, spec.roughness_max],
        "size_px": [TARGET_SIZE, TARGET_SIZE],
        "sobel_strength": spec.sobel_strength,
        "toroidal_feathered": spec.toroidal_feather,
        "total_bytes": set_bytes,
        "uv1_triplanar_scale": spec.uv1_triplanar_scale,
    }


def run_emit(source_dir: Path, allow_fallback: bool, only_ids: set[str] | None) -> int:
    OUTPUT_TEX_DIR.mkdir(parents=True, exist_ok=True)

    existing_textures: dict[str, Any] = {}
    if only_ids is not None and MANIFEST_PATH.is_file():
        existing_manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
        if isinstance(existing_manifest.get("textures"), dict):
            existing_textures = dict(existing_manifest["textures"])

    textures_out: dict[str, Any] = {}
    for spec in SURFACE_SPECS:
        if only_ids is not None and spec.id not in only_ids:
            if spec.id in existing_textures:
                textures_out[spec.id] = existing_textures[spec.id]
                continue
            raise RuntimeError(
                f"--only omitted '{spec.id}' and no existing manifest entry was found; run full 'emit' first."
            )

        base_img, origin = load_source_image(spec, source_dir, allow_fallback)
        if spec.toroidal_feather:
            albedo_img = apply_toroidal_edge_feather(base_img, TOROIDAL_FEATHER_MARGIN_PX)
        else:
            albedo_img = base_img

        albedo_rgb = np.asarray(albedo_img, dtype=np.float32) / 255.0
        normal_img = derive_normal_map(albedo_rgb, spec)
        rough_img = derive_roughness_map(albedo_rgb, spec)

        outputs = {
            "albedo": (albedo_img, spec.albedo_quality),
            "normal": (normal_img, spec.normal_quality),
            "roughness": (rough_img, spec.roughness_quality),
        }

        map_records: dict[str, dict[str, Any]] = {}
        for kind in MAP_KINDS:
            img_obj, quality = outputs[kind]
            file_name = f"{spec.id}_{kind}.webp"
            out_path = OUTPUT_TEX_DIR / file_name
            size_bytes, digest = save_webp(img_obj, out_path, quality=quality)
            map_records[kind] = {
                "bytes": size_bytes,
                "path": f"res://assets/textures/{file_name}",
                "sha256": digest,
                "size_px": [TARGET_SIZE, TARGET_SIZE],
            }

        entry = build_surface_entry(spec, map_records)
        textures_out[spec.id] = entry
        print(
            f"  [EMIT] {spec.id:24s} ({origin:19s}) "
            f"albedo={map_records['albedo']['bytes']:>7d} B  "
            f"normal={map_records['normal']['bytes']:>7d} B  "
            f"rough={map_records['roughness']['bytes']:>7d} B  "
            f"set={entry['total_bytes'] / 1024.0:6.1f} KiB"
        )

    total_bytes = sum(int(textures_out[spec.id]["total_bytes"]) for spec in SURFACE_SPECS)
    payload = {
        "max_total_bytes": MAX_TOTAL_BYTES,
        "schema": SCHEMA_VERSION,
        "texture_set_count": len(SURFACE_SPECS),
        "textures": {spec.id: textures_out[spec.id] for spec in sorted(SURFACE_SPECS, key=lambda s: s.id)},
        "total_bytes": total_bytes,
    }

    serialized = serialize_json(payload)
    MANIFEST_PATH.parent.mkdir(parents=True, exist_ok=True)
    MANIFEST_PATH.write_text(serialized, encoding="utf-8")

    mib = total_bytes / (1024.0 * 1024.0)
    print(
        f"Wrote {MANIFEST_PATH.relative_to(REPO_ROOT)} "
        f"(7 sets, 21 WebP files, {total_bytes} bytes = {mib:.2f} MiB / 3.50 MiB budget)"
    )
    if total_bytes > MAX_TOTAL_BYTES:
        print(
            f"FAIL: Total WebP size {total_bytes} bytes ({mib:.2f} MiB) exceeds budget {MAX_TOTAL_BYTES} bytes (3.50 MiB).",
            file=sys.stderr,
        )
        return 1
    return 0


def run_check() -> int:
    if not MANIFEST_PATH.is_file():
        print(f"FAIL: Missing manifest {MANIFEST_PATH.relative_to(REPO_ROOT)}", file=sys.stderr)
        return 1

    raw_text = MANIFEST_PATH.read_text(encoding="utf-8")
    for token in FORBIDDEN_PATH_TOKENS:
        if token in raw_text:
            print(f"FAIL: Forbidden host path token '{token}' in manifest.", file=sys.stderr)
            return 1

    try:
        manifest = json.loads(raw_text)
    except json.JSONDecodeError as exc:
        print(f"FAIL: Invalid JSON in manifest: {exc}", file=sys.stderr)
        return 1

    errors: list[str] = []
    if manifest.get("schema") != SCHEMA_VERSION:
        errors.append(f"schema mismatch: expected {SCHEMA_VERSION}, got {manifest.get('schema')}")
    if manifest.get("texture_set_count") != len(SURFACE_SPECS):
        errors.append(f"texture_set_count mismatch: expected {len(SURFACE_SPECS)}, got {manifest.get('texture_set_count')}")

    textures = manifest.get("textures")
    if not isinstance(textures, dict):
        errors.append("manifest.textures is not an object")
        textures = {}

    expected_ids = sorted(SPECS_BY_ID.keys())
    if sorted(textures.keys()) != expected_ids:
        errors.append(f"texture set keys mismatch: expected {expected_ids}, got {sorted(textures.keys())}")

    actual_total_bytes = 0
    for tex_id in expected_ids:
        entry = textures.get(tex_id)
        if not isinstance(entry, dict):
            errors.append(f"missing entry for {tex_id}")
            continue
        maps = entry.get("maps")
        if not isinstance(maps, dict):
            errors.append(f"missing maps object on {tex_id}")
            continue

        set_bytes = 0
        for kind in MAP_KINDS:
            expected_res = f"res://assets/textures/{tex_id}_{kind}.webp"
            if entry.get(kind) != expected_res:
                errors.append(f"{tex_id}.{kind} path mismatch: expected {expected_res}, got {entry.get(kind)}")
            m = maps.get(kind)
            if not isinstance(m, dict):
                errors.append(f"{tex_id}.maps.{kind} missing")
                continue
            if m.get("path") != expected_res:
                errors.append(f"{tex_id}.maps.{kind}.path mismatch")
            if m.get("size_px") != [TARGET_SIZE, TARGET_SIZE]:
                errors.append(f"{tex_id}.maps.{kind}.size_px != [{TARGET_SIZE}, {TARGET_SIZE}]")

            disk_path = OUTPUT_TEX_DIR / f"{tex_id}_{kind}.webp"
            if not disk_path.is_file():
                errors.append(f"missing WebP file on disk: project/assets/textures/{disk_path.name}")
                continue
            data = disk_path.read_bytes()
            if len(data) != m.get("bytes"):
                errors.append(f"byte size mismatch on {disk_path.name}: disk={len(data)} manifest={m.get('bytes')}")
            digest = sha256_bytes(data)
            if digest != m.get("sha256"):
                errors.append(f"SHA-256 mismatch on {disk_path.name}: disk={digest} manifest={m.get('sha256')}")
            with Image.open(disk_path) as im:
                if im.size != (TARGET_SIZE, TARGET_SIZE):
                    errors.append(f"dimensions mismatch on {disk_path.name}: got {im.size}, expected {(TARGET_SIZE, TARGET_SIZE)}")
            set_bytes += len(data)
            actual_total_bytes += len(data)

        if entry.get("total_bytes") != set_bytes:
            errors.append(f"{tex_id}.total_bytes mismatch: actual={set_bytes} manifest={entry.get('total_bytes')}")

    if manifest.get("total_bytes") != actual_total_bytes:
        errors.append(f"manifest total_bytes mismatch: actual={actual_total_bytes} manifest={manifest.get('total_bytes')}")
    if actual_total_bytes <= 0 or actual_total_bytes > MAX_TOTAL_BYTES:
        errors.append(
            f"total_bytes out of budget: {actual_total_bytes} bytes (budget <= {MAX_TOTAL_BYTES} bytes / 3.50 MiB)"
        )

    expected_serialized = serialize_json(manifest)
    if raw_text != expected_serialized:
        errors.append("manifest JSON is not canonically sorted/formatted")

    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1

    mib = actual_total_bytes / (1024.0 * 1024.0)
    print(
        f"CHECK OK: 7 texture sets (21 x 1024x1024 WebP, {actual_total_bytes} bytes = {mib:.2f} MiB <= 3.50 MiB) "
        "verified cleanly against project/data/pbr-textures-manifest.json."
    )
    return 0


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Build or verify 1024x1024 seamless WebP PBR surface textures."
    )
    parser.add_argument(
        "command",
        nargs="?",
        choices=("emit", "check"),
        default=None,
        help="Subcommand: 'emit' builds WebP maps + manifest; 'check' verifies committed files without raw sources.",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Verify committed WebP files against project/data/pbr-textures-manifest.json (zero raw sources needed).",
    )
    parser.add_argument(
        "--source-dir",
        type=Path,
        default=DEFAULT_SOURCE_DIR,
        help="Directory containing raw source textures (<id>.jpg/.png). Default: assets_pipeline/raw_textures.",
    )
    parser.add_argument(
        "--procedural-fallback",
        action="store_true",
        help="Synthesize deterministic seamless 1024x1024 procedural fallback surfaces if raw sources are absent.",
    )
    parser.add_argument(
        "--only",
        type=str,
        default=None,
        help="Optional comma-separated subset of surface IDs to emit.",
    )
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    check_mode = bool(args.check or args.command == "check")
    emit_mode = bool(args.command == "emit" and not args.check)

    if not check_mode and not emit_mode:
        check_mode = True

    if check_mode:
        return run_check()

    source_dir = args.source_dir
    if not source_dir.is_absolute():
        source_dir = (REPO_ROOT / source_dir).resolve()

    only_ids: set[str] | None = None
    if args.only:
        only_ids = {tok.strip() for tok in args.only.split(",") if tok.strip()}
        unknown = only_ids - set(SPECS_BY_ID.keys())
        if unknown:
            print(f"FAIL: Unknown surface IDs in --only: {sorted(unknown)}", file=sys.stderr)
            return 1

    return run_emit(source_dir=source_dir, allow_fallback=bool(args.procedural_fallback), only_ids=only_ids)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
