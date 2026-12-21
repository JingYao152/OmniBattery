# Tasks: ux-adaptive-control-center

- [x] 1. Extend `DevicePresentationPreferences` (`MenuBarDisplayStyle`, `hideOfflinePinnedInMenuBar`, pure menu bar resolution helper, backward-compatible `Codable` persistence).
- [x] 2. Unify `MenuBarStatusLabel` in `OmniBatteryApp.swift` across all 4 `MenuBarDisplayStyle` modes and retire split secondary `NSStatusItem` creation.
- [x] 3. Upgrade `AppleGlassDeviceCard` in `AppleBatteryComponents.swift` (compact 2-line collapsed card, dimmed asleep reading + age, hover `Pin` + `⋯` menu, left-click / `⌥`-peek progressive disclosure drawer with `AppleMacDiagnosticsSummary`).
- [x] 4. Upgrade `MenuBarPopoverView.swift` & `SettingsView.swift` (adaptive `<= 3` device density, Showcase active exit banner, `⌘R`/`⌘,`/`⌘Q`/`Esc` shortcuts, Menu Bar Display Style picker).
- [x] 5. Add Swift 6 behavioral unit tests in `OmniBatteryBehaviorTests.swift` and pass 7/7 `./scripts/verify-all.sh` gates.
