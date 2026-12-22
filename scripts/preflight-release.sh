#!/usr/bin/env bash
# Offline Release Preflight & Post-Build Artifact Audit Gate for OmniBattery.
# Supports --quick (static source, version, Cask, workflow, and script self-test checks)
# and full mode (default: includes Universal arm64+x86_64 slice, codesign, Hardened Runtime,
# AppIcon.icns, dual-arch zero-network-symbol, zero-third-party-dylib, and SHA-256 checks).

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MACOS_DIR="${ROOT_DIR}/macos"
DIST_DIR="${ROOT_DIR}/dist"
CARGO_TOML="${ROOT_DIR}/Cargo.toml"
PROJECT_YML="${MACOS_DIR}/project.yml"
INFO_PLIST="${MACOS_DIR}/OmniBatteryApp/Info.plist"
WIDGET_INFO_PLIST="${MACOS_DIR}/OmniBatteryWidget/Info.plist"
CASK_FILE="${ROOT_DIR}/packaging/homebrew/omnibattery.rb"
WORKFLOWS_DIR="${ROOT_DIR}/.github/workflows"
SIGNING_DOC="${ROOT_DIR}/docs/signing-and-notarization.md"
APPICON_DIR="${MACOS_DIR}/OmniBatteryApp/Assets.xcassets/AppIcon.appiconset"

QUICK=0

for arg in "$@"; do
  case "${arg}" in
    --quick) QUICK=1 ;;
    -h|--help)
      cat <<'USAGE'
Usage: ./scripts/preflight-release.sh [--quick]

Options:
  --quick   Run static metadata, 4-way version consistency, AppIcon asset catalog,
            Homebrew Cask, workflow YAML, and script self-test checks only.
  -h,--help Show this help message.
USAGE
      exit 0
      ;;
    *)
      echo "Unknown argument: ${arg}" >&2
      exit 1
      ;;
  esac
done

pass() {
  echo "[PASS] $1"
}

fail() {
  echo "[FAIL] $1" >&2
  exit 1
}

assert_universal_archs() {
  local binary_path="$1"
  local label="$2"
  [[ -f "${binary_path}" ]] || fail "Missing binary for Universal check (${label}): ${binary_path}"
  local archs
  archs="$(lipo -archs "${binary_path}")"
  if [[ "${archs}" != *arm64* || "${archs}" != *x86_64* ]]; then
    fail "${label} is not Universal (expected arm64 + x86_64, got: ${archs})"
  fi
  pass "Universal dual-slice verified (${label}: ${archs})"
}

echo "=== OmniBattery Release Preflight ($( [[ "${QUICK}" -eq 1 ]] && echo "quick" || echo "full" )) ==="

# 1. Four-way version consistency (Cargo.toml, macos/project.yml, Info.plist, Homebrew Cask)
echo "--> Step 1: Checking 4-way version consistency & Info.plist validity..."
command -v ruby >/dev/null 2>&1 || fail "ruby not found"
plutil -lint "${INFO_PLIST}" >/dev/null || fail "plutil -lint failed for ${INFO_PLIST}"
plutil -lint "${WIDGET_INFO_PLIST}" >/dev/null || fail "plutil -lint failed for ${WIDGET_INFO_PLIST}"

CARGO_VER="$(/usr/bin/python3 - "${CARGO_TOML}" <<'PY'
import re, sys
text = open(sys.argv[1], "r", encoding="utf-8").read()
m = re.search(r'(?ms)^\[workspace\.package\]\s.*?^version\s*=\s*"([^"]+)"', text)
print(m.group(1) if m else "")
PY
)"
[[ -n "${CARGO_VER}" ]] || fail "Unable to parse [workspace.package].version from Cargo.toml"

PROJ_APP_VER="$(ruby -ryaml -e 'y = YAML.load_file(ARGV[0]); puts y.dig("targets", "OmniBattery", "settings", "base", "MARKETING_VERSION").to_s' "${PROJECT_YML}")"
PROJ_WIDGET_VER="$(ruby -ryaml -e 'y = YAML.load_file(ARGV[0]); puts y.dig("targets", "OmniBatteryWidgetExtension", "settings", "base", "MARKETING_VERSION").to_s' "${PROJECT_YML}")"
PROJ_ICON_NAME="$(ruby -ryaml -e 'y = YAML.load_file(ARGV[0]); puts y.dig("targets", "OmniBattery", "settings", "base", "ASSETCATALOG_COMPILER_APPICON_NAME").to_s' "${PROJECT_YML}")"

PLIST_SHORT_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${INFO_PLIST}")"
PLIST_ICON_FILE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "${INFO_PLIST}" 2>/dev/null || true)"
PLIST_ICON_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconName' "${INFO_PLIST}" 2>/dev/null || true)"

