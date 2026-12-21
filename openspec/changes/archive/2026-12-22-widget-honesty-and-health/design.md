# Design: WidgetKit Visual Parity & Strict Write-Scope Isolation

## Isolation & Architecture
1. **Strict Write Fence**: Modify ONLY `macos/OmniBatteryWidget/OmniBatteryWidget.swift` (and `openspec/changes/widget-honesty-and-health/**`) so parallel merge with `local-discharge-sparkline` and `rust-conflict-and-corpus` has zero file overlap.
2. **Honest State & Accessibility**:
   - Dim readout foreground to `.secondary` whenever `!device.hasKnownReading || device.presence == .offline || device.isStale || device.presence == .asleep`.
   - Inline AirPods `L / R / Case` summary or transport + relative age (`AppleDesignTokens.relativeUpdatedText`) in Medium/Large compact rows without redundant double progress bars where space is tight.
   - Opaque semantic surface fallback when `@Environment(\.accessibilityReduceTransparency)` is enabled and crisp `1pt` border stroke under `@Environment(\.colorSchemeContrast) == .increased`.
