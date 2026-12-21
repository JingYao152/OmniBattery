# Contributing to OmniBattery (Google SWE Engineering Practices)

## 1. Engineering Philosophy
- **Spec Before Code**: Every non-trivial feature starts as an OpenSpec change under `openspec/changes/<id>/` (or an ADR under `docs/adr/` when altering architectural invariants).
- **Small, Self-Contained CLs**: One worktree branch addresses one cohesive OpenSpec task group inside a single ownership lane (`OWNERS.md`).
- **Zero Undocumented Public APIs**:
  - Rust crates compile under `#![deny(missing_docs)]` and `RUSTDOCFLAGS="-D warnings"`.
  - C headers document pointer ownership, nullability, and thread safety via Doxygen blocks.
  - Swift types and UI components use Apple DocC (`///`) comments and explicit Swift 6 strict concurrency annotations (`Sendable`, `actor`, `@MainActor`).

## 2. Commit Message Convention (Conventional Commits)
Format: `<type>(<lane-or-scope>): <imperative summary>`

Examples:
- `feat(hid-24g): add Compx 0x3554 live HID polling loop on 0xFF02`
- `feat(apple-ui): implement Control Center translucent ring gauge strip`
- `docs(adr): record dual-process unsandboxed host + sandboxed widget decision`

## 3. Pre-Submit Checklist (`./scripts/verify-all.sh`)
Before requesting an independent read-only review or merging into `main`, run:

```bash
./scripts/verify-all.sh
```

All 6 gates MUST exit `0`:
1. `openspec validate --all --strict`
2. `cargo test --workspace --all-features`
3. `RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps`
4. SPDX Permissive License & Zero-HTTP-Crate dependency audit
5. `xcodegen generate` + Swift 6 Release build (`OmniBattery.app` + `OmniBatteryWidgetExtension.appex`)
6. Mach-O `otool -L` & `nm -u` zero-telemetry symbol audit
