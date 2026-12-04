#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = ["pillow>=10"]
# ///
"""Host-GPU local open-weight Image-to-3D runner for living-settlement-sim (Track B).

Generates raw high-poly textured .glb meshes locally on an NVIDIA CUDA GPU
with zero paid API calls and zero API keys, then hands off to headless Blender
(`bash tools/ingest_ai_glb.sh`) for metric normalization, 3-tier LOD decimation,
baked COLOR_0 vertex AO, texture capping (<= 512 px), and <= 450 KiB GLB export.

Pre-configured for an RTX 3080 Laptop 16 GB VRAM / 64 GB RAM / 8-core i9 host:
  Default backend : hunyuan3d (Tencent Hunyuan3D-2.1 hy3dshape + hy3dpaint,
                    with automatic fallback support for Hunyuan3D-2 hy3dgen)
  Default VRAM    : 16gb (fp16 shape -> CUDA flush -> low-VRAM offloaded paint)
  Default inputs  : assets_pipeline/concepts/ (prompts.json + .jpg/.png/.webp)
  Default outputs : assets_pipeline/raw_ai_glb/<asset_id>.glb + .meta.json

Supported backends:
  - hunyuan3d : Tencent Hunyuan3D-2.1 (hy3dshape + hy3dpaint) or Hunyuan3D-2 (hy3dgen)
  - trellis   : Microsoft TRELLIS (TRELLIS-image-large) -- spconv + xformers/flash-attn
  - hi3dgen   : StableX Hi3DGen -- high-detail geometry-first + optional texture pass

Usage examples:
  python3 -B assets_pipeline/run_local_3d_gen.py --list-assets
  python3 -B assets_pipeline/run_local_3d_gen.py --print-setup --backend hunyuan3d
  python3 -B assets_pipeline/run_local_3d_gen.py --dry-run
  python3 -B assets_pipeline/run_local_3d_gen.py --backend hunyuan3d --vram 16gb --repo-dir external_hunyuan3d_2_1
  python3 -B assets_pipeline/run_local_3d_gen.py --backend trellis --vram 16gb --repo-dir external_trellis --only researcher_avatar,robot_atlas_01
"""

from __future__ import annotations

import argparse
import gc
import hashlib
import importlib
import inspect
import json
import os
import shutil
import sys
import time
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable

REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_CONCEPTS_DIR = REPO_ROOT / "assets_pipeline" / "concepts"
DEFAULT_OUT_DIR = REPO_ROOT / "assets_pipeline" / "raw_ai_glb"

IMAGE_EXTENSIONS = (".jpg", ".jpeg", ".png", ".webp")
BACKENDS = ("hunyuan3d", "trellis", "hi3dgen")
VRAM_TIERS = ("8gb", "12gb", "16gb", "24gb")

FORBIDDEN_PATH_TOKENS = (
    "/" + "workspace/",
    "/" + "home/",
    "/" + "Users/",
    "C:\\",
)

HOST_PROFILE_LABEL = "RTX 3080 Laptop 16 GB VRAM / 64 GB RAM / 8-core i9"


@dataclass(frozen=True)
class VramPreset:
    backend: str
    vram_tier: str
    model_repo: str
    precision: str
    cpu_offload: bool
    low_vram_mode: bool
    octree_resolution: int
    inference_steps: int
    enable_texture: bool
    texture_size: int
    unload_between_stages: bool
    attention_backend: str
    max_num_view: int
    extra_notes: str


