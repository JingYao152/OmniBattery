# Proposal: Adaptive Control Center UX, Unified Menu Bar Styles & Progressive Disclosure

## Why
Benchmarking 17 open-source macOS and wireless HID battery monitors on GitHub (`exelban/stats`, `lihaoyun6/AirBattery`, `yurastegny/barttery`, `darrylmorley/whatbattery`, `gentpan/OpenStats`, `battery-hub/battery-hub`, `AprilNEA/OpenLogi`, `ZGMFX01A/Wireless-Device-Battery-Monitor`, `nichtlegacy/AstroBar`, `turhe123/accessory-charge-glance`) exposed four concrete UX friction points in `OmniBattery v0.1.1`:
1. **1–3 Device Duplication**: `featuredRingsStrip` and `categoryFilterStrip` render even when only 1–3 devices exist, repeating the same devices twice and adding triple-gauge clutter (`Ring` + `CapsuleBar` + `%`).
2. **Split Status Bar Presence**: Pinning a peripheral spawns a second independent `NSStatusItem` that consumes extra notched menu bar slots and opens a context menu on left-click instead of the main battery popover.
3. **Hidden Right-Click-Only Actions & Undisplayed Mac Diagnostics**: Core operations (`Pin`, `Rename`, `Hide`, `Copy Diagnostics`) are hidden behind right-click `.contextMenu`, and `MacPowerCollector.latestDiagnostics` (real battery health `%`, cycle count, nominal/design `mAh`, adapter wattage) is never surfaced in the UI.
4. **Header Demo Chrome & Missing Keyboard Shortcuts**: The developer Showcase toggle sits permanently in the daily header bar, and standard shortcuts (`⌘R`, `⌘,`, `⌘Q`, `⌥`-peek) are missing.

## What Changes
- Unify menu bar presence into a single clickable `MenuBarExtra` label driven by configurable `MenuBarDisplayStyle` (`smartCompact`, `iconOnly`, `lowestDevice`, `pinnedInline`) + offline pinned auto-hide option.
- Introduce adaptive popover density: hide the 4-ring Bento overview and category filter strip when `visibleDevices.count <= 3` (unless filtering is active), and remove redundant collapsed horizontal bars on single-battery cards.
- Add on-hover inline quick actions (`Pin` + `⋯` menu) and left-click / `⌥`-Option progressive disclosure drawers surfacing `MacBatteryDiagnostics`, split AirPods bars, `mV` voltage, driver provenance, and asleep reading age.
- Move the Showcase Demo toggle out of the primary header (showing a clear exit banner only while demo mode is active) and bind `⌘R`, `⌘,`, `⌘Q`, and `Esc` collapse shortcuts.
