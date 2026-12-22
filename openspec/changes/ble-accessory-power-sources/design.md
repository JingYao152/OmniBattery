# Technical Design: `ble-accessory-power-sources`

## Architecture

### 1. `SystemBTCollector` L0 Accessory Power Sources Integration
- **Primary `IOKit` Path**: Lookup `@convention(c) (Int32) -> Unmanaged<CFTypeRef>?` for `"IOPSCopyPowerSourcesByType"` in `/System/Library/Frameworks/IOKit.framework/IOKit` once and pass `4` (`kIOPSSourceOnlyAccessories`). Iterate `IOPSCopyPowerSourcesList(blob)` + `IOPSGetPowerSourceDescription(blob, source)` for dictionaries with `"Is Present" != false` and valid `Current Capacity` / `Max Capacity`.
- **Fallback `pmset` Path**: When `IOPSCopyPowerSourcesByType` is unavailable, run `/usr/bin/pmset -g accps` (`<= 2s` watchdog) and parse ` -<Name> (id=<id>)\t<pct>%; ...` lines via `parsePmsetAccessoryOutput`.
- **Connected Metadata Enrichment**: `extractConnectedBluetoothMetadata(_ data: Data)` parses `SPBluetoothDataType -> device_connected` into unambiguous `[NormalizedTrimmedName: ConnectedBluetoothMeta(address: String?, minorType: String?)]` (marking ambiguous duplicate names as `nil` so two identically named devices never collide on one MAC).
  - **ID Resolution**: Unambiguous `meta.address` -> `canonicalBluetoothID(from: address)` (`"bt:de:8b:59:5b:70:cf"`); otherwise `"Accessory Identifier"` -> `"bt:acc:<uuid-lower>"`; otherwise `canonicalBluetoothID(from: name)`.
  - **Category Resolution Priority**:
    1. Explicit hardware keyword in `name` (`inferCategory(name: name, minorType: nil, ...)` != `.other`).
    2. Authoritative `SPBluetoothDataType` `meta.minorType` (`"Keyboard"` -> `.keyboard`, `"Mouse"` -> `.mouse`, `"Headphones"` / `"Headset"` -> `.headset`, etc.) — preventing composite NKRO+MouseKeys BLE keyboards like `AULA-S99-5.2-1` from inheriting `powerd`'s `"Accessory Category": "Mouse"`.
    3. `IOPowerSources` `"Accessory Category"` (`"Keyboard"`, `"Trackpad"`, `"Mouse"`, `"Headphones"`, `"Headset"`, `"Game Controller"`, `"Pencil"`).
    4. `.other`.

### 2. Passive Darwin Notifications (`MacPowerCollector`)
- Register `notify_register_dispatch` tokens on `queue` for `"com.apple.system.accpowersources.source"` and `"com.apple.system.accpowersources.percent"` inside `PowerNotificationSession.start()`, forwarding events to `onChange()`, and cancel all registered tokens under lock in `stop()`.
