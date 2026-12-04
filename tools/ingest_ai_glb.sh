#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

resolve_exec() {
  local candidate="$1"
  if [[ -z "${candidate}" ]]; then
    return 1
  fi
  if [[ -x "${candidate}" && ! -d "${candidate}" ]]; then
    printf '%s\n' "${candidate}"
    return 0
  fi
  local found
  if found="$(command -v "${candidate}" 2>/dev/null)" && [[ -x "${found}" && ! -d "${found}" ]]; then
    printf '%s\n' "${found}"
    return 0
  fi
  return 1
}

BLENDER_REQ="${BLENDER_BIN:-blender}"
BLENDER_RESOLVED="$(resolve_exec "${BLENDER_REQ}" || resolve_exec /usr/bin/blender || true)"
GODOT_REQ="${GODOT_BIN:-godot}"
GODOT_RESOLVED="$(resolve_exec "${GODOT_REQ}" || true)"

REIMPORT=0
DRY_RUN=0
SHOW_HELP=0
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
    -h|--help)
      SHOW_HELP=1
      PASS_ARGS+=("${arg}")
      ;;
    *)
      PASS_ARGS+=("${arg}")
      ;;
  esac
done

if [[ -z "${BLENDER_RESOLVED}" ]]; then
  echo "ERROR: Blender binary not found or not executable: ${BLENDER_REQ}" >&2
  exit 1
fi

if [[ "${SHOW_HELP}" -eq 0 ]]; then
  echo "==> Ingesting raw AI .glb assets via ${BLENDER_RESOLVED}..."
fi

# Prefer system /usr/bin on PATH so system Blender finds its matching system Python/numpy
PATH="/usr/bin:/bin:${PATH}" "${BLENDER_RESOLVED}" \
  --background \
  --factory-startup \
  --python-exit-code 1 \
  --python "${REPO_ROOT}/assets_pipeline/ingest_ai_glb.py" \
  -- ${PASS_ARGS[@]+"${PASS_ARGS[@]}"}

if [[ "${SHOW_HELP}" -eq 1 ]]; then
  exit 0
fi

if [[ "${REIMPORT}" -eq 1 && "${DRY_RUN}" -eq 0 ]]; then
  if [[ -n "${GODOT_RESOLVED}" ]]; then
    echo "==> Refreshing Godot 4 import cache via ${GODOT_RESOLVED} --headless --import --quit..."
    "${GODOT_RESOLVED}" --headless --path "${REPO_ROOT}/project" --import --quit
  else
    echo "WARNING: --reimport requested but GODOT_BIN / godot not found on PATH; skipping Godot import." >&2
  fi
elif [[ "${DRY_RUN}" -eq 0 ]]; then
  echo "==> Reminder: run Godot import to refresh .glb.import caches when updating project/assets/tier1/:"
  echo "    godot --headless --path ./project --import --quit"
  echo "    (or pass --reimport to tools/ingest_ai_glb.sh)"
fi

echo "==> AI .glb drop-in ingest complete."
