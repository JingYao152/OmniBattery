# Change Proposal: `wired-charging-cable-merge`

## Why
Live hardware verification in the lab with a physical `Compx VGN F1 PRO MAX` wireless mouse (`2.4G Receiver` `0x3554:0xF503` + `USB-C Charging Cable` `0x3554:0xF506`) and an `AULA S99` 2.4G keyboard (`0x1A2C:0x7FFF`) exposed two issues:

1. **Duplicate Device Cards During Wired USB-C Charging**:
   - When the 2.4G mouse is plugged into the Mac via USB-C to charge while its `0x3554:0xF503` 2.4G receiver remains attached, the mouse shuts down its 2.4G RF link (`CMD_STATUS` `awake = false` -> `PollOutcome::Asleep`) and re-enumerates over USB as `0x3554:0xF506` (`VGN F1 PRO MAX`), which also exposes `0xFF02:0x0002` and reports live charging telemetry (`50%`, `charging = true`, `3867 mV`).
   - `KNOWN_CABLE_PAIRS` previously mapped `0x3554:0xF503` only to `0xF501` (missing `0xF506` and other Compx/family wired PIDs), and `build_hid_snapshots_with_custom_rules` never suppressed the wired companion entry from the output vector when both `dongle` and `wired` had entries in `cached_readings`—resulting in **two cards** (`hid:3554:f503` frozen at pre-charge `20% · asleep`, and `hid:3554:f506` at `50% · charging` mislabeled as `usb_2_4g`).
   - Furthermore, because `hid-cache.v1.json` only updated `hid:3554:f506` during charging, unplugging the charging cable would briefly revert `hid:3554:f503` back to its stale pre-charge `20%` reading until the mouse woke up on 2.4G.
2. **Hardware Boundary Documentation for `0x1A2C:0x7FFF` (`AULA S99` Semico 2.4G Receiver)**:
   - Live IOKit / HID verification confirmed `0x1A2C:0x7FFF` exposes a write-only 64-byte vendor channel (`0xFF01:0x0001`, Interface 2, zero Feature reports) used solely for lighting/handshake frames that never answers status/battery queries (`AA 55 CC 33 0E` or `GetReport`), matching upstream hardware findings; battery telemetry on this keyboard is only exposed in Bluetooth mode.

## What Changes
1. **Family & Explicit Cable-to-Receiver Pairing (`crates/hub-core-fork/src/cable.rs`)**:
   - Register `0x3554:0xF503 <-> 0xF506` (and verified Compx 4K/wired pairs such as `0xF505 <-> 0xF506`, `0xF58A <-> 0xF58C`, `0xF508 <-> 0xF507`, `0xF50D <-> 0xF50F`, `0xFB08 <-> 0xFB09`) in `KNOWN_CABLE_PAIRS`, add multi-match `matching_dongle_pids`, and expose `is_wired_cable_device` / `is_wireless_receiver_device` helpers combining explicit `KNOWN_CABLE_PAIRS`, `family_of` (`cable: Some(true/false)`), and product-string role classification for `SAME_DRIVER_ON_CABLE` families.
2. **Single-Card Wired Charging Fold-In & Post-Unplug Cache Continuity (`crates/omnibattery-core/src/lib.rs`)**:
   - Resolve active `(wired_index -> dongle_index)` pairs in `build_hid_snapshots_with_custom_rules` (requiring unambiguous pairing and refusing false merges when a `SAME_DRIVER_ON_CABLE` receiver is actively awake and discharging another mouse).
   - Suppress the duplicate wired card, keep the receiver's stable canonical `id` (e.g. `hid:3554:f503`, preserving pinned menu-bar items, custom aliases, and 72h sparklines), promote the wired companion's live `Online` reading (`capacityPct`, `voltageMv`, `PresenceState::Online`, `TransportKind::UsbWired`, `ChargingState::Charging` / `Full`, and `lastUpdatedUnix`) onto the unified card, and label standalone wired HID peripherals without an attached dongle as `TransportKind::UsbWired`.
   - Synchronize live wired companion readings (with `charging: false` for post-unplug resting state) into the paired sleeping receiver's in-memory `cached_readings` and persisted `hid-cache.v1.json` entry during `run_regular_hid_poll_cycle` so unplugging the USB-C cable retains the newly charged percentage instead of snapping back to pre-charge cache.
3. **Architecture Spec Hardware Boundary Update (`docs/OmniBattery_Architecture_and_Pruning_Spec.md`)**:
   - Record the lab-verified hardware boundary for `0x1A2C:0x7FFF` (`AULA S99` Semico 2.4G receiver: write-only `0xFF01:0x0001`, 2.4G firmware does not transmit battery telemetry; supported over Bluetooth).

## Impact
- **Frozen Shared Contracts**: Zero changes to `omnibattery_core.h`, `UnifiedBatteryModels.swift`, `AppGroupStore.swift`, `Cargo.toml`, or `macos/project.yml`.
- **Zero TCC / Zero Telemetry**: Preserves `UsagePage >= 0xFF00` filtering, zero network symbols, and 100% offline deterministic tests.
