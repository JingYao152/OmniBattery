# Third-Party Open-Source Notices

`OmniBattery` incorporates or adapts permissively licensed code and protocol definitions from the following upstream projects. No GPL, LGPL, or AGPL code is linked into or bundled with `OmniBattery`.

1. **battery-hub/battery-hub (`rust/hub-core`)**
   - URL: https://github.com/battery-hub/battery-hub
   - License: MIT
   - Scope: Pruned 2.4GHz USB HID vendor driver layer (`crates/hub-core-fork`).

2. **jkcoxson/idevice**
   - URL: https://github.com/jkcoxson/idevice
   - License: MIT
   - Scope: Minimal feature-gated `usbmuxd`, `diagnostics_relay`, `companion_proxy`, and `heartbeat` client in `crates/omnibattery-core`.

3. **ruabmbua/hidapi-rs & libusb/hidapi**
   - URL: https://github.com/ruabmbua/hidapi-rs
   - License: MIT / BSD-3-Clause
   - Scope: Cross-platform HID device enumeration and vendor report transport.

4. **dolfbarr/keychron-battery**
   - URL: https://github.com/dolfbarr/keychron-battery
   - License: MIT
   - Scope: Keychron `0x3434:0xD030` Feature Report `0x51 -> 0x52` protocol adaptation.

5. **darrylmorley/whatbattery**
   - URL: https://github.com/darrylmorley/whatbattery
   - License: MIT
   - Scope: Apple Silicon `AppleSmartBattery` health math (`NominalChargeCapacity / DesignCapacity`) and SMC rail key conventions.

6. **Mohit-Sharma-ML/voltio (`PowerCore`)**
   - URL: https://github.com/Mohit-Sharma-ML/voltio
   - License: MIT
   - Scope: Apple Continuity BLE (`0x004C` / `0x07`) and GATT `0x180F` parser design reference.

7. **AprilNEA/OpenLogi**
   - URL: https://github.com/AprilNEA/OpenLogi
   - License: Dual MIT / Apache-2.0 (used under MIT)
   - Scope: macOS `IsSecureEventInputEnabled()` guard for Logitech BLE HID++ (`0xFF43`) vs Bolt (`0xFF00`).