VRAM_PROFILES: dict[str, dict[str, VramPreset]] = {
    "hunyuan3d": {
        "8gb": VramPreset(
            backend="hunyuan3d",
            vram_tier="8gb",
            model_repo="tencent/Hunyuan3D-2.1",
            precision="fp16",
            cpu_offload=True,
            low_vram_mode=True,
            octree_resolution=256,
            inference_steps=30,
            enable_texture=False,
            texture_size=512,
            unload_between_stages=True,
            attention_backend="sdpa",
            max_num_view=4,
            extra_notes="Geometry-only shape pass with aggressive CPU offload for 8 GB VRAM.",
        ),
        "12gb": VramPreset(
            backend="hunyuan3d",
            vram_tier="12gb",
            model_repo="tencent/Hunyuan3D-2.1",
            precision="fp16",
            cpu_offload=True,
            low_vram_mode=True,
            octree_resolution=320,
            inference_steps=30,
            enable_texture=True,
            texture_size=512,
            unload_between_stages=True,
            attention_backend="sdpa",
            max_num_view=6,
            extra_notes="Shape + 512px PBR paint with low-VRAM mode, CPU offload, and stage VRAM flush.",
        ),
        "16gb": VramPreset(
            backend="hunyuan3d",
            vram_tier="16gb",
            model_repo="tencent/Hunyuan3D-2.1",
            precision="fp16",
            cpu_offload=True,
            low_vram_mode=True,
            octree_resolution=384,
            inference_steps=50,
            enable_texture=True,
            texture_size=512,
            unload_between_stages=True,
            attention_backend="sdpa",
            max_num_view=6,
            extra_notes=(
                "Default RTX 3080 16 GB profile: fp16 shape (50 steps, octree 384) -> "
                "VRAM flush -> low-VRAM offloaded PBR paint (keeps peak VRAM <= 16 GB)."
            ),
        ),
        "24gb": VramPreset(
            backend="hunyuan3d",
            vram_tier="24gb",
            model_repo="tencent/Hunyuan3D-2.1",
            precision="bf16",
            cpu_offload=False,
            low_vram_mode=False,
            octree_resolution=512,
            inference_steps=50,
            enable_texture=True,
            texture_size=1024,
            unload_between_stages=False,
            attention_backend="sdpa",
            max_num_view=8,
            extra_notes="High-resolution bf16 shape + 1024px PBR paint resident in 24 GB VRAM.",
        ),
    },
    "trellis": {
        "8gb": VramPreset(
            backend="trellis",
            vram_tier="8gb",
            model_repo="microsoft/TRELLIS-image-large",
            precision="fp16",
            cpu_offload=True,
            low_vram_mode=True,
            octree_resolution=256,
            inference_steps=12,
            enable_texture=True,
            texture_size=512,
            unload_between_stages=True,
            attention_backend="xformers",
            max_num_view=4,
            extra_notes="spconv + xformers fallback with CPU offload and 512px GLB texture bake.",
        ),
        "12gb": VramPreset(
            backend="trellis",
            vram_tier="12gb",
            model_repo="microsoft/TRELLIS-image-large",
            precision="fp16",
            cpu_offload=True,
            low_vram_mode=True,
            octree_resolution=320,
            inference_steps=12,
            enable_texture=True,
            texture_size=512,
            unload_between_stages=True,
            attention_backend="xformers",
            max_num_view=6,
            extra_notes="spconv + xformers fallback with 512px GLB texture bake.",
        ),
        "16gb": VramPreset(
            backend="trellis",
            vram_tier="16gb",
            model_repo="microsoft/TRELLIS-image-large",
            precision="fp16",
            cpu_offload=False,
            low_vram_mode=False,
            octree_resolution=384,
            inference_steps=12,
            enable_texture=True,
            texture_size=1024,
            unload_between_stages=True,
            attention_backend="xformers",
            max_num_view=6,
            extra_notes="TRELLIS-image-large fp16 with flash-attn -> xformers/sdpa fallback and 1024px GLB texture bake.",
        ),
        "24gb": VramPreset(
            backend="trellis",
            vram_tier="24gb",
            model_repo="microsoft/TRELLIS-image-large",
            precision="bf16",
            cpu_offload=False,
            low_vram_mode=False,
            octree_resolution=512,
            inference_steps=16,
            enable_texture=True,
            texture_size=1024,
            unload_between_stages=False,
            attention_backend="flash-attn",
            max_num_view=8,
            extra_notes="TRELLIS-image-large bf16 with flash-attn and 1024px GLB texture bake.",
        ),
    },
    "hi3dgen": {
        "8gb": VramPreset(
            backend="hi3dgen",
            vram_tier="8gb",
            model_repo="Stable-X/trellis-normal-v0-1",
            precision="fp16",
            cpu_offload=True,
            low_vram_mode=True,
            octree_resolution=256,
            inference_steps=30,
            enable_texture=False,
            texture_size=512,
            unload_between_stages=True,
            attention_backend="sdpa",
            max_num_view=4,
            extra_notes="Hi3DGen geometry-first mesh generation with CPU offload (untextured).",
        ),
        "12gb": VramPreset(
            backend="hi3dgen",
            vram_tier="12gb",
            model_repo="Stable-X/trellis-normal-v0-1",
            precision="fp16",
            cpu_offload=True,
            low_vram_mode=True,
            octree_resolution=320,
            inference_steps=35,
            enable_texture=False,
            texture_size=512,
            unload_between_stages=True,
            attention_backend="sdpa",
            max_num_view=6,
            extra_notes="Hi3DGen geometry-first mesh generation (35 steps, untextured).",
        ),
        "16gb": VramPreset(
            backend="hi3dgen",
            vram_tier="16gb",
            model_repo="Stable-X/trellis-normal-v0-1",
            precision="fp16",
            cpu_offload=False,
            low_vram_mode=True,
            octree_resolution=384,
            inference_steps=50,
            enable_texture=True,
            texture_size=512,
            unload_between_stages=True,
            attention_backend="sdpa",
            max_num_view=6,
            extra_notes=(
                "Hi3DGen geometry-first 50-step mesh + optional Hunyuan3D PBR paint pass "
                "(when hy3dpaint/hy3dgen is available; otherwise exports clean geometry)."
            ),
        ),
        "24gb": VramPreset(
            backend="hi3dgen",
            vram_tier="24gb",
            model_repo="Stable-X/trellis-normal-v0-1",
            precision="bf16",
            cpu_offload=False,
            low_vram_mode=False,
            octree_resolution=512,
            inference_steps=50,
            enable_texture=True,
            texture_size=1024,
            unload_between_stages=False,
            attention_backend="sdpa",
            max_num_view=8,
            extra_notes="Hi3DGen bf16 geometry-first 50-step mesh + optional 1024px Hunyuan3D paint pass.",
        ),
    },
}

