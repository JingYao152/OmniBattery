# Design: Local Ring-Buffer History Store & Native Path Sparkline

## Isolation & Architecture
1. **Strict Write Fence**: Create `macos/Shared/History/BatteryHistoryStore.swift` and `macos/Shared/DesignSystem/AppleBatterySparkline.swift`, and register tests in `macos/Tests/OmniBatteryBehaviorTests.swift` + `scripts/verify-all.sh`. Do NOT touch `OmniBatteryWidget.swift`, `MenuBarPopoverView.swift`, or `crates/**`.
2. **Ring-Buffer & Estimation Rules**:
   - Store up to `96` samples per device over a `72h` sliding window; sample only when `hasKnownReading && presence != .offline` and either `%` changed by `>= 1%` or `>= 900s` (15 min) elapsed.
   - Split segments whenever `chargingState == .charging` or `%` rises by `>= 2%`; require `>= 3` points, `>= 1800s` active discharge span, and `>= 3%` drop before emitting a remaining-time estimate.
