# Tasks: widget-honesty-and-health

- [x] 1. Audit `macos/OmniBatteryWidget/OmniBatteryWidget.swift` Small, Medium, and Large layouts against `ux-adaptive-control-center` visual tokens (strictly within `macos/OmniBatteryWidget/`).
- [x] 2. Apply asleep/stale/offline readout dimming, `!hasKnownReading` neutral `"—"` handling, pinned-first sorting via `DevicePresentationStore.load()`, and compact contextual subtitles (AirPods `L/R/Case` or transport + relative age).
- [x] 3. Add explicit `@Environment(\.accessibilityReduceTransparency)` and `@Environment(\.colorSchemeContrast)` high-contrast background/stroke adaptation across widget views with 100% DocC `///` comments.
- [x] 4. Run `./scripts/verify-all.sh` (`7/7 EXIT 0`) and commit on `antigravity/feat/widget-honesty-and-health`.
