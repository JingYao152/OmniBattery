#!/usr/bin/env bash
# Builds Release OmniBattery.app (Rust staticlib + Swift 6 dual-target bundle),
# installs it to ~/Applications/OmniBattery.app with ad-hoc signing, and launches it.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

echo "[1/3] Building Rust core staticlib (37 2.4G drivers + idevice-backend)..."
./scripts/build-rust-universal.sh

echo "[2/3] Generating Xcode project & compiling Swift 6 Release bundle..."
(cd "${ROOT_DIR}/macos" && xcodegen generate)
xcodebuild \
  -project "${ROOT_DIR}/macos/OmniBattery.xcodeproj" \
  -scheme OmniBattery \
  -configuration Release \
  -derivedDataPath "${ROOT_DIR}/macos/build/DerivedData" \
  CODE_SIGNING_ALLOWED=NO \
  build >/dev/null

echo "[3/3] Installing & launching ~/Applications/OmniBattery.app..."
mkdir -p "${HOME}/Applications"
pkill -x OmniBattery 2>/dev/null || true
rm -rf "${HOME}/Applications/OmniBattery.app"
cp -R "${ROOT_DIR}/macos/build/DerivedData/Build/Products/Release/OmniBattery.app" "${HOME}/Applications/OmniBattery.app"
xattr -cr "${HOME}/Applications/OmniBattery.app"
codesign --force --deep --sign - "${HOME}/Applications/OmniBattery.app"
codesign -vv "${HOME}/Applications/OmniBattery.app"

rm -rf "${ROOT_DIR}/macos/build" "${ROOT_DIR}/macos/OmniBattery.xcodeproj"
open "${HOME}/Applications/OmniBattery.app"
echo "Launched ${HOME}/Applications/OmniBattery.app successfully."
