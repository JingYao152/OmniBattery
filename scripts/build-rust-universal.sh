#!/usr/bin/env bash
# Builds libomnibattery_core.a as a Universal (arm64 + x86_64) static library when both
# Rust Darwin targets are installed, or enforces strict dual-arch output with --require-universal.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${ROOT_DIR}/macos/build/rust-universal"
OUT_LIB="${OUT_DIR}/libomnibattery_core.a"
REQUIRE_UNIVERSAL=0
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}"

for arg in "$@"; do
  case "${arg}" in
    --require-universal) REQUIRE_UNIVERSAL=1 ;;
    -h|--help)
      cat <<'USAGE'
Usage: ./scripts/build-rust-universal.sh [--require-universal]

Options:
  --require-universal  Fail non-zero unless both aarch64-apple-darwin and x86_64-apple-darwin
                       are installed, compiled, and merged into a verified arm64 + x86_64 fat library.
  -h, --help           Show this help message.
USAGE
      exit 0
      ;;
    *)
      echo "[ERR] Unknown argument: ${arg}" >&2
      exit 1
      ;;
  esac
done

mkdir -p "${OUT_DIR}"

TARGETS=("aarch64-apple-darwin" "x86_64-apple-darwin")
INSTALLED_TARGETS="$(rustup target list --installed)"
MISSING_TARGETS=()

for target in "${TARGETS[@]}"; do
  if ! grep -qx "${target}" <<< "${INSTALLED_TARGETS}"; then
    MISSING_TARGETS+=("${target}")
  fi
done

if [[ "${REQUIRE_UNIVERSAL}" -eq 1 && "${#MISSING_TARGETS[@]}" -gt 0 ]]; then
  echo "[ERR] --require-universal enabled, but missing Rust targets: ${MISSING_TARGETS[*]}" >&2
  echo "      Install with: rustup target add ${MISSING_TARGETS[*]}" >&2
  exit 1
fi

LIBS=()
if [[ "${#MISSING_TARGETS[@]}" -eq 0 ]]; then
  for target in "${TARGETS[@]}"; do
    echo "Building omnibattery-core (${target}, release)..."
    cargo build --manifest-path "${ROOT_DIR}/Cargo.toml" -p omnibattery-core --release --target "${target}"
    LIBS+=("${ROOT_DIR}/target/${target}/release/libomnibattery_core.a")
  done
  lipo -create "${LIBS[@]}" -output "${OUT_LIB}"
else
  echo "[WARN] Missing Rust targets (${MISSING_TARGETS[*]}); building host architecture fallback." >&2
  cargo build --manifest-path "${ROOT_DIR}/Cargo.toml" -p omnibattery-core --release
  cp "${ROOT_DIR}/target/release/libomnibattery_core.a" "${OUT_LIB}"
fi

ARCHS_INFO="$(lipo -archs "${OUT_LIB}")"
echo "Built static library: ${OUT_LIB} (archs: ${ARCHS_INFO})"

if [[ "${REQUIRE_UNIVERSAL}" -eq 1 ]]; then
  if [[ "${ARCHS_INFO}" != *arm64* || "${ARCHS_INFO}" != *x86_64* ]]; then
    echo "[ERR] Expected Universal static library containing both arm64 and x86_64, got: ${ARCHS_INFO}" >&2
    exit 1
  fi
fi

lipo -info "${OUT_LIB}"
