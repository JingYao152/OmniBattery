# Tasks: local-discharge-sparkline

- [x] 1. Implement `BatteryHistoryStore` (`macos/Shared/History/BatteryHistoryStore.swift`) with 96-point ring buffer, atomic `battery-history.v1.json` persistence, corrupt-JSON graceful fallback, and conservative discharge slope estimator.
- [x] 2. Implement `AppleBatterySparkline` (`macos/Shared/DesignSystem/AppleBatterySparkline.swift`) using lightweight SwiftUI `Path` with bilingual (`OmniL10n`) summary helpers and `Reduce Transparency` / `Increase Contrast` support.
- [x] 3. Add `BatteryHistoryStore.swift` to `scripts/verify-all.sh` CLI test compilation list and add comprehensive Swift 6 unit tests in `macos/Tests/OmniBatteryBehaviorTests.swift`.
- [x] 4. Run `./scripts/verify-all.sh` (`7/7 EXIT 0`) and commit on `antigravity/feat/local-discharge-sparkline`.
