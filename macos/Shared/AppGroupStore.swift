import Foundation
import WidgetKit

/// Atomic App Group persistence bridge connecting the unsandboxed `OmniBattery.app` host
/// and the sandboxed `OmniBatteryWidgetExtension`, including `chronod` CPU throttling.
public enum AppGroupStore {
    /// Shared App Group container identifier registered in both target entitlements.
    public static let appGroupIdentifier = "group.com.jingyao.omnibattery"
    /// Versioned JSON snapshot filename inside the App Group container.
    public static let snapshotFileName = "snapshot.v1.json"
    /// Maximum quiet-period interval (`900s` = 15 minutes) before forcing a widget timeline reload.
    public static let widgetReloadMinIntervalSec: UInt64 = 15 * 60
    /// Minimum battery percentage delta (`2%`) required to trigger an immediate widget reload.
    public static let widgetReloadMinDeltaPct: Int = 2

    /// Resolves the App Group directory URL, falling back to Application Support in unsigned dev runs.
    public static func containerURL() -> URL {
        if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) {
            return groupURL
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("OmniBattery", isDirectory: true)
    }

    /// Resolves the full file URL of `snapshot.v1.json`.
    public static func snapshotURL() -> URL {
        containerURL().appendingPathComponent(snapshotFileName, isDirectory: false)
    }

    /// Reads and decodes the latest persisted `UnifiedSnapshot`, returning `nil` if absent or corrupt.
    public static func readSnapshot() -> UnifiedSnapshot? {
        let url = snapshotURL()
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(UnifiedSnapshot.self, from: data)
    }

    /// Evaluates whether `next` differs meaningfully enough from `previous` to wake `chronod`.
    ///
    /// Triggers an immediate timeline reload when `previous` is `nil`, the 15-minute quiet window
    /// elapsed, device count changed, any device toggled `chargingState` / `presence` /
    /// `hasKnownReading` (e.g., a cold-start light-sleep placeholder waking with its first real
    /// battery reading), or any device's `capacityPct` changed by at least `2%`.
    public static func shouldReloadWidget(previous: UnifiedSnapshot?, next: UnifiedSnapshot) -> Bool {
        guard let previous else { return true }
        if next.generatedAtUnix >= previous.generatedAtUnix + widgetReloadMinIntervalSec {
            return true
        }
        if previous.devices.count != next.devices.count {
            return true
        }
        let prevById = Dictionary(uniqueKeysWithValues: previous.devices.map { ($0.id, $0) })
        for dev in next.devices {
            guard let old = prevById[dev.id] else { return true }
            if old.chargingState != dev.chargingState
                || old.presence != dev.presence
                || old.hasKnownReading != dev.hasKnownReading
            {
                return true
            }
            if abs(Int(old.capacityPct) - Int(dev.capacityPct)) >= widgetReloadMinDeltaPct {
                return true
            }
        }
        return false
    }

    /// Atomically writes `snapshot` to disk (`Data.WritingOptions.atomic`) and triggers a throttled
    /// `WidgetCenter.shared.reloadAllTimelines()` call only when `shouldReloadWidget` is satisfied.
    public static func writeSnapshotAtomically(_ snapshot: UnifiedSnapshot, previous: UnifiedSnapshot?) throws {
        let dir = containerURL()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: snapshotURL(), options: .atomic)
        if shouldReloadWidget(previous: previous, next: snapshot) {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
