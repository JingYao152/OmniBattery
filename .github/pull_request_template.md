## Summary & OpenSpec Change Link
- **OpenSpec Change ID**: `openspec/changes/<change-id>`
- **Assigned Parallel Lane**: `lane-a` | `lane-b` | `lane-c` | `lane-d` | `frozen-contract`
- **ADR Reference (if applicable)**: `docs/adr/ADR-XXXX`

## What Changed
- 

## Deterministic Presubmit Output (`./scripts/verify-all.sh`)
- [ ] `openspec validate --all --strict` passed (`0` failures)
- [ ] `cargo test --workspace --all-features` passed
- [ ] `RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps` passed (`0` missing/broken docs)
- [ ] SPDX license & zero-HTTP-crate audit passed (`0` GPL/AGPL, `0` HTTP crates)
- [ ] `xcodebuild -scheme OmniBattery -configuration Release` succeeded under Swift 6.0
- [ ] `otool -L` & `nm -u` verified `NETWORK_SYMBOLS_COUNT=0` and `0` third-party `.dylib`s

## Frozen Contract & TCC Safety Check
- [ ] Touches only files inside the assigned lane in `OWNERS.md` (or holds an active `collab_board` lease)
- [ ] Introduces zero `UsagePage < 0xFF00` HID opens and zero unsolicited TCC prompts