BACKEND_SETUP_GUIDE: dict[str, dict[str, Any]] = {
    "hunyuan3d": {
        "title": "Tencent Hunyuan3D-2.1 (hy3dshape + hy3dpaint) -- Recommended Default for RTX 3080 16 GB",
        "default_repo_hint": "external_hunyuan3d_2_1",
        "uv_commands": [
            "git clone https://github.com/Tencent-Hunyuan/Hunyuan3D-2.1.git external_hunyuan3d_2_1",
            "uv venv .venv-ai3d --python 3.10",
            "source .venv-ai3d/bin/activate   # PowerShell: .venv-ai3d\\Scripts\\Activate.ps1",
            "uv pip install --index-url https://download.pytorch.org/whl/cu124 torch==2.5.1 torchvision==0.20.1 torchaudio==2.5.1",
            "uv pip install -r external_hunyuan3d_2_1/requirements.txt",
            "(cd external_hunyuan3d_2_1/hy3dpaint/custom_rasterizer && pip install -e . --no-build-isolation)",
            "(cd external_hunyuan3d_2_1/hy3dpaint/DifferentiableRenderer && bash compile_mesh_painter.sh)",
            "mkdir -p external_hunyuan3d_2_1/hy3dpaint/ckpt && curl -L -o external_hunyuan3d_2_1/hy3dpaint/ckpt/RealESRGAN_x4plus.pth https://github.com/xinntao/Real-ESRGAN/releases/download/v0.1.0/RealESRGAN_x4plus.pth",
            "# Run with: python3 -B assets_pipeline/run_local_3d_gen.py --backend hunyuan3d --vram 16gb --repo-dir external_hunyuan3d_2_1",
        ],
        "pip_commands": [
            "git clone https://github.com/Tencent-Hunyuan/Hunyuan3D-2.1.git external_hunyuan3d_2_1",
            "python -m venv .venv-ai3d",
            "source .venv-ai3d/bin/activate   # PowerShell: .venv-ai3d\\Scripts\\Activate.ps1",
            "pip install --index-url https://download.pytorch.org/whl/cu124 torch==2.5.1 torchvision==0.20.1 torchaudio==2.5.1",
            "pip install -r external_hunyuan3d_2_1/requirements.txt",
            "(cd external_hunyuan3d_2_1/hy3dpaint/custom_rasterizer && pip install -e . --no-build-isolation)",
            "(cd external_hunyuan3d_2_1/hy3dpaint/DifferentiableRenderer && bash compile_mesh_painter.sh)",
            "mkdir -p external_hunyuan3d_2_1/hy3dpaint/ckpt && curl -L -o external_hunyuan3d_2_1/hy3dpaint/ckpt/RealESRGAN_x4plus.pth https://github.com/xinntao/Real-ESRGAN/releases/download/v0.1.0/RealESRGAN_x4plus.pth",
            "# Alternative lighter install: Tencent-Hunyuan/Hunyuan3D-2 (hy3dgen) is also auto-detected when installed.",
        ],
        "notes": (
            "Upstream Hunyuan3D-2.1 uses `hy3dshape` + `hy3dpaint` from the cloned repo (pass `--repo-dir external_hunyuan3d_2_1`). "
            "Weights auto-download from Hugging Face (`tencent/Hunyuan3D-2.1`, ~10-14 GB disk cache) with zero paid API keys. "
            "On 16 GB VRAM, this runner unloads shape weights, purges CUDA cache, and enables low-VRAM CPU offloading during PBR painting. "
            "If you instead install `Tencent-Hunyuan/Hunyuan3D-2` (`hy3dgen`), this runner detects and invokes it automatically."
        ),
    },
    "trellis": {
        "title": "Microsoft TRELLIS (TRELLIS-image-large)",
        "default_repo_hint": "external_trellis",
        "uv_commands": [
            "git clone --recurse-submodules https://github.com/microsoft/TRELLIS.git external_trellis",
            "uv venv .venv-trellis --python 3.10",
            "source .venv-trellis/bin/activate   # PowerShell: .venv-trellis\\Scripts\\Activate.ps1",
            "uv pip install --index-url https://download.pytorch.org/whl/cu124 torch torchvision torchaudio",
            "(cd external_trellis && . ./setup.sh --basic --xformers --diffoctreerast --spconv --mipgaussian --nvdiffrast)",
            "# Run with: python3 -B assets_pipeline/run_local_3d_gen.py --backend trellis --vram 16gb --repo-dir external_trellis",
        ],
        "pip_commands": [
            "git clone --recurse-submodules https://github.com/microsoft/TRELLIS.git external_trellis",
            "python -m venv .venv-trellis",
            "source .venv-trellis/bin/activate   # PowerShell: .venv-trellis\\Scripts\\Activate.ps1",
            "pip install --index-url https://download.pytorch.org/whl/cu124 torch torchvision torchaudio",
            "(cd external_trellis && . ./setup.sh --basic --xformers --diffoctreerast --spconv --mipgaussian --nvdiffrast)",
            "# Or set PYTHONPATH=external_trellis and run with --repo-dir external_trellis.",
        ],
        "notes": (
            "Upstream TRELLIS is run from the cloned repository (`--repo-dir external_trellis` or `PYTHONPATH`). "
            "Sets SPCONV_ALGO=native and ATTN_BACKEND=xformers (auto-detecting flash-attn or sdpa fallback). "
            "Weights download locally from Hugging Face (`microsoft/TRELLIS-image-large`)."
        ),
    },
    "hi3dgen": {
        "title": "StableX Hi3DGen (High-Detail Geometry-First Pipeline)",
        "default_repo_hint": "external_hi3dgen",
        "uv_commands": [
            "git clone https://github.com/Stable-X/Hi3DGen.git external_hi3dgen",
            "uv venv .venv-hi3dgen --python 3.10",
            "source .venv-hi3dgen/bin/activate   # PowerShell: .venv-hi3dgen\\Scripts\\Activate.ps1",
            "uv pip install --index-url https://download.pytorch.org/whl/cu124 torch==2.4.0 torchvision==0.19.0",
            "uv pip install -r external_hi3dgen/requirements.txt",
            "# Run with: python3 -B assets_pipeline/run_local_3d_gen.py --backend hi3dgen --vram 16gb --repo-dir external_hi3dgen",
        ],
        "pip_commands": [
            "git clone https://github.com/Stable-X/Hi3DGen.git external_hi3dgen",
            "python -m venv .venv-hi3dgen",
            "source .venv-hi3dgen/bin/activate   # PowerShell: .venv-hi3dgen\\Scripts\\Activate.ps1",
            "pip install --index-url https://download.pytorch.org/whl/cu124 torch==2.4.0 torchvision==0.19.0",
            "pip install -r external_hi3dgen/requirements.txt",
            "# Run with: python3 -B assets_pipeline/run_local_3d_gen.py --backend hi3dgen --vram 16gb --repo-dir external_hi3dgen",
        ],
        "notes": (
            "Upstream Hi3DGen is run from the cloned repository (`--repo-dir external_hi3dgen` or `PYTHONPATH`). "
            "Generates crisp high-detail geometry first (`Stable-X/trellis-normal-v0-1`). "
            "Optional texture pass invokes Hunyuan3D paint only if `hy3dpaint`/`hy3dgen` is also present; "
            "otherwise exports clean geometry ready for Blender materials."
        ),
    },
}


@dataclass(frozen=True)
class ConceptTask:
    asset_id: str
    concept_path: Path
    out_glb_path: Path
    out_meta_path: Path
    target_height_m: float | None
    target_lod0_tris: int | None
    recommended_backend: str
    prompt: str
    rigging_notes: str
    yaw_deg: float


def safe_display_path(path: Path) -> str:
    """Return a clean repo-relative POSIX path (never emitting forbidden host path prefixes)."""
    resolved = path.resolve()
    try:
        return resolved.relative_to(REPO_ROOT).as_posix()
    except ValueError:
        text = resolved.as_posix()
        for token in FORBIDDEN_PATH_TOKENS:
            if token in text:
                return resolved.name
        return text


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def parse_only_filter(only_args: list[str] | None) -> list[str]:
    if not only_args:
        return []
    result: list[str] = []
    seen: set[str] = set()
    for raw in only_args:
        for part in raw.split(","):
            tok = part.strip()
            if tok and tok not in seen:
                seen.add(tok)
                result.append(tok)
    return result


def resolve_repo_dir(repo_dir: Path | None) -> Path | None:
    if repo_dir is None:
        return None
    if repo_dir.is_absolute():
        return repo_dir.resolve()
    return (REPO_ROOT / repo_dir).resolve()


def add_repo_dir_to_syspath(repo_dir: Path | None, backend: str) -> list[Path]:
    """Prepend cloned upstream repo directories onto sys.path cleanly for live imports."""
    if repo_dir is None:
        return []
    candidates = [repo_dir]
    if backend == "hunyuan3d":
        candidates.extend([repo_dir / "hy3dshape", repo_dir / "hy3dpaint"])
    added: list[Path] = []
    for cand in reversed(candidates):
        if cand.is_dir():
            cand_str = str(cand)
            if cand_str not in sys.path:
                sys.path.insert(0, cand_str)
            added.append(cand)
    return added


def _filter_supported_kwargs(fn: Callable[..., Any], kwargs: dict[str, Any]) -> dict[str, Any]:
    """Filter keyword arguments against fn's signature to avoid TypeError across upstream revisions."""
    try:
        sig = inspect.signature(fn)
    except (TypeError, ValueError):
        return dict(kwargs)
    for param in sig.parameters.values():
        if param.kind == inspect.Parameter.VAR_KEYWORD:
            return dict(kwargs)
    accepted = set(sig.parameters.keys())
    return {k: v for k, v in kwargs.items() if k in accepted}


