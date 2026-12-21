#!/usr/bin/env bash
# Google SWE Deterministic Presubmit Verification Suite for OmniBattery.
# Every parallel agent lane MUST execute this script and observe exit code 0 before review/merge.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

echo "[1/6] OpenSpec Strict Validation (Specs & Active Parallel Changes)..."
openspec validate --all --strict

echo "[2/6] Rust Workspace Unit & Integration Tests..."
cargo test --workspace --all-features

echo "[3/6] Rustdoc Completeness & Broken-Link Gate (-D warnings)..."
RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps --all-features

echo "[4/6] SPDX Permissive License & Zero-HTTP-Crate Dependency Audit..."
python3 - << 'PY'
import json, subprocess

out = subprocess.check_output(["cargo", "metadata", "--format-version", "1"], text=True)
meta = json.loads(out)
bad_lic = []
bad_http = []
for pkg in meta["packages"]:
    lic = (pkg.get("license") or "")
    if any(forbidden in lic.upper() for forbidden in ("GPL", "AGPL")):
        bad_lic.append((pkg["name"], pkg["version"], lic))
    if pkg["name"] in {"reqwest", "ureq", "hyper", "curl"}:
        bad_http.append(pkg["name"])

print(f"      Packages audited: {len(meta['packages'])}, GPL/AGPL: {len(bad_lic)}, HTTP crates: {len(bad_http)}")
if bad_lic:
    raise SystemExit(f"SPDX license violation: {bad_lic}")
if bad_http:
    raise SystemExit(f"Zero-telemetry HTTP crate violation: {bad_http}")
PY

echo "[5/6] Building Rust Static Library & Swift 6 macOS Dual-Target App..."
./scripts/build-rust-universal.sh
(cd "${ROOT_DIR}/macos" && xcodegen generate)
xcodebuild \
  -project "${ROOT_DIR}/macos/OmniBattery.xcodeproj" \
  -scheme OmniBattery \
  -configuration Release \
  -derivedDataPath "${ROOT_DIR}/macos/build/DerivedData" \
  CODE_SIGNING_ALLOWED=NO \
  build >/dev/null

echo "[6/6] Mach-O Zero-Telemetry Symbol & Zero-External-Dylib Security Audit..."
APP_BIN="${ROOT_DIR}/macos/build/DerivedData/Build/Products/Release/OmniBattery.app/Contents/MacOS/OmniBattery"
NET_SYMS="$(nm -u "${APP_BIN}" | grep -E 'URLSession|CFNetwork|nw_connection' | wc -l | tr -d ' ' || true)"
EXT_DYLIBS="$(otool -L "${APP_BIN}" | tail -n +2 | awk '{print $1}' | grep -vE '^(/System/Library/|/usr/lib/)' | wc -l | tr -d ' ' || true)"
echo "      App binary: $(du -h "${APP_BIN}" | awk '{print $1}'), Network symbols: ${NET_SYMS}, Third-party dylibs: ${EXT_DYLIBS}"

if [[ "${NET_SYMS}" != "0" ]]; then
  echo "[FAIL] Outbound network symbols detected in main binary!" >&2
  exit 1
fi
if [[ "${EXT_DYLIBS}" != "0" ]]; then
  echo "[FAIL] Unexpected third-party dynamic libraries linked!" >&2
  exit 1
fi

rm -rf "${ROOT_DIR}/macos/build"
echo "ALL 6 PRESUBMIT GATES PASSED (EXIT 0)."
