# Change Proposal: `ble-accessory-power-sources`

## Why
Live lab testing with a third-party BLE HID-over-GATT keyboard (`AULA-S99-5.2-1`, `0x1A2C:0x7FFF`, connected over Bluetooth LE) revealed why `OmniBattery` showed no battery card when the keyboard switched to Bluetooth:
- On macOS 14/15+, Apple routes third-party BLE GATT peripheral battery telemetry (`AULA`, `Keychron`, `NuPhy`, `Logitech MX`, BLE gamepads, Apple Pencil, etc.) into `powerd` Accessory Power Sources (`IOPSCopyPowerSourcesByType(4)` / `pmset -g accps`, where `AULA-S99-5.2-1` reports `86%`), while omitting `device_batteryLevelMain` from `system_profiler SPBluetoothDataType -json` and omitting `BatteryPercent` from `IOBluetoothHIDDriver` / `AppleDeviceManagementHIDEventService`.
- Meanwhile, `IOPSCopyPowerSourcesInfo()` only returns Type 3 (Internal Battery + UPS), returning `0` entries on a desktop Mac mini with BLE peripherals attached.
- Furthermore, composite NKRO + MouseKeys BLE keyboards cause macOS `powerd` to tag `"Accessory Category"` as `"Mouse"`, whereas `SPBluetoothDataType -json` carries the authoritative Bluetooth Class/Appearance `"device_minorType": "Keyboard"` and canonical MAC `"DE:8B:59:5B:70:CF"`.

## What Changes
1. **Zero-TCC L0 Accessory Power Source Collection (`macos/OmniBatteryApp/Collectors/SystemBTCollector.swift`)**:
   - Query `IOPSCopyPowerSourcesByType(4)` (`kIOPSSourceOnlyAccessories = 4`) dynamically via `IOKit` `dlsym` (`< 0.3 ms`, zero TCC, zero CoreBluetooth prompt), with a timeout-guarded `/usr/bin/pmset -g accps` text parser fallback if the symbol is unavailable.
   - Extract connected device metadata (`device_address`, `device_minorType`) from `SPBluetoothDataType -json` for *all* `device_connected` entries (even those lacking `device_batteryLevel*`) and cross-reference by trimmed device name to assign canonical `bt:<mac>` IDs and override composite-HID `"Accessory Category": "Mouse"` mislabels with `SPBluetoothDataType`'s authoritative `device_minorType` (e.g. `"Keyboard"` -> `.keyboard`).
   - Merge `SPBluetoothDataType`, `IOPowerSources` accessory readings, and `IORegistry` Magic peripheral readings cleanly while preserving AirPods Left/Right/Case `parts`.
2. **Zero-Latency Accessory Connect/Percent Notifications (`macos/OmniBatteryApp/Collectors/MacPowerCollector.swift`)**:
   - Subscribe `PowerNotificationSession` to Darwin `notify` events `"com.apple.system.accpowersources.source"` and `"com.apple.system.accpowersources.percent"` (canceling tokens cleanly on `stop()`) so switching a keyboard/mouse to Bluetooth immediately updates the menu bar without waiting for the periodic poll timer.
3. **Behavioral Unit Tests (`macos/Tests/OmniBatteryBehaviorTests.swift`)**:
   - Add test #14 verifying `AULA-S99-5.2-1` accessory dictionary parsing, `SPBluetoothDataType` `device_minorType: "Keyboard"` + MAC enrichment, AirPods `parts` preservation on merge, and `pmset -g accps` fallback parsing.

## Impact
- **Frozen Shared Contracts**: Zero changes to frozen contracts (`UnifiedBatteryModels.swift`, `AppGroupStore.swift`, `omnibattery_core.h`, `Cargo.toml`, `project.yml`).
- **Zero TCC / Zero Telemetry**: Zero `CBCentralManager` allocation in L0 mode, zero Bluetooth privacy popups, zero outbound network symbols.