def resolve_concept_image(asset_id: str, concepts_dir: Path, hinted_path: str | None) -> Path | None:
    """Locate a concept image by prompts.json hint or by stem across .jpg/.jpeg/.png/.webp."""
    if hinted_path:
        p = Path(hinted_path)
        if not p.is_absolute():
            candidate = (REPO_ROOT / p).resolve()
            if candidate.is_file():
                return candidate
            candidate2 = (concepts_dir / p.name).resolve()
            if candidate2.is_file():
                return candidate2
        elif p.is_file():
            return p.resolve()

    for ext in IMAGE_EXTENSIONS:
        candidate = (concepts_dir / f"{asset_id}{ext}").resolve()
        if candidate.is_file():
            return candidate
    return None


def load_concept_catalog(concepts_dir: Path, prompts_file: Path, out_dir: Path) -> list[ConceptTask]:
    """Load concept definitions from prompts.json plus any extra image files in concepts_dir."""
    entries: list[dict[str, Any]] = []
    if prompts_file.is_file():
        data = json.loads(prompts_file.read_text(encoding="utf-8"))
        raw_concepts = data.get("concepts", [])
        if isinstance(raw_concepts, list):
            entries.extend(raw_concepts)

    tasks: list[ConceptTask] = []
    known_ids: set[str] = set()
    for entry in entries:
        aid = str(entry.get("asset_id", "")).strip()
        if not aid:
            continue
        known_ids.add(aid)
        hinted = str(entry.get("concept_image", "")).strip() or None
        resolved_img = resolve_concept_image(aid, concepts_dir, hinted)
        fallback_img = (concepts_dir / f"{aid}.jpg").resolve()
        img_path = resolved_img if resolved_img is not None else fallback_img
        tasks.append(
            ConceptTask(
                asset_id=aid,
                concept_path=img_path,
                out_glb_path=(out_dir / f"{aid}.glb").resolve(),
                out_meta_path=(out_dir / f"{aid}.meta.json").resolve(),
                target_height_m=float(entry["target_height_m"]) if entry.get("target_height_m") is not None else None,
                target_lod0_tris=int(entry["target_lod0_tris"]) if entry.get("target_lod0_tris") is not None else None,
                recommended_backend=str(entry.get("recommended_backend", "hunyuan3d")),
                prompt=str(entry.get("prompt", "")),
                rigging_notes=str(entry.get("rigging_notes", "")),
                yaw_deg=float(entry.get("yaw_deg", 0.0)),
            )
        )

    if concepts_dir.is_dir():
        for child in sorted(concepts_dir.iterdir()):
            if child.is_file() and child.suffix.lower() in IMAGE_EXTENSIONS:
                stem = child.stem
                if stem not in known_ids:
                    known_ids.add(stem)
                    tasks.append(
                        ConceptTask(
                            asset_id=stem,
                            concept_path=child.resolve(),
                            out_glb_path=(out_dir / f"{stem}.glb").resolve(),
                            out_meta_path=(out_dir / f"{stem}.meta.json").resolve(),
                            target_height_m=None,
                            target_lod0_tris=None,
                            recommended_backend="hunyuan3d",
                            prompt="",
                            rigging_notes="",
                            yaw_deg=0.0,
                        )
                    )

    return tasks


def probe_image_dimensions(path: Path) -> str:
    """Return 'WxH' string if Pillow is available and image is readable, else file size."""
    if not path.is_file():
        return "MISSING"
    try:
        from PIL import Image

        with Image.open(path) as im:
            w, h = im.size
            return f"{w}x{h} ({path.stat().st_size // 1024} KiB)"
    except Exception:
        return f"OK ({path.stat().st_size // 1024} KiB)"


def print_asset_list(tasks: list[ConceptTask], out_dir: Path) -> None:
    print(f"Track B Concept Assets ({len(tasks)} discovered):")
    print(f"{'ASSET_ID':24s} {'HEIGHT':8s} {'BACKEND':10s} {'CONCEPT_IMAGE':36s} {'RAW_GLB_STATUS'}")
    print("-" * 100)
    for t in tasks:
        h_str = f"{t.target_height_m:.2f}m" if t.target_height_m is not None else "manifest"
        dim_str = probe_image_dimensions(t.concept_path)
        raw_status = (
            f"EXISTS ({t.out_glb_path.stat().st_size // 1024} KiB)"
            if t.out_glb_path.is_file()
            else "pending"
        )
        print(
            f"{t.asset_id:24s} {h_str:8s} {t.recommended_backend:10s} "
            f"{safe_display_path(t.concept_path):36s} [{dim_str}] -> {raw_status}"
        )
    print("")
    print(f"Output directory : {safe_display_path(out_dir)}")
    print("Next ingest step : bash tools/ingest_ai_glb.sh")


def print_setup_instructions(backend: str | None) -> None:
    selected = [backend] if backend else list(BACKENDS)
    print(f"Host GPU Target Profile: {HOST_PROFILE_LABEL}")
    print("Zero paid API calls, zero API keys -- all weights run locally on CUDA.")
    print("")
    for key in selected:
        info = BACKEND_SETUP_GUIDE[key]
        print(f"=== {info['title']} ===")
        print("Option A (uv -- fastest):")
        for cmd in info["uv_commands"]:
            print(f"  {cmd}")
        print("")
        print("Option B (standard pip):")
        for cmd in info["pip_commands"]:
            print(f"  {cmd}")
        print("")
        print(f"Notes: {info['notes']}")
        print("")
    chosen = selected[0]
    hint_repo = BACKEND_SETUP_GUIDE[chosen]["default_repo_hint"]
    print("Run generation (default 16 GB VRAM profile):")
    print(f"  python3 -B assets_pipeline/run_local_3d_gen.py --backend {chosen} --vram 16gb --repo-dir {hint_repo}")
    print("Then normalize, decimate (3-tier LODs), bake COLOR_0 AO, and verify:")
    print("  bash tools/ingest_ai_glb.sh --reimport")


