#!/usr/bin/env bash
# Dual-mode Universal (arm64 + x86_64) Release Builder & Packager for OmniBattery.
# Produces dist/OmniBattery.app, dist/OmniBattery-<VERSION>-macos.zip (+ .sha256),
# dist/OmniBattery-<VERSION>-macos.dmg (+ .sha256), and dist/release-metadata.json.

set -euo pipefail

SCRIPT_PATH="$0"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MACOS_DIR="${ROOT_DIR}/macos"
DIST_DIR="${ROOT_DIR}/dist"

UNSIGNED=0
SKIP_TESTS=0
REQUIRE_NOTARIZATION=0
CHECK_CONFIG=0
SELF_TEST=0
VERSION_OVERRIDE=""
NOTARY_PROFILE_ARG=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --unsigned)
      UNSIGNED=1
      shift
      ;;
    --skip-tests)
      SKIP_TESTS=1
      shift
      ;;
    --require-notarization)
      REQUIRE_NOTARIZATION=1
      shift
      ;;
    --check-config)
      CHECK_CONFIG=1
      shift
      ;;
    --self-test)
      SELF_TEST=1
      shift
      ;;
    --version)
      [[ $# -ge 2 ]] || { echo "Error: --version requires a value (e.g. 0.1.0)." >&2; exit 1; }
      VERSION_OVERRIDE="$2"
      shift 2
      ;;
    --version=*)
      VERSION_OVERRIDE="${1#--version=}"
      shift
      ;;
    --notary-profile)
      [[ $# -ge 2 ]] || { echo "Error: --notary-profile requires a Keychain profile name." >&2; exit 1; }
      NOTARY_PROFILE_ARG="$2"
      shift 2
      ;;
    --notary-profile=*)
      NOTARY_PROFILE_ARG="${1#--notary-profile=}"
      shift
      ;;
    -h|--help)
      cat <<'USAGE'
Usage: ./scripts/release.sh [OPTIONS]

Options:
  --unsigned                    Build & package with ad-hoc Hardened Runtime signing (no restricted App Group entitlement)
  --skip-tests                  Skip running `cargo test --workspace --all-features`
  --version <X.Y.Z>             Override MARKETING_VERSION for the release build & output filenames
  --notary-profile <profile>    Keychain profile name for `xcrun notarytool` (same as NOTARY_PROFILE env var)
  --require-notarization        Fail fast if --unsigned is set or no valid Apple notarization credentials exist
  --check-config                Offline config & credential routing check (zero build, zero network, zero secret echo)
  --self-test                   Run offline self-test suite across all routing & error branches (use with --check-config)
  -h, --help                    Show this help message

Signing environment variables (required unless --unsigned):
  DEVELOPER_ID_APP              e.g. "Developer ID Application: Your Name (TEAMID)"
  APPLE_TEAM_ID                 10-character Apple Developer Team ID

Notarization credential routing (in priority order, when not --unsigned):
  1. App Store Connect API Key (CI preferred):
     APPLE_API_KEY_ID + APPLE_API_ISSUER_ID + (APPLE_API_KEY_PATH or APPLE_API_KEY_P8_BASE64)
  2. Local Keychain Profile (maintainer preferred):
     --notary-profile <profile> or NOTARY_PROFILE
  3. Apple ID Fallback (isolated CI only):
     APPLE_ID + APPLE_TEAM_ID + APPLE_APP_SPECIFIC_PASSWORD
USAGE
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

if [[ -n "${NOTARY_PROFILE_ARG}" ]]; then
  NOTARY_PROFILE="${NOTARY_PROFILE_ARG}"
fi

if [[ "${SELF_TEST}" -eq 1 && "${CHECK_CONFIG}" -eq 0 ]]; then
  echo "Error: --self-test must be used together with --check-config." >&2
  exit 1
fi

if [[ -n "${VERSION_OVERRIDE}" ]]; then
  if [[ ! "${VERSION_OVERRIDE}" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.]+)?$ ]]; then
    echo "Error: Invalid --version format '${VERSION_OVERRIDE}' (expected semver like 0.1.0)." >&2
    exit 1
  fi
fi

TEMP_PATHS=()
cleanup_temp_paths() {
  local p
  for p in "${TEMP_PATHS[@]:-}"; do
    if [[ -n "${p}" && -e "${p}" ]]; then
      rm -rf "${p}"
    fi
  done
}
trap cleanup_temp_paths EXIT

