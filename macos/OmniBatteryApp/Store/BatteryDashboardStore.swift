import Foundation
import Observation

/// `@MainActor` reactive state coordinator merging battery snapshots from the Rust C-FFI core
/// (`RustCoreBridge`), internal `MacPowerCollector`, and zero-TCC `SystemBTCollector`, then
/// persisting throttled snapshots to `AppGroupStore` for `WidgetKit`.
@MainActor
@Observable
public final class BatteryDashboardStore {
    /// Latest unified device snapshot rendered by the Control Center menu bar popover.
    public private(set) var snapshot: UnifiedSnapshot = .empty()
    /// Indicates whether an asynchronous hardware refresh cycle is currently running.
    public private(set) var isRefreshing: Bool = false
    /// Enables the Apple HIG visual showcase dataset when previewing UI without live peripherals.
    public var useShowcasePreview: Bool = false {
        didSet {
            Task { await refreshNow(userInitiated: true) }
        }
    }

    private let rustBridge = RustCoreBridge()
    private let macPowerCollector = MacPowerCollector()
    private let systemBTCollector = SystemBTCollector()

    /// Initializes the store and triggers an initial non-blocking baseline collection pass.
    public init() {
        Task {
            await refreshNow(userInitiated: false)
        }
    }

    /// Executes an immediate collection pass across all enabled local channels and atomically
    /// updates the shared App Group JSON snapshot if widget throttle rules permit.
    ///
    /// - Parameter userInitiated: When `true`, forces an immediate Rust `idevice` + HID refresh.
    public func refreshNow(userInitiated: Bool) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let nowUnix = UInt64(Date().timeIntervalSince1970)
        let hostName = Host.current().localizedName ?? "Mac"

        if useShowcasePreview {
            let demo = UnifiedSnapshot(
                schemaVersion: UnifiedSnapshot.currentSchemaVersion,
                generatedAtUnix: nowUnix,
                hostName: hostName,
                devices: AppleDesignTokens.showcaseDevices(nowUnix: nowUnix)
            )
            commit(next: demo)
            return
        }

        rustBridge.triggerRefresh(includeIDevice: userInitiated)
        async let macDevices = macPowerCollector.collect()
        async let btDevices = systemBTCollector.collect()
        let rustDevices = rustBridge.readSnapshot()?.devices ?? []

        var mergedById: [String: UnifiedDeviceSnapshot] = [:]
        for dev in (await macDevices) + rustDevices + (await btDevices) {
            mergedById[dev.id] = dev
        }

        let ordered = mergedById.values.sorted { lhs, rhs in
            if lhs.capacityPct != rhs.capacityPct && (lhs.capacityPct <= 20 || rhs.capacityPct <= 20) {
                return lhs.capacityPct < rhs.capacityPct
            }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }

        let next = UnifiedSnapshot(
            schemaVersion: UnifiedSnapshot.currentSchemaVersion,
            generatedAtUnix: nowUnix,
            hostName: hostName,
            devices: ordered
        )
        commit(next: next)
    }

    private func commit(next: UnifiedSnapshot) {
        let previous = self.snapshot
        self.snapshot = next
        try? AppGroupStore.writeSnapshotAtomically(next, previous: previous)
    }
}
