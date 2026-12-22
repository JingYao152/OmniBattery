# Tasks: `ble-accessory-power-sources`

- [x] 1. Extend `macos/OmniBatteryApp/Collectors/SystemBTCollector.swift` with L0 `IOPSCopyPowerSourcesByType(4)` accessory collection, `pmset -g accps` fallback parsing, and `SPBluetoothDataType` connected-device MAC + `device_minorType` enrichment/merge.
- [x] 2. Extend `macos/OmniBatteryApp/Collectors/MacPowerCollector.swift` (`PowerNotificationSession`) and `BatteryDashboardStore.swift` trailing power-event debounce with Darwin `com.apple.system.accpowersources.{source,percent}` notifications for instant BLE connect/disconnect refresh.
- [x] 3. Add behavioral unit test #14 in `macos/Tests/OmniBatteryBehaviorTests.swift` covering `AULA-S99-5.2-1` accessory dictionary parsing, composite-keyboard category correction, AirPods `parts` preservation, and `pmset -g accps` fallback.
- [x] 4. Pass `./scripts/verify-all.sh` (7/7 exit 0), pass independent read-only review (0 P0/P1), merge to `main`, archive OpenSpec change, hot-install `~/Applications/OmniBattery.app`, and verify live `snapshot.v1.json` shows `AULA-S99-5.2-1` at `86%` `.keyboard`.
