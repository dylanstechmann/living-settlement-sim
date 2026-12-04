#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BLENDER_BIN="${BLENDER_BIN:-$(command -v blender || echo /usr/bin/blender)}"
GODOT_BIN="${GODOT_BIN:-$(command -v godot || true)}"

REIMPORT=0
DRY_RUN=0
PASS_ARGS=()

for arg in "$@"; do
  case "${arg}" in
    --reimport)
      REIMPORT=1
      ;;
    --dry-run)
      DRY_RUN=1
      PASS_ARGS+=("${arg}")
      ;;
    *)
      PASS_ARGS+=("${arg}")
      ;;
  esac
done

if [[ ! -x "${BLENDER_BIN}" ]]; then
  echo "ERROR: Blender binary not found or not executable: ${BLENDER_BIN}" >&2
  exit 1
fi

echo "==> Ingesting raw AI .glb assets via ${BLENDER_BIN}..."
# Prefer system /usr/bin on PATH so system Blender finds its matching system Python/numpy
PATH="/usr/bin:/bin:${PATH}" "${BLENDER_BIN}" \
  --background \
  --factory-startup \
  --python-exit-code 1 \
  --python "${REPO_ROOT}/assets_pipeline/ingest_ai_glb.py" \
  -- ${PASS_ARGS[@]+"${PASS_ARGS[@]}"}

if [[ "${REIMPORT}" -eq 1 && "${DRY_RUN}" -eq 0 ]]; then
  if [[ -n "${GODOT_BIN}" && -x "${GODOT_BIN}" ]]; then
    echo "==> Refreshing Godot 4 import cache via ${GODOT_BIN} --headless --import --quit..."
    "${GODOT_BIN}" --headless --path "${REPO_ROOT}/project" --import --quit
  else
    echo "WARNING: --reimport requested but GODOT_BIN / godot not found on PATH; skipping Godot import." >&2
  fi
elif [[ "${DRY_RUN}" -eq 0 ]]; then
  echo "==> Reminder: run Godot import to refresh .glb.import caches when updating project/assets/tier1/:"
  echo "    godot --headless --path ./project --import --quit"
  echo "    (or pass --reimport to tools/ingest_ai_glb.sh)"
fi

echo "==> AI .glb drop-in ingest complete."
