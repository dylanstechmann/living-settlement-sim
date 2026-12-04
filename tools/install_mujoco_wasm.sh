#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOCK_FILE="${REPO_ROOT}/project/tools.lock.json"

MODE="install"
CACHE_DIR="${MUJOCO_WASM_CACHE_DIR:-${XDG_CACHE_HOME:-${HOME}/.cache}/living-settlement-sim/mujoco-wasm}"
OUT_DIR="${REPO_ROOT}/web/vendor/mujoco"

usage() {
  cat <<'EOF'
Usage: tools/install_mujoco_wasm.sh [--check | --dry-run] [--cache-dir DIR] [--out-dir DIR]

Downloads, SHA-256 verifies, and extracts the pinned Apache-2.0 @mujoco/mujoco
WebAssembly runtime declared in project/tools.lock.json into web/vendor/mujoco/.

Options:
  --check           Verify extracted mujoco.js and mujoco.wasm exist and match the locked SHA-256.
  --dry-run         Print pinned package metadata, URL, SHA-256 digest, and target paths without downloading.
  --cache-dir DIR   Tarball cache directory (default: ${MUJOCO_WASM_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/living-settlement-sim/mujoco-wasm}).
  --out-dir DIR     Extraction target directory (default: <repo>/web/vendor/mujoco).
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
    --cache-dir)
      if [[ $# -lt 2 ]]; then
        echo "ERROR: --cache-dir requires a directory argument" >&2
        exit 2
      fi
      CACHE_DIR="$2"
      shift 2
      ;;
    --out-dir)
      if [[ $# -lt 2 ]]; then
        echo "ERROR: --out-dir requires a directory argument" >&2
        exit 2
      fi
      OUT_DIR="$2"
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

CACHE_DIR="$(python3 -B -c 'import os, sys; print(os.path.abspath(sys.argv[1]))' "${CACHE_DIR}")"
OUT_DIR="$(python3 -B -c 'import os, sys; print(os.path.abspath(sys.argv[1]))' "${OUT_DIR}")"

if [[ ! -f "${LOCK_FILE}" ]]; then
  echo "ERROR: Missing lockfile: ${LOCK_FILE}" >&2
  exit 2
fi

mapfile -t LOCK_META < <(python3 -B - "${LOCK_FILE}" <<'PY'
import json, sys
lock = json.load(open(sys.argv[1], encoding="utf-8"))
mj = lock["artifacts"]["mujoco_wasm"]
print(mj["package"])
print(mj["version"])
print(mj["license"])
print(mj["url"])
print(mj["sha256"])
PY
)

PKG_NAME="${LOCK_META[0]}"
PKG_VERSION="${LOCK_META[1]}"
PKG_LICENSE="${LOCK_META[2]}"
PKG_URL="${LOCK_META[3]}"
PKG_SHA="${LOCK_META[4]}"

TARBALL_PATH="${CACHE_DIR}/mujoco-${PKG_VERSION}.tgz"
STAMP_FILE="${OUT_DIR}/.tarball_sha256"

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

check_extracted() {
  [[ -s "${OUT_DIR}/mujoco.js" ]] || return 1
  [[ -s "${OUT_DIR}/mujoco.wasm" ]] || return 1
  [[ -f "${STAMP_FILE}" ]] || return 1
  local recorded
  recorded="$(tr -d '[:space:]' < "${STAMP_FILE}")"
  [[ "${recorded}" == "${PKG_SHA}" ]] || return 1
  return 0
}

if [[ "${MODE}" == "dry-run" ]]; then
  cat <<EOF
[dry-run] Package:    ${PKG_NAME}@${PKG_VERSION} (${PKG_LICENSE})
[dry-run] URL:        ${PKG_URL}
[dry-run] SHA-256:    ${PKG_SHA}
[dry-run] Cache file: ${TARBALL_PATH}
[dry-run] Output dir: ${OUT_DIR}
EOF
  exit 0
fi

if [[ "${MODE}" == "check" ]]; then
  if check_extracted; then
    echo "${OUT_DIR}"
    exit 0
  fi
  echo "MISSING: ${PKG_NAME}@${PKG_VERSION} WASM assets not ready under ${OUT_DIR}" >&2
  exit 1
fi

mkdir -p "${CACHE_DIR}" "${OUT_DIR}"

TMP_TARBALL=""
cleanup() {
  if [[ -n "${TMP_TARBALL:-}" ]]; then
    rm -f "${TMP_TARBALL}"
  fi
}
trap cleanup EXIT

if [[ -f "${TARBALL_PATH}" ]]; then
  verify_sha256 "${TARBALL_PATH}" "${PKG_SHA}"
else
  echo "Downloading ${PKG_URL}..." >&2
  TMP_TARBALL="${TARBALL_PATH}.tmp.$$"
  curl -fsSL --retry 3 --output "${TMP_TARBALL}" "${PKG_URL}"
  if ! verify_sha256 "${TMP_TARBALL}" "${PKG_SHA}"; then
    exit 1
  fi
  mv "${TMP_TARBALL}" "${TARBALL_PATH}"
  TMP_TARBALL=""
fi

if check_extracted; then
  echo "${OUT_DIR}"
  exit 0
fi

python3 -B - "${TARBALL_PATH}" "${OUT_DIR}" "${PKG_SHA}" <<'PY'
import os
import shutil
import sys
import tarfile

tarball_path, out_dir, expected_sha = sys.argv[1], sys.argv[2], sys.argv[3]
required = {
    "package/mujoco.js": "mujoco.js",
    "package/mujoco.wasm": "mujoco.wasm",
}
optional = {
    "package/LICENSE": "LICENSE",
}

os.makedirs(out_dir, exist_ok=True)
extracted = set()
with tarfile.open(tarball_path, "r:gz") as tf:
    members = {m.name: m for m in tf.getmembers() if m.isfile()}
    for src, dst_name in {**required, **optional}.items():
        member = members.get(src)
        if member is None:
            if src in required:
                raise RuntimeError(f"Required member {src!r} missing from {tarball_path}")
            continue
        dst_path = os.path.join(out_dir, dst_name)
        tmp_path = dst_path + ".tmp"
        with tf.extractfile(member) as src_f, open(tmp_path, "wb") as dst_f:
            shutil.copyfileobj(src_f, dst_f)
        os.chmod(tmp_path, 0o644)
        os.replace(tmp_path, dst_path)
        extracted.add(dst_name)

stamp_path = os.path.join(out_dir, ".tarball_sha256")
with open(stamp_path, "w", encoding="utf-8") as sf:
    sf.write(expected_sha + "\n")
print(f"Extracted {sorted(extracted)} into {out_dir}", file=sys.stderr)
PY

if ! check_extracted; then
  echo "ERROR: ${PKG_NAME}@${PKG_VERSION} extraction verification failed under ${OUT_DIR}" >&2
  exit 1
fi

echo "${OUT_DIR}"
