# Third-Party Open-Source Notices

First-party original source code, macOS architectural modifications, SwiftUI/WidgetKit views, build tooling, and specifications authored for `OmniBattery` are licensed under the **MIT + NO CLAUDE License (`MITNC-1.0`, `SPDX-License-Identifier: LicenseRef-MITNC-1.0`)** in [`LICENSE`](LICENSE).

`OmniBattery` also incorporates or adapts permissively licensed code and protocol definitions from the following upstream open-source projects, which retain their original upstream licenses and copyright notices in full. No GPL, LGPL, or AGPL code is linked into or bundled with `OmniBattery`.

1. **battery-hub/battery-hub (`rust/hub-core`)**
   - URL: https://github.com/battery-hub/battery-hub
   - Upstream License: MIT (retained on upstream-derived driver portions in `crates/hub-core-fork`; OmniBattery macOS-specific modifications licensed under `LicenseRef-MITNC-1.0`)
   - Preserved Upstream Notice:
     ```text
     MIT License
     Copyright (c) battery-hub contributors

     Permission is hereby granted, free of charge, to any person obtaining a copy
     of this software and associated documentation files (the "Software"), to deal
     in the Software without restriction, including without limitation the rights
     to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
     copies of the Software, and to permit persons to whom the Software is
     furnished to do so, subject to the following conditions:

     The above copyright notice and this permission notice shall be included in all
     copies or substantial portions of the Software.

     THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
     IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
     FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
     AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
     LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
     OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
     SOFTWARE.
     ```

2. **jkcoxson/idevice**
   - URL: https://github.com/jkcoxson/idevice
   - License: MIT
   - Scope: Minimal feature-gated `usbmuxd`, `diagnostics_relay`, `companion_proxy`, and `heartbeat` client dependency in `crates/omnibattery-core`.

3. **ruabmbua/hidapi-rs & libusb/hidapi**
   - URL: https://github.com/ruabmbua/hidapi-rs
   - License: MIT / BSD-3-Clause
   - Scope: Cross-platform HID device enumeration and vendor report transport dependency.

4. **dolfbarr/keychron-battery**
   - URL: https://github.com/dolfbarr/keychron-battery
   - License: MIT
   - Scope: Keychron `0x3434:0xD030` Feature Report `0x51 -> 0x52` protocol reference.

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
   - Scope: macOS `IsSecureEventInputEnabled()` guard reference for Logitech BLE HID++ (`0xFF43`) vs Bolt (`0xFF00`).
