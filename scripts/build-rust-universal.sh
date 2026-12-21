#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${ROOT_DIR}/macos/build/rust-universal"
mkdir -p "${OUT_DIR}"

TARGETS=("aarch64-apple-darwin" "x86_64-apple-darwin")
LIBS=()

for target in "${TARGETS[@]}"; do
  if rustup target list --installed | grep -qx "${target}"; then
    cargo build --manifest-path "${ROOT_DIR}/Cargo.toml" -p omnibattery-core --release --target "${target}"
    LIBS+=("${ROOT_DIR}/target/${target}/release/libomnibattery_core.a")
  else
    echo "[WARN] Target ${target} not installed; building host architecture fallback." >&2
  fi
done

if [[ "${#LIBS[@]}" -eq 2 ]]; then
  lipo -create "${LIBS[@]}" -output "${OUT_DIR}/libomnibattery_core.a"
else
  cargo build --manifest-path "${ROOT_DIR}/Cargo.toml" -p omnibattery-core --release
  cp "${ROOT_DIR}/target/release/libomnibattery_core.a" "${OUT_DIR}/libomnibattery_core.a"
fi

echo "Built static library: ${OUT_DIR}/libomnibattery_core.a"
lipo -info "${OUT_DIR}/libomnibattery_core.a"
