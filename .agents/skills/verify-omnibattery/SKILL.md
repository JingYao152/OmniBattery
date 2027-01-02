---
name: verify-omnibattery
description: Project-local verification skill and Feature Map for JingYao152/OmniBattery. Use to run Doctor preflight, Poteto governance & OpenSpec checks, the 8-gate Rust/C-FFI/Swift 6 presubmit suite, Mach-O zero-telemetry audits, and unsigned release preflight with concrete runtime evidence.
---
# Verify OmniBattery

Verified Baseline SHA: `93170661c6b39eb2c4eb5f4aa6f7074f4ca65e55`

Aligned with the 3-tier verification structure in `brain/verification.md`.

## Launch

Target checkout: `/Users/jingyao/Workspace/10-projects/coding/OmniBattery` (branch `main`).

All unit, Rustdoc, SPDX/zero-HTTP, Universal Rust static-library, Swift 6 Release build, behavioral test, and Mach-O security gates run offline with zero background daemons or outbound network access required.

## Doctor

Run fast preflight checks before driving any journey. Fail loudly if any required toolchain or manifest is missing:

```bash
cd /Users/jingyao/Workspace/10-projects/coding/OmniBattery
python3 --version && cargo --version && rustc --version && swiftc --version && xcodebuild -version && xcodegen --version && openspec --version
rustup target list --installed | grep -E '^(aarch64-apple-darwin|x86_64-apple-darwin)$' | wc -l | grep -qx '[[:space:]]*2'
test -f Cargo.toml && test -f deny.toml && test -f macos/project.yml && test -f crates/omnibattery-core/include/omnibattery_core.h
```

## Drive

Run only the journeys covering the touched surface, or `./scripts/verify-all.sh` for full L1 sign-off:

- Governance & brain integrity check: `./scripts/check-brain-integrity.sh --mode project`
- OpenSpec strict validation: `openspec validate --all --strict`
- Fast Rust workspace check (including no-default-features) & tests: `cargo check --workspace --no-default-features && cargo test --workspace --all-features`
- Rustdoc zero-warning gate: `RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps --all-features`
- Full Google SWE 8-gate presubmit suite (governance + OpenSpec + Rust tests + Rustdoc + SPDX/zero-HTTP + Universal Rust/Swift 6 Release build + `OmniBatteryBehaviorTests` + Mach-O zero-telemetry/zero-dylib audit): `./scripts/verify-all.sh`
- Unsigned Universal release archive & preflight audit (when touching `scripts/`, `packaging/`, or release workflows): `./scripts/release.sh --unsigned --skip-tests && ./scripts/preflight-release.sh`
- Homebrew Cask updater offline self-test: `./scripts/update-cask.sh --self-test`

## Evidence

Require exit code `0` on every executed command and record:

- Exact command run, exit code, and concise stdout summary (brain file count with 0 broken links/orphans, OpenSpec validation count, Rust & Swift 6 behavioral test counts, `0` Rustdoc warnings, `Non-permissive SPDX: 0`, `HTTP crates: 0`, `Network symbols: 0`, `Third-party dylibs: 0`).
- For `macos/` UI or WidgetKit changes, attach menu-bar popover / settings / widget screenshot proof.
- For `crates/` HID, BLE, or `idevice` collector changes, attach passing parser/worker unit test output and sanitized `snapshot.v1.json` state proof when applicable.
- Never treat skipped runs, timeouts, or static code inspection as runtime proof.

## Cleanup

`./scripts/verify-all.sh` cleans up `macos/build` automatically on pass. If an interrupted build or release preflight left temporary build artifacts in the checkout, remove only explicit project build outputs (never run wildcard `/tmp` deletion or touch `~/Library/Application Support/OmniBattery`):

```bash
rm -rf /Users/jingyao/Workspace/10-projects/coding/OmniBattery/macos/build /Users/jingyao/Workspace/10-projects/coding/OmniBattery/dist
```

## Feature Map

| Journey / Surface | Entry Point | Drive Command | Expected Evidence |
| :--- | :--- | :--- | :--- |
| Governance & brain integrity | `AGENTS.md`, `brain/` | `./scripts/check-brain-integrity.sh --mode project` | Exit code `0` with 20 brain files, 0 broken links, 0 orphans, 7 core skills clean |
| OpenSpec specs & active changes | `openspec/` | `openspec validate --all --strict` | Exit code `0` across all specs and active changes |
| Rust HID & `idevice` core crates | `crates/hub-core-fork/`, `crates/omnibattery-core/` | `cargo check --workspace --no-default-features && cargo test --workspace --all-features` | Exit code `0` with all workspace unit & integration tests passing |
| Rustdoc public API completeness | `crates/*/src/lib.rs` | `RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps --all-features` | Exit code `0` with 0 missing-doc or broken-link warnings |
| Full 8-gate presubmit & Mach-O audit | `scripts/verify-all.sh` | `./scripts/verify-all.sh` | Exit code `0` (`ALL 8 PRESUBMIT GATES PASSED`), Swift 6 tests pass, `Network symbols: 0`, `Third-party dylibs: 0` |
| Release archive & preflight audit | `scripts/release.sh`, `scripts/preflight-release.sh` | `./scripts/release.sh --unsigned --skip-tests && ./scripts/preflight-release.sh` | Exit code `0` with verified Universal `.zip`/`.dmg` artifacts and metadata |
| Homebrew Cask updater | `scripts/update-cask.sh` | `./scripts/update-cask.sh --self-test` | Exit code `0` with offline Cask self-test passing |
