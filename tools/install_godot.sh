#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOCK_FILE="${REPO_ROOT}/project/tools.lock.json"

MODE="install"
CACHE_BASE="${GODOT_CACHE_DIR:-${XDG_CACHE_HOME:-${HOME}/.cache}/godot}"

usage() {
  cat <<'EOF'
Usage: tools/install_godot.sh [--check | --dry-run | --print-bin] [--cache-dir DIR]

Downloads and SHA-256 verifies the pinned Godot 4.7.2-stable Linux x86_64
binary and required Web (ST + MT) + Desktop (Linux/Windows/macOS) export
templates declared in project/tools.lock.json.

Options:
  --check           Verify cached Godot binary and all locked templates exist; exit non-zero if missing.
  --dry-run         Print pinned URLs, SHA-256 digests, and target paths without downloading.
  --print-bin       Print the resolved Godot binary path (after ensuring cache metadata) and exit.
  --cache-dir DIR   Base cache directory (default: ${GODOT_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/godot}).
  -h, --help        Show this help message.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --check)
      MODE="check"
      shift
      ;;
    --dry-run)
      MODE="dry-run"
      shift
      ;;
    --print-bin)
      MODE="print-bin"
      shift
      ;;
    --cache-dir)
      if [[ $# -lt 2 ]]; then
        echo "ERROR: --cache-dir requires a directory argument" >&2
        exit 2
      fi
      CACHE_BASE="$2"
      shift 2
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

CACHE_BASE="$(python3 -B -c 'import os, sys; print(os.path.abspath(sys.argv[1]))' "${CACHE_BASE}")"

if [[ ! -f "${LOCK_FILE}" ]]; then
  echo "ERROR: Missing lockfile: ${LOCK_FILE}" >&2
  exit 2
fi

mapfile -t LOCK_META < <(python3 -B - "${LOCK_FILE}" <<'PY'
import json, sys
lock = json.load(open(sys.argv[1], encoding="utf-8"))
linux = lock["artifacts"]["linux_x86_64"]
tpl = lock["artifacts"]["export_templates"]
print(lock["release_tag"])
print(lock["template_dir_name"])
print(linux["filename"])
print(linux["binary_name"])
print(linux["url"])
print(linux["sha256"])
print(tpl["filename"])
print(tpl["url"])
print(tpl["sha256"])
print(",".join(tpl["extract_entries"]))
PY
)

RELEASE_TAG="${LOCK_META[0]}"
TEMPLATE_DIR_NAME="${LOCK_META[1]}"
LINUX_ZIP="${LOCK_META[2]}"
LINUX_BIN="${LOCK_META[3]}"
LINUX_URL="${LOCK_META[4]}"
LINUX_SHA="${LOCK_META[5]}"
TPL_TPZ="${LOCK_META[6]}"
TPL_URL="${LOCK_META[7]}"
TPL_SHA="${LOCK_META[8]}"
EXTRACT_ENTRIES_CSV="${LOCK_META[9]}"

VERSION_DIR="${CACHE_BASE}/${RELEASE_TAG}"
BIN_PATH="${VERSION_DIR}/${LINUX_BIN}"
TEMPLATES_CACHE_DIR="${VERSION_DIR}/templates"
XDG_DATA_BASE="${XDG_DATA_HOME:-${HOME}/.local/share}"
EXPORT_TEMPLATES_PARENT="${XDG_DATA_BASE}/godot/export_templates"
EXPORT_TEMPLATES_LINK="${EXPORT_TEMPLATES_PARENT}/${TEMPLATE_DIR_NAME}"

check_ready() {
  [[ -x "${BIN_PATH}" ]] || return 1
  IFS=',' read -r -a entries <<< "${EXTRACT_ENTRIES_CSV}"
  for entry in "${entries[@]}"; do
    local base_entry
    base_entry="${entry#templates/}"
    [[ -f "${TEMPLATES_CACHE_DIR}/${base_entry}" ]] || return 1
    [[ -f "${EXPORT_TEMPLATES_LINK}/${base_entry}" ]] || return 1
  done
  return 0
}

verify_sha256() {
  local file_path="$1"
  local expected="$2"
  local actual
  actual="$(sha256sum "${file_path}" | awk '{print $1}')"
  if [[ "${actual}" != "${expected}" ]]; then
    echo "ERROR: SHA-256 mismatch for ${file_path}: got ${actual}, expected ${expected}" >&2
    rm -f "${file_path}"
    return 1
  fi
}

if [[ "${MODE}" == "print-bin" ]]; then
  echo "${BIN_PATH}"
  exit 0
fi

if [[ "${MODE}" == "dry-run" ]]; then
  cat <<EOF
[dry-run] Godot release: ${RELEASE_TAG}
[dry-run] Cache dir:     ${VERSION_DIR}
[dry-run] Binary target: ${BIN_PATH}
[dry-run] Templates dir: ${TEMPLATES_CACHE_DIR}
[dry-run] Symlink path:  ${EXPORT_TEMPLATES_LINK} -> ${TEMPLATES_CACHE_DIR}
[dry-run] Linux zip URL: ${LINUX_URL}
[dry-run] Linux sha256:  ${LINUX_SHA}
[dry-run] Templates URL: ${TPL_URL}
[dry-run] Templates sha: ${TPL_SHA}
[dry-run] Extract only:  ${EXTRACT_ENTRIES_CSV}
EOF
  exit 0
fi

if [[ "${MODE}" == "check" ]]; then
  if check_ready; then
    echo "${BIN_PATH}"
    exit 0
  fi
  echo "MISSING: Godot ${RELEASE_TAG} or locked export templates not found under ${VERSION_DIR} / ${EXPORT_TEMPLATES_LINK}" >&2
  exit 1
fi

mkdir -p "${VERSION_DIR}" "${TEMPLATES_CACHE_DIR}" "${EXPORT_TEMPLATES_PARENT}"

if [[ ! -x "${BIN_PATH}" ]]; then
  LINUX_ARCHIVE="${VERSION_DIR}/${LINUX_ZIP}"
  echo "Downloading ${LINUX_URL}..." >&2
  curl -fsSL --retry 3 --output "${LINUX_ARCHIVE}" "${LINUX_URL}"
  verify_sha256 "${LINUX_ARCHIVE}" "${LINUX_SHA}"
  python3 -B - "${LINUX_ARCHIVE}" "${VERSION_DIR}" "${LINUX_BIN}" <<'PY'
import os, sys, zipfile
archive_path, out_dir, bin_name = sys.argv[1], sys.argv[2], sys.argv[3]
with zipfile.ZipFile(archive_path) as zf:
    zf.extract(bin_name, out_dir)
target = os.path.join(out_dir, bin_name)
os.chmod(target, 0o755)
PY
  rm -f "${LINUX_ARCHIVE}"
fi

NEED_TEMPLATES=0
IFS=',' read -r -a entries <<< "${EXTRACT_ENTRIES_CSV}"
for entry in "${entries[@]}"; do
  base_entry="${entry#templates/}"
  if [[ ! -f "${TEMPLATES_CACHE_DIR}/${base_entry}" ]]; then
    NEED_TEMPLATES=1
    break
  fi
done

if [[ "${NEED_TEMPLATES}" -eq 1 ]]; then
  TPL_ARCHIVE="${VERSION_DIR}/${TPL_TPZ}"
  echo "Downloading ${TPL_URL}..." >&2
  curl -fsSL --retry 3 --output "${TPL_ARCHIVE}" "${TPL_URL}"
  verify_sha256 "${TPL_ARCHIVE}" "${TPL_SHA}"
  python3 -B - "${TPL_ARCHIVE}" "${VERSION_DIR}" "${EXTRACT_ENTRIES_CSV}" <<'PY'
import os, sys, zipfile
archive_path, out_dir, entries_csv = sys.argv[1], sys.argv[2], sys.argv[3]
entries = entries_csv.split(",")
with zipfile.ZipFile(archive_path) as zf:
    for entry in entries:
        zf.extract(entry, out_dir)
        print(f"Extracted {entry}", file=sys.stderr)
PY
  # Prune the large raw .tpz archive after extracting the required templates.
  rm -f "${TPL_ARCHIVE}"
fi

if [[ -d "${EXPORT_TEMPLATES_LINK}" && ! -L "${EXPORT_TEMPLATES_LINK}" ]]; then
  rm -rf "${EXPORT_TEMPLATES_LINK}"
fi
ln -sfnT "${TEMPLATES_CACHE_DIR}" "${EXPORT_TEMPLATES_LINK}"

if ! check_ready; then
  echo "ERROR: Godot installation incomplete after setup" >&2
  exit 1
fi

echo "${BIN_PATH}"
