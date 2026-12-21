# Tasks: `cold-start-asleep-cache`

## 1. OpenSpec & Lease Governance
- [x] Read GemBridge `collab_board` handoff (`seq=120`), `AGENTS.md`, and `OWNERS.md`.
- [x] Claim advisory lease on `macos/Shared/UnifiedBatteryModels.swift` (`lse_7e78f555e31a`).
- [x] Spawn isolated worktree `../OmniBattery-worktrees/cold-start-asleep-cache` (`antigravity/feat/cold-start-asleep-cache`).
- [x] Author and strictly validate `openspec/changes/cold-start-asleep-cache` (`openspec validate cold-start-asleep-cache --strict`).

## 2. Rust Core (`crates/omnibattery-core`)
- [x] Add `hid_cache.rs` atomic JSON persistence store (`version: 1`, same-dir temp file + `rename`, change/throttle gating, corrupt-file fallback) with `#![deny(missing_docs)]` Rustdoc.
- [x] Extend `EngineConfigPayload` with `#[serde(default, rename = "cachePath")] pub cache_path: Option<String>` and wire warm-start preload + awake-reading atomic persistence into `hid-poller`.
- [x] Add `#[serde(default = "default_true", rename = "hasKnownReading")] pub has_known_reading: bool` to `UnifiedDeviceSnapshot` and update all constructors.
- [x] Update `build_hid_snapshots_from_cache` (and timestamp-aware builder) to emit `has_known_reading: false` light-sleep placeholders when `cached.is_online && cached.is_asleep && cached.last_reading.is_none()`.
- [x] Add Rust unit tests covering cold-start asleep placeholder, atomic cache persistence + restart hydration, throttling, corrupt cache degradation, and legacy JSON decoding.

## 3. Swift 6 Bridge & Apple HIG Frontend (`macos/`)
- [x] Extend `UnifiedDeviceSnapshot` (`macos/Shared/UnifiedBatteryModels.swift`) with `public var hasKnownReading: Bool = true`, backward-compatible custom `Decodable`, and default-argument initializer.
- [x] Inject `AppGroupStore.containerURL().appendingPathComponent("hid-cache.v1.json").path` as `cachePath` in `RustCoreBridge.swift`.
- [x] Guard all low-battery alert/filter/sort/tint paths against `!device.hasKnownReading` (`MenuBarPopoverView`, `OmniBatteryApp`, `BatteryDashboardStore`, `DevicePresentationPreferences`, `PinnedMenuBarStatusController`, `OmniBatteryWidget`, `AppleDesignTokens`).
- [x] Implement Apple HIG cold-start light-sleep placeholder UI (`.secondary.opacity(0.25)` zero-fill track, `"—"` readout with `.contentTransition(.numericText())`, `moon.zzz.fill`, `"已连接接收器 · 浅休眠待唤醒"` capsule) across `AppleBatteryComponents` and `OmniBatteryWidget`.
- [x] Run Swift 6 unit verification for legacy snapshot decoding and low-battery exemption.

## 4. Verification, Review, Merge & Live Host Check
- [x] Pass `./scripts/verify-all.sh` (6/6 gates EXIT 0) and `openspec validate --all --strict` in worktree.
- [ ] Complete independent read-only code review (0 P0/P1 findings).
- [ ] Merge into `main` (`--no-ff`), run `openspec archive -y cold-start-asleep-cache`, clean up worktree & branch, release single `lease_id`, and re-verify `./scripts/verify-all.sh` on `main`.
- [ ] Reinstall `~/Applications/OmniBattery.app` via `./scripts/install-local.sh`, verify live `snapshot.v1.json` contains `0x3554:0xF503` as `asleep` + `hasKnownReading: false`, and post completion summary to GemBridge `collab_board`.
