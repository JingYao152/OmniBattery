# Technical Design: `auto-device-name-recognition`

## 1. Zero-TCC, Zero-Network & Frozen-Contract Invariants
- **100% Offline & Zero TCC**: All recognition heuristics run deterministically in-memory over existing USB HID descriptors, `hid-cache.v1.json`, `hub-core-fork` static driver catalogs, and `SPBluetoothDataType -json` metadata (`0` network symbols, `0` new subprocesses, `0` TCC prompts).
- **Frozen Shared Contracts Untouched**: `crates/omnibattery-core/include/omnibattery_core.h`, `macos/Shared/UnifiedBatteryModels.swift`, `macos/Shared/AppGroupStore.swift`, `Cargo.toml`, `deny.toml`, and `macos/project.yml` remain 100% unmodified.

## 2. Rust HID & Companion Cable Model Recognition (`crates/omnibattery-core/src/device_naming.rs`)
1. **OEM Chip Vendor Filtering (`is_oem_chip_vendor` / `strip_leading_oem_vendor`)**:
   - Recognizes non-consumer IC manufacturers (`compx`, `by tech`, `sinowealth`, `sonix`, `telink`, `beken`, `holtek`, `semico`, `nordic`, `nordic semiconductor`, `pixart`, `weltrend`, `evision`, `usb`, `generic`).
   - Prevents prepending OEM vendor strings to `dev.product` and strips leading OEM tokens embedded inside USB product strings (e.g. `"compx VGN F1 PRO MAX"` -> `"VGN F1 PRO MAX"`), while preserving genuine consumer peripheral brands (`Razer`, `Logitech`, `Keychron`, `ASUS`, `Sony`, `CHERRY`, `Corsair`, `ELECOM`, `8BitDo`, `Audeze`, `Pulsar`, `VGN`, `VXE`, `ATK`, `MCHOSE`, `AULA`, `NuPhy`, `Lofree`, `Akko`, `Rapoo`, `LAMZU`, `WLmouse`, `ZOWIE`).
2. **Catalog & Paired Wired Upgrade Hierarchy (`resolve_hid_model_name`)**:
   - Priority 1: Custom `Generic` rule `device_label` (when `matched_driver == None` or `"generic"` and non-empty).
   - Priority 2: Paired wired companion model name (either live `paired_wired_dev` or persisted `HidCacheStore` entry matched via `KNOWN_CABLE_PAIRS` / same device key) whenever its cleaned label is specific (non-generic) and more informative than the receiver's raw USB descriptor (e.g. `0x3554:0xF506` `"VGN F1 PRO MAX"` upgrades `0x3554:0xF503` `"VGN Mouse 2.4G Receiver"` -> `"VGN F1 PRO MAX"`).
   - Priority 3: Built-in `hub-core-fork` catalog lookup (`table::find(dev)` `entry.family` / cleaned `entry.name`, `cable::family_of_live` `family:*`, and `razer_devices::RAZER_DEVICES` Title-Cased model name) when the USB descriptor is empty or generic (`"2.4G Wireless Receiver"`, `"2.4G Wireless Device"`, `"USB Receiver"`, `"Wireless Dongle"`, `"Unknown device"`, etc.).
   - Priority 4: Cleaned USB product descriptor stripping trailing dongle suffixes (`"2.4G Wireless Receiver"`, `"2.4G Receiver"`, `"Wireless Receiver"`, `"USB Receiver"`, `"1K/4K/8K Dongle"`) only when a non-generic brand/model stem remains (e.g. `"VGN Mouse 2.4G Receiver"` -> `"VGN Mouse"`, while standalone `"2.4G Wireless Device"` remains intact).

## 3. Swift Cross-Transport & BLE Recognizer (`macos/Shared/DesignSystem/DeviceNameRecognizer.swift`)
- Pure `Sendable` enum safe across `@MainActor` UI and non-isolated `WidgetKit` timeline providers:
  - **BLE Suffix & Brand-Hyphen Normalization (`cleanHardwareName`)**:
    - Normalizes `\u{00A0}` to ASCII space; preserves personalized Apple names (`"…的…"`, `"…'s …"`) and clean model strings (`"EDIFIER W820NB 双金标版"`, `"WH-1000XM5"`).
    - Strips BLE multi-host & version suffixes (`-5.2-1`, `-5.0-2`, ` 5.0`, ` BT5.0`, `-BT1`, `_BLE`, `-BLE`, ` (BLE)`, and trailing slot `-1`/`-2`/`-3` on multi-word/known-brand peripherals) and normalizes `BRAND-MODEL` hyphens for known brands (`"AULA-S99-5.2-1"` -> `"AULA S99"`, `"AULA-F87Pro 5.0"` -> `"AULA F87Pro"`).
  - **Cross-Transport `SPBluetoothDataType` VID:PID Catalog (`extractBluetoothVIDPIDCatalog`)**:
    - Extracts unambiguous `"0xVID:0xPID" -> cleanModelName` mappings from `device_connected` and `device_not_connected` (excluding shared Apple VIDs `0x004C` / `0x05AC` to avoid clone collisions, and dropping any VID:PID mapped to multiple distinct model names).
    - Cached inside `SystemBTCollector` (`latestVIDPIDModelCatalog`) and merged into `DevicePresentationPreferences.recognizedHardwareNames` during `BatteryDashboardStore` refresh passes.
  - **Unknown 2.4GHz Scanner Candidate Naming (`recognizeScannerCandidateName`)**:
    - Resolves `0xVID:0xPID` against `recognizedHardwareNames` first (e.g. `0x1A2C:0x7FFF` -> `"AULA S99"`), then cleaned USB product string, then curated USB Vendor ID brand + localized category label (`Keychron`, `VGN`, `ATK`, `MCHOSE`, `LAMZU`, `WLmouse`, `Pulsar`, `Logitech`, `Razer`, `ASUS ROG`, `CHERRY`, `8BitDo`).

## 4. UI Auto-Fill Flows
1. **`AppleGlassDeviceCard` Inline Rename**:
   - Adds backward-compatible `recognizedName: String? = nil`.
   - Entering inline rename (`enterInlineRenameFocus()`) pre-fills `draftAlias` with `currentAlias` if non-empty, otherwise pre-fills the recognized clean model name (`effectiveRecognizedName`) so users can press `Return` immediately or refine in place.
   - Displays a compact `sparkles` button (`自动识别并填写` / `Auto-Fill`) whenever `draftAlias` differs from `effectiveRecognizedName`, while showing raw `device.displayName` in the caption line.
2. **`ReceiverCandidateRow` & `UnknownDeviceScanSheet` / `ReceiverScannerSettingsSection`**:
   - Embeds an inline rounded `TextField` pre-filled with the auto-recognized candidate device name, paired with a `sparkles` auto-fill button (and `"已自动识别"` / `"Auto-filled"` hint when upgraded from a generic receiver string).
   - Clicking `绑定` / `Bind` (or pressing `Return`) forwards the trimmed filled label to `store.bindCustomHIDCandidate(raw, deviceLabel: label)` and `preferences.saveBoundHIDRule(...)`.
