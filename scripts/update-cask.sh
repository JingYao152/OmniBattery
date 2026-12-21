#!/usr/bin/env bash
# Deterministic Homebrew Cask updater & offline self-test for OmniBattery.
# Reusable locally and from JingYao152/homebrew-tap release automation.

set -euo pipefail

SCRIPT_PATH="$0"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEFAULT_CASK="${ROOT_DIR}/packaging/homebrew/omnibattery.rb"

CASK_PATH="${DEFAULT_CASK}"
VERSION=""
SHA256=""
SIGNED=0
SELF_TEST=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      [[ $# -ge 2 ]] || { echo "Error: --version requires a value." >&2; exit 1; }
      VERSION="$2"
      shift 2
      ;;
    --version=*)
      VERSION="${1#--version=}"
      shift
      ;;
    --sha256)
      [[ $# -ge 2 ]] || { echo "Error: --sha256 requires a 64-char lowercase hex SHA-256." >&2; exit 1; }
      SHA256="$2"
      shift 2
      ;;
    --sha256=*)
      SHA256="${1#--sha256=}"
      shift
      ;;
    --cask)
      [[ $# -ge 2 ]] || { echo "Error: --cask requires a file path." >&2; exit 1; }
      CASK_PATH="$2"
      shift 2
      ;;
    --cask=*)
      CASK_PATH="${1#--cask=}"
      shift
      ;;
    --signed)
      SIGNED=1
      shift
      ;;
    --self-test)
      SELF_TEST=1
      shift
      ;;
    -h|--help)
      cat <<'USAGE'
Usage:
  ./scripts/update-cask.sh --version <X.Y.Z> --sha256 <64-hex> [--cask <path>] [--signed]
  ./scripts/update-cask.sh --self-test

Options:
  --version <X.Y.Z>   Release semver version to write into `version "..."`
  --sha256 <64-hex>   64-character lowercase hexadecimal SHA-256 checksum for the .zip archive
  --cask <path>       Target Homebrew Cask Ruby file (defaults to packaging/homebrew/omnibattery.rb)
  --signed            Strip the unnotarized xattr caveats block (for notarized Developer ID releases)
  --self-test         Run isolated temporary-copy self-tests without touching repository files
  -h, --help          Show this help message
USAGE
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

run_self_test() {
  local tmp_dir tmp_cask
  tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/omnibattery-cask-test.XXXXXX")"
  trap 'rm -rf "${tmp_dir}"' RETURN

  tmp_cask="${tmp_dir}/omnibattery.rb"
  cp "${DEFAULT_CASK}" "${tmp_cask}"

  local sha_a="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  local sha_b="fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"

  # 1. Update from :no_check -> hex sha256
  "${SCRIPT_PATH}" --cask "${tmp_cask}" --version "0.2.0" --sha256 "${sha_a}" >/dev/null
  grep -Fq 'version "0.2.0"' "${tmp_cask}"
  grep -Fq "sha256 \"${sha_a}\"" "${tmp_cask}"
  grep -Fq 'xattr -cr' "${tmp_cask}"
  ruby -c "${tmp_cask}" >/dev/null

  # 2. Idempotency check (running again yields identical bytes)
  local before_hash after_hash
  before_hash="$(shasum -a 256 "${tmp_cask}" | awk '{print $1}')"
  "${SCRIPT_PATH}" --cask "${tmp_cask}" --version "0.2.0" --sha256 "${sha_a}" >/dev/null
  after_hash="$(shasum -a 256 "${tmp_cask}" | awk '{print $1}')"
  [[ "${before_hash}" == "${after_hash}" ]]

  # 3. Update from hex -> new version/hex + --signed strips unnotarized caveats
  "${SCRIPT_PATH}" --cask "${tmp_cask}" --version "1.0.0" --sha256 "${sha_b}" --signed >/dev/null
  grep -Fq 'version "1.0.0"' "${tmp_cask}"
  grep -Fq "sha256 \"${sha_b}\"" "${tmp_cask}"
  if grep -Fq 'xattr -cr' "${tmp_cask}"; then
    echo "[SELF-TEST FAIL] --signed did not remove unnotarized caveats block" >&2
    return 1
  fi
  ruby -c "${tmp_cask}" >/dev/null

  # 4. Negative tests: invalid SHA-256 and invalid version must fail non-zero
  if "${SCRIPT_PATH}" --cask "${tmp_cask}" --version "1.0.1" --sha256 "not-a-sha" >/dev/null 2>&1; then
    echo "[SELF-TEST FAIL] Expected failure on invalid SHA-256" >&2
    return 1
  fi
  if "${SCRIPT_PATH}" --cask "${tmp_cask}" --version "invalid_ver" --sha256 "${sha_a}" >/dev/null 2>&1; then
    echo "[SELF-TEST FAIL] Expected failure on invalid version" >&2
    return 1
  fi

  echo "[PASS] update-cask.sh --self-test (5/5 checks passed)"
}

if [[ "${SELF_TEST}" -eq 1 ]]; then
  run_self_test
  exit 0
fi

if [[ -z "${VERSION}" || -z "${SHA256}" ]]; then
  echo "Error: Both --version and --sha256 are required (or pass --self-test)." >&2
  exit 1
fi

if [[ ! "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.]+)?$ ]]; then
  echo "Error: Invalid --version '${VERSION}' (expected semver like 0.1.0)." >&2
  exit 1
fi

if [[ ! "${SHA256}" =~ ^[0-9a-f]{64}$ ]]; then
  echo "Error: Invalid --sha256 '${SHA256}' (expected 64 lowercase hex characters)." >&2
  exit 1
fi

if [[ ! -f "${CASK_PATH}" ]]; then
  echo "Error: Cask file not found: ${CASK_PATH}" >&2
  exit 1
fi

/usr/bin/python3 - "${CASK_PATH}" "${VERSION}" "${SHA256}" "${SIGNED}" <<'PY'
import os, re, sys

cask_path, version, sha256, signed_flag = sys.argv[1:5]
with open(cask_path, "r", encoding="utf-8") as fh:
    content = fh.read()

updated, ver_count = re.subn(
    r'(?m)^([ \t]*version\s+)"[^"]+"',
    rf'\g<1>"{version}"',
    content,
    count=1,
)
if ver_count != 1:
    sys.stderr.write(f"Error: Could not find version stanza in {cask_path}\n")
    sys.exit(1)

updated, sha_count = re.subn(
    r'(?m)^([ \t]*sha256\s+)(?::no_check|"[0-9a-fA-F]{64}")',
    rf'\g<1>"{sha256}"',
    updated,
    count=1,
)
if sha_count != 1:
    sys.stderr.write(f"Error: Could not find sha256 stanza in {cask_path}\n")
    sys.exit(1)

if signed_flag == "1":
    updated = re.sub(
        r'\n[ \t]*caveats\s+<<~EOS\n.*?\n[ \t]*EOS\n',
        '\n',
        updated,
        flags=re.DOTALL,
    )

tmp_path = f"{cask_path}.tmp.{os.getpid()}"
with open(tmp_path, "w", encoding="utf-8") as fh:
    fh.write(updated)
os.replace(tmp_path, cask_path)
PY

ruby -c "${CASK_PATH}" >/dev/null
echo "Updated ${CASK_PATH}: version=${VERSION}, sha256=${SHA256} (signed=${SIGNED})"
