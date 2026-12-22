#!/usr/bin/env bash
# Builds a true Universal (arm64 + x86_64) Release OmniBattery.app with Apple HIG AppIcon
# and Hardened Runtime (without restricted ad-hoc App Group entitlements for macOS 15 amfid safety),
# installs it to ~/Applications/OmniBattery.app, verifies slices & signature, and launches it.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/omnibattery-install.XXXXXX")"
trap 'rm -rf "${TEMP_DIR}"' EXIT

echo "[1/4] Building Universal Rust core staticlib (arm64 + x86_64)..."
./scripts/build-rust-universal.sh --require-universal

echo "[2/4] Generating Xcode project & compiling Universal Swift 6 Release bundle..."
(cd "${ROOT_DIR}/macos" && xcodegen generate)
xcodebuild \
  -project "${ROOT_DIR}/macos/OmniBattery.xcodeproj" \
  -scheme OmniBattery \
  -configuration Release \
  -derivedDataPath "${ROOT_DIR}/macos/build/DerivedData" \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO \
  build >/dev/null

echo "[3/4] Installing & inside-out Hardened Runtime signing ~/Applications/OmniBattery.app..."
INSTALL_APP="${HOME}/Applications/OmniBattery.app"
WIDGET_APPEX="${INSTALL_APP}/Contents/PlugIns/OmniBatteryWidgetExtension.appex"
UNSIGNED_WIDGET_ENT="${TEMP_DIR}/OmniBatteryWidget.unsigned.entitlements"
cat > "${UNSIGNED_WIDGET_ENT}" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key>
    <true/>
    <key>com.apple.security.temporary-exception.files.home-relative-path.read-only</key>
    <array>
        <string>/Library/Group Containers/group.com.jingyao.omnibattery/</string>
        <string>/Library/Application Support/OmniBattery/</string>
    </array>
</dict>
</plist>
PLIST

mkdir -p "${HOME}/Applications"
pkill -x OmniBattery 2>/dev/null || true
rm -rf "${INSTALL_APP}"
ditto "${ROOT_DIR}/macos/build/DerivedData/Build/Products/Release/OmniBattery.app" "${INSTALL_APP}"
xattr -cr "${INSTALL_APP}"

codesign --force --sign - --timestamp=none --options runtime --entitlements "${UNSIGNED_WIDGET_ENT}" "${WIDGET_APPEX}"
codesign --force --sign - --timestamp=none --options runtime "${INSTALL_APP}"

for target_path in "${WIDGET_APPEX}" "${INSTALL_APP}"; do
  if codesign -d --entitlements :- "${target_path}" 2>/dev/null | grep -Fq "com.apple.security.application-groups"; then
    echo "[ERR] Restricted com.apple.security.application-groups entitlement detected on ad-hoc signed ${target_path}!" >&2
    exit 1
  fi
done
WIDGET_ENT_DUMP="$(codesign -d --entitlements :- "${WIDGET_APPEX}" 2>/dev/null || true)"
if ! grep -Fq "com.apple.security.app-sandbox" <<< "${WIDGET_ENT_DUMP}" \
  || ! grep -Fq "com.apple.security.temporary-exception.files.home-relative-path.read-only" <<< "${WIDGET_ENT_DUMP}" \
  || ! grep -Fq "/Library/Group Containers/group.com.jingyao.omnibattery/" <<< "${WIDGET_ENT_DUMP}" \
  || ! grep -Fq "/Library/Application Support/OmniBattery/" <<< "${WIDGET_ENT_DUMP}"; then
  echo "[ERR] Unsigned widget extension missing read-only shared snapshot exception entitlements!" >&2
  exit 1
fi

echo "[4/4] Verifying Universal slices, AppIcon.icns & signature, then launching..."
codesign --verify --deep --strict "${INSTALL_APP}"
APP_ARCHS="$(lipo -archs "${INSTALL_APP}/Contents/MacOS/OmniBattery")"
WIDGET_ARCHS="$(lipo -archs "${WIDGET_APPEX}/Contents/MacOS/OmniBatteryWidgetExtension")"
if [[ "${APP_ARCHS}" != *arm64* || "${APP_ARCHS}" != *x86_64* ]]; then
  echo "[ERR] Installed app is not Universal: ${APP_ARCHS}" >&2
  exit 1
fi
if [[ "${WIDGET_ARCHS}" != *arm64* || "${WIDGET_ARCHS}" != *x86_64* ]]; then
  echo "[ERR] Installed widget extension is not Universal: ${WIDGET_ARCHS}" >&2
  exit 1
fi
if [[ ! -s "${INSTALL_APP}/Contents/Resources/AppIcon.icns" ]]; then
  echo "[ERR] Missing AppIcon.icns in ${INSTALL_APP}/Contents/Resources/" >&2
  exit 1
fi
echo "      Verified Universal slices (App: ${APP_ARCHS}, Widget: ${WIDGET_ARCHS}) & AppIcon.icns."

rm -rf "${ROOT_DIR}/macos/build" "${ROOT_DIR}/macos/OmniBattery.xcodeproj"
open "${INSTALL_APP}"
echo "Launched ${INSTALL_APP} successfully."
