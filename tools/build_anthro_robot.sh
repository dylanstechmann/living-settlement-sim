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
SHOW_HELP=0
PASS_ARGS=()

for arg in "$@"; do
  case "${arg}" in
    --reimport)
      REIMPORT=1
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
  echo "==> Building Anthro-01 endoskeleton .glb via ${BLENDER_RESOLVED}..."
fi

# Prefer system /usr/bin on PATH so system Blender finds its matching system Python/numpy
PATH="/usr/bin:/bin:${PATH}" "${BLENDER_RESOLVED}" \
  --background \
  --factory-startup \
  --python-exit-code 1 \
  --python "${REPO_ROOT}/assets_pipeline/build_anthro_robot.py" \
  -- ${PASS_ARGS[@]+"${PASS_ARGS[@]}"}

if [[ "${SHOW_HELP}" -eq 1 ]]; then
  exit 0
fi

if [[ "${REIMPORT}" -eq 1 ]]; then
  if [[ -n "${GODOT_RESOLVED}" ]]; then
    echo "==> Importing Anthro-01 endoskeleton GLB into Godot 4 via ${GODOT_RESOLVED}..."
    "${GODOT_RESOLVED}" --headless --path "${REPO_ROOT}/project" --import --quit

    IMPORT_FILE="${REPO_ROOT}/project/assets/anthro/anthro01_endoskeleton.glb.import"
    if [[ ! -f "${IMPORT_FILE}" ]]; then
      echo "ERROR: Expected Godot import file was not generated: ${IMPORT_FILE}" >&2
      exit 1
    fi

    # Enforce gltf/embedded_image_handling=2 cleanly and re-import if updated
    CHANGED="$(python3 -B - "${IMPORT_FILE}" <<'PY'
import sys
from pathlib import Path

p = Path(sys.argv[1])
text = p.read_text(encoding="utf-8")
lines = text.splitlines(keepends=True)
found = False
changed = False
out = []
for line in lines:
    if line.startswith("gltf/embedded_image_handling="):
        found = True
        desired = "gltf/embedded_image_handling=2\n"
        if line != desired:
            out.append(desired)
            changed = True
        else:
            out.append(line)
    else:
        out.append(line)
if not found:
    if out and not out[-1].endswith("\n"):
        out[-1] += "\n"
    out.append("gltf/embedded_image_handling=2\n")
    changed = True
if changed:
    p.write_text("".join(out), encoding="utf-8")
print("1" if changed else "0")
PY
)"
    if [[ "${CHANGED}" == "1" ]]; then
      echo "==> Updated gltf/embedded_image_handling=2; re-running Godot headless import..."
      "${GODOT_RESOLVED}" --headless --path "${REPO_ROOT}/project" --import --quit
    fi
  else
    echo "WARNING: --reimport requested but GODOT_BIN / godot not found on PATH; skipping Godot import." >&2
  fi
else
  echo "==> Reminder: run Godot import to generate/refresh .glb.import cache:"
  echo "    godot --headless --path ./project --import --quit"
  echo "    (or pass --reimport to tools/build_anthro_robot.sh)"
fi

echo "==> Verifying vendored Anthro-01 artifacts & untouched Tier-1 portfolio manifest..."
python3 -B "${REPO_ROOT}/tools/sync_humanoid_model.py" --check
python3 -B "${REPO_ROOT}/tools/sync_portfolio_data.py" --check
echo "==> Anthro-01 endoskeleton GLB pipeline complete."
