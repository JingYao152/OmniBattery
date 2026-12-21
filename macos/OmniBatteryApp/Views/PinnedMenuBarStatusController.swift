import AppKit
import SwiftUI

/// Legacy status-item teardown coordinator retained for source compatibility after unifying
/// all menu bar readouts (`smartCompact`, `iconOnly`, `lowestDevice`, `pinnedInline`) into the
/// single `MenuBarExtra` status label in `OmniBatteryApp`.
///
/// Retiring the secondary `NSStatusItem` prevents notched MacBook menu bar width contention and
/// ensures left-clicking any pinned peripheral percentage opens `MenuBarPopoverView` directly.
@MainActor
final class PinnedMenuBarStatusController: NSObject {
    /// Shared singleton lifecycle manager ensuring any legacy secondary `NSStatusItem` is removed.
    static let shared = PinnedMenuBarStatusController()

    private var statusItem: NSStatusItem?

    private override init() {
        super.init()
    }

    /// Ensures no secondary companion `NSStatusItem` remains installed because inline pinned
    /// readouts are now rendered directly by `MenuBarExtra` via `MenuBarLayoutPlanner`.
    ///
    /// - Parameters:
    ///   - devices: Latest normalized battery snapshots (unused; handled by `MenuBarStatusLabel`).
    ///   - preferences: Observable presentation preferences (unused; handled by `MenuBarStatusLabel`).
    func sync(devices: [UnifiedDeviceSnapshot], preferences: DevicePresentationPreferences) {
        _ = devices
        _ = preferences
        tearDownStatusItem()
    }

    /// Cleans up any legacy companion `NSStatusItem` on language switch.
    func refreshForLanguageChange() {
        tearDownStatusItem()
    }

    /// Removes the companion `NSStatusItem` from `NSStatusBar.system` if one was ever installed.
    func tearDownStatusItem() {
        guard let existing = statusItem else { return }
        NSStatusBar.system.removeStatusItem(existing)
        statusItem = nil
    }
}
