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
  Default backend : hunyuan3d (Tencent Hunyuan3D-2.1, fp16 shape + texture paint)
  Default VRAM    : 16gb (sequential per-asset generation + CUDA cache purge)
  Default inputs  : assets_pipeline/concepts/ (prompts.json + .jpg/.png/.webp)
  Default outputs : assets_pipeline/raw_ai_glb/<asset_id>.glb + .meta.json

Supported backends:
  - hunyuan3d : Tencent Hunyuan3D-2.1 (hy3dgen) -- textured shape + paint
  - trellis   : Microsoft TRELLIS (TRELLIS-image-large) -- spconv + xformers/flash-attn
  - hi3dgen   : StableX Hi3DGen -- high-detail geometry-first + optional texture pass

Usage examples:
  python3 -B assets_pipeline/run_local_3d_gen.py --list-assets
  python3 -B assets_pipeline/run_local_3d_gen.py --print-setup --backend hunyuan3d
  python3 -B assets_pipeline/run_local_3d_gen.py --dry-run
  python3 -B assets_pipeline/run_local_3d_gen.py --backend hunyuan3d --vram 16gb
  python3 -B assets_pipeline/run_local_3d_gen.py --backend trellis --vram 16gb --only researcher_avatar,robot_atlas_01
"""

from __future__ import annotations

import argparse
import gc
import hashlib
import importlib
import json
import os
import sys
import time
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_CONCEPTS_DIR = REPO_ROOT / "assets_pipeline" / "concepts"
DEFAULT_OUT_DIR = REPO_ROOT / "assets_pipeline" / "raw_ai_glb"

IMAGE_EXTENSIONS = (".jpg", ".jpeg", ".png", ".webp")
BACKENDS = ("hunyuan3d", "trellis", "hi3dgen")
VRAM_TIERS = ("8gb", "12gb", "16gb", "24gb")

FORBIDDEN_PATH_TOKENS = (
    "/" + "workspace/",
    "/" + "home/" + "vscode/",
    "/" + "Users/",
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
            extra_notes="Shape + 512px paint with low-VRAM CPU offloading and stage unload.",
        ),
        "16gb": VramPreset(
            backend="hunyuan3d",
            vram_tier="16gb",
            model_repo="tencent/Hunyuan3D-2.1",
            precision="fp16",
            cpu_offload=False,
            low_vram_mode=False,
            octree_resolution=384,
            inference_steps=50,
            enable_texture=True,
            texture_size=1024,
            unload_between_stages=True,
            attention_backend="sdpa",
            extra_notes="Default RTX 3080 16 GB profile: full fp16 shape (50 steps) -> VRAM flush -> 1024px PBR paint.",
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
            extra_notes="Hi3DGen geometry-first mesh generation (35 steps, untextured; pass hy3dgen paint optionally).",
        ),
        "16gb": VramPreset(
            backend="hi3dgen",
            vram_tier="16gb",
            model_repo="Stable-X/trellis-normal-v0-1",
            precision="fp16",
            cpu_offload=False,
            low_vram_mode=False,
            octree_resolution=384,
            inference_steps=50,
            enable_texture=True,
            texture_size=1024,
            unload_between_stages=True,
            attention_backend="sdpa",
            extra_notes="Hi3DGen geometry-first 50-step mesh + optional texture paint pass (uses hy3dgen paint if installed).",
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
            extra_notes="Hi3DGen bf16 geometry-first 50-step mesh + 1024px optional texture paint pass.",
        ),
    },
}

BACKEND_SETUP_GUIDE: dict[str, dict[str, Any]] = {
    "hunyuan3d": {
        "title": "Tencent Hunyuan3D-2.1 (hy3dgen) -- Recommended Default for RTX 3080 16 GB",
        "module": "hy3dgen",
        "uv_commands": [
            "uv venv .venv-ai3d --python 3.11",
            "source .venv-ai3d/bin/activate   # PowerShell: .venv-ai3d\\Scripts\\Activate.ps1",
            "uv pip install --index-url https://download.pytorch.org/whl/cu124 torch torchvision torchaudio",
            "uv pip install pillow numpy trimesh pymeshlab diffusers transformers accelerate huggingface-hub rembg onnxruntime",
            "uv pip install git+https://github.com/Tencent-Hunyuan/Hunyuan3D-2.1.git",
        ],
        "pip_commands": [
            "python -m venv .venv-ai3d",
            "source .venv-ai3d/bin/activate   # PowerShell: .venv-ai3d\\Scripts\\Activate.ps1",
            "pip install --index-url https://download.pytorch.org/whl/cu124 torch torchvision torchaudio",
            "pip install pillow numpy trimesh pymeshlab diffusers transformers accelerate huggingface-hub rembg onnxruntime",
            "pip install git+https://github.com/Tencent-Hunyuan/Hunyuan3D-2.1.git",
        ],
        "notes": (
            "Weights auto-download from Hugging Face (`tencent/Hunyuan3D-2.1`, ~10-14 GB disk cache). "
            "No paid API key is required. For RTX 3080 16 GB, this runner flushes CUDA VRAM between "
            "shape generation and texture painting."
        ),
    },
    "trellis": {
        "title": "Microsoft TRELLIS (TRELLIS-image-large)",
        "module": "trellis",
        "uv_commands": [
            "uv venv .venv-trellis --python 3.11",
            "source .venv-trellis/bin/activate   # PowerShell: .venv-trellis\\Scripts\\Activate.ps1",
            "uv pip install --index-url https://download.pytorch.org/whl/cu124 torch torchvision torchaudio",
            "uv pip install pillow numpy trimesh xformers spconv-cu124 kaolin utils3d rembg onnxruntime",
            "git clone --recurse-submodules https://github.com/microsoft/TRELLIS.git external_trellis",
            "uv pip install -e external_trellis",
        ],
        "pip_commands": [
            "python -m venv .venv-trellis",
            "source .venv-trellis/bin/activate   # PowerShell: .venv-trellis\\Scripts\\Activate.ps1",
            "pip install --index-url https://download.pytorch.org/whl/cu124 torch torchvision torchaudio",
            "pip install pillow numpy trimesh xformers spconv-cu124 utils3d rembg onnxruntime",
            "git clone --recurse-submodules https://github.com/microsoft/TRELLIS.git external_trellis",
            "pip install -e external_trellis",
        ],
        "notes": (
            "Sets SPCONV_ALGO=native and ATTN_BACKEND=xformers (or flash-attn when installed). "
            "Weights download locally from Hugging Face (`microsoft/TRELLIS-image-large`)."
        ),
    },
    "hi3dgen": {
        "title": "StableX Hi3DGen (High-Detail Geometry-First Pipeline)",
        "module": "hi3dgen",
        "uv_commands": [
            "uv venv .venv-hi3dgen --python 3.11",
            "source .venv-hi3dgen/bin/activate   # PowerShell: .venv-hi3dgen\\Scripts\\Activate.ps1",
            "uv pip install --index-url https://download.pytorch.org/whl/cu124 torch torchvision torchaudio",
            "uv pip install pillow numpy trimesh diffusers transformers accelerate huggingface-hub",
            "git clone https://github.com/Stable-X/Hi3DGen.git external_hi3dgen",
            "uv pip install -e external_hi3dgen",
            "# Optional texture paint pass (if desired): uv pip install git+https://github.com/Tencent-Hunyuan/Hunyuan3D-2.1.git",
        ],
        "pip_commands": [
            "python -m venv .venv-hi3dgen",
            "source .venv-hi3dgen/bin/activate   # PowerShell: .venv-hi3dgen\\Scripts\\Activate.ps1",
            "pip install --index-url https://download.pytorch.org/whl/cu124 torch torchvision torchaudio",
            "pip install pillow numpy trimesh diffusers transformers accelerate huggingface-hub",
            "git clone https://github.com/Stable-X/Hi3DGen.git external_hi3dgen",
            "pip install -e external_hi3dgen",
        ],
        "notes": (
            "Produces crisp high-detail geometry first (`Stable-X/trellis-normal-v0-1`). "
            "When `--vram 16gb`/`24gb` has texture pass enabled and `hy3dgen` paint is installed, "
            "applies an optional texture bake; otherwise outputs clean untextured geometry for Blender materials."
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
        rel = resolved.relative_to(REPO_ROOT).as_posix()
        return rel
    except ValueError:
        # Outside repo (e.g. temp dir): avoid leaking forbidden prefixes in metadata/logs.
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

    # Also discover any additional concept images dropped directly into concepts_dir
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
    print("Run generation (default 16 GB VRAM profile):")
    print(f"  python3 -B assets_pipeline/run_local_3d_gen.py --backend {chosen} --vram 16gb")
    print("Then normalize, decimate (3-tier LODs), bake COLOR_0 AO, and verify:")
    print("  bash tools/ingest_ai_glb.sh --reimport")


def print_execution_plan(
    preset: VramPreset,
    effective_texture: bool,
    tasks: list[ConceptTask],
    concepts_dir: Path,
    out_dir: Path,
    overwrite: bool,
    seed: int,
    dry_run: bool,
) -> None:
    mode_tag = "DRY-RUN EXECUTION PLAN" if dry_run else "LIVE LOCAL-GPU EXECUTION PLAN"
    print(f"=== {mode_tag} ===")
    print(f"Host profile      : {HOST_PROFILE_LABEL}")
    print(f"Backend           : {preset.backend} ({preset.model_repo})")
    print(f"VRAM tier         : {preset.vram_tier}")
    print(f"Memory flags      : precision={preset.precision}, cpu_offload={preset.cpu_offload}, "
          f"low_vram_mode={preset.low_vram_mode}, unload_between_stages={preset.unload_between_stages}")
    print(f"Generation flags  : steps={preset.inference_steps}, octree_res={preset.octree_resolution}, "
          f"texture={effective_texture}, texture_size={preset.texture_size}px, "
          f"attn={preset.attention_backend}, seed={seed}")
    print(f"Profile note      : {preset.extra_notes}")
    print(f"Concepts dir      : {safe_display_path(concepts_dir)}")
    print(f"Output dir        : {safe_display_path(out_dir)}")
    print(f"Overwrite         : {overwrite}")
    print("")
    print(f"Planned assets ({len(tasks)}):")
    for idx, t in enumerate(tasks, start=1):
        action = "OVERWRITE" if (t.out_glb_path.is_file() and overwrite) else (
            "SKIP (exists)" if t.out_glb_path.is_file() else "GENERATE"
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


def check_live_environment(backend: str) -> tuple[bool, list[str]]:
    """Verify CUDA PyTorch and the requested local 3D backend package are importable."""
    errors: list[str] = []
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

    mod_name = BACKEND_SETUP_GUIDE[backend]["module"]
    try:
        importlib.import_module(mod_name)
    except ImportError:
        errors.append(f"Backend package `{mod_name}` is not installed for `--backend {backend}`.")

    return len(errors) == 0, errors


def _resolve_torch_dtype(precision: str) -> Any:
    import torch

    if precision == "bf16" and torch.cuda.is_bf16_supported():
        return torch.bfloat16
    return torch.float16


def _export_mesh_to_glb(mesh_obj: Any, out_glb: Path) -> None:
    out_glb.parent.mkdir(parents=True, exist_ok=True)
    if hasattr(mesh_obj, "export"):
        mesh_obj.export(str(out_glb))
        return
    raise RuntimeError(f"Unsupported mesh export object type: {type(mesh_obj).__name__}")


def _run_hunyuan3d_single(
    task: ConceptTask,
    preset: VramPreset,
    enable_texture: bool,
    seed: int,
) -> dict[str, Any]:
    import torch
    from PIL import Image
    from hy3dgen.shapegen import Hunyuan3DDiTFlowMatchingPipeline

    dtype = _resolve_torch_dtype(preset.precision)
    image = Image.open(task.concept_path).convert("RGBA")

    # Optional clean foreground cutout when rembg is installed and image is opaque RGB
    try:
        from hy3dgen.rembg import BackgroundRemover

        rembg = BackgroundRemover()
        image = rembg(image)
    except Exception:
        pass

    generator = torch.Generator(device="cuda").manual_seed(seed)
    shape_kwargs: dict[str, Any] = {"torch_dtype": dtype}
    shape_pipe = Hunyuan3DDiTFlowMatchingPipeline.from_pretrained(preset.model_repo, **shape_kwargs)
    if preset.cpu_offload and hasattr(shape_pipe, "enable_model_cpu_offload"):
        shape_pipe.enable_model_cpu_offload()
    elif hasattr(shape_pipe, "to"):
        shape_pipe.to("cuda")

    call_kwargs: dict[str, Any] = {
        "image": image,
        "num_inference_steps": preset.inference_steps,
        "octree_resolution": preset.octree_resolution,
        "generator": generator,
    }
    mesh = shape_pipe(**call_kwargs)[0]

    if preset.unload_between_stages:
        del shape_pipe
        clear_cuda_memory()

    painted = False
    if enable_texture:
        from hy3dgen.texgen import Hunyuan3DPaintPipeline

        paint_pipe = Hunyuan3DPaintPipeline.from_pretrained(preset.model_repo)
        if preset.low_vram_mode and hasattr(paint_pipe, "enable_model_cpu_offload"):
            paint_pipe.enable_model_cpu_offload()
        mesh = paint_pipe(mesh, image=image)
        painted = True
        del paint_pipe
        clear_cuda_memory()

    _export_mesh_to_glb(mesh, task.out_glb_path)
    return {"textured": painted, "pipeline": preset.model_repo}


def _run_trellis_single(
    task: ConceptTask,
    preset: VramPreset,
    enable_texture: bool,
    seed: int,
) -> dict[str, Any]:
    from PIL import Image

    os.environ.setdefault("SPCONV_ALGO", "native")
    # Prefer flash-attn only when requested and importable; fall back cleanly to xformers or sdpa.
    attn = preset.attention_backend
    if attn == "flash-attn":
        try:
            importlib.import_module("flash_attn")
        except ImportError:
            attn = "xformers"
    if attn == "xformers":
        try:
            importlib.import_module("xformers")
        except ImportError:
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
    glb = postprocessing_utils.to_glb(
        outputs["gaussian"][0],
        outputs["mesh"][0],
        simplify=0.95,
        texture_size=preset.texture_size if enable_texture else 512,
    )
    _export_mesh_to_glb(glb, task.out_glb_path)
    del pipe, outputs, glb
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

    image = Image.open(task.concept_path).convert("RGB")
    pipe = Hi3DGenPipeline.from_pretrained(preset.model_repo)
    if preset.cpu_offload and hasattr(pipe, "enable_model_cpu_offload"):
        pipe.enable_model_cpu_offload()
    elif hasattr(pipe, "cuda"):
        pipe.cuda()

    mesh = pipe.run(
        image,
        seed=seed,
        sparse_structure_sampler_params={"steps": preset.inference_steps},
    )
    if preset.unload_between_stages:
        del pipe
        clear_cuda_memory()

    painted = False
    if enable_texture:
        try:
            from hy3dgen.texgen import Hunyuan3DPaintPipeline

            paint_pipe = Hunyuan3DPaintPipeline.from_pretrained("tencent/Hunyuan3D-2.1")
            mesh = paint_pipe(mesh, image=image.convert("RGBA"))
            painted = True
            del paint_pipe
            clear_cuda_memory()
        except ImportError:
            print(
                f"  [WARN] {task.asset_id}: optional hy3dgen paint pass not installed; "
                "exporting geometry-first Hi3DGen mesh without baked albedo texture."
            )

    _export_mesh_to_glb(mesh, task.out_glb_path)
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
        help="Disable texture painting pass (geometry-only output).",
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

    # Validate every requested concept image exists and is non-empty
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
        overwrite=bool(args.overwrite),
        seed=int(args.seed),
        dry_run=bool(args.dry_run),
    )

    if args.dry_run:
        print("")
        print(f"DRY-RUN OK: validated {len(selected_tasks)} concept image(s); zero GPU packages required.")
        return 0

    ok_env, env_errors = check_live_environment(args.backend)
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