def print_execution_plan(
    preset: VramPreset,
    effective_texture: bool,
    tasks: list[ConceptTask],
    concepts_dir: Path,
    out_dir: Path,
    repo_dir: Path | None,
    overwrite: bool,
    seed: int,
    dry_run: bool,
) -> None:
    mode_tag = "DRY-RUN EXECUTION PLAN" if dry_run else "LIVE LOCAL-GPU EXECUTION PLAN"
    print(f"=== {mode_tag} ===")
    print(f"Host profile      : {HOST_PROFILE_LABEL}")
    print(f"Backend           : {preset.backend} ({preset.model_repo})")
    if repo_dir is not None:
        print(f"Upstream repo dir : {safe_display_path(repo_dir)}")
    print(f"VRAM tier         : {preset.vram_tier}")
    print(
        f"Memory flags      : precision={preset.precision}, cpu_offload={preset.cpu_offload}, "
        f"low_vram_mode={preset.low_vram_mode}, unload_between_stages={preset.unload_between_stages}"
    )
    print(
        f"Generation flags  : steps={preset.inference_steps}, octree_res={preset.octree_resolution}, "
        f"texture={effective_texture}, texture_size={preset.texture_size}px, "
        f"max_num_view={preset.max_num_view}, attn={preset.attention_backend}, seed={seed}"
    )
    print(f"Profile note      : {preset.extra_notes}")
    print(f"Concepts dir      : {safe_display_path(concepts_dir)}")
    print(f"Output dir        : {safe_display_path(out_dir)}")
    print(f"Overwrite         : {overwrite}")
    print("")
    print(f"Planned assets ({len(tasks)}):")
    for idx, t in enumerate(tasks, start=1):
        action = (
            "OVERWRITE"
            if (t.out_glb_path.is_file() and overwrite)
            else ("SKIP (exists)" if t.out_glb_path.is_file() else "GENERATE")
        )
        dim_str = probe_image_dimensions(t.concept_path)
        print(
            f"  [{idx}/{len(tasks)}] {t.asset_id:22s} | {action:13s} | "
            f"{safe_display_path(t.concept_path)} [{dim_str}] -> {safe_display_path(t.out_glb_path)}"
        )
    print("")
    only_flag = ""
    if len(tasks) > 0:
        only_flag = " --only " + ",".join(t.asset_id for t in tasks)
    print("Follow-up Blender drop-in ingest command:")
    print(f"  bash tools/ingest_ai_glb.sh --in-dir {safe_display_path(out_dir)}{only_flag}")
    print("  (Add --reimport to trigger Godot --headless --import --quit automatically.)")


def clear_cuda_memory() -> None:
    gc.collect()
    try:
        import torch

        if torch.cuda.is_available():
            torch.cuda.synchronize()
            torch.cuda.empty_cache()
            if hasattr(torch.cuda, "ipc_collect"):
                torch.cuda.ipc_collect()
    except Exception:
        pass


def _try_import(mod_name: str) -> Any | None:
    try:
        return importlib.import_module(mod_name)
    except ImportError:
        return None


def _detect_hunyuan_variant() -> str | None:
    """Return 'hunyuan3d_2_1' if hy3dshape is importable, 'hunyuan3d_2' if hy3dgen is importable, else None."""
    if _try_import("hy3dshape") is not None:
        return "hunyuan3d_2_1"
    if _try_import("hy3dgen") is not None:
        return "hunyuan3d_2"
    return None


def check_live_environment(backend: str, repo_dir: Path | None = None) -> tuple[bool, list[str]]:
    """Verify CUDA PyTorch and the requested local 3D backend module are importable."""
    errors: list[str] = []
    if repo_dir is not None:
        if not repo_dir.is_dir():
            errors.append(f"Provided --repo-dir does not exist: {safe_display_path(repo_dir)}")
        else:
            add_repo_dir_to_syspath(repo_dir, backend)

    try:
        import torch
    except ImportError:
        errors.append("PyTorch (`torch`) with CUDA support is not installed in this Python environment.")
        return False, errors

    if not torch.cuda.is_available():
        errors.append(
            "CUDA GPU is not available (`torch.cuda.is_available() == False`). "
            "Run live generation on the host RTX 3080 laptop (or pass `--dry-run` on CPU)."
        )

    if backend == "hunyuan3d":
        if _detect_hunyuan_variant() is None:
            errors.append(
                "Neither `hy3dshape` (Tencent-Hunyuan/Hunyuan3D-2.1, pass `--repo-dir external_hunyuan3d_2_1`) "
                "nor `hy3dgen` (Tencent-Hunyuan/Hunyuan3D-2) is importable."
            )
    elif backend == "trellis":
        if _try_import("trellis") is None:
            errors.append(
                "Backend package `trellis` is not importable "
                "(clone Microsoft TRELLIS and pass `--repo-dir external_trellis` or set `PYTHONPATH`)."
            )
    elif backend == "hi3dgen":
        if _try_import("hi3dgen") is None:
            errors.append(
                "Backend package `hi3dgen` is not importable "
                "(clone StableX Hi3DGen and pass `--repo-dir external_hi3dgen` or set `PYTHONPATH`)."
            )

    return len(errors) == 0, errors


def _resolve_torch_dtype(precision: str) -> Any:
    import torch

    if precision == "bf16" and torch.cuda.is_bf16_supported():
        return torch.bfloat16
    return torch.float16


def _mesh_result_to_trimesh(mesh_obj: Any) -> Any:
    """Convert a trimesh / MeshExtractResult / vertex-face object into a trimesh exportable object."""
    if hasattr(mesh_obj, "export"):
        return mesh_obj
    if hasattr(mesh_obj, "to_trimesh"):
        fn = mesh_obj.to_trimesh
        return fn(**_filter_supported_kwargs(fn, {"transform_pose": True}))
    if hasattr(mesh_obj, "vertices") and hasattr(mesh_obj, "faces"):
        import trimesh

        verts = mesh_obj.vertices
        faces = mesh_obj.faces
        if hasattr(verts, "detach"):
            verts = verts.detach().cpu().numpy()
        if hasattr(faces, "detach"):
            faces = faces.detach().cpu().numpy()
        return trimesh.Trimesh(vertices=verts, faces=faces, process=False)
    raise RuntimeError(f"Unsupported mesh object type for GLB export: {type(mesh_obj).__name__}")


def _export_mesh_to_glb(mesh_obj: Any, out_glb: Path) -> None:
    out_glb.parent.mkdir(parents=True, exist_ok=True)
    exportable = _mesh_result_to_trimesh(mesh_obj)
    exportable.export(str(out_glb))


def _maybe_remove_background(image: Any, asset_id: str) -> Any:
    """Attempt upstream foreground cutout if rembg wrapper is installed; warn clearly on failure."""
    rembg_cls = None
    for mod_path in ("hy3dshape.rembg", "hy3dgen.rembg"):
        mod = _try_import(mod_path)
        if mod is not None and hasattr(mod, "BackgroundRemover"):
            rembg_cls = mod.BackgroundRemover
            break
    if rembg_cls is None:
        return image
    try:
        rembg = rembg_cls()
        return rembg(image)
    except Exception as exc:
        print(
            f"  [WARN] {asset_id}: BackgroundRemover failed ({exc}); "
            "continuing with original concept image.",
            file=sys.stderr,
        )
        return image