CASK_VER="$(ruby -e 'm = File.read(ARGV[0]).match(/^\s*version\s+"([^"]+)"/); puts m ? m[1] : ""' "${CASK_FILE}")"

[[ "${PLIST_SHORT_VER}" == '$(MARKETING_VERSION)' ]] || fail "macos/OmniBatteryApp/Info.plist CFBundleShortVersionString must be \$(MARKETING_VERSION), got: ${PLIST_SHORT_VER}"
[[ "${PROJ_APP_VER}" == "${CARGO_VER}" ]] || fail "Version mismatch: Cargo.toml (${CARGO_VER}) != project.yml OmniBattery (${PROJ_APP_VER})"
[[ "${PROJ_WIDGET_VER}" == "${CARGO_VER}" ]] || fail "Version mismatch: Cargo.toml (${CARGO_VER}) != project.yml Widget (${PROJ_WIDGET_VER})"
[[ "${CASK_VER}" == "${CARGO_VER}" ]] || fail "Version mismatch: Cargo.toml (${CARGO_VER}) != Homebrew Cask (${CASK_VER})"
[[ "${PROJ_ICON_NAME}" == "AppIcon" ]] || fail "project.yml missing ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon"
[[ "${PLIST_ICON_FILE}" == "AppIcon" && "${PLIST_ICON_NAME}" == "AppIcon" ]] || fail "Info.plist missing CFBundleIconFile/CFBundleIconName=AppIcon"
pass "4-way version consistency verified (${CARGO_VER}) & Info.plist AppIcon keys valid"

# 2. AppIcon Asset Catalog completeness
echo "--> Step 2: Checking Apple HIG AppIcon Asset Catalog..."
EXPECTED_ICONS=(
  icon_16x16.png icon_16x16@2x.png
  icon_32x32.png icon_32x32@2x.png
  icon_128x128.png icon_128x128@2x.png
  icon_256x256.png icon_256x256@2x.png
  icon_512x512.png icon_512x512@2x.png
)
[[ -f "${APPICON_DIR}/Contents.json" ]] || fail "Missing ${APPICON_DIR}/Contents.json"
/usr/bin/python3 - "${APPICON_DIR}/Contents.json" <<'PY' || fail "Invalid JSON in AppIcon Contents.json"
import json, sys
data = json.load(open(sys.argv[1], "r", encoding="utf-8"))
assert isinstance(data.get("images"), list) and len(data["images"]) == 10
PY
for png in "${EXPECTED_ICONS[@]}"; do
  [[ -s "${APPICON_DIR}/${png}" ]] || fail "Missing or empty AppIcon asset: ${APPICON_DIR}/${png}"
done
pass "AppIcon.appiconset complete (10 deterministic PNGs + Contents.json)"

# 3. Homebrew Cask, Workflows, Signing Doc & Script Self-Tests
echo "--> Step 3: Checking Homebrew Cask, GitHub Actions YAML, docs & script self-tests..."
[[ -f "${CASK_FILE}" ]] || fail "Missing Homebrew Cask: ${CASK_FILE}"
[[ -f "${WORKFLOWS_DIR}/ci.yml" ]] || fail "Missing CI workflow: ${WORKFLOWS_DIR}/ci.yml"
[[ -f "${WORKFLOWS_DIR}/release.yml" ]] || fail "Missing Release workflow: ${WORKFLOWS_DIR}/release.yml"
[[ -f "${SIGNING_DOC}" ]] || fail "Missing signing guide: ${SIGNING_DOC}"

for wf in "${WORKFLOWS_DIR}"/*.yml; do
  ruby -ryaml -e 'YAML.load_file(ARGV[0])' "${wf}" || fail "YAML parse failed: ${wf}"
done

ruby -c "${CASK_FILE}" >/dev/null || fail "Ruby syntax check failed for ${CASK_FILE}"
grep -Eq 'strategy :github_(latest|releases)' "${CASK_FILE}" || fail "Cask missing livecheck strategy :github_latest/:github_releases"
grep -Fq 'xattr -cr' "${CASK_FILE}" || fail "Cask missing unnotarized xattr -cr caveats"
grep -Fq 'zap trash:' "${CASK_FILE}" || fail "Cask missing zap trash block"
ruby -e '
  m = File.read(ARGV[0]).match(/^\s*desc\s+"([^"]+)"/)
  abort("Cask missing desc") unless m
  abort("Cask desc exceeds 80 chars (#{m[1].length})") if m[1].length > 80
' "${CASK_FILE}" || fail "Homebrew Cask desc check failed"

"${ROOT_DIR}/scripts/release.sh" --check-config --self-test || fail "release.sh --check-config --self-test failed"
"${ROOT_DIR}/scripts/update-cask.sh" --self-test || fail "update-cask.sh --self-test failed"
grep -Fq "com.apple.security.temporary-exception.files.home-relative-path.read-only" "${ROOT_DIR}/scripts/install-local.sh" || fail "install-local.sh missing unsigned widget read-only home-relative-path exception"
grep -Fq "com.apple.security.temporary-exception.files.home-relative-path.read-only" "${ROOT_DIR}/scripts/release.sh" || fail "release.sh missing unsigned widget read-only home-relative-path exception"

/usr/bin/python3 - "${ROOT_DIR}/scripts/install-local.sh" "${ROOT_DIR}/scripts/release.sh" <<'PY' || fail "Unsigned widget entitlement template validation failed"
import plistlib, re, sys

EXPECTED_PATHS = {
    "/Library/Group Containers/group.com.jingyao.omnibattery/",
    "/Library/Application Support/OmniBattery/",
}
EXC_KEY = "com.apple.security.temporary-exception.files.home-relative-path.read-only"

for script_path in sys.argv[1:]:
    text = open(script_path, "r", encoding="utf-8").read()
    m = re.search(r'cat\s*>\s*"\$\{UNSIGNED_WIDGET_ENT\}"\s*<<\'PLIST\'\n(.*?)\nPLIST', text, re.S)
    assert m, f"Missing UNSIGNED_WIDGET_ENT plist heredoc in {script_path}"
    data = plistlib.loads(m.group(1).encode("utf-8"))
    assert data.get("com.apple.security.app-sandbox") is True, f"app-sandbox must be true in {script_path}"
    assert "com.apple.security.application-groups" not in data, f"Forbidden application-groups in unsigned template {script_path}"
    paths = set(data.get(EXC_KEY) or [])
    assert EXPECTED_PATHS.issubset(paths), f"Missing read-only exception paths in {script_path}: {paths}"
PY
pass "Homebrew Cask, workflows, signing doc, unsigned widget entitlements & script self-tests passed"

if [[ "${QUICK}" -eq 1 ]]; then
  echo "=== Preflight (quick) PASSED ==="
  exit 0
fi

# 4. Post-build Universal artifact audit
echo "--> Step 4: Auditing Universal slices, signatures, Hardened Runtime, AppIcon.icns & Mach-O security..."
APP_OUT="${DIST_DIR}/OmniBattery.app"
APP_BIN="${APP_OUT}/Contents/MacOS/OmniBattery"
WIDGET_OUT="${APP_OUT}/Contents/PlugIns/OmniBatteryWidgetExtension.appex"
WIDGET_BIN="${WIDGET_OUT}/Contents/MacOS/OmniBatteryWidgetExtension"
RUST_LIB="${MACOS_DIR}/build/rust-universal/libomnibattery_core.a"

[[ -d "${APP_OUT}" ]] || fail "Missing built app at ${APP_OUT} (run ./scripts/release.sh first)"
assert_universal_archs "${RUST_LIB}" "libomnibattery_core.a"
assert_universal_archs "${APP_BIN}" "OmniBattery.app"
assert_universal_archs "${WIDGET_BIN}" "OmniBatteryWidgetExtension.appex"

# Code signature, Hardened Runtime & unsigned sandbox entitlement checks
codesign --verify --deep --strict "${APP_OUT}" || fail "codesign --verify --deep --strict failed"
for signed_target in "${WIDGET_OUT}" "${APP_OUT}"; do
  CS_INFO="$(codesign -dvv "${signed_target}" 2>&1)"
  if ! grep -Eq '^CodeDirectory .*flags=0x[0-9a-fA-F]+\([^)]*runtime[^)]*\)' <<< "${CS_INFO}"; then
    printf '%s\n' "${CS_INFO}" >&2
    fail "Hardened Runtime flag missing on ${signed_target}"
  fi
done
WIDGET_CS_INFO="$(codesign -dvv "${WIDGET_OUT}" 2>&1)"
WIDGET_ENT_DUMP="$(codesign -d --entitlements :- "${WIDGET_OUT}" 2>/dev/null || true)"
APP_ENT_DUMP="$(codesign -d --entitlements :- "${APP_OUT}" 2>/dev/null || true)"
grep -Fq "com.apple.security.app-sandbox" <<< "${WIDGET_ENT_DUMP}" || fail "Sandbox entitlement missing on ${WIDGET_OUT}"
if grep -Fq "Signature=adhoc" <<< "${WIDGET_CS_INFO}"; then
  if grep -Fq "com.apple.security.application-groups" <<< "${WIDGET_ENT_DUMP}" \
    || grep -Fq "com.apple.security.application-groups" <<< "${APP_ENT_DUMP}"; then
    fail "Restricted com.apple.security.application-groups entitlement detected on ad-hoc signed bundle!"
  fi
  if ! grep -Fq "com.apple.security.temporary-exception.files.home-relative-path.read-only" <<< "${WIDGET_ENT_DUMP}" \
    || ! grep -Fq "/Library/Group Containers/group.com.jingyao.omnibattery/" <<< "${WIDGET_ENT_DUMP}" \
    || ! grep -Fq "/Library/Application Support/OmniBattery/" <<< "${WIDGET_ENT_DUMP}"; then
    fail "Unsigned ${WIDGET_OUT} missing read-only temporary-exception entitlements for shared snapshot access"
  fi
  pass "codesign strict verification, Hardened Runtime & unsigned widget read-only sandbox bridge confirmed"
else
  pass "codesign strict verification & Hardened Runtime confirmed on .app and .appex"
fi

# Built Info.plist & compiled AppIcon.icns check
BUILT_PLIST="${APP_OUT}/Contents/Info.plist"
plutil -lint "${BUILT_PLIST}" >/dev/null || fail "plutil -lint failed on ${BUILT_PLIST}"
BUILT_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${BUILT_PLIST}")"
[[ -n "${BUILT_VERSION}" && "${BUILT_VERSION}" != *'$('* ]] || fail "Unexpanded CFBundleShortVersionString in built bundle: ${BUILT_VERSION}"
[[ -s "${APP_OUT}/Contents/Resources/AppIcon.icns" ]] || fail "Missing compiled AppIcon.icns in ${APP_OUT}/Contents/Resources/"
pass "Built Info.plist valid (v${BUILT_VERSION}) & AppIcon.icns present"

# Dual-arch zero outbound network symbols & zero third-party dylibs audit (App + Widget)
for bin_entry in "OmniBattery:${APP_BIN}" "OmniBatteryWidgetExtension:${WIDGET_BIN}"; do
  BIN_LABEL="${bin_entry%%:*}"
  BIN_PATH="${bin_entry#*:}"
  for arch in arm64 x86_64; do
    NET_SYMS="$(nm -u -arch "${arch}" "${BIN_PATH}" | grep -E 'URLSession|CFNetwork|nw_connection' | wc -l | tr -d ' ' || true)"
    EXT_DYLIBS="$(otool -L -arch "${arch}" "${BIN_PATH}" | tail -n +2 | awk '{print $1}' | grep -vE '^(/System/Library/|/usr/lib/)' | wc -l | tr -d ' ' || true)"
    if [[ "${NET_SYMS}" != "0" ]]; then
      fail "Outbound network symbols detected in ${BIN_LABEL} ${arch} slice (${NET_SYMS})"
    fi
    if [[ "${EXT_DYLIBS}" != "0" ]]; then
      fail "Unexpected third-party dylibs detected in ${BIN_LABEL} ${arch} slice (${EXT_DYLIBS})"
    fi
    pass "Mach-O security audit (${BIN_LABEL} ${arch}: 0 network symbols, 0 third-party dylibs)"
  done
done

# 5. Distribution archives & SHA-256 verification
echo "--> Step 5: Verifying .zip/.dmg artifacts & SHA-256 checksums..."
ZIP_NAME="OmniBattery-${BUILT_VERSION}-macos.zip"
DMG_NAME="OmniBattery-${BUILT_VERSION}-macos.dmg"
[[ -s "${DIST_DIR}/${ZIP_NAME}" ]] || fail "Missing archive: ${DIST_DIR}/${ZIP_NAME}"
[[ -s "${DIST_DIR}/${ZIP_NAME}.sha256" ]] || fail "Missing checksum: ${DIST_DIR}/${ZIP_NAME}.sha256"
[[ -s "${DIST_DIR}/${DMG_NAME}" ]] || fail "Missing disk image: ${DIST_DIR}/${DMG_NAME}"
[[ -s "${DIST_DIR}/${DMG_NAME}.sha256" ]] || fail "Missing checksum: ${DIST_DIR}/${DMG_NAME}.sha256"

(cd "${DIST_DIR}" && shasum -a 256 -c "${ZIP_NAME}.sha256")
(cd "${DIST_DIR}" && shasum -a 256 -c "${DMG_NAME}.sha256")
hdiutil verify "${DIST_DIR}/${DMG_NAME}" >/dev/null || fail "hdiutil verify failed for ${DMG_NAME}"
pass "Release archives & SHA-256 checksums verified (${ZIP_NAME}, ${DMG_NAME})"

echo "=== Preflight (full) PASSED ==="
