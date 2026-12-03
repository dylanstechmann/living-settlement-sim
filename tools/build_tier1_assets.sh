#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BLENDER_BIN="${BLENDER_BIN:-$(command -v blender || echo /usr/bin/blender)}"

if [[ ! -x "${BLENDER_BIN}" ]]; then
  echo "ERROR: Blender binary not found or not executable: ${BLENDER_BIN}" >&2
  exit 1
fi

echo "==> Building 20 Tier-1 PBR .glb assets via ${BLENDER_BIN}..."
# Prefer system /usr/bin on PATH so system Blender finds its matching system Python/numpy
PATH="/usr/bin:/bin:${PATH}" "${BLENDER_BIN}" \
  --background \
  --factory-startup \
  --python-exit-code 1 \
  --python "${REPO_ROOT}/assets_pipeline/build_assets.py" \
  -- "$@"

if [[ -d "${REPO_ROOT}/../portfolio-settlement-007-2026-12-02" ]]; then
  echo "==> Re-syncing catalog.json & assets-manifest.json from tier1-build-report.json..."
  python3 -B "${REPO_ROOT}/tools/sync_portfolio_data.py" emit
else
  echo "==> Skipping portfolio bundle emit (sibling bundle absent); validating manifest..."
fi

python3 -B "${REPO_ROOT}/tools/sync_portfolio_data.py" --check
echo "==> Tier-1 PBR .glb pipeline complete."
