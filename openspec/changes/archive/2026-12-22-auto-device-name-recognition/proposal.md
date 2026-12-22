# Proposal: Automatic Device Model Name Recognition & UI Auto-Fill (`auto-device-name-recognition`)

## Why
Wireless and multi-mode peripherals frequently expose raw chip vendor strings, generic USB receiver labels, or BLE protocol/channel suffixes instead of the user-facing product model name:
1. **2.4GHz OEM Chip Prefix & Generic Receiver Descriptors**: USB 2.4GHz dongles report OEM radio/MCU vendor strings (such as `Compx`, `BY Tech`, `Sinowealth`, `SONiX`, `Telink`, `Beken`, `Holtek`, `Semico`) alongside generic receiver suffixes (`"Compx VGN Mouse 2.4G Receiver"`, `"2.4G Wireless Device"`, `"2.4G Wireless Receiver"`), even when the exact model name is already available from:
   - A paired USB-C wired charging endpoint (live or persisted in `hid-cache.v1.json`, e.g. `0x3554:0xF506` `"VGN F1 PRO MAX"` paired with `0x3554:0xF503`),
   - Built-in declarative protocol tables (`hub-core-fork` `table::find`, `razer_devices`, `cable::family_of_live`), or
   - Cross-transport Bluetooth pairing metadata (`SPBluetoothDataType` exposing matching `device_vendorID` + `device_productID`, e.g. `0x1A2C:0x7FFF` paired as `"AULA-S99-5.2-1"`).
2. **BLE Multi-Host & Protocol Suffix Noise**: Third-party BLE keyboards and mice append firmware slot/protocol suffixes (such as `"AULA-S99-5.2-1"`, `"AULA-F87Pro 5.0"`, `"NuPhy Air75 V2-BT1"`, `"MX Master 3S BLE"`).
3. **Manual Typing Friction in Inline Rename & Receiver Scanner**:
   - Entering inline rename on `AppleGlassDeviceCard` without a prior custom alias opens an empty `TextField` with no auto-recognized suggestion or one-click auto-fill button.
   - `ReceiverScannerSettingsSection` / `UnknownDeviceScanSheet` binds raw USB descriptor strings (e.g. `"2.4G Wireless Device"`) without pre-filling an editable device name field with the auto-recognized model name.

## What Changes
- **Rust Core Model Name Resolution (`crates/omnibattery-core`)**:
  - Add `crates/omnibattery-core/src/device_naming.rs` implementing deterministic offline model resolution: strips OEM chip vendor noise (`Compx`, `BY Tech`, `Sinowealth`, `SONiX`, `Telink`, `Beken`, `Holtek`, `Semico`, etc.) and redundant receiver suffixes when a brand/model prefix remains; resolves generic receiver descriptors against `hub-core-fork` `table::find`, `razer_devices`, and `cable::family_of_live`; and propagates specific wired companion model names (both live and persisted in `hid-cache.v1.json` via `KNOWN_CABLE_PAIRS`) onto paired 2.4GHz receivers.
  - Wire `device_naming` into `lib.rs`, `cable_merge.rs`, and `unknown_scan.rs` (`ScanByteCandidate` and `UnknownScanCandidate`) with zero changes to `omnibattery_core.h` or frozen shared contracts.
- **Swift Cross-Transport & BLE Name Recognizer (`macos/Shared/DesignSystem/DeviceNameRecognizer.swift`)**:
  - Implement pure `Sendable` `DeviceNameRecognizer` cleaning BLE protocol/slot suffixes (`"AULA-S99-5.2-1"` -> `"AULA S99"`, `"AULA-F87Pro 5.0"` -> `"AULA F87Pro"`), preserving personalized Apple names and clean localized model names (`"EDIFIER W820NB 双金标版"`), extracting unambiguous `"0xVID:0xPID" -> cleanModelName` cross-transport catalogs from `SPBluetoothDataType -json`, and enriching unknown 2.4GHz scanner candidates via VID:PID brand/model lookup.
- **Preferences & Store Wiring (`DevicePresentationPreferences`, `SystemBTCollector`, `BatteryDashboardStore`, `SettingsView`)**:
  - Add backward-compatible `autoRecognizeDeviceNames: Bool` (default `true`) and `recognizedHardwareNames: [String: String]` to `DevicePresentationSnapshot` / `DevicePresentationPreferences`, automatically applying recognized model names across Popover, Menu Bar, Notifications, and `WidgetKit` whenever no manual user alias overrides them, plus a Settings toggle in `SettingsView`.
- **UI Auto-Fill in Inline Rename & Receiver Scanner (`AppleGlassDeviceCard`, `MenuBarPopoverView`, `UnknownDeviceScanSheet`)**:
  - Pre-fill `AppleGlassDeviceCard`'s inline rename `TextField` with the auto-recognized model name when no custom alias is set, add a one-click `sparkles` (`自动识别并填写` / `Auto-Fill`) button, and display raw hardware provenance underneath.
  - Upgrade `ReceiverCandidateRow` in `UnknownDeviceScanSheet.swift` with an auto-recognized, pre-filled editable device name `TextField` and `sparkles` re-fill button that passes the filled label directly into `bindCustomHIDCandidate(_:deviceLabel:)` and `saveBoundHIDRule(_:)`.