def _run_hy3dpaint_file_pipeline(
    shape_mesh_path: Path,
    concept_path: Path,
    out_glb_path: Path,
    preset: VramPreset,
) -> bool:
    """Invoke upstream Hunyuan3D-2.1 hy3dpaint (`textureGenPipeline`) if available; return True if painted."""
    paint_mod = _try_import("textureGenPipeline") or _try_import("hy3dpaint.textureGenPipeline")
    if paint_mod is None or not hasattr(paint_mod, "Hunyuan3DPaintPipeline"):
        return False

    paint_cls = paint_mod.Hunyuan3DPaintPipeline
    cfg_cls = getattr(paint_mod, "Hunyuan3DPaintConfig", None)
    if cfg_cls is not None:
        cfg_kwargs = _filter_supported_kwargs(
            cfg_cls,
            {
                "max_num_view": preset.max_num_view,
                "resolution": preset.texture_size,
                "low_vram_mode": preset.low_vram_mode,
            },
        )
        paint_cfg = cfg_cls(**cfg_kwargs)
        if hasattr(paint_cfg, "low_vram_mode"):
            paint_cfg.low_vram_mode = preset.low_vram_mode
        paint_pipe = paint_cls(paint_cfg)
    else:
        paint_pipe = paint_cls()

    if (preset.low_vram_mode or preset.cpu_offload) and hasattr(paint_pipe, "enable_model_cpu_offload"):
        paint_pipe.enable_model_cpu_offload()

    call_kwargs = _filter_supported_kwargs(
        paint_pipe.__call__,
        {
            "mesh_path": str(shape_mesh_path),
            "image_path": str(concept_path),
            "output_mesh_path": str(out_glb_path),
        },
    )
    res = paint_pipe(**call_kwargs)
    del paint_pipe
    clear_cuda_memory()

    # Upstream hy3dpaint may write directly to output_mesh_path or return a path (e.g. .obj/.glb).
    if not out_glb_path.is_file() and isinstance(res, (str, Path)):
        res_path = Path(res)
        if res_path.is_file():
            if res_path.suffix.lower() == ".glb":
                shutil.copy2(res_path, out_glb_path)
            else:
                import trimesh

                loaded = trimesh.load(str(res_path), force="scene")
                loaded.export(str(out_glb_path))
    return out_glb_path.is_file()


def _run_hunyuan3d_single(
    task: ConceptTask,
    preset: VramPreset,
    enable_texture: bool,
    seed: int,
) -> dict[str, Any]:
    import torch
    from PIL import Image

    variant = _detect_hunyuan_variant()
    if variant is None:
        raise ImportError("Neither hy3dshape (Hunyuan3D-2.1) nor hy3dgen (Hunyuan3D-2) is importable.")

    dtype = _resolve_torch_dtype(preset.precision)
    image = Image.open(task.concept_path).convert("RGBA")
    image = _maybe_remove_background(image, task.asset_id)
    generator = torch.Generator(device="cuda").manual_seed(seed)

    if variant == "hunyuan3d_2_1":
        pipe_mod = _try_import("hy3dshape.pipelines") or _try_import("hy3dshape")
        pipe_cls = pipe_mod.Hunyuan3DDiTFlowMatchingPipeline
        model_repo = preset.model_repo
        init_kwargs = _filter_supported_kwargs(
            pipe_cls.from_pretrained,
            {
                "subfolder": "hunyuan3d-dit-v2-1",
                "torch_dtype": dtype,
                "dtype": dtype,
                "use_safetensors": True,
            },
        )
        shape_pipe = pipe_cls.from_pretrained(model_repo, **init_kwargs)
        if preset.cpu_offload and hasattr(shape_pipe, "enable_model_cpu_offload"):
            shape_pipe.enable_model_cpu_offload()
        elif hasattr(shape_pipe, "to"):
            shape_pipe.to("cuda")

        run_kwargs = _filter_supported_kwargs(
            shape_pipe.__call__,
            {
                "image": image,
                "num_inference_steps": preset.inference_steps,
                "octree_resolution": preset.octree_resolution,
                "generator": generator,
            },
        )
        raw_out = shape_pipe(**run_kwargs)
        mesh = raw_out[0] if isinstance(raw_out, (list, tuple)) else raw_out

        if preset.unload_between_stages:
            del shape_pipe
            clear_cuda_memory()

        tmp_shape_glb = task.out_glb_path.with_suffix(".shape_tmp.glb")
        _export_mesh_to_glb(mesh, tmp_shape_glb)

        painted = False
        if enable_texture:
            painted = _run_hy3dpaint_file_pipeline(tmp_shape_glb, task.concept_path, task.out_glb_path, preset)
            if not painted:
                print(
                    f"  [WARN] {task.asset_id}: hy3dpaint (`textureGenPipeline`) not found; "
                    "keeping untextured shape mesh.",
                    file=sys.stderr,
                )
        if painted:
            if tmp_shape_glb.is_file():
                tmp_shape_glb.unlink()
        else:
            tmp_shape_glb.replace(task.out_glb_path)

        return {"api_variant": "hunyuan3d_2_1", "textured": painted, "pipeline": model_repo}

    # Hunyuan3D-2 (`hy3dgen`) compatibility path
    from hy3dgen.shapegen import Hunyuan3DDiTFlowMatchingPipeline

    model_repo = "tencent/Hunyuan3D-2"
    init_kwargs = _filter_supported_kwargs(
        Hunyuan3DDiTFlowMatchingPipeline.from_pretrained,
        {
            "subfolder": "hunyuan3d-dit-v2-0",
            "torch_dtype": dtype,
            "dtype": dtype,
            "use_safetensors": True,
        },
    )
    shape_pipe = Hunyuan3DDiTFlowMatchingPipeline.from_pretrained(model_repo, **init_kwargs)
    if preset.cpu_offload and hasattr(shape_pipe, "enable_model_cpu_offload"):
        shape_pipe.enable_model_cpu_offload()
    elif hasattr(shape_pipe, "to"):
        shape_pipe.to("cuda")

    run_kwargs = _filter_supported_kwargs(
        shape_pipe.__call__,
        {
            "image": image,
            "num_inference_steps": preset.inference_steps,
            "octree_resolution": preset.octree_resolution,
            "generator": generator,
        },
    )
    raw_out = shape_pipe(**run_kwargs)
    mesh = raw_out[0] if isinstance(raw_out, (list, tuple)) else raw_out

    if preset.unload_between_stages:
        del shape_pipe
        clear_cuda_memory()

    painted = False
    if enable_texture:
        tex_mod = _try_import("hy3dgen.texgen")
        if tex_mod is not None and hasattr(tex_mod, "Hunyuan3DPaintPipeline"):
            paint_cls = tex_mod.Hunyuan3DPaintPipeline
            paint_init = _filter_supported_kwargs(
                paint_cls.from_pretrained,
                {"torch_dtype": dtype, "dtype": dtype},
            )
            paint_pipe = paint_cls.from_pretrained(model_repo, **paint_init)
            if (preset.low_vram_mode or preset.cpu_offload) and hasattr(paint_pipe, "enable_model_cpu_offload"):
                paint_pipe.enable_model_cpu_offload()
            mesh = paint_pipe(mesh, image=image)
            painted = True
            del paint_pipe
            clear_cuda_memory()
        else:
            print(
                f"  [WARN] {task.asset_id}: hy3dgen.texgen not installed; exporting untextured shape mesh.",
                file=sys.stderr,
            )

    _export_mesh_to_glb(mesh, task.out_glb_path)
    return {"api_variant": "hunyuan3d_2_hy3dgen", "textured": painted, "pipeline": model_repo}


