import Darwin
import Foundation
import Security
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

    /// Returns `true` only when the running Mach-O image carries a provisioned
    /// `com.apple.security.application-groups` entitlement containing `groupID`.
    ///
    /// On macOS 15+ Sequoia, unsandboxed ad-hoc binaries without a Team-provisioned App Group
    /// entitlement still receive a non-nil `~/Library/Group Containers/<groupID>` URL from
    /// `FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:)`, which triggers
    /// `kTCCServiceSystemPolicyAppData` modal prompts across ad-hoc rebuilds while sandboxed
    /// ad-hoc widget extensions receive `nil`. Checking the live code-signing entitlement ensures
    /// Team-signed Developer ID builds use the native App Group container while ad-hoc `--unsigned`
    /// builds deterministically share `<realHome>/Library/Application Support/OmniBattery/`.
    ///
    /// - Parameter groupID: Target App Group identifier (defaults to `appGroupIdentifier`).
    /// - Returns: `true` if the current process entitlement explicitly authorizes `groupID`.
    public static func hasProvisionedAppGroupEntitlement(_ groupID: String = appGroupIdentifier) -> Bool {
        guard let task = SecTaskCreateFromSelf(nil),
              let raw = SecTaskCopyValueForEntitlement(
                  task,
                  "com.apple.security.application-groups" as CFString,
                  nil
              )
        else {
            return false
        }
        if let groups = raw as? [String] {
            return groups.contains(groupID)
        }
        return false
    }

    /// Resolves the real POSIX user home directory URL, stripping any App Sandbox container suffix
    /// (`/Library/Containers/<bundle-id>/Data`) when called from inside `OmniBatteryWidgetExtension`.
    ///
    /// - Parameter homePath: Optional path override for deterministic unit testing (defaults to `NSHomeDirectory()`).
    /// - Returns: Real user home directory URL (e.g. `/Users/<username>`).
    public static func realUserHomeDirectoryURL(fromHomePath homePath: String = NSHomeDirectory()) -> URL {
        if let containerRange = homePath.range(of: "/Library/Containers/") {
            let prefix = String(homePath[..<containerRange.lowerBound])
            if !prefix.isEmpty {
                return URL(fileURLWithPath: prefix, isDirectory: true)
            }
        }
        if homePath == NSHomeDirectory(),
           let pw = getpwuid(getuid()),
           let dirPtr = pw.pointee.pw_dir
        {
            let pwHome = String(cString: dirPtr)
            if !pwHome.isEmpty {
                return URL(fileURLWithPath: pwHome, isDirectory: true)
            }
        }
        return URL(fileURLWithPath: homePath, isDirectory: true)
    }

    /// Resolves the shared data directory URL: native `~/Library/Group Containers/group.com.jingyao.omnibattery`
    /// when signed with a provisioned App Group entitlement, or `<realHome>/Library/Application Support/OmniBattery`
    /// in ad-hoc `--unsigned` builds (matching `UNSIGNED_WIDGET_ENT` read-only sandbox exceptions).
    public static func containerURL() -> URL {
        if hasProvisionedAppGroupEntitlement(),
           let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
        {
            return groupURL
        }
        return realUserHomeDirectoryURL()
            .appendingPathComponent("Library/Application Support/OmniBattery", isDirectory: true)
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
