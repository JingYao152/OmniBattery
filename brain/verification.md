# Verification & Acceptance Evidence — OmniBattery

Back to [[index]] | Principles: [[principles/prove-it-works]], [[principles/boundary-discipline]]

Full verification procedures & Feature Map live in `.agents/skills/verify-omnibattery/SKILL.md`.

## 1. Static Zero-Write Review Checks (Safe for Independent Reviewers)
Read-only checks that never mutate source files, lockfiles, Xcode projects, or release bundles:
1. Governance & Brain integrity:
   ```bash
   ./scripts/check-brain-integrity.sh --mode project
   ```
2. OpenSpec strict spec & change validation:
   ```bash
   openspec validate --all --strict
   ```
3. Rust check-only compilation & formatting diff check (no `--fix` or file mutation):
   ```bash
   cargo fmt --all -- --check
   ```
4. Homebrew Cask updater offline self-test:
   ```bash
   ./scripts/update-cask.sh --self-test
   ```

## 2. Isolated Execution Verification (Run by Worker in Isolated Worktree)
Commands that compile targets or produce temporary test/build artifacts inside the worker's isolated worktree (aligned with CI; reviewers verify raw outputs and commit SHA rather than re-running mutating builds):
1. Full Google SWE 8-gate presubmit suite (Poteto governance, OpenSpec `--strict`, Rust workspace tests, Rustdoc `-D warnings`, SPDX & zero-HTTP crate audit, Universal Rust + Swift 6 Release build, `OmniBatteryBehaviorTests`, and Mach-O zero-telemetry / zero-external-dylib audit):
   ```bash
   ./scripts/verify-all.sh
   ```
2. Targeted Rust crate check & unit tests (including `--no-default-features` safety):
   ```bash
   cargo check --workspace --no-default-features
   cargo test --workspace --all-features
   RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps --all-features
   ```
3. Release packaging & full release preflight artifact audit (when touching `scripts/`, `packaging/`, or `macos/project.yml`):
   ```bash
   ./scripts/release.sh --unsigned --skip-tests
   ./scripts/preflight-release.sh
   ```

## 3. Implementation & Release Mutation Operations
Commands that format source files, regenerate `macos/OmniBattery.xcodeproj`, hot-install the local app bundle, or sign/package distributions — strictly limited to implementation or human-approved release phases (frozen contracts require a GembridgeCF `collab_board` lease first):
1. Rust formatting & XcodeGen project regeneration:
   ```bash
   cargo fmt --all
   (cd macos && xcodegen generate)
   ```
2. Local hot-install to `~/Applications/OmniBattery.app`:
   ```bash
   ./scripts/install-local.sh
   ```
3. Unsigned or Developer ID signed release archiving (`.zip` + `.dmg`):
   ```bash
   ./scripts/release.sh --unsigned --skip-tests
   ```

## 4. Interactive & Behavioral Acceptance Evidence Matrix
For user-facing macOS UI, WidgetKit, or hardware collector changes, bind concrete success evidence to `verified_commit_sha` (never rely on failure-only traces or skipped tests):

| Scenario | Required Evidence |
| :--- | :--- |
| Full presubmit quality & security gate | `./scripts/verify-all.sh` exiting `0` (`ALL 8 PRESUBMIT GATES PASSED`), reporting passing Rust & Swift 6 behavioral test counts, `0` Rustdoc warnings, `0` HTTP crates, `0` outbound network symbols, and `0` third-party `.dylib` links |
| HID / Continuity BLE / `idevice` collector change | Passing unit & behavioral tests + sanitized `snapshot.v1.json` / `idevice-cache.v1.json` or diagnostic polling evidence (redacting serials/IPs where sensitive) |
| MenuBarExtra / Settings / WidgetKit UI change | Passing `OmniBatteryBehaviorTests` + macOS menu-bar popover or Widget screenshot evidence |
| Release & Homebrew Cask pipeline | `./scripts/release.sh --unsigned --skip-tests`, `./scripts/preflight-release.sh`, and `./scripts/update-cask.sh --self-test` all exiting `0` |
