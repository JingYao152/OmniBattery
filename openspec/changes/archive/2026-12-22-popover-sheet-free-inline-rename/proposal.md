# Proposal: Sheet-Free Menu Bar Popover & Inline Device Alias Editing

## Why
In `MenuBarPopoverView`, two `.sheet` presentations inside a `340pt` `MenuBarExtra(.window)` popover degrade native macOS Control Center polish:
1. **Modal Sheet Tearing & Geometry Jitter**: Presenting `.sheet(isPresented: $showUnknownScanSheet)` and `.sheet(item: $renamingDevice)` (`DeviceAliasEditorSheet`) inside a `MenuBarExtra` popover forces dimming backdrops, secondary modal chrome, and temporary popover resizing/tearing that breaks the `340pt` Control Center frosted-glass proportion.
2. **Low-Frequency Header Bar Clutter**: Keeping the `sensor.tag.radiowaves.forward.fill` unknown 2.4GHz scanner icon permanently in the daily `headerBar` adds rare diagnostic chrome beside the high-frequency `arrow.clockwise` (`⌘R`) refresh button, along with 150 lines of private scan-bridge helpers coupled into `MenuBarPopoverView`.

## What Changes
- Remove the unknown 2.4GHz scan trigger button (`sensor.tag.radiowaves.forward.fill`) from `MenuBarPopoverView.headerBar`, leaving only the `arrow.clockwise` (`⌘R`) refresh button on the trailing side, and delete `.sheet(isPresented: $showUnknownScanSheet)` plus all unused private scan-bridge helper methods from `MenuBarPopoverView.swift`.
- Remove `.sheet(item: $renamingDevice)` and `DeviceAliasEditorSheet` from `MenuBarPopoverView.swift`, replacing modal renaming with in-place **Inline Alias Editing** inside `AppleGlassDeviceCard`.
- Extend `AppleGlassDeviceCard` in `macos/Shared/DesignSystem/AppleBatteryComponents.swift` with 100% backward-compatible optional inline-rename parameters (`isRenaming`, `currentAlias`, `onCommitRename`, `onCancelRename`), `@FocusState` automatic focus acquisition, native rounded text field prefilled with the current alias and hardware-name placeholder, and compact trailing `Save` (`Return`), `Restore Original Name` (when an alias exists), and `Cancel` buttons.
- Prioritize `Esc` keyboard handling in `MenuBarPopoverView` to exit active inline rename first, then collapse expanded drawers / hidden section, and finally allow `MenuBarExtra` dismissal, preserving full bilingual `OmniL10n` live updates and 100% `///` DocC coverage.

## Write Scope Boundary
Strictly restricted to:
- `macos/OmniBatteryApp/Views/MenuBarPopoverView.swift`
- `macos/Shared/DesignSystem/AppleBatteryComponents.swift`
- `openspec/changes/popover-sheet-free-inline-rename/**`

Explicitly untouched: `UnknownDeviceScanSheet.swift`, `SettingsView.swift`, `crates/**`, and all frozen shared contracts.
