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

def spdx_satisfied(expr: str) -> bool:
    expr = expr.strip()
    if not expr:
        return False
    # Evaluate top-level AND clauses; each clause may be a parenthesized OR disjunction.
    # Replace parenthesized (A OR B) groups iteratively from innermost outward.
    def eval_simple(s: str) -> bool:
        s = s.strip()
        if " AND " in s:
            return all(eval_simple(part) for part in s.split(" AND "))
        if " OR " in s:
            return any(part.strip() in ALLOWED for part in s.split(" OR "))
        return s in ALLOWED

    cur = expr
    while "(" in cur:
        cur = re.sub(
            r"\(([^()]+)\)",
            lambda m: "__OK__" if eval_simple(m.group(1)) else "__BAD__",
            cur,
        )
    ALLOWED_EXT = ALLOWED | {"__OK__"}
    def eval_final(s: str) -> bool:
        s = s.strip()
        if " AND " in s:
            return all(eval_final(part) for part in s.split(" AND "))
        if " OR " in s:
            return any(part.strip() in ALLOWED_EXT for part in s.split(" OR "))
        return s in ALLOWED_EXT

    return eval_final(cur)

out = subprocess.check_output(["cargo", "metadata", "--format-version", "1"], text=True)
meta = json.loads(out)
bad_lic = []
bad_http = []
for pkg in meta["packages"]:
    lic = (pkg.get("license") or "")
    if not spdx_satisfied(lic):
        bad_lic.append((pkg["name"], pkg["version"], lic))
    if pkg["name"] in {"reqwest", "ureq", "hyper", "curl"}:
        bad_http.append(pkg["name"])

print(f"      Packages audited: {len(meta['packages'])}, Non-permissive SPDX: {len(bad_lic)}, HTTP crates: {len(bad_http)}")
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