def _run_trellis_single(
    task: ConceptTask,
    preset: VramPreset,
    enable_texture: bool,
    seed: int,
) -> dict[str, Any]:
    from PIL import Image

    os.environ.setdefault("SPCONV_ALGO", "native")
    attn = preset.attention_backend
    if attn == "flash-attn" and _try_import("flash_attn") is None:
        attn = "xformers"
    if attn == "xformers" and _try_import("xformers") is None:
        attn = "sdpa"
    os.environ["ATTN_BACKEND"] = attn

    from trellis.pipelines import TrellisImageTo3DPipeline
    from trellis.utils import postprocessing_utils

    image = Image.open(task.concept_path).convert("RGB")
    pipe = TrellisImageTo3DPipeline.from_pretrained(preset.model_repo)
    pipe.cuda()
    outputs = pipe.run(
        image,
        seed=seed,
        sparse_structure_sampler_params={"steps": preset.inference_steps, "cfg_strength": 7.5},
        slat_sampler_params={"steps": preset.inference_steps, "cfg_strength": 3.0},
    )

    if enable_texture:
        glb = postprocessing_utils.to_glb(
            outputs["gaussian"][0],
            outputs["mesh"][0],
            simplify=0.95,
            texture_size=preset.texture_size,
        )
        _export_mesh_to_glb(glb, task.out_glb_path)
        del glb
    else:
        # Geometry-only export (--no-texture): bypass Gaussian texture baking cleanly.
        _export_mesh_to_glb(outputs["mesh"][0], task.out_glb_path)

    del pipe, outputs
    clear_cuda_memory()
    return {"textured": enable_texture, "attention_backend": attn, "pipeline": preset.model_repo}


def _run_hi3dgen_single(
    task: ConceptTask,
    preset: VramPreset,
    enable_texture: bool,
    seed: int,
) -> dict[str, Any]:
    from PIL import Image
    from hi3dgen.pipelines import Hi3DGenPipeline

    image = Image.open(task.concept_path).convert("RGBA")
    pipe = Hi3DGenPipeline.from_pretrained(preset.model_repo)
    if preset.cpu_offload and hasattr(pipe, "enable_model_cpu_offload"):
        pipe.enable_model_cpu_offload()
    elif hasattr(pipe, "cuda"):
        pipe.cuda()

    run_kwargs = _filter_supported_kwargs(
        pipe.run,
        {
            "image": image,
            "seed": seed,
            "formats": ["mesh"],
            "preprocess_image": True,
            "sparse_structure_sampler_params": {"steps": preset.inference_steps},
        },
    )
    outputs = pipe.run(**run_kwargs)
    if preset.unload_between_stages:
        del pipe
        clear_cuda_memory()

    if isinstance(outputs, dict) and "mesh" in outputs:
        mesh_item = outputs["mesh"][0]
    elif isinstance(outputs, (list, tuple)):
        mesh_item = outputs[0]
    else:
        mesh_item = outputs

    tmp_shape_glb = task.out_glb_path.with_suffix(".shape_tmp.glb")
    _export_mesh_to_glb(mesh_item, tmp_shape_glb)

    painted = False
    if enable_texture:
        painted = _run_hy3dpaint_file_pipeline(tmp_shape_glb, task.concept_path, task.out_glb_path, preset)
        if not painted:
            print(
                f"  [WARN] {task.asset_id}: optional Hunyuan3D-2.1 hy3dpaint (`textureGenPipeline`) not installed; "
                "exporting geometry-first Hi3DGen mesh without baked albedo texture.",
                file=sys.stderr,
            )

    if painted:
        if tmp_shape_glb.is_file():
            tmp_shape_glb.unlink()
    else:
        tmp_shape_glb.replace(task.out_glb_path)

    return {"textured": painted, "pipeline": preset.model_repo}


