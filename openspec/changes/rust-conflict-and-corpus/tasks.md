# Tasks: rust-conflict-and-corpus

- [ ] 1. Expose read-only vendor process conflict matching from `crates/hub-core-fork` to `crates/omnibattery-core/src/` on poll failure/timeout without mutating `omnibattery_core.h` or `macos/**`.
- [ ] 2. Add backward-compatible `#[serde(default, skip_serializing_if = "Option::is_none")] pub conflict_process: Option<String>` to Rust device snapshot serialization with unit tests.
- [ ] 3. Add deterministic malformed/truncated/out-of-bounds HID report corpus tests across `crates/hub-core-fork` drivers and declarative table helpers (`#![deny(missing_docs)]` 100% preserved).
- [ ] 4. Run `./scripts/verify-all.sh` (`7/7 EXIT 0`) and commit on `antigravity/feat/rust-conflict-and-corpus`.
