# Design: Sheet-Free Menu Bar Popover & In-Card Inline Alias Editing

## Architecture & Interaction Design

### 1. Sheet-Free `MenuBarPopoverView` (`macos/OmniBatteryApp/Views/MenuBarPopoverView.swift`)
- **Zero `.sheet` Modifiers**: Remove both `.sheet(isPresented: $showUnknownScanSheet)` and `.sheet(item: $renamingDevice)`, together with `@State private var showUnknownScanSheet`, `@State private var renamingDevice`, `DeviceAliasEditorSheet`, and all private scan-bridge helpers (`makeUnknownScanDriver`, `mapScanResponse`, `parseSampleHexBytes`, `parseVidPidHex`, `parseHexUInt16`, `parseHexUInt8`, `inferCategory`).
- **Clean Control Center Header**: `headerBar` retains the localized `"设备电量"` / `"Batteries"` title, active low-battery/pinned micro-pills, subtitle, and a single trailing `HeaderIconButton` (`arrow.clockwise`, `⌘R`).
- **Single-Active Inline Rename State**:
  - Track `@State private var renamingDeviceID: String?`.
  - Triggering `onRename` from any entry point (hover `⋯` menu, card or 4-ring `.contextMenu`, or expanded drawer `Rename` pill) sets `renamingDeviceID = device.id`, clears `isOptionPeekActive`, resets `selectedFilter = .all` if the target device is filtered out, and expands `hiddenDevicesSection` if the target device is currently hidden.
  - Clear `renamingDeviceID = nil` on commit, cancel, hiding/unhiding that device, device disappearance from snapshots, or `.onDisappear`.
- **Three-Tier `Esc` Keyboard Loop (`PopoverKeyboardMonitor`)**:
  1. If `renamingDeviceID != nil`: exit inline rename mode and consume `Esc` (`return true`).
  2. Else if `!expandedDeviceIDs.isEmpty || isHiddenSectionExpanded`: collapse expanded drawers / hidden section and consume `Esc` (`return true`).
  3. Else: return `false` so `MenuBarExtra` dismisses the popover natively.
  - While `renamingDeviceID != nil`, suppress `⌥` Option-peek expansion so Option-key text composition never flickers drawers open.

### 2. Backward-Compatible Inline Rename in `AppleGlassDeviceCard` (`macos/Shared/DesignSystem/AppleBatteryComponents.swift`)
- **Public API (Defaulted for 100% Source Compatibility)**:
  - `public var isRenaming: Bool = false`
  - `public var currentAlias: String = ""`
  - `public var onCommitRename: (@MainActor (String?) -> Void)? = nil`
  - `public var onCancelRename: (@MainActor () -> Void)? = nil`
- **340pt Geometry Budget & Accessibility**:
  - Inside the `340pt` popover (`312pt` card width, `290pt` normal / `270pt` hidden inner width), the left `36pt` `AppleBatteryRingGauge` stays anchored while the trailing `224–244pt` area transitions smoothly to a compact two-line inline editor:
    - Top row: native rounded `TextField(device.displayName, text: $draftAlias)` (`.textFieldStyle(.plain)` inside a `7pt` continuous rounded-rect surface honoring `colorScheme`, `accessibilityReduceTransparency`, and `colorSchemeContrast` with accent focus border) paired with `22×22pt` trailing icon buttons: `Save` (`checkmark`, accented), `Restore Original Name` (`arrow.uturn.backward`, displayed when `currentAlias` is non-empty), and `Cancel` (`xmark`).
    - Bottom caption: single-line localized hardware-name reference (`原名：… · ⏎ 保存 · Esc 取消` / `Hardware: … · ⏎ Save · Esc Cancel`) maintaining the collapsed row height without vertical jump or horizontal overflow.
- **Reliable macOS MenuBarExtra Focus Lifecycle**:
  - Seed `draftAlias = currentAlias` on entering `isRenaming` (`.onAppear` and `.onChange(of: isRenaming)`), never overwriting user input on background telemetry refreshes.
  - Acquire `@FocusState` focus asynchronously on `@MainActor` (with a brief post-menu-dismissal retry while `isRenaming` remains `true`, cancelled cleanly on exit/disappear) so focus lands reliably whether invoked from hover `⋯`, right-click `.contextMenu`, or the expanded drawer.
  - Bind `.onSubmit` to trim and commit (`trimmed.isEmpty ? nil : trimmed`) and `.onExitCommand` to cancel, while suppressing card-tap expansion during `isRenaming == true`.