def write_meta_json(
    task: ConceptTask,
    preset: VramPreset,
    enable_texture: bool,
    seed: int,
    elapsed_s: float,
    extra: dict[str, Any],
) -> None:
    payload: dict[str, Any] = {
        "schema": "living-settlement-sim/raw-ai-glb-meta/1",
        "asset_id": task.asset_id,
        "backend": preset.backend,
        "model_repo": preset.model_repo,
        "vram_tier": preset.vram_tier,
        "preset": asdict(preset),
        "enable_texture": enable_texture,
        "textured_actual": bool(extra.get("textured", False)),
        "seed": seed,
        "concept_image": safe_display_path(task.concept_path),
        "output_glb": safe_display_path(task.out_glb_path),
        "bytes": task.out_glb_path.stat().st_size,
        "sha256": sha256_file(task.out_glb_path),
        "elapsed_seconds": round(elapsed_s, 3),
        "generated_at_utc": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "backend_details": extra,
    }
    text = json.dumps(payload, indent=2, sort_keys=True, ensure_ascii=True) + "\n"
    for token in FORBIDDEN_PATH_TOKENS:
        if token in text:
            raise RuntimeError(f"Refusing to write metadata containing forbidden host path token: {token}")
    task.out_meta_path.parent.mkdir(parents=True, exist_ok=True)
    task.out_meta_path.write_text(text, encoding="utf-8")


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=(
            "Host-GPU local Image-to-3D runner (Hunyuan3D-2.1 / TRELLIS / Hi3DGen) "
            "pre-configured for RTX 3080 16 GB VRAM."
        )
    )
    parser.add_argument(
        "--backend",
        choices=BACKENDS,
        default="hunyuan3d",
        help="Local open-weight 3D backend (default: hunyuan3d).",
    )
    parser.add_argument(
        "--vram",
        choices=VRAM_TIERS,
        default="16gb",
        help="Host GPU VRAM tier controlling precision, offloading, octree resolution, and texture size (default: 16gb).",
    )
    parser.add_argument(
        "--repo-dir",
        type=Path,
        default=None,
        help=(
            "Optional path to locally cloned upstream backend repository "
            "(e.g. external_hunyuan3d_2_1, external_trellis, external_hi3dgen); "
            "added to sys.path before live imports."
        ),
    )
    parser.add_argument(
        "--concepts-dir",
        type=Path,
        default=DEFAULT_CONCEPTS_DIR,
        help="Directory containing prompts.json and concept images (.jpg/.jpeg/.png/.webp).",
    )
    parser.add_argument(
        "--out-dir",
        type=Path,
        default=DEFAULT_OUT_DIR,
        help="Output directory for raw generated .glb and .meta.json files (default: assets_pipeline/raw_ai_glb).",
    )
    parser.add_argument(
        "--only",
        action="append",
        default=None,
        help="Limit run to specific asset IDs (repeatable or comma-separated).",
    )
    parser.add_argument(
        "--overwrite",
        action="store_true",
        help="Regenerate assets even if <out-dir>/<asset_id>.glb already exists.",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Validate concept images and print exact execution plan without requiring CUDA/torch/GPU packages.",
    )
    parser.add_argument(
        "--list-assets",
        action="store_true",
        help="List all discovered Track B concept assets and exit.",
    )
    parser.add_argument(
        "--print-setup",
        action="store_true",
        help="Print copy-paste host GPU setup commands (uv and pip) for the selected backend and exit.",
    )
    parser.add_argument(
        "--seed",
        type=int,
        default=42,
        help="Deterministic generation seed (default: 42).",
    )
    parser.add_argument(
        "--no-texture",
        action="store_true",
        help="Disable texture painting/baking pass (geometry-only output).",
    )
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse_args(argv)

    if args.print_setup:
        print_setup_instructions(args.backend)
        return 0

    concepts_dir = args.concepts_dir
    if not concepts_dir.is_absolute():
        concepts_dir = (REPO_ROOT / concepts_dir).resolve()
    out_dir = args.out_dir
    if not out_dir.is_absolute():
        out_dir = (REPO_ROOT / out_dir).resolve()
    repo_dir = resolve_repo_dir(args.repo_dir)
    prompts_file = concepts_dir / "prompts.json"

    all_tasks = load_concept_catalog(concepts_dir, prompts_file, out_dir)
    if args.list_assets:
        print_asset_list(all_tasks, out_dir)
        return 0

    only_ids = parse_only_filter(args.only)
    if only_ids:
        by_id = {t.asset_id: t for t in all_tasks}
        missing_ids = [aid for aid in only_ids if aid not in by_id]
        if missing_ids:
            print(
                f"ERROR: Unknown asset ID(s) in --only: {', '.join(missing_ids)}. "
                f"Known assets: {', '.join(by_id.keys())}",
                file=sys.stderr,
            )
            return 1
        selected_tasks = [by_id[aid] for aid in only_ids]
    else:
        selected_tasks = all_tasks

    if not selected_tasks:
        print(
            f"ERROR: No concept assets found under {safe_display_path(concepts_dir)} "
            "(expected prompts.json or .jpg/.png/.webp concept images).",
            file=sys.stderr,
        )
        return 1

    missing_images = [t for t in selected_tasks if not t.concept_path.is_file() or t.concept_path.stat().st_size == 0]
    if missing_images:
        for t in missing_images:
            print(
                f"ERROR: Missing or empty concept image for '{t.asset_id}': {safe_display_path(t.concept_path)}",
                file=sys.stderr,
            )
        return 1

    preset = VRAM_PROFILES[args.backend][args.vram]
    effective_texture = False if args.no_texture else preset.enable_texture

    print_execution_plan(
        preset=preset,
        effective_texture=effective_texture,
        tasks=selected_tasks,
        concepts_dir=concepts_dir,
        out_dir=out_dir,
        repo_dir=repo_dir,
        overwrite=bool(args.overwrite),
        seed=int(args.seed),
        dry_run=bool(args.dry_run),
    )

    if args.dry_run:
        print("")
        print(f"DRY-RUN OK: validated {len(selected_tasks)} concept image(s); zero GPU packages required.")
        return 0

    ok_env, env_errors = check_live_environment(args.backend, repo_dir=repo_dir)
    if not ok_env:
        print("", file=sys.stderr)
        print("ERROR: Local GPU environment is not ready for live generation:", file=sys.stderr)
        for err in env_errors:
            print(f"  - {err}", file=sys.stderr)
        print("", file=sys.stderr)
        print(f"Copy-paste setup commands for --backend {args.backend}:", file=sys.stderr)
        info = BACKEND_SETUP_GUIDE[args.backend]
        print("  # uv:", file=sys.stderr)
        for cmd in info["uv_commands"]:
            print(f"  {cmd}", file=sys.stderr)
        print("  # pip:", file=sys.stderr)
        for cmd in info["pip_commands"]:
            print(f"  {cmd}", file=sys.stderr)
        return 2

    out_dir.mkdir(parents=True, exist_ok=True)
    runners = {
        "hunyuan3d": _run_hunyuan3d_single,
        "trellis": _run_trellis_single,
        "hi3dgen": _run_hi3dgen_single,
    }
    runner_fn = runners[args.backend]

    generated = 0
    skipped = 0
    for idx, task in enumerate(selected_tasks, start=1):
        if task.out_glb_path.is_file() and not args.overwrite:
            print(f"[{idx}/{len(selected_tasks)}] SKIP {task.asset_id} (already exists; pass --overwrite to replace)")
            skipped += 1
            continue

        print(f"[{idx}/{len(selected_tasks)}] Generating {task.asset_id} via {args.backend} ({args.vram})...")
        t0 = time.monotonic()
        try:
            extra = runner_fn(task, preset, effective_texture, int(args.seed))
            elapsed = time.monotonic() - t0
            write_meta_json(task, preset, effective_texture, int(args.seed), elapsed, extra)
            size_kib = task.out_glb_path.stat().st_size / 1024.0
            print(
                f"  [OK] {task.asset_id}: wrote {safe_display_path(task.out_glb_path)} "
                f"({size_kib:.1f} KiB) in {elapsed:.1f}s"
            )
            generated += 1
        finally:
            # Always flush CUDA cache between assets to protect 16 GB laptop VRAM.
            clear_cuda_memory()

    print("")
    print(f"DONE: generated={generated}, skipped={skipped}, output_dir={safe_display_path(out_dir)}")
    print("Next step: normalize, decimate LODs, bake COLOR_0 AO, and enforce <= 450 KiB budget:")
    print(f"  bash tools/ingest_ai_glb.sh --in-dir {safe_display_path(out_dir)} --reimport")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
