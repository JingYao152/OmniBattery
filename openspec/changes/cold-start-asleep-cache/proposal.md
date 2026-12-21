# Change Proposal: `cold-start-asleep-cache`

## Why
On macOS hosts with 2.4GHz wireless peripherals (such as the `Compx VGN Mouse 2.4G Receiver` `0x3554:0xF503` running on `0xFF02:0x0002`), mice and keyboards automatically enter power-saving light sleep after ~10 seconds of inactivity. When `OmniBattery` launches cold while the wireless peripheral is already napping:
1. The 2.4G receiver replies with a live `CMD_STATUS` asleep frame (`PollOutcome::Asleep`), confirming the dongle is attached and recognized by `DriverRegistry`.
2. Because the in-memory `cached_readings` map has no prior `Reading` (`last_reading == None`), `build_hid_snapshots_from_cache` previously executed `continue` and dropped the device completely—causing the receiver to vanish from both `snapshot.v1.json` and the UI until the user physically touches the mouse.
3. Even after a user wakes the mouse and gets a valid reading, restarting `OmniBattery` lost that cached reading because `cached_readings` existed only in volatile RAM.

## What Changes
1. **Atomic Local 2.4G HID Battery Cache (`crates/omnibattery-core`)**:
   - Extend `EngineConfigPayload` with a backward-compatible optional `cachePath` (`cache_path: Option<String>`).
   - Add a dedicated atomic JSON persistence store (`hid-cache.v1.json`, schema `version: 1`) using same-directory temporary file writes + `std::fs::rename` with change/throttle gating to prevent unnecessary disk I/O.
   - Preload persisted readings into `hid-poller` on startup (silently degrading to an empty cache when missing or malformed) and persist updated readings whenever `PollOutcome::Online(reading)` arrives.
2. **Cold-Start Light-Sleep Placeholder Snapshots (`crates/omnibattery-core` & `macos/Shared`)**:
   - Add backward-compatible `hasKnownReading: bool` (Rust `has_known_reading`, defaulting to `true` when omitted during deserialization) to `UnifiedDeviceSnapshot` in both Rust and Swift.
   - Update `build_hid_snapshots_from_cache` so recognized online receivers in light sleep with `last_reading.is_none()` emit a placeholder `UnifiedDeviceSnapshot` (`hasKnownReading: false`, `capacityPct: 0`, `voltageMv: nil`, `chargingState: .unknown`, `presence: .asleep`) instead of being silently dropped.
   - Inject `AppGroupStore.containerURL().appendingPathComponent("hid-cache.v1.json").path` from `RustCoreBridge`.
3. **Apple HIG Placeholder Rendering & P0 False Low-Battery Alert Guard (`macos/`)**:
   - Exempt `!device.hasKnownReading` devices from every low-battery alert, badge count, filter, red/orange tint, and urgent-sort path (`MenuBarPopoverView.lowBatteryCount`, `OmniBatteryApp.lowestAlertDevice`, `BatteryDashboardStore` low-battery sort, `DeviceFilterCategory.lowBattery`, `PinnedMenuBarStatusController`, and `OmniBatteryWidget`).
   - Render `!device.hasKnownReading` cards/rings/widgets with a neutral `.secondary.opacity(0.25)` zero-fill ring/bar track, `"—"` primary readout with `.contentTransition(.numericText())`, `moon.zzz.fill` micro-badge, and `"已连接接收器 · 浅休眠待唤醒"` status pill/subtitle.

## Impact
- **Frozen Shared Contract**: Adds one backward-compatible field (`hasKnownReading: Bool = true` with custom `Decodable` fallback) to `macos/Shared/UnifiedBatteryModels.swift` under GemBridge advisory lease `lse_7e78f555e31a`.
- **Zero TCC / Zero Telemetry**: Preserves `UsagePage >= 0xFF00` filtering, zero Input Monitoring prompts, zero network symbols, and zero new external crate dependencies.
- **Backward Compatibility**: Older `snapshot.v1.json` payloads without `hasKnownReading` decode cleanly as `hasKnownReading = true`; unit tests passing `cachePath: nil` perform zero host filesystem side effects.
