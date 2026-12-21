# Tasks: widget-honesty-and-health

- [ ] 1. Audit `macos/OmniBatteryWidget/OmniBatteryWidget.swift` Small, Medium, and Large layouts against `ux-adaptive-control-center` visual tokens (strictly within `macos/OmniBatteryWidget/`).
- [ ] 2. Apply asleep/stale/offline readout dimming, `!hasKnownReading` neutral `"—"` handling, pinned-first sorting via `DevicePresentationStore.load()`, and compact contextual subtitles (AirPods `L/R/Case` or transport + relative age).
- [ ] 3. Add explicit `@Environment(\.accessibilityReduceTransparency)` and `@Environment(\.colorSchemeContrast)` high-contrast background/stroke adaptation across widget views with 100% DocC `///` comments.
- [ ] 4. Run `./scripts/verify-all.sh` (`7/7 EXIT 0`) and commit on `antigravity/feat/widget-honesty-and-health`.