make_temp_dir() {
  local dir
  dir="$(mktemp -d "${TMPDIR:-/tmp}/omnibattery-release.XXXXXX")"
  chmod 700 "${dir}"
  TEMP_PATHS+=("${dir}")
  printf '%s' "${dir}"
}

validate_base64_p8() {
  /usr/bin/python3 - <<'PY'
import base64, os, sys
raw = os.environ.get("APPLE_API_KEY_P8_BASE64", "")
cleaned = "".join(raw.split())
if not cleaned:
    sys.exit(1)
try:
    decoded = base64.b64decode(cleaned, validate=True)
except Exception:
    sys.exit(1)
if not decoded:
    sys.exit(1)
PY
}

decode_base64_p8_to_temp() {
  local out_path="$1"
  /usr/bin/python3 - "${out_path}" <<'PY'
import base64, os, sys
dest = sys.argv[1]
raw = os.environ.get("APPLE_API_KEY_P8_BASE64", "")
cleaned = "".join(raw.split())
if not cleaned:
    sys.stderr.write("Error: APPLE_API_KEY_P8_BASE64 is empty.\n")
    sys.exit(1)
try:
    decoded = base64.b64decode(cleaned, validate=True)
except Exception:
    sys.stderr.write("Error: APPLE_API_KEY_P8_BASE64 is not valid Base64.\n")
    sys.exit(1)
if not decoded:
    sys.stderr.write("Error: APPLE_API_KEY_P8_BASE64 decoded to empty content.\n")
    sys.exit(1)
fd = os.open(dest, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
try:
    os.write(fd, decoded)
finally:
    os.close(fd)
PY
}

SIGNING_MODE=""
NOTARY_MODE="none"

resolve_config() {
  if [[ "${UNSIGNED}" -eq 1 ]]; then
    if [[ "${REQUIRE_NOTARIZATION}" -eq 1 ]]; then
      echo "Error: --require-notarization cannot be combined with --unsigned." >&2
      return 1
    fi
    SIGNING_MODE="unsigned"
    NOTARY_MODE="none"
    return 0
  fi

  if [[ -z "${DEVELOPER_ID_APP:-}" || -z "${APPLE_TEAM_ID:-}" ]]; then
    echo "Error: DEVELOPER_ID_APP and APPLE_TEAM_ID are required unless --unsigned is passed." >&2
    return 1
  fi

  local has_api_any=0
  if [[ -n "${APPLE_API_KEY_ID:-}" || -n "${APPLE_API_ISSUER_ID:-}" || -n "${APPLE_API_KEY_PATH:-}" || -n "${APPLE_API_KEY_P8_BASE64:-}" ]]; then
    has_api_any=1
  fi

  local has_apple_id_any=0
  if [[ -n "${APPLE_ID:-}" || -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]]; then
    has_apple_id_any=1
  fi

  local api_valid=0
  if [[ "${has_api_any}" -eq 1 ]]; then
    if [[ -z "${APPLE_API_KEY_ID:-}" || -z "${APPLE_API_ISSUER_ID:-}" ]]; then
      echo "Error: Incomplete App Store Connect API Key configuration (APPLE_API_KEY_ID and APPLE_API_ISSUER_ID are both required)." >&2
      return 1
    fi
    if [[ -z "${APPLE_API_KEY_PATH:-}" && -z "${APPLE_API_KEY_P8_BASE64:-}" ]]; then
      echo "Error: Incomplete App Store Connect API Key configuration (set APPLE_API_KEY_PATH or APPLE_API_KEY_P8_BASE64)." >&2
      return 1
    fi
    if [[ -n "${APPLE_API_KEY_PATH:-}" ]]; then
      if [[ ! -f "${APPLE_API_KEY_PATH}" || ! -r "${APPLE_API_KEY_PATH}" ]]; then
        echo "Error: APPLE_API_KEY_PATH does not point to a readable file." >&2
        return 1
      fi
    else
      if ! validate_base64_p8; then
        echo "Error: APPLE_API_KEY_P8_BASE64 is not valid Base64." >&2
        return 1
      fi
    fi
    api_valid=1
  fi

  local apple_id_valid=0
  if [[ "${has_apple_id_any}" -eq 1 ]]; then
    if [[ -z "${APPLE_ID:-}" || -z "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]]; then
      echo "Error: Incomplete Apple ID notarization configuration (APPLE_ID and APPLE_APP_SPECIFIC_PASSWORD are both required)." >&2
      return 1
    fi
    apple_id_valid=1
  fi

  if [[ "${api_valid}" -eq 1 ]]; then
    SIGNING_MODE="notarized-api-key"
    NOTARY_MODE="api-key"
  elif [[ -n "${NOTARY_PROFILE:-}" ]]; then
    SIGNING_MODE="notarized-profile"
    NOTARY_MODE="profile"
  elif [[ "${apple_id_valid}" -eq 1 ]]; then
    SIGNING_MODE="notarized-apple-id"
    NOTARY_MODE="apple-id"
  else
    SIGNING_MODE="developer-id-unnotarized"
    NOTARY_MODE="none"
  fi

  if [[ "${REQUIRE_NOTARIZATION}" -eq 1 && "${NOTARY_MODE}" == "none" ]]; then
    echo "Error: --require-notarization specified, but no valid notarization credentials were configured." >&2
    return 1
  fi

  return 0
}

run_self_test() {
  local tmp_dir tmp_p8
  tmp_dir="$(make_temp_dir)"
  tmp_p8="${tmp_dir}/selftest.p8"
  (umask 077 && printf 'DUMMY_KEY_CONTENT\n' > "${tmp_p8}")

  local dummy_b64="RFVNTVlfUEVNX0tFWV9GT1JfU0VMRl9URVNU"
  local dummy_pw="SENSITIVE_DUMMY_APP_PW_999"
  local passed=0

  run_case_expect_ok() {
    local name="$1"
    local expected_mode="$2"
    local extra_flags="$3"
    shift 3
    local out
    # shellcheck disable=SC2086
    if ! out="$(env -i PATH="$PATH" "$@" "$SCRIPT_PATH" --check-config $extra_flags 2>&1)"; then
      echo "[SELF-TEST FAIL] ${name}: expected exit 0, got non-zero. Output: ${out}" >&2
      return 1
    fi
    if [[ "${out}" != *"mode=${expected_mode}"* ]]; then
      echo "[SELF-TEST FAIL] ${name}: expected mode=${expected_mode}, got: ${out}" >&2
      return 1
    fi
    if [[ "${out}" == *"${dummy_b64}"* || "${out}" == *"${dummy_pw}"* ]]; then
      echo "[SELF-TEST FAIL] ${name}: secret leaked in output!" >&2
      return 1
    fi
    passed=$((passed + 1))
  }

  run_case_expect_fail() {
    local name="$1"
    local extra_flags="$2"
    shift 2
    local out
    # shellcheck disable=SC2086
    if out="$(env -i PATH="$PATH" "$@" "$SCRIPT_PATH" --check-config $extra_flags 2>&1)"; then
      echo "[SELF-TEST FAIL] ${name}: expected non-zero exit, got 0. Output: ${out}" >&2
      return 1
    fi
    if [[ "${out}" == *"${dummy_b64}"* || "${out}" == *"${dummy_pw}"* ]]; then
      echo "[SELF-TEST FAIL] ${name}: secret leaked in error output!" >&2
      return 1
    fi
    passed=$((passed + 1))
  }

  run_case_expect_ok "1. unsigned" "unsigned" "--unsigned"
  run_case_expect_ok "2. developer-id-unnotarized" "developer-id-unnotarized" "" \
    DEVELOPER_ID_APP="Developer ID Application: Test (TEAM123456)" APPLE_TEAM_ID="TEAM123456"
  run_case_expect_ok "3. notarized-api-key (path)" "notarized-api-key" "--require-notarization" \
    DEVELOPER_ID_APP="Developer ID Application: Test (TEAM123456)" APPLE_TEAM_ID="TEAM123456" \
    APPLE_API_KEY_ID="KEY12345" APPLE_API_ISSUER_ID="00000000-0000-0000-0000-000000000000" \
    APPLE_API_KEY_PATH="${tmp_p8}"
  run_case_expect_ok "4. notarized-api-key (base64)" "notarized-api-key" "--require-notarization" \
    DEVELOPER_ID_APP="Developer ID Application: Test (TEAM123456)" APPLE_TEAM_ID="TEAM123456" \
    APPLE_API_KEY_ID="KEY12345" APPLE_API_ISSUER_ID="00000000-0000-0000-0000-000000000000" \
    APPLE_API_KEY_P8_BASE64="${dummy_b64}"
  run_case_expect_ok "5. notarized-profile (env)" "notarized-profile" "--require-notarization" \
    DEVELOPER_ID_APP="Developer ID Application: Test (TEAM123456)" APPLE_TEAM_ID="TEAM123456" \
    NOTARY_PROFILE="omnibattery-notary"
  run_case_expect_ok "6. notarized-profile (flag)" "notarized-profile" "--notary-profile omnibattery-notary --require-notarization" \
    DEVELOPER_ID_APP="Developer ID Application: Test (TEAM123456)" APPLE_TEAM_ID="TEAM123456"
  run_case_expect_ok "7. notarized-apple-id" "notarized-apple-id" "--require-notarization" \
    DEVELOPER_ID_APP="Developer ID Application: Test (TEAM123456)" APPLE_TEAM_ID="TEAM123456" \
    APPLE_ID="dev@example.com" APPLE_APP_SPECIFIC_PASSWORD="${dummy_pw}"
  run_case_expect_ok "8. priority api-key > profile > apple-id" "notarized-api-key" "" \
    DEVELOPER_ID_APP="Developer ID Application: Test (TEAM123456)" APPLE_TEAM_ID="TEAM123456" \
    APPLE_API_KEY_ID="KEY12345" APPLE_API_ISSUER_ID="00000000-0000-0000-0000-000000000000" \
    APPLE_API_KEY_P8_BASE64="${dummy_b64}" NOTARY_PROFILE="omnibattery-notary" \
    APPLE_ID="dev@example.com" APPLE_APP_SPECIFIC_PASSWORD="${dummy_pw}"

  run_case_expect_fail "9. unsigned + require-notarization" "--unsigned --require-notarization"
  run_case_expect_fail "10. missing signing env without --unsigned" ""
  run_case_expect_fail "11. partial signing env" "" \
    DEVELOPER_ID_APP="Developer ID Application: Test (TEAM123456)"
  run_case_expect_fail "12. developer-id-unnotarized + require-notarization" "--require-notarization" \
    DEVELOPER_ID_APP="Developer ID Application: Test (TEAM123456)" APPLE_TEAM_ID="TEAM123456"
  run_case_expect_fail "13. partial api-key (missing p8)" "" \
    DEVELOPER_ID_APP="Developer ID Application: Test (TEAM123456)" APPLE_TEAM_ID="TEAM123456" \
    APPLE_API_KEY_ID="KEY12345" APPLE_API_ISSUER_ID="00000000-0000-0000-0000-000000000000"
  run_case_expect_fail "14. invalid base64 in p8" "" \
    DEVELOPER_ID_APP="Developer ID Application: Test (TEAM123456)" APPLE_TEAM_ID="TEAM123456" \
    APPLE_API_KEY_ID="KEY12345" APPLE_API_ISSUER_ID="00000000-0000-0000-0000-000000000000" \
    APPLE_API_KEY_P8_BASE64="!!!NOT-VALID-BASE64!!!"
  run_case_expect_fail "15. missing file at APPLE_API_KEY_PATH" "" \
    DEVELOPER_ID_APP="Developer ID Application: Test (TEAM123456)" APPLE_TEAM_ID="TEAM123456" \
    APPLE_API_KEY_ID="KEY12345" APPLE_API_ISSUER_ID="00000000-0000-0000-0000-000000000000" \
    APPLE_API_KEY_PATH="/nonexistent/path/AuthKey.p8"
  run_case_expect_fail "16. partial apple-id" "" \
    DEVELOPER_ID_APP="Developer ID Application: Test (TEAM123456)" APPLE_TEAM_ID="TEAM123456" \
    APPLE_ID="dev@example.com"
  run_case_expect_fail "17. invalid version override" "--unsigned --version not_a_semver"

  echo "[PASS] release.sh --check-config --self-test (${passed}/17 cases passed)"
}

if [[ "${CHECK_CONFIG}" -eq 1 ]]; then
  if [[ "${SELF_TEST}" -eq 1 ]]; then
    run_self_test
    exit 0
  fi
  resolve_config
  echo "mode=${SIGNING_MODE}"
  exit 0
fi

resolve_config

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "Error: xcodegen not found. Install via 'brew install xcodegen'." >&2
  exit 1
fi

mkdir -p "${DIST_DIR}"
APP_OUT="${DIST_DIR}/OmniBattery.app"
METADATA_PATH="${DIST_DIR}/release-metadata.json"
DERIVED_DATA="${DERIVED_DATA_PATH:-${MACOS_DIR}/build/DerivedData-Release}"

if [[ "${SKIP_TESTS}" -eq 1 ]]; then
  echo "==> 1/6 Skipping Rust workspace tests (--skip-tests)."
else
  echo "==> 1/6 Running Rust workspace tests..."
  cargo test --manifest-path "${ROOT_DIR}/Cargo.toml" --workspace --all-features
fi

echo "==> 2/6 Building Universal Rust static library (arm64 + x86_64)..."
"${ROOT_DIR}/scripts/build-rust-universal.sh" --require-universal

echo "==> 3/6 Generating Xcode project & building Universal Release dual-target bundle..."
(cd "${MACOS_DIR}" && xcodegen generate)

XCODE_ARGS=(
  -project "${MACOS_DIR}/OmniBattery.xcodeproj"
  -scheme OmniBattery
  -configuration Release
  -derivedDataPath "${DERIVED_DATA}"
  ARCHS="arm64 x86_64"
  ONLY_ACTIVE_ARCH=NO
  CODE_SIGNING_ALLOWED=NO
)
if [[ -n "${VERSION_OVERRIDE}" ]]; then
  XCODE_ARGS+=(MARKETING_VERSION="${VERSION_OVERRIDE}")
fi

xcodebuild "${XCODE_ARGS[@]}" build >/dev/null

BUILT_APP="${DERIVED_DATA}/Build/Products/Release/OmniBattery.app"
[[ -d "${BUILT_APP}" ]] || { echo "Error: Expected built bundle at ${BUILT_APP}" >&2; exit 1; }

rm -rf "${APP_OUT}"
ditto "${BUILT_APP}" "${APP_OUT}"
xattr -cr "${APP_OUT}"

WIDGET_OUT="${APP_OUT}/Contents/PlugIns/OmniBatteryWidgetExtension.appex"
[[ -d "${WIDGET_OUT}" ]] || { echo "Error: Expected embedded WidgetKit extension at ${WIDGET_OUT}" >&2; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${APP_OUT}/Contents/Info.plist")"
if [[ -z "${VERSION}" || "${VERSION}" == *'$('* ]]; then
  echo "Error: Invalid expanded CFBundleShortVersionString: '${VERSION}'" >&2
  exit 1
fi

echo "==> 4/6 Performing inside-out Hardened Runtime code signing (mode=${SIGNING_MODE})..."
if [[ "${UNSIGNED}" -eq 1 ]]; then
  # macOS 15 amfid protection: NEVER attach restricted com.apple.security.application-groups
  # to ad-hoc (--sign -) binaries without a Provisioning Profile, or amfid will SIGKILL on launch.
  SIGN_TMP="$(make_temp_dir)"
  UNSIGNED_WIDGET_ENT="${SIGN_TMP}/OmniBatteryWidget.unsigned.entitlements"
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

  codesign --force --sign - --timestamp=none --options runtime --entitlements "${UNSIGNED_WIDGET_ENT}" "${WIDGET_OUT}"
  codesign --force --sign - --timestamp=none --options runtime "${APP_OUT}"

  # Verify no restricted application-groups entitlement leaked into ad-hoc signed targets
  for target_path in "${WIDGET_OUT}" "${APP_OUT}"; do
    if codesign -d --entitlements :- "${target_path}" 2>/dev/null | grep -Fq "com.apple.security.application-groups"; then
      echo "Error: Restricted com.apple.security.application-groups entitlement detected on ad-hoc signed ${target_path}!" >&2
      exit 1
    fi
  done

  # Verify sandboxed ad-hoc widget carries non-restricted read-only snapshot container exceptions
  WIDGET_ENT_DUMP="$(codesign -d --entitlements :- "${WIDGET_OUT}" 2>/dev/null || true)"
  if ! grep -Fq "com.apple.security.app-sandbox" <<< "${WIDGET_ENT_DUMP}" \
    || ! grep -Fq "com.apple.security.temporary-exception.files.home-relative-path.read-only" <<< "${WIDGET_ENT_DUMP}" \
    || ! grep -Fq "/Library/Group Containers/group.com.jingyao.omnibattery/" <<< "${WIDGET_ENT_DUMP}" \
    || ! grep -Fq "/Library/Application Support/OmniBattery/" <<< "${WIDGET_ENT_DUMP}"; then
    echo "Error: Unsigned widget extension missing required sandbox read-only exception entitlements!" >&2
    exit 1
  fi
else
  WIDGET_ENT="${MACOS_DIR}/OmniBatteryWidget/OmniBatteryWidget.entitlements"
  APP_ENT="${MACOS_DIR}/OmniBatteryApp/OmniBatteryApp.entitlements"
  codesign --force --sign "${DEVELOPER_ID_APP}" --timestamp --options runtime --entitlements "${WIDGET_ENT}" "${WIDGET_OUT}"
  codesign --force --sign "${DEVELOPER_ID_APP}" --timestamp --options runtime --entitlements "${APP_ENT}" "${APP_OUT}"
fi

codesign --verify --deep --strict "${APP_OUT}"

TAG="v${VERSION}"
ZIP_NAME="OmniBattery-${VERSION}-macos.zip"
DMG_NAME="OmniBattery-${VERSION}-macos.dmg"
ZIP_PATH="${DIST_DIR}/${ZIP_NAME}"
DMG_PATH="${DIST_DIR}/${DMG_NAME}"

create_dmg() {
  local dmg_stage
  dmg_stage="$(make_temp_dir)"
  ditto "${APP_OUT}" "${dmg_stage}/OmniBattery.app"
  ln -s /Applications "${dmg_stage}/Applications"
  rm -f "${DMG_PATH}"
  hdiutil create \
    -volname "OmniBattery" \
    -srcfolder "${dmg_stage}" \
    -ov \
    -format UDZO \
    "${DMG_PATH}" >/dev/null
}

submit_notary() {
  local artifact_path="$1"
  local label="$2"
  shift 2
  local auth_args=("$@")

  local notary_tmp notary_json notary_err notary_exit parsed sub_id status
  notary_tmp="$(make_temp_dir)"
  notary_json="${notary_tmp}/notary-${label}.json"
  notary_err="${notary_tmp}/notary-${label}.err"

  set +e
  xcrun notarytool submit "${artifact_path}" "${auth_args[@]}" --output-format json --wait >"${notary_json}" 2>"${notary_err}"
  notary_exit=$?
  set -e

  parsed="$(/usr/bin/python3 - "${notary_json}" <<'PY'
import json, sys
sub_id = ""
status = ""
try:
    with open(sys.argv[1], "r", encoding="utf-8") as fh:
        data = json.load(fh)
    if isinstance(data, dict):
        sub_id = str(data.get("id") or "")
        status = str(data.get("status") or "")
except Exception:
    pass
print(f"{sub_id}\t{status}")
PY
)"
  sub_id="$(printf '%s' "${parsed}" | awk -F'\t' '{print $1}')"
  status="$(printf '%s' "${parsed}" | awk -F'\t' '{print $2}')"

  if [[ "${notary_exit}" -ne 0 || "${status}" != "Accepted" ]]; then
    echo "Error: Apple notarization (${label}) failed (exit=${notary_exit}, status=${status:-unknown}, id=${sub_id:-none})." >&2
    [[ -s "${notary_json}" ]] && cat "${notary_json}" >&2 && echo "" >&2
    [[ -s "${notary_err}" ]] && cat "${notary_err}" >&2
    if [[ "${sub_id}" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; then
      echo "Fetching Apple notarization log for submission ${sub_id}..." >&2
      xcrun notarytool log "${sub_id}" "${auth_args[@]}" >&2 || true
    fi
    exit 1
  fi
}

echo "==> 5/6 Packaging ${ZIP_NAME} and ${DMG_NAME}..."
rm -f "${ZIP_PATH}" "${ZIP_PATH}.sha256" "${DMG_PATH}" "${DMG_PATH}.sha256" "${METADATA_PATH}"
ditto -c -k --sequesterRsrc --keepParent "${APP_OUT}" "${ZIP_PATH}"

NOTARIZED_BOOL="false"
if [[ "${NOTARY_MODE}" != "none" ]]; then
  echo "==> 6/6 Submitting .zip & .dmg to Apple notarization & stapling (${SIGNING_MODE})..."
  NOTARY_TMP_DIR="$(make_temp_dir)"
  NOTARY_AUTH_ARGS=()
  case "${NOTARY_MODE}" in
    api-key)
      API_KEY_FILE=""
      if [[ -n "${APPLE_API_KEY_PATH:-}" ]]; then
        API_KEY_FILE="${APPLE_API_KEY_PATH}"
      else
        API_KEY_FILE="${NOTARY_TMP_DIR}/notary-key.p8"
        decode_base64_p8_to_temp "${API_KEY_FILE}"
      fi
      NOTARY_AUTH_ARGS=(--key "${API_KEY_FILE}" --key-id "${APPLE_API_KEY_ID}" --issuer "${APPLE_API_ISSUER_ID}")
      ;;
    profile)
      NOTARY_AUTH_ARGS=(--keychain-profile "${NOTARY_PROFILE}")
      ;;
    apple-id)
      NOTARY_AUTH_ARGS=(--apple-id "${APPLE_ID}" --team-id "${APPLE_TEAM_ID}" --password "${APPLE_APP_SPECIFIC_PASSWORD}")
      ;;
  esac

  submit_notary "${ZIP_PATH}" "app-zip" "${NOTARY_AUTH_ARGS[@]}"
  xcrun stapler staple "${APP_OUT}"
  xcrun stapler validate "${APP_OUT}"
  rm -f "${ZIP_PATH}"
  ditto -c -k --sequesterRsrc --keepParent "${APP_OUT}" "${ZIP_PATH}"

  create_dmg
  codesign --force --sign "${DEVELOPER_ID_APP}" --timestamp "${DMG_PATH}"
  submit_notary "${DMG_PATH}" "dmg" "${NOTARY_AUTH_ARGS[@]}"
  xcrun stapler staple "${DMG_PATH}"
  xcrun stapler validate "${DMG_PATH}"

  spctl --assess --type execute --verbose=4 "${APP_OUT}"
  NOTARIZED_BOOL="true"
else
  create_dmg
  echo "==> 6/6 Skipping notarization (mode=${SIGNING_MODE})."
fi

(cd "${DIST_DIR}" && shasum -a 256 "${ZIP_NAME}" > "${ZIP_NAME}.sha256")
(cd "${DIST_DIR}" && shasum -a 256 "${DMG_NAME}" > "${DMG_NAME}.sha256")

ZIP_SHA256="$(awk '{print $1}' "${ZIP_PATH}.sha256")"
DMG_SHA256="$(awk '{print $1}' "${DMG_PATH}.sha256")"
UNSIGNED_BOOL="$([[ "${UNSIGNED}" -eq 1 ]] && echo "true" || echo "false")"

/usr/bin/python3 - "${METADATA_PATH}" "${VERSION}" "${TAG}" "${ZIP_NAME}" "${ZIP_PATH}" "${ZIP_SHA256}" "${DMG_NAME}" "${DMG_PATH}" "${DMG_SHA256}" "${SIGNING_MODE}" "${NOTARIZED_BOOL}" "${UNSIGNED_BOOL}" <<'PY'
import json, sys
(
    dest,
    version,
    tag,
    zip_name,
    zip_path,
    zip_sha256,
    dmg_name,
    dmg_path,
    dmg_sha256,
    signing_mode,
    notarized_str,
    unsigned_str,
) = sys.argv[1:13]
payload = {
    "version": version,
    "tag": tag,
    "zip_name": zip_name,
    "zip_path": zip_path,
    "zip_sha256": zip_sha256,
    "sha256": zip_sha256,
    "dmg_name": dmg_name,
    "dmg_path": dmg_path,
    "dmg_sha256": dmg_sha256,
    "signing_mode": signing_mode,
    "notarized": notarized_str == "true",
    "unsigned": unsigned_str == "true",
}
with open(dest, "w", encoding="utf-8") as fh:
    json.dump(payload, fh, indent=2, ensure_ascii=False)
    fh.write("\n")
PY

echo "Release artifacts ready (${SIGNING_MODE}, notarized=${NOTARIZED_BOOL}):"
echo "  ${APP_OUT}"
echo "  ${ZIP_PATH} (${ZIP_SHA256})"
echo "  ${DMG_PATH} (${DMG_SHA256})"
echo "  ${METADATA_PATH}"
