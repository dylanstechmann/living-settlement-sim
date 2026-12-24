#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
PROJECT_DIR="${REPO_ROOT}/project"
WEB_SRC_DIR="${REPO_ROOT}/web"
DIST_ROOT="${REPO_ROOT}/dist"

TARGET="web"
CACHE_BASE="${GODOT_CACHE_DIR:-${XDG_CACHE_HOME:-${HOME}/.cache}/godot}"
SKIP_IMPORT=0

usage() {
  cat <<'EOF'
Usage: tools/export_all.sh [--target web|linux|windows|macos|desktop|all] [--out-dir DIR] [--cache-dir DIR] [--skip-import]

Exports Living Settlement Sim builds using the pinned Godot 4.7.2-stable binary
and export presets in project/export_presets.cfg.

Targets:
  web       Export dual WebAssembly bundles: Web_ST (dist/web/st/) + Web_MT (dist/web/mt/),
            install & bundle pinned @mujoco/mujoco 4.1.0 WASM (dist/web/vendor/mujoco/) +
            web/mujoco-worker.js + web/llm-worker.js + web/anthro/anthro01_physics.xml,
            copy web/index.html + web/coi-serviceworker.js, and write .nojekyll & build-manifest.json.
  linux     Export Linux x86_64 native build to dist/linux/.
  windows   Export Windows x86_64 native build to dist/windows/.
  macos     Export macOS universal build archive to dist/macos/.
  desktop   Export linux + windows + macos builds.
  all       Export web + linux + windows + macos builds.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target)
      if [[ $# -lt 2 ]]; then
        echo "ERROR: --target requires an argument" >&2
        exit 2
      fi
      TARGET="$2"
      shift 2
      ;;
    --out-dir)
      if [[ $# -lt 2 ]]; then
        echo "ERROR: --out-dir requires a directory argument" >&2
        exit 2
      fi
      DIST_ROOT="$2"
      shift 2
      ;;
    --cache-dir)
      if [[ $# -lt 2 ]]; then
        echo "ERROR: --cache-dir requires a directory argument" >&2
        exit 2
      fi
      CACHE_BASE="$2"
      shift 2
      ;;
    --skip-import)
      SKIP_IMPORT=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

case "${TARGET}" in
  web|linux|windows|macos|desktop|all) ;;
  *)
    echo "ERROR: Invalid --target '${TARGET}' (expected web|linux|windows|macos|desktop|all)" >&2
    exit 2
    ;;
esac

DIST_ROOT="$(python3 -B -c 'import os, sys; print(os.path.abspath(sys.argv[1]))' "${DIST_ROOT}")"
CACHE_BASE="$(python3 -B -c 'import os, sys; print(os.path.abspath(sys.argv[1]))' "${CACHE_BASE}")"

echo "[export_all] Checking synced portfolio data (pinned-offline)..."
python3 -B "${SCRIPT_DIR}/sync_portfolio_data.py" --check --offline
echo "[export_all] Checking vendored Anthro-01 humanoid model artifacts (pinned-offline)..."
python3 -B "${SCRIPT_DIR}/sync_humanoid_model.py" --check --offline
echo "[export_all] Checking pinned companion lab extracts (pinned-offline)..."
python3 -B "${SCRIPT_DIR}/sync_companion_labs.py" --check --offline
echo "[export_all] Checking vendored Anthro-01 showcase motion clips (pinned-offline)..."
python3 -B "${SCRIPT_DIR}/sync_anthro_showcase.py" --check --offline

echo "[export_all] Verifying pinned Godot 4.7.2-stable binary and export templates..."
GODOT_BIN="${GODOT_BIN:-$("${SCRIPT_DIR}/install_godot.sh" --check --cache-dir "${CACHE_BASE}")}"
if [[ ! -x "${GODOT_BIN}" ]]; then
  echo "ERROR: Godot binary not executable at ${GODOT_BIN}" >&2
  exit 1
fi

if [[ "${SKIP_IMPORT}" -eq 0 ]]; then
  echo "[export_all] Importing Godot project resources headlessly..."
  "${GODOT_BIN}" --headless --path "${PROJECT_DIR}" --import --quit
fi

export_web() {
  local web_dir="${DIST_ROOT}/web"
  local st_dir="${web_dir}/st"
  local mt_dir="${web_dir}/mt"
  local mj_vendor_dir="${web_dir}/vendor/mujoco"
  local anthro_dir="${web_dir}/anthro"

  echo "[export_all] Verifying self-hosted @mujoco/mujoco 4.1.0 WASM runtime..."
  bash "${SCRIPT_DIR}/install_mujoco_wasm.sh" >/dev/null

  rm -rf "${web_dir}"
  mkdir -p "${st_dir}" "${mt_dir}" "${mj_vendor_dir}" "${anthro_dir}"

  echo "[export_all] Exporting Web_ST (single-threaded WASM-SIMD) -> ${st_dir}/index.html..."
  "${GODOT_BIN}" --headless --path "${PROJECT_DIR}" --export-release "Web_ST" "${st_dir}/index.html"

  echo "[export_all] Exporting Web_MT (multi-threaded WASM) -> ${mt_dir}/index.html..."
  "${GODOT_BIN}" --headless --path "${PROJECT_DIR}" --export-release "Web_MT" "${mt_dir}/index.html"

  cp "${WEB_SRC_DIR}/index.html" "${web_dir}/index.html"
  cp "${WEB_SRC_DIR}/coi-serviceworker.js" "${web_dir}/coi-serviceworker.js"
  cp "${WEB_SRC_DIR}/mujoco-worker.js" "${web_dir}/mujoco-worker.js"
  cp "${WEB_SRC_DIR}/llm-worker.js" "${web_dir}/llm-worker.js"
  cp "${WEB_SRC_DIR}/anthro/anthro01_physics.xml" "${anthro_dir}/anthro01_physics.xml"
  cp "${WEB_SRC_DIR}/vendor/mujoco/mujoco.js" "${mj_vendor_dir}/mujoco.js"
  cp "${WEB_SRC_DIR}/vendor/mujoco/mujoco.wasm" "${mj_vendor_dir}/mujoco.wasm"
  if [[ -f "${WEB_SRC_DIR}/vendor/mujoco/LICENSE" ]]; then
    cp "${WEB_SRC_DIR}/vendor/mujoco/LICENSE" "${mj_vendor_dir}/LICENSE"
  fi
  : > "${web_dir}/.nojekyll"

  for required in \
    "index.html" \
    "coi-serviceworker.js" \
    "mujoco-worker.js" \
    "llm-worker.js" \
    "anthro/anthro01_physics.xml" \
    "vendor/mujoco/mujoco.js" \
    "vendor/mujoco/mujoco.wasm" \
    "st/index.html" \
    "st/index.js" \
    "st/index.wasm" \
    "st/index.pck" \
    "mt/index.html" \
    "mt/index.js" \
    "mt/index.wasm" \
    "mt/index.pck"
  do
    if [[ ! -s "${web_dir}/${required}" ]]; then
      echo "ERROR: Missing or empty web build artifact: ${web_dir}/${required}" >&2
      exit 1
    fi
  done

  if find "${st_dir}" -maxdepth 1 -name '*.worker.js' | grep -q .; then
    echo "ERROR: Unexpected .worker.js file in Web_ST export (thread_support must remain false)" >&2
    exit 1
  fi

  local sim_sha=""
  if command -v git >/dev/null 2>&1; then
    sim_sha="$(git -C "${REPO_ROOT}" rev-parse --verify HEAD 2>/dev/null || true)"
  fi

  python3 -B - "${web_dir}" "${sim_sha}" <<'PY'
import json, os, re, sys
web_dir = sys.argv[1]
raw_sha = (sys.argv[2] if len(sys.argv) > 2 else "").strip().lower()
sim_sha = raw_sha if re.fullmatch(r"[0-9a-f]{40}", raw_sha) and raw_sha != ("0" * 40) else ""

manifest = {}
for mode in ("st", "mt"):
    sizes = {}
    for suffix in ("index.wasm", "index.pck"):
        rel = f"./{mode}/{suffix}"
        full = os.path.join(web_dir, mode, suffix)
        sizes[rel] = os.path.getsize(full)
    manifest[mode] = {"fileSizes": sizes}
manifest["simSha"] = sim_sha
with open(os.path.join(web_dir, "build-manifest.json"), "w", encoding="utf-8") as f:
    json.dump(manifest, f, indent=2, sort_keys=True)
    f.write("\n")

index_path = os.path.join(web_dir, "index.html")
with open(index_path, "r", encoding="utf-8") as f:
    html = f.read()
build_meta_script = f'<script id="living-settlement-build-meta">window.__LIVING_SETTLEMENT_BUILD__ = {json.dumps({"simSha": sim_sha})};</script>'
if "living-settlement-build-meta" in html:
    html = re.sub(
        r'<script id="living-settlement-build-meta">.*?</script>',
        build_meta_script,
        html,
        count=1,
        flags=re.DOTALL,
    )
elif "</head>" in html:
    html = html.replace("</head>", f"  {build_meta_script}\n</head>", 1)
else:
    html = build_meta_script + "\n" + html
with open(index_path, "w", encoding="utf-8") as f:
    f.write(html)
PY

  echo "[export_all] OK: Dual WebAssembly bundle ready at ${web_dir}"
  ls -lh "${web_dir}" "${st_dir}" "${mt_dir}" "${mj_vendor_dir}" "${anthro_dir}"
}

export_linux() {
  local out_dir="${DIST_ROOT}/linux"
  rm -rf "${out_dir}"
  mkdir -p "${out_dir}"
  local bin_out="${out_dir}/living-settlement-sim.x86_64"
  echo "[export_all] Exporting Linux x86_64 -> ${bin_out}..."
  "${GODOT_BIN}" --headless --path "${PROJECT_DIR}" --export-release "Linux" "${bin_out}"
  chmod +x "${bin_out}"
  for required in "living-settlement-sim.x86_64" "living-settlement-sim.pck"; do
    if [[ ! -s "${out_dir}/${required}" ]]; then
      echo "ERROR: Missing or empty Linux artifact: ${out_dir}/${required}" >&2
      exit 1
    fi
  done
  echo "[export_all] OK: Linux build ready at ${out_dir}"
  ls -lh "${out_dir}"
}

export_windows() {
  local out_dir="${DIST_ROOT}/windows"
  rm -rf "${out_dir}"
  mkdir -p "${out_dir}"
  local exe_out="${out_dir}/living-settlement-sim.exe"
  echo "[export_all] Exporting Windows x86_64 -> ${exe_out}..."
  "${GODOT_BIN}" --headless --path "${PROJECT_DIR}" --export-release "Windows" "${exe_out}"
  for required in "living-settlement-sim.exe" "living-settlement-sim.pck"; do
    if [[ ! -s "${out_dir}/${required}" ]]; then
      echo "ERROR: Missing or empty Windows artifact: ${out_dir}/${required}" >&2
      exit 1
    fi
  done
  echo "[export_all] OK: Windows build ready at ${out_dir}"
  ls -lh "${out_dir}"
}

export_macos() {
  local out_dir="${DIST_ROOT}/macos"
  rm -rf "${out_dir}"
  mkdir -p "${out_dir}"
  local zip_out="${out_dir}/living-settlement-sim.zip"
  echo "[export_all] Exporting macOS universal -> ${zip_out}..."
  "${GODOT_BIN}" --headless --path "${PROJECT_DIR}" --export-release "macOS" "${zip_out}"
  if [[ ! -s "${zip_out}" ]]; then
    echo "ERROR: Missing or empty macOS artifact: ${zip_out}" >&2
    exit 1
  fi
  echo "[export_all] OK: macOS build ready at ${out_dir}"
  ls -lh "${out_dir}"
}

case "${TARGET}" in
  web)
    export_web
    ;;
  linux)
    export_linux
    ;;
  windows)
    export_windows
    ;;
  macos)
    export_macos
    ;;
  desktop)
    export_linux
    export_windows
    export_macos
    ;;
  all)
    export_web
    export_linux
    export_windows
    export_macos
    ;;
esac
