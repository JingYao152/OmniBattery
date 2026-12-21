# OWNERS — Module Ownership & Review Routing

遵循 Google `OWNERS` 代码所有权模型，确保并行 Agent 泳道边界清晰、契约文件受控变更。

## Global Frozen Contract Owners (Lease Required)
- `Cargo.toml`, `deny.toml` — Architecture Lead (`lease:root-build`)
- `crates/omnibattery-core/include/**` — FFI ABI Contract (`lease:ffi-header`)
- `macos/Shared/UnifiedBatteryModels.swift`, `macos/Shared/AppGroupStore.swift` — Cross-Target Data Contract (`lease:shared-schema`)
- `macos/project.yml` — XcodeGen Build Graph (`lease:xcodegen`)

## Parallel Lane Directory Ownership
- `crates/hub-core-fork/**` — **Lane A (`lane-a-hid-24g-drivers`)**: 2.4GHz USB HID vendor protocols, `UsagePage >= 0xFF00` zero-TCC guard, 30s power-cycle scanner.
- `crates/omnibattery-core/src/**` — **Lane B (`lane-b-idevice-live-poller`)**: `idevice` USB/Wi-Fi `usbmuxd` session management, Apple Watch 180s charging tracker, C-FFI aggregation worker.
- `macos/OmniBatteryApp/{Bridge,Collectors,Store}/**` — **Lane C (`lane-c-macos-power-bt-store`)**: `AppleSmartBattery`/SMC, L0 zero-TCC Bluetooth, L1 Continuity BLE, external `headsetcontrol` subprocess bridge, `@MainActor` dashboard store.
- `macos/Shared/DesignSystem/**`, `macos/OmniBatteryApp/Views/**`, `macos/OmniBatteryWidget/**` — **Lane D (`lane-d-apple-hig-experience`)**: Apple HIG native design tokens, Control Center translucent cards, ring gauges, Settings, and Sonoma/Sequoia WidgetKit families.
