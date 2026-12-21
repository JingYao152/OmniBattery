# Proposal: Widget Honesty, Compact Table Rows & High-Contrast Accessibility

## Why
After `ux-adaptive-control-center` upgraded the menu bar popover to dim cached asleep/stale percentages, show relative age, and eliminate multi-gauge duplication, `OmniBatteryWidgetExtension` (`OmniBatteryWidget.swift`) still renders redundant full-bright percentages on asleep/stale entries and lacks explicit `Reduce Transparency` + `Increase Contrast` surface calibration.

## What Changes
- Upgrade Small, Medium, and Large `WidgetKit` layouts strictly within `macos/OmniBatteryWidget/OmniBatteryWidget.swift` to dim cached asleep/stale/offline percentages, show compact relative reading age, protect `!hasKnownReading` cold-start placeholders (`"—"` with neutral tint), prioritize pinned peripherals, and calibrate `accessibilityReduceTransparency` + `colorSchemeContrast == .increased` legibility.
