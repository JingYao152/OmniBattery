# Proposal: Pure Local 24–72h Ring-Buffer Discharge History & Sparkline

## Why
Peer benchmarks (`exelban/stats #3801`, `voltio`, `BatteryBoi`) show users need multi-hour/multi-day discharge trend curves and conservative remaining-runtime estimates for slow-draining 2.4GHz peripherals and earbuds without background daemon bloat or network telemetry.

## What Changes
- Add `macos/Shared/History/BatteryHistoryStore.swift` implementing an atomic 96-point/device ring buffer (`battery-history.v1.json`) and a conservative piecewise discharge rate / remaining-runtime estimator that resets on charge events and suppresses noisy `< 3%` or `< 30 min` spans.
- Add `macos/Shared/DesignSystem/AppleBatterySparkline.swift` rendering a native SwiftUI `Path` sparkline calibrated for Light/Dark, `Reduce Transparency`, and `Increase Contrast`, plus unit tests in `OmniBatteryBehaviorTests.swift`.
