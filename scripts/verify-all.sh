#!/usr/bin/env bash
# Google SWE Deterministic Presubmit Verification Suite for OmniBattery.
# Every parallel agent lane MUST execute this script and observe exit code 0 before review/merge.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

echo "[1/8] Poteto Governance & Brain Integrity Gate..."
./scripts/check-brain-integrity.sh --mode project

echo "[2/8] OpenSpec Strict Validation (Specs & Active Parallel Changes)..."
openspec validate --all --strict

echo "[3/8] Rust Workspace Unit & Integration Tests..."
cargo test --workspace --all-features

echo "[4/8] Rustdoc Completeness & Broken-Link Gate (-D warnings)..."
RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps --all-features

echo "[5/8] SPDX Permissive License & Zero-HTTP-Crate Dependency Audit..."
python3 - << 'PY'
import json, re, subprocess

ALLOWED = {
    "MIT",
    "Apache-2.0",
    "Apache-2.0 WITH LLVM-exception",
    "BSD-2-Clause",
    "BSD-3-Clause",
    "ISC",
    "Unicode-3.0",
    "Zlib",
    "Unlicense",
}

FIRST_PARTY_ALLOWED = ALLOWED | {"LicenseRef-MITNC-1.0"}

out = subprocess.check_output(["cargo", "metadata", "--format-version", "1"], text=True)
meta = json.loads(out)
ws_members = set(meta.get("workspace_members", []))

def spdx_satisfied_for(expr: str, allowed_set: set[str]) -> bool:
    expr = expr.strip()
    if not expr:
        return False
    def eval_simple(s: str) -> bool:
        s = s.strip()
        if " AND " in s:
            return all(eval_simple(part) for part in s.split(" AND "))
        if " OR " in s:
            return any(part.strip() in allowed_set for part in s.split(" OR "))
        return s in allowed_set

    cur = expr
    while "(" in cur:
        cur = re.sub(
            r"\(([^()]+)\)",
            lambda m: "__OK__" if eval_simple(m.group(1)) else "__BAD__",
            cur,
        )
    allowed_ext = allowed_set | {"__OK__"}
    def eval_final(s: str) -> bool:
        s = s.strip()
        if " AND " in s:
            return all(eval_final(part) for part in s.split(" AND "))
        if " OR " in s:
            return any(part.strip() in allowed_ext for part in s.split(" OR "))
        return s in allowed_ext

    return eval_final(cur)

bad_lic = []
bad_http = []
for pkg in meta["packages"]:
    lic = (pkg.get("license") or "")
    target_allowed = FIRST_PARTY_ALLOWED if pkg["id"] in ws_members else ALLOWED
    if not spdx_satisfied_for(lic, target_allowed):
        bad_lic.append((pkg["name"], pkg["version"], lic))
    if pkg["name"] in {"reqwest", "ureq", "hyper", "curl"}:
        bad_http.append(pkg["name"])

print(f"      Packages audited: {len(meta['packages'])}, Non-permissive SPDX: {len(bad_lic)}, HTTP crates: {len(bad_http)}")
if bad_lic:
    raise SystemExit(f"SPDX license violation: {bad_lic}")
if bad_http:
    raise SystemExit(f"Zero-telemetry HTTP crate violation: {bad_http}")
PY

echo "[6/8] Building Rust Static Library & Swift 6 macOS Dual-Target App..."
./scripts/build-rust-universal.sh
rm -rf "${ROOT_DIR}/macos/build/DerivedData"
(cd "${ROOT_DIR}/macos" && xcodegen generate)
xcodebuild \
  -project "${ROOT_DIR}/macos/OmniBattery.xcodeproj" \
  -scheme OmniBattery \
  -configuration Release \
  -derivedDataPath "${ROOT_DIR}/macos/build/DerivedData" \
  CODE_SIGNING_ALLOWED=NO \
  build >/dev/null

echo "[7/8] Swift 6 Behavioral Unit Test Suite (OmniBatteryBehaviorTests)..."
SWIFT_TEST_BIN="${ROOT_DIR}/macos/build/OmniBatteryBehaviorTests"
swiftc \
  -swift-version 6 \
  -parse-as-library \
  -target "$(uname -m)-apple-macosx14.0" \
  -I "${ROOT_DIR}/crates/omnibattery-core/include" \
  -L "${ROOT_DIR}/macos/build/rust-universal" \
  -lomnibattery_core \
  -framework AppKit \
  -framework CoreBluetooth \
  -framework CoreFoundation \
  -framework IOKit \
  -framework Security \
  -framework SwiftUI \
  -framework UserNotifications \
  -framework WidgetKit \
  "${ROOT_DIR}/macos/Shared/UnifiedBatteryModels.swift" \
  "${ROOT_DIR}/macos/Shared/AppGroupStore.swift" \
  "${ROOT_DIR}/macos/Shared/History/BatteryHistoryStore.swift" \
  "${ROOT_DIR}/macos/Shared/DesignSystem/OmniL10n.swift" \
  "${ROOT_DIR}/macos/Shared/DesignSystem/AppleDesignTokens.swift" \
  "${ROOT_DIR}/macos/Shared/DesignSystem/AppleBatterySparkline.swift" \
  "${ROOT_DIR}/macos/Shared/DesignSystem/DeviceNameRecognizer.swift" \
  "${ROOT_DIR}/macos/Shared/DesignSystem/DevicePresentationPreferences.swift" \
  "${ROOT_DIR}/macos/OmniBatteryApp/Bridge/RustCoreBridge.swift" \
  "${ROOT_DIR}/macos/OmniBatteryApp/Collectors/AppleEcosystemDiscovery.swift" \
  "${ROOT_DIR}/macos/OmniBatteryApp/Collectors/ContinuityBLECollector.swift" \
  "${ROOT_DIR}/macos/OmniBatteryApp/Collectors/HeadsetCLIBridge.swift" \
  "${ROOT_DIR}/macos/OmniBatteryApp/Collectors/MacPowerCollector.swift" \
  "${ROOT_DIR}/macos/OmniBatteryApp/Collectors/SubprocessRunner.swift" \
  "${ROOT_DIR}/macos/OmniBatteryApp/Collectors/SystemBTCollector.swift" \
  "${ROOT_DIR}/macos/OmniBatteryApp/Notifications/BatteryAlertNotifier.swift" \
  "${ROOT_DIR}/macos/OmniBatteryApp/Store/PeripheralBatteryCacheStore.swift" \
  "${ROOT_DIR}/macos/OmniBatteryApp/Store/BatteryDashboardStore.swift" \
  "${ROOT_DIR}/macos/OmniBatteryApp/Views/SettingsWindowController.swift" \
  "${ROOT_DIR}/macos/Tests/OmniBatteryBehaviorTests.swift" \
  -o "${SWIFT_TEST_BIN}"
"${SWIFT_TEST_BIN}"

echo "[8/8] Mach-O Zero-Telemetry Symbol & Zero-External-Dylib Security Audit..."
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
echo "ALL 8 PRESUBMIT GATES PASSED (EXIT 0)."
