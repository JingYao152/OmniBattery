# Design: Adaptive Control Center & Unified Menu Bar Ergonomics

## Architecture & Component Decisions
1. **Single-Slot Unified `MenuBarExtra` Label (`MenuBarDisplayStyle`)**:
   - Stored in `DevicePresentationSnapshot.menuBarStyle` (default `.smartCompact`, backward-compatible `Codable` default) + `hideOfflinePinnedInMenuBar: Bool` (default `true`).
   - `.smartCompact`: Renders 1–2 pinned peripherals inline (`<category-symbol> <pct>%`) inside `MenuBarStatusLabel`; when nothing is pinned, renders the hierarchical battery icon and appends `<lowest-symbol> <pct>%` only when an online device falls `<= lowBatteryThresholdPct`.
   - Eliminates the secondary `NSStatusItem` split so left-clicking any menu bar battery readout opens `MenuBarPopoverView`.
2. **Adaptive Popover Density (`MenuBarPopoverView`)**:
   - `shouldShowFeaturedRings`: `visibleDevices.count >= 4`.
   - `shouldShowCategoryFilters`: `(visibleDevices.count >= 4 && availableFilters.count >= 3) || selectedFilter != .all`.
3. **Progressive-Disclosure `AppleGlassDeviceCard` (`AppleMacDiagnosticsSummary`)**:
   - Collapsed state (`~50pt`): `36pt` circular ring gauge + two-line title/contextual status (`2.4G · Asleep · 3m ago` with dimmed cached `%`) + hover quick-action buttons (`Pin` + `⋯` menu) + `15pt` tabular rounded `%`.
   - Expanded state (toggled by left-clicking the card or holding `⌥` Option): recessed inline drawer rendering `AppleMacDiagnosticsSummary` (health `%`, cycle count, `nominal / design mAh`, adapter watts) for Mac cards, split L/R/Case bars for earbuds, `mV` pack voltage, driver ID, relative update timestamp, and one-click action pills.
