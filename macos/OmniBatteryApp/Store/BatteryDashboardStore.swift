import AppKit
import Foundation
import Observation

/// `@MainActor` reactive state coordinator merging battery snapshots from the Rust C-FFI core
/// (`RustCoreBridge`), internal `MacPowerCollector`, zero-TCC `SystemBTCollector`, opt-in
/// `ContinuityBLECollector`, and opt-in `HeadsetCLIBridge`, then persisting throttled snapshots
/// to `AppGroupStore` for `WidgetKit` and evaluating native macOS battery alert notifications.
///
/// Manages configurable background periodic polling (synchronized to both Swift coroutines and
/// Rust background workers), pauses all timers/BLE scanning during macOS sleep
/// (`NSWorkspace.willSleepNotification`), and triggers an immediate full refresh on wake
/// (`NSWorkspace.didWakeNotification`).
@MainActor
@Observable
public final class BatteryDashboardStore {
    /// Default periodic background polling cadence in seconds (`60s`).
    public static let defaultPollIntervalSec: Int = 60
    /// Minimum allowed background polling interval (`15s`) to keep idle CPU low.
    public static let minPollIntervalSec: Int = 15
    /// Maximum allowed background polling interval (`3600s`).
    public static let maxPollIntervalSec: Int = 3600
    /// Lightweight in-memory Rust snapshot change-check cadence (`5s`) used to absorb async
    /// `idevice-worker` (`usbmuxd Listen` / Wi-Fi Watch) and `hid-poller` updates without spawning
    /// any macOS subprocesses.
    public static let rustSnapshotWatchIntervalSec: Int = 5

    /// Lightweight change-detection fingerprint for a Rust-produced device snapshot (`2.4G HID` or
    /// `idevice`), enabling sub-millisecond in-memory change checks without spawning macOS
    /// subprocesses or rewriting unchanged snapshots.
    public struct RustDeviceSyncFingerprint: Equatable, Sendable {
        /// Canonical device identifier.
        public let id: String
        /// Normalized user-facing device name.
        public let displayName: String
        /// Clamped battery percentage (`0...100`).
        public let capacityPct: UInt8
        /// Optional pack voltage in millivolts (`mV`).
        public let voltageMv: UInt32?
        /// Normalized charging direction.
        public let chargingState: ChargingState
        /// Live reachability or light-sleep status.
        public let presence: PresenceState
        /// Freshness expiration flag.
        public let isStale: Bool
        /// `true` for real/cached readings; `false` for cold-start asleep placeholders.
        public let hasKnownReading: Bool
        /// Last hardware update timestamp in seconds.
        public let lastUpdatedUnix: UInt64

        /// Creates a deterministic change-detection fingerprint from a `UnifiedDeviceSnapshot`.
        public init(device: UnifiedDeviceSnapshot) {
            self.id = device.id
            self.displayName = device.displayName
            self.capacityPct = device.capacityPct
            self.voltageMv = device.voltageMv
            self.chargingState = device.chargingState
            self.presence = device.presence
            self.isStale = device.isStale
            self.hasKnownReading = device.hasKnownReading
            self.lastUpdatedUnix = device.lastUpdatedUnix
        }
    }

    /// Computes a deterministically sorted array of `RustDeviceSyncFingerprint` values for
    /// lightweight equality comparison against the previous Rust snapshot.
    ///
    /// - Parameter devices: Raw device array returned by `RustCoreBridge.readSnapshot()`.
    /// - Returns: Fingerprints sorted ascending by canonical `id`.
    public nonisolated static func rustSyncFingerprints(
        for devices: [UnifiedDeviceSnapshot]
    ) -> [RustDeviceSyncFingerprint] {
        devices
            .map(RustDeviceSyncFingerprint.init(device:))
            .sorted { $0.id < $1.id }
    }

    /// Latest unified device snapshot rendered by the Control Center menu bar popover.
    public private(set) var snapshot: UnifiedSnapshot = .empty()
    /// Indicates whether an asynchronous hardware refresh cycle is currently running.
    public private(set) var isRefreshing: Bool = false
    /// Latest `AppleSmartBattery` health and cycle diagnostics (`nil` on battery-less desktop Macs).
    public private(set) var macBatteryDiagnostics: MacBatteryDiagnostics?
    /// Indicates whether the host Mac is currently asleep (polling paused).
    public private(set) var isSystemSleeping: Bool = false
    /// Active background polling interval in seconds synchronized across Swift and Rust workers.
    public private(set) var pollIntervalSeconds: Int = BatteryDashboardStore.defaultPollIntervalSec
    /// Latest polling interval acknowledged by the Rust background engine via `set_poll_interval`.
    public private(set) var rustAppliedPollIntervalSeconds: Int?
    /// Latest status payload returned by the Rust 30-second unknown 2.4GHz HID scanner.
    public private(set) var unknownScanResponse: UnknownScanStepResponse?
    /// Currently persisted custom `Generic` HID rules loaded from `custom-profiles.v1.json`.
    public private(set) var customHIDRules: [CustomHIDRule] = []
    /// Reconciled local Apple ecosystem paired devices surfaced inside `AppleEcosystemSettingsSection`.
    public private(set) var discoveredAppleDevices: [DiscoveredAppleDevice] = []
    /// Indicates whether a zero-TCC local Apple ecosystem discovery pass is currently executing.
    public private(set) var isDiscoveringAppleDevices: Bool = false
    /// Whether trusted USB iOS/iPadOS sessions automatically enable Wi-Fi Sync (persisted; default `true`).
    public private(set) var autoEnableIOSWiFiSync: Bool = true
    /// Latest diagnostic status returned by `RustCoreBridge.queryIDeviceStatus()`.
    public private(set) var ideviceBridgeStatus: IDeviceBridgeStatus?
    /// Local ring-buffer battery history store powering 24–72h sparklines and discharge estimates.
    public let historyStore: BatteryHistoryStore
    /// Persistent cache retaining last known battery readings for wireless Bluetooth & 2.4G headsets.
    public let peripheralCacheStore: PeripheralBatteryCacheStore

    /// Enables the Apple HIG visual showcase dataset when previewing UI without live peripherals.
    public var useShowcasePreview: Bool = false {
        didSet {
            if !useShowcasePreview && discoveredAppleDevices.contains(where: { $0.id.hasPrefix("showcase:") }) {
                discoveredAppleDevices = []
            }
            Task {
                await refreshNow(userInitiated: true)
                if useShowcasePreview {
                    discoveredAppleDevices = AppleEcosystemDiscovery.showcaseDevices(
                        language: OmniL10n.shared.resolved
                    )
                }
            }
        }
    }

    private let rustBridge: RustCoreBridge
    private let alertNotifier: BatteryAlertNotifier
    private let macPowerCollector = MacPowerCollector()
    private let systemBTCollector = SystemBTCollector()
    private let continuityBLECollector = ContinuityBLECollector()
    private let headsetCLIBridge = HeadsetCLIBridge()
    private let appleEcosystemDiscovery = AppleEcosystemDiscovery()
    private let defaults: UserDefaults
    private let backgroundTasksEnabled: Bool

    private var appliedEnableL1BLE: Bool = false
    private var appliedEnableHeadsetCLI: Bool = false
    private var pendingRefreshUserInitiated: Bool?
    private var pendingDeferredPowerRefresh: Bool = false
    private var lastRefreshDate: Date = .distantPast
    private var lastSyncedRustPollIntervalSec: Int?
    private var hasCompletedInitialRefreshPass: Bool = false
    private var lastMacDevices: [UnifiedDeviceSnapshot] = []
    private var lastHeadsetResult = HeadsetCLICollectionResult(devices: [], standbyReceiverIDs: [])
    private var lastBTResult = L0BluetoothCollectionResult(devices: [], inventory: .empty)
    private var lastBLEDevices: [UnifiedDeviceSnapshot] = []
    private var lastRustSyncFingerprints: [RustDeviceSyncFingerprint] = []
    private var cachedDiscoveryCoreDevices: [CoreDevicePairedRecord] = []
    private var cachedDiscoveryBTDevices: [BluetoothAppleAccessoryRecord] = []
    private var hasCompletedAppleDiscovery: Bool = false
    private let lifecycleBag = LifecycleObserverBag()

    /// Initializes the store, subscribes to `NSWorkspace` sleep/wake and `UserDefaults` preference
    /// updates, starts passive IOKit power-change listening, synchronizes initial polling cadence
    /// to Rust, and launches the background polling loop.
    ///
    /// - Parameters:
    ///   - defaults: `UserDefaults` backing user preferences (`pollIntervalSec`,
    ///     `enableL1ContinuityBLE`, `enableExternalHeadsetCLI`). Defaults to `.standard`.
    ///   - rustBridge: Native Rust C-FFI bridge (injectable for deterministic offline unit tests).
    ///   - alertNotifier: Native macOS hysteresis alert engine (defaults to a fresh instance bound
    ///     to `defaults`).
    ///   - startBackgroundTasks: Set to `false` in unit tests to skip spawning live hardware
    ///     refresh loops and workspace observers.
    public init(
        defaults: UserDefaults = .standard,
        rustBridge: RustCoreBridge = RustCoreBridge(),
        alertNotifier: BatteryAlertNotifier? = nil,
        historyStore: BatteryHistoryStore? = nil,
        peripheralCacheStore: PeripheralBatteryCacheStore? = nil,
        startBackgroundTasks: Bool = true
    ) {
        self.defaults = defaults
        self.backgroundTasksEnabled = startBackgroundTasks
        self.rustBridge = rustBridge
        self.alertNotifier = alertNotifier ?? BatteryAlertNotifier(defaults: defaults)
        if let historyStore {
            self.historyStore = historyStore
        } else if startBackgroundTasks {
            self.historyStore = BatteryHistoryStore(autoPersist: true)
        } else {
            let ephemeralHistoryURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("omnibattery-test-history-\(UUID().uuidString).json", isDirectory: false)
            self.historyStore = BatteryHistoryStore(fileURL: ephemeralHistoryURL, autoPersist: false)
        }
        if let peripheralCacheStore {
            self.peripheralCacheStore = peripheralCacheStore
        } else if startBackgroundTasks {
            self.peripheralCacheStore = PeripheralBatteryCacheStore(autoPersist: true)
        } else {
            let ephemeralCacheURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("omnibattery-test-peripherals-\(UUID().uuidString).json", isDirectory: false)
            self.peripheralCacheStore = PeripheralBatteryCacheStore(fileURL: ephemeralCacheURL, autoPersist: false)
        }
        self.pollIntervalSeconds = Self.readClampedPollInterval(from: defaults)
        self.appliedEnableL1BLE = defaults.bool(forKey: PreferenceKey.enableL1ContinuityBLE)
        self.appliedEnableHeadsetCLI = defaults.bool(forKey: PreferenceKey.enableExternalHeadsetCLI)
        self.autoEnableIOSWiFiSync = Self.readAutoEnableIOSWiFiSync(from: defaults)

        self.customHIDRules = rustBridge.listCustomHIDRules()
        if let applied = rustBridge.setPollInterval(seconds: self.pollIntervalSeconds) {
            self.rustAppliedPollIntervalSeconds = applied
            self.lastSyncedRustPollIntervalSec = applied
        }
        self.ideviceBridgeStatus = rustBridge.setAutoEnableIOSWiFiSync(self.autoEnableIOSWiFiSync)

        guard startBackgroundTasks else { return }

        registerWorkspaceSleepWakeObservers()
        registerPreferenceObserver()

        Task { [weak self] in
            guard let self else { return }
            await self.continuityBLECollector.setEnabled(self.appliedEnableL1BLE)
            await self.macPowerCollector.startMonitoring { [weak self] in
                Task { @MainActor [weak self] in
                    await self?.handlePassivePowerEvent()
                }
            }
            await self.refreshNow(userInitiated: false)
            self.restartPollingLoop()
        }
    }

    /// Executes an immediate collection pass across all enabled local channels, deduplicates
    /// cross-channel records for the same physical device, evaluates battery alert notifications,
    /// and atomically updates the shared App Group JSON snapshot if widget throttle rules permit.
    ///
    /// If another refresh pass is already in flight, coalesces at most one pending follow-up pass
    /// (preserving `userInitiated: true` if either request was user-initiated) so system wake,
    /// Settings toggles, and showcase switches are never silently dropped.
    ///
    /// - Parameter userInitiated: When `true`, forces an immediate Rust `idevice` + HID refresh.
    public func refreshNow(userInitiated: Bool) async {
        if isRefreshing {
            pendingRefreshUserInitiated = (pendingRefreshUserInitiated ?? false) || userInitiated
            return
        }
        isRefreshing = true
        defer {
            isRefreshing = false
            lastRefreshDate = Date()
        }

        var nextUserInitiated: Bool? = userInitiated
        while let currentUserInitiated = nextUserInitiated {
            pendingRefreshUserInitiated = nil
            await executeRefreshPass(userInitiated: currentUserInitiated)
            nextUserInitiated = pendingRefreshUserInitiated
        }
    }

    private func executeRefreshPass(userInitiated: Bool) async {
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

        let enableL1BLE = defaults.bool(forKey: PreferenceKey.enableL1ContinuityBLE)
        let enableHeadsetCLI = defaults.bool(forKey: PreferenceKey.enableExternalHeadsetCLI)

        if enableL1BLE != appliedEnableL1BLE {
            appliedEnableL1BLE = enableL1BLE
            await continuityBLECollector.setEnabled(enableL1BLE)
        }
        appliedEnableHeadsetCLI = enableHeadsetCLI

        let (macDevices, rustDevices, headsetResult, btResult, bleDevices) = await Self.collectEnrichedRefreshPassInOrder(
            triggerRustRefresh: { [rustBridge] in
                rustBridge.triggerRefresh(includeIDevice: userInitiated)
            },
            collectAsyncCollectors: { [macPowerCollector, systemBTCollector, continuityBLECollector, headsetCLIBridge] in
                async let macDevicesTask = macPowerCollector.collect()
                async let btResultTask = systemBTCollector.collectWithInventory()
                async let bleDevicesTask = enableL1BLE ? continuityBLECollector.collect(nowUnix: nowUnix) : []
                async let headsetResultTask = enableHeadsetCLI
                    ? headsetCLIBridge.collectWithPresence(enabled: true)
                    : HeadsetCLICollectionResult(devices: [], standbyReceiverIDs: [])

                let macDevices = await macDevicesTask
                let btResult = await btResultTask
                let bleDevices = await bleDevicesTask
                let headsetResult = await headsetResultTask
                let diagnostics = await macPowerCollector.latestDiagnostics
                return (macDevices, btResult, bleDevices, headsetResult, diagnostics)
            },
            readRustSnapshot: { [rustBridge] in
                rustBridge.readSnapshot()?.devices ?? []
            },
            applyMacDiagnostics: { diagnostics in
                self.macBatteryDiagnostics = diagnostics
            }
        )

        let btModelCatalog = await systemBTCollector.latestVIDPIDModelCatalog
        if !btModelCatalog.isEmpty {
            DevicePresentationPreferences.shared.mergeRecognizedHardwareNames(btModelCatalog)
        }
        let isFirstPass = !hasCompletedInitialRefreshPass
        hasCompletedInitialRefreshPass = true
        lastMacDevices = macDevices
        lastHeadsetResult = headsetResult
        lastBTResult = btResult
        lastBLEDevices = bleDevices
        lastRustSyncFingerprints = Self.rustSyncFingerprints(for: rustDevices)

        assembleAndCommitSnapshot(
            macDevices: macDevices,
            rustDevices: rustDevices,
            headsetResult: headsetResult,
            btResult: btResult,
            bleDevices: bleDevices,
            enableHeadsetCLI: enableHeadsetCLI,
            nowUnix: nowUnix,
            hostName: hostName
        )

        // When the user triggers a manual refresh (`⌘R`) or on cold launch, `idevice-worker`
        // performs async Wi-Fi Lockdown / `companion_proxy` (Apple Watch) queries that finish
        // 1–4s after `collectAsyncCollectors` returns. Schedule two lightweight zero-subprocess
        // Rust snapshot checks so newly arrived iPhone/iPad/Watch readings appear immediately.
        if backgroundTasksEnabled && (userInitiated || isFirstPass) {
            schedulePostTriggerRustSync()
        }
    }

    /// Performs a lightweight, non-blocking in-memory read of `RustCoreBridge.readSnapshot()` and
    /// immediately commits an updated `UnifiedSnapshot` whenever any Rust-sourced device (`2.4G`
    /// HID or `idevice` iPhone/iPad/Watch) arrived or changed since the previous pass.
    ///
    /// Never spawns macOS subprocesses and returns `false` with zero snapshot churn when unchanged.
    ///
    /// - Returns: `true` if fresh Rust device changes were detected and committed; otherwise `false`.
    @discardableResult
    public func syncRustSnapshotIfChanged() -> Bool {
        guard !isRefreshing, !useShowcasePreview, !isSystemSleeping, hasCompletedInitialRefreshPass else {
            return false
        }
        let rustDevices = rustBridge.readSnapshot()?.devices ?? []
        let nextFingerprints = Self.rustSyncFingerprints(for: rustDevices)
        guard nextFingerprints != lastRustSyncFingerprints else {
            return false
        }
        lastRustSyncFingerprints = nextFingerprints
        let nowUnix = UInt64(Date().timeIntervalSince1970)
        let hostName = Host.current().localizedName ?? "Mac"
        assembleAndCommitSnapshot(
            macDevices: lastMacDevices,
            rustDevices: rustDevices,
            headsetResult: lastHeadsetResult,
            btResult: lastBTResult,
            bleDevices: lastBLEDevices,
            enableHeadsetCLI: appliedEnableHeadsetCLI,
            nowUnix: nowUnix,
            hostName: hostName
        )
        return true
    }

    private func assembleAndCommitSnapshot(
        macDevices: [UnifiedDeviceSnapshot],
        rustDevices: [UnifiedDeviceSnapshot],
        headsetResult: HeadsetCLICollectionResult,
        btResult: L0BluetoothCollectionResult,
        bleDevices: [UnifiedDeviceSnapshot],
        enableHeadsetCLI: Bool,
        nowUnix: UInt64,
        hostName: String
    ) {
        let verifiedBLEDevices = Self.filterAndBindContinuityBLEDevices(
            bleDevices,
            bluetoothInventory: btResult.inventory,
            liveBluetoothDevices: btResult.devices
        )
        let combined = macDevices + rustDevices + headsetResult.devices + btResult.devices + verifiedBLEDevices
        let liveDeduplicated = Self.mergeAndDeduplicate(combined)
        let withRetainedPeripherals = peripheralCacheStore.reconcile(
            liveDevices: liveDeduplicated,
            bluetoothInventory: btResult.inventory,
            standbyHeadsetIDs: headsetResult.standbyReceiverIDs,
            enableHeadsetCLI: enableHeadsetCLI,
            nowUnix: nowUnix
        )
        let deduplicated = Self.mergeAndDeduplicate(withRetainedPeripherals)
        let lowThreshold = Self.readLowBatteryThreshold(from: defaults)
        let ordered = deduplicated.sorted { lhs, rhs in
            let lhsLow = lhs.hasKnownReading
                && lhs.presence != .offline
                && lhs.chargingState != .charging
                && Int(lhs.capacityPct) <= lowThreshold
            let rhsLow = rhs.hasKnownReading
                && rhs.presence != .offline
                && rhs.chargingState != .charging
                && Int(rhs.capacityPct) <= lowThreshold
            if lhsLow != rhsLow {
                return lhsLow
            }
            if lhsLow && rhsLow && lhs.capacityPct != rhs.capacityPct {
                return lhs.capacityPct < rhs.capacityPct
            }
            let lhsOffline = lhs.presence == .offline
            let rhsOffline = rhs.presence == .offline
            if lhsOffline != rhsOffline {
                return !lhsOffline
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

    private func schedulePostTriggerRustSync() {
        let task = Task { @MainActor [weak self] in
            for delaySec in [2.0, 2.5] {
                do {
                    try await Task.sleep(for: .seconds(delaySec))
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                self.syncRustSnapshotIfChanged()
            }
        }
        lifecycleBag.replacePostTriggerRustSyncTask(task)
    }

    /// Executes a single collection pass in strict cold-start-friendly order:
    /// 1. Signals the Rust background engine (`triggerRustRefresh`) first so `hid-poller` runs
    ///    concurrently with native macOS collectors.
    /// 2. Awaits all asynchronous macOS collectors (`collectAsyncCollectors`) and updates host
    ///    battery diagnostics (`applyMacDiagnostics`).
    /// 3. Reads the Rust snapshot (`readRustSnapshot`) only *after* those `await`s complete so
    ///    the very first cold-start refresh pass absorbs `hid-poller`'s initial frame directly.
    ///
    /// - Parameters:
    ///   - triggerRustRefresh: Closure that wakes the Rust `hid-poller` / `idevice` worker.
    ///   - collectAsyncCollectors: Async closure gathering Mac power, Bluetooth, BLE, headset
    ///     snapshots, and optional `MacBatteryDiagnostics`.
    ///   - readRustSnapshot: Closure reading the latest non-blocking Rust snapshot devices.
    ///   - applyMacDiagnostics: Main-actor callback storing host `MacBatteryDiagnostics`.
    /// - Returns: Tuple of per-channel device arrays in canonical merge order.
    public static func collectRefreshPassInOrder(
        triggerRustRefresh: () -> Void,
        collectAsyncCollectors: () async -> (
            macDevices: [UnifiedDeviceSnapshot],
            btDevices: [UnifiedDeviceSnapshot],
            bleDevices: [UnifiedDeviceSnapshot],
            headsetDevices: [UnifiedDeviceSnapshot],
            diagnostics: MacBatteryDiagnostics?
        ),
        readRustSnapshot: () -> [UnifiedDeviceSnapshot],
        applyMacDiagnostics: (MacBatteryDiagnostics?) -> Void
    ) async -> (
        macDevices: [UnifiedDeviceSnapshot],
        rustDevices: [UnifiedDeviceSnapshot],
        headsetDevices: [UnifiedDeviceSnapshot],
        btDevices: [UnifiedDeviceSnapshot],
        bleDevices: [UnifiedDeviceSnapshot]
    ) {
        triggerRustRefresh()
        let collected = await collectAsyncCollectors()
        applyMacDiagnostics(collected.diagnostics)
        let rustDevices = readRustSnapshot()
        return (
            macDevices: collected.macDevices,
            rustDevices: rustDevices,
            headsetDevices: collected.headsetDevices,
            btDevices: collected.btDevices,
            bleDevices: collected.bleDevices
        )
    }

    private static func collectEnrichedRefreshPassInOrder(
        triggerRustRefresh: () -> Void,
        collectAsyncCollectors: () async -> (
            macDevices: [UnifiedDeviceSnapshot],
            btResult: L0BluetoothCollectionResult,
            bleDevices: [UnifiedDeviceSnapshot],
            headsetResult: HeadsetCLICollectionResult,
            diagnostics: MacBatteryDiagnostics?
        ),
        readRustSnapshot: () -> [UnifiedDeviceSnapshot],
        applyMacDiagnostics: (MacBatteryDiagnostics?) -> Void
    ) async -> (
        macDevices: [UnifiedDeviceSnapshot],
        rustDevices: [UnifiedDeviceSnapshot],
        headsetResult: HeadsetCLICollectionResult,
        btResult: L0BluetoothCollectionResult,
        bleDevices: [UnifiedDeviceSnapshot]
    ) {
        triggerRustRefresh()
        let collected = await collectAsyncCollectors()
        applyMacDiagnostics(collected.diagnostics)
        let rustDevices = readRustSnapshot()
        return (
            macDevices: collected.macDevices,
            rustDevices: rustDevices,
            headsetResult: collected.headsetResult,
            btResult: collected.btResult,
            bleDevices: collected.bleDevices
        )
    }

    /// Updates the periodic polling interval (clamped to `15...3600` seconds), pushes the new
    /// cadence down to `RustCoreBridge` (`hid-poller` and `idevice-worker`), and reschedules the
    /// Swift background polling coroutine when the Mac is awake.
    ///
    /// - Parameter seconds: Desired polling cadence in seconds.
    public func updatePollInterval(seconds: Int) {
        let clamped = Self.clampPollInterval(seconds)
        let swiftChanged = clamped != pollIntervalSeconds
        pollIntervalSeconds = clamped

        if lastSyncedRustPollIntervalSec != clamped {
            if let applied = rustBridge.setPollInterval(seconds: clamped) {
                rustAppliedPollIntervalSeconds = applied
                lastSyncedRustPollIntervalSec = applied
            }
        }

        if swiftChanged && !isSystemSleeping {
            restartPollingLoop()
        }
    }

    /// Persists and pushes the `autoEnableIosWifiSync` setting to `RustCoreBridge`.
    ///
    /// When the linked Rust core does not yet implement `"set_idevice_wifi_auto_enable"`,
    /// the preference still persists locally and `ideviceBridgeStatus` degrades gracefully.
    ///
    /// - Parameter enabled: `true` to auto-enable iOS/iPadOS Wi-Fi Sync on trusted USB sessions.
    public func setAutoEnableIOSWiFiSync(_ enabled: Bool) {
        autoEnableIOSWiFiSync = enabled
        defaults.set(enabled, forKey: PreferenceKey.autoEnableIosWifiSync)
        ideviceBridgeStatus = rustBridge.setAutoEnableIOSWiFiSync(enabled)
    }

    /// Runs a zero-TCC local Apple ecosystem discovery pass (`devicectl` + `SPBluetoothDataType`)
    /// and reconciles results against the current `snapshot` and `RustCoreBridge.queryIDeviceStatus()`.
    ///
    /// In Showcase Preview mode (`useShowcasePreview == true`), emits deterministic showcase devices
    /// immediately without spawning subprocesses.
    public func refreshAppleEcosystemDiscovery() async {
        if useShowcasePreview {
            discoveredAppleDevices = AppleEcosystemDiscovery.showcaseDevices(
                language: OmniL10n.shared.resolved
            )
            return
        }
        guard !isDiscoveringAppleDevices else { return }
        isDiscoveringAppleDevices = true
        defer { isDiscoveringAppleDevices = false }

        let bridgeStatus = rustBridge.queryIDeviceStatus()
        ideviceBridgeStatus = bridgeStatus
        let currentSnapshot = snapshot
        let result = await appleEcosystemDiscovery.discoverWithInputs(
            activeSnapshot: currentSnapshot,
            ideviceStatus: bridgeStatus
        )
        cachedDiscoveryCoreDevices = result.coreDevices
        cachedDiscoveryBTDevices = result.bluetoothDevices
        hasCompletedAppleDiscovery = true

        // Re-reconcile against the latest live `snapshot` and bridge status after the `await`
        // completes so arrivals during `discoverWithInputs` are never overwritten with stale
        // pre-`await` data, and showcase mode toggled mid-flight is never clobbered.
        guard !useShowcasePreview else { return }
        let latestBridgeStatus = rustBridge.queryIDeviceStatus()
        ideviceBridgeStatus = latestBridgeStatus
        discoveredAppleDevices = AppleEcosystemDiscovery.reconcileAppleInventory(
            activeDevices: snapshot.devices,
            ideviceStatus: latestBridgeStatus,
            coreDevices: result.coreDevices,
            bluetoothDevices: result.bluetoothDevices
        )
    }

    // MARK: - Unknown 2.4GHz HID Scanner & Custom Generic Rule Controls

    /// Starts a live 30-second Vendor-Defined (`>= 0xFF00`) unknown 2.4GHz receiver scan via Rust.
    ///
    /// - Parameters:
    ///   - durationSec: Countdown duration in seconds (clamped `5...120`, default `30`).
    ///   - vendorID: Optional USB Vendor ID filter.
    ///   - productID: Optional USB Product ID filter.
    /// - Returns: Latest `UnknownScanStepResponse` from the Rust engine.
    @discardableResult
    public func startUnknownScan(
        durationSec: Int = 30,
        vendorID: UInt16? = nil,
        productID: UInt16? = nil
    ) -> UnknownScanStepResponse? {
        let resp = rustBridge.startUnknownScan(
            durationSec: durationSec,
            vendorID: vendorID,
            productID: productID
        )
        applyScanResponse(resp)
        return resp
    }

    /// Polls live captured frame counts and `UnknownDeviceInspector` byte candidates from Rust.
    ///
    /// - Returns: Latest `UnknownScanStepResponse` from the Rust engine.
    @discardableResult
    public func pollUnknownScan() -> UnknownScanStepResponse? {
        let resp = rustBridge.pollUnknownScan()
        applyScanResponse(resp)
        return resp
    }

    /// Stops an active unknown-device scan early while retaining captured candidates.
    ///
    /// - Returns: Updated `UnknownScanStepResponse`.
    @discardableResult
    public func stopUnknownScan() -> UnknownScanStepResponse? {
        let resp = rustBridge.stopUnknownScan()
        applyScanResponse(resp)
        return resp
    }

    /// Resets the unknown-device scanner back to `.idle` and clears captured candidates.
    ///
    /// - Returns: Updated `UnknownScanStepResponse`.
    @discardableResult
    public func resetUnknownScan() -> UnknownScanStepResponse? {
        let resp = rustBridge.resetUnknownScan()
        applyScanResponse(resp)
        return resp
    }

    /// Binds a custom `Generic` HID profile rule for `(vendorID, productID)`, atomically persists
    /// `custom-profiles.v1.json`, and updates `customHIDRules`.
    ///
    /// - Parameters:
    ///   - vendorID: USB Vendor ID of the receiver.
    ///   - productID: USB Product ID of the receiver.
    ///   - deviceLabel: Human-readable display label.
    ///   - profile: Calibrated `CustomHIDProfile` targeting `usagePage >= 0xFF00`.
    /// - Returns: Updated `UnknownScanStepResponse`.
    @discardableResult
    public func bindCustomHIDRule(
        vendorID: UInt16,
        productID: UInt16,
        deviceLabel: String,
        profile: CustomHIDProfile
    ) -> UnknownScanStepResponse? {
        let resp = rustBridge.bindCustomHIDRule(
            vendorID: vendorID,
            productID: productID,
            deviceLabel: deviceLabel,
            profile: profile
        )
        applyScanResponse(resp)
        return resp
    }

    /// Binds a discovered `UnknownScanByteCandidate` directly as a persistent `Generic` HID rule.
    ///
    /// - Parameters:
    ///   - candidate: Byte candidate returned by `pollUnknownScan()`.
    ///   - deviceLabel: Optional custom display name (defaults to `candidate.productName`).
    /// - Returns: Updated `UnknownScanStepResponse`.
    @discardableResult
    public func bindCustomHIDCandidate(
        _ candidate: UnknownScanByteCandidate,
        deviceLabel: String? = nil
    ) -> UnknownScanStepResponse? {
        let resp = rustBridge.bindCustomHIDCandidate(candidate, deviceLabel: deviceLabel)
        applyScanResponse(resp)
        return resp
    }

    /// Removes a persisted custom `Generic` HID rule by canonical `ruleID` or `(vendorID, productID)`.
    ///
    /// - Parameters:
    ///   - ruleID: Optional canonical rule identifier (e.g. `"hid:1a2c:7fff"`).
    ///   - vendorID: Optional USB Vendor ID.
    ///   - productID: Optional USB Product ID.
    /// - Returns: Updated `UnknownScanStepResponse`.
    @discardableResult
    public func removeCustomHIDRule(
        ruleID: String? = nil,
        vendorID: UInt16? = nil,
        productID: UInt16? = nil
    ) -> UnknownScanStepResponse? {
        let resp = rustBridge.removeCustomHIDRule(
            ruleID: ruleID,
            vendorID: vendorID,
            productID: productID
        )
        applyScanResponse(resp)
        return resp
    }

    /// Reloads the list of persisted custom `Generic` HID rules from the Rust engine.
    ///
    /// - Returns: Updated array of `CustomHIDRule` entries.
    @discardableResult
    public func reloadCustomHIDRules() -> [CustomHIDRule] {
        let rules = rustBridge.listCustomHIDRules()
        customHIDRules = rules
        return rules
    }

    private func applyScanResponse(_ response: UnknownScanStepResponse?) {
        guard let response else { return }
        unknownScanResponse = response
        customHIDRules = response.customRules
    }

    // MARK: - Paired-Owner Gating for Passive Continuity BLE Broadcasts

    /// Filters passive `macos::ContinuityBLE` advertisements against the Mac's own paired Bluetooth
    /// inventory so nearby strangers' AirPods/Beats broadcasts are never ingested as user devices,
    /// and rebinds verified broadcasts to the user's canonical `bt:<mac>` identity and custom name.
    ///
    /// Matching priority:
    /// 1. **Exact Apple Bluetooth Product ID**: paired `0x004C` device whose `productID` equals
    ///    `ContinuityBLECollector.bluetoothProductID(forContinuityModelID:)` (e.g. `0x0E20` ↔ `0x200E`).
    /// 2. **Audio family token fallback**: only for paired devices whose `productID` is omitted by
    ///    `SPBluetoothDataType`, never overriding a known non-matching Apple `productID`.
    ///
    /// Connected `macos::CoreBluetoothGATT` peripherals are always preserved untouched because
    /// `CoreBluetooth` only returns peripherals actively connected to this Mac.
    ///
    /// - Parameters:
    ///   - bleDevices: Raw snapshots returned by `ContinuityBLECollector.collect()`.
    ///   - bluetoothInventory: Latest paired/connected Bluetooth inventory from `SystemBTCollector`.
    ///   - liveBluetoothDevices: Live L0 Bluetooth snapshots collected in the same refresh pass.
    /// - Returns: Verified BLE snapshots with matched Continuity entries bound to canonical `bt:<mac>` IDs.
    public nonisolated static func filterAndBindContinuityBLEDevices(
        _ bleDevices: [UnifiedDeviceSnapshot],
        bluetoothInventory: BluetoothInventorySnapshot,
        liveBluetoothDevices: [UnifiedDeviceSnapshot] = []
    ) -> [UnifiedDeviceSnapshot] {
        var pairedCandidatesByID: [String: BluetoothDeviceIdentity] = bluetoothInventory.byCanonicalID
        for liveBT in liveBluetoothDevices {
            let key = liveBT.id.lowercased()
            guard PeripheralBatteryCacheStore.isCanonicalBluetoothMACID(key),
                  pairedCandidatesByID[key] == nil
            else {
                continue
            }
            let addr = String(key.dropFirst(3)).uppercased()
            pairedCandidatesByID[key] = BluetoothDeviceIdentity(
                canonicalID: key,
                displayName: liveBT.displayName,
                address: addr,
                minorType: nil,
                vendorID: nil,
                productID: nil
            )
        }

        let liveConnectedIDs = bluetoothInventory.connectedCanonicalIDs.union(
            liveBluetoothDevices
                .map { $0.id.lowercased() }
                .filter { PeripheralBatteryCacheStore.isCanonicalBluetoothMACID($0) }
        )
        let pairedCandidates = Array(pairedCandidatesByID.values)

        var results: [UnifiedDeviceSnapshot] = []
        results.reserveCapacity(bleDevices.count)

        for device in bleDevices {
            guard device.sourceDriver == "macos::ContinuityBLE" else {
                results.append(device)
                continue
            }

            guard let modelID = ContinuityBLECollector.continuityModelID(fromSnapshotID: device.id),
                  let modelInfo = ContinuityBLECollector.appleAudioModelInfo(for: modelID)
            else {
                continue
            }

            let expectedProductID = ContinuityBLECollector.bluetoothProductID(forContinuityModelID: modelID)

            // Tier 1: Exact Apple Bluetooth Product ID match (e.g. Continuity 0x0E20 -> SPBluetooth 0x200E).
            let exactPIDMatches = pairedCandidates.filter { candidate in
                guard candidate.productID == expectedProductID else { return false }
                return candidate.vendorID == nil || candidate.vendorID == ContinuityBLECollector.appleCompanyID
            }

            let matchedOwners: [BluetoothDeviceIdentity]
            if !exactPIDMatches.isEmpty {
                matchedOwners = exactPIDMatches
            } else {
                // Tier 2: Audio family token fallback strictly limited to paired entries with missing `productID`
                // so a stranger's AirPods Pro 2 (0x2014) can never hijack the user's AirPods Pro 1 (0x200E).
                let targetFamily = airPodsFamilyToken(for: normalizedMatchName(modelInfo.name))
                if targetFamily.isEmpty {
                    matchedOwners = []
                } else {
                    matchedOwners = pairedCandidates.filter { candidate in
                        guard candidate.productID == nil else { return false }
                        guard candidate.vendorID == nil || candidate.vendorID == ContinuityBLECollector.appleCompanyID else {
                            return false
                        }
                        let minorLower = (candidate.minorType ?? "").lowercased()
                        if minorLower.contains("keyboard")
                            || minorLower.contains("mouse")
                            || minorLower.contains("trackpad")
                        {
                            return false
                        }
                        let candidateFamily = airPodsFamilyToken(for: normalizedMatchName(candidate.displayName))
                        return candidateFamily == targetFamily
                    }
                }
            }

            guard !matchedOwners.isEmpty else {
                // Reject unpaired / stranger Continuity BLE broadcasts.
                continue
            }

            let selectedOwner: BluetoothDeviceIdentity?
            if matchedOwners.count == 1 {
                selectedOwner = matchedOwners[0]
            } else {
                let connectedMatches = matchedOwners.filter {
                    liveConnectedIDs.contains($0.canonicalID.lowercased())
                }
                selectedOwner = connectedMatches.count == 1 ? connectedMatches[0] : nil
            }

            var bound = device
            if let owner = selectedOwner {
                bound.id = owner.canonicalID
                if !owner.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    bound.displayName = owner.displayName
                }
            } else {
                // Multiple identical paired models exist and none is uniquely connected: keep a
                // single model-scoped live ID (never persisted to disk) so RPA rotation cannot multiply cards.
                bound.id = String(format: "ble:continuity:%04x", modelID)
            }
            results.append(bound)
        }

        return results
    }

    // MARK: - Multi-Channel Deduplication & Merging

    /// Deduplicates and merges battery snapshots produced across multiple collection channels
    /// (`MacPowerCollector`, `RustCoreBridge`, `HeadsetCLIBridge`, `SystemBTCollector`, and
    /// `ContinuityBLECollector`).
    ///
    /// - Exact normalized ID matches are always merged.
    /// - Cross-channel records from distinct drivers representing the same physical peripheral
    ///   (matching normalized display name + compatible category, or single-AirPods Continuity
    ///   broadcast matching a connected L0 AirPods entry) are merged into one card while preserving
    ///   the higher-precision source (e.g., 2.4G HID++ 1% + `voltageMv` over Bluetooth cache) and
    ///   inheriting complementary metadata (`voltageMv`, `parts`, `chargingState`, `category`).
    ///
    /// - Parameter devices: Raw concatenated snapshots from all active collectors.
    /// - Returns: Deduplicated array with at most one card per physical device.
    public nonisolated static func mergeAndDeduplicate(
        _ devices: [UnifiedDeviceSnapshot]
    ) -> [UnifiedDeviceSnapshot] {
        var result: [UnifiedDeviceSnapshot] = []
        result.reserveCapacity(devices.count)

        for candidate in devices {
            if let existingIndex = findMatchingIndex(for: candidate, in: result) {
                result[existingIndex] = mergePair(result[existingIndex], candidate)
            } else {
                result.append(candidate)
            }
        }
        return result
    }

    private nonisolated static func findMatchingIndex(
        for candidate: UnifiedDeviceSnapshot,
        in existing: [UnifiedDeviceSnapshot]
    ) -> Int? {
        let candidateID = candidate.id.lowercased()
        if let exact = existing.firstIndex(where: { $0.id.lowercased() == candidateID }) {
            return exact
        }

        let candidateNameKey = normalizedMatchName(candidate.displayName)
        guard !candidateNameKey.isEmpty else { return nil }

        // Cross-channel match on normalized display name + compatible hardware category.
        if let nameMatch = existing.firstIndex(where: { other in
            other.sourceDriver != candidate.sourceDriver
                && areCategoriesCompatible(other.category, candidate.category)
                && normalizedMatchName(other.displayName) == candidateNameKey
        }) {
            return nameMatch
        }

        // Continuity 0x07 broadcasts carry Apple's generic model name (e.g. "AirPods Pro (2nd Gen)",
        // "AirPods Max (USB-C)", "Beats Studio Pro") whereas L0 SPBluetoothDataType carries the
        // user's custom name (e.g. "鏡妖的AirPods Pro", "JingYao 的 AirPods Max").
        // Collapse symmetrically when there is an unambiguous single Apple audio (.earbuds or .headset) match.
        let isAudioCategory = candidate.category == .earbuds || candidate.category == .headset
        if isAudioCategory {
            let candidateFamily = airPodsFamilyToken(for: candidateNameKey)
            if !candidateFamily.isEmpty {
                let candidateIsContinuity = candidate.sourceDriver == "macos::ContinuityBLE"
                let matches = existing.indices.filter { idx in
                    let other = existing[idx]
                    guard other.sourceDriver != candidate.sourceDriver,
                          other.category == candidate.category,
                          candidateIsContinuity != (other.sourceDriver == "macos::ContinuityBLE")
                    else {
                        return false
                    }
                    let otherFamily = airPodsFamilyToken(for: normalizedMatchName(other.displayName))
                    return otherFamily == candidateFamily
                }
                if matches.count == 1 {
                    return matches[0]
                }
            }
        }
        return nil
    }

    private nonisolated static func mergePair(
        _ lhs: UnifiedDeviceSnapshot,
        _ rhs: UnifiedDeviceSnapshot
    ) -> UnifiedDeviceSnapshot {
        let (winner, loser) = prefersFirst(lhs, over: rhs) ? (lhs, rhs) : (rhs, lhs)
        var merged = winner

        if merged.voltageMv == nil, let mv = loser.voltageMv {
            merged.voltageMv = mv
        }
        if let loserParts = loser.parts {
            if var winnerParts = merged.parts {
                if winnerParts.left == nil {
                    winnerParts.left = loserParts.left
                }
                if winnerParts.right == nil {
                    winnerParts.right = loserParts.right
                }
                if winnerParts.case == nil {
                    winnerParts.case = loserParts.case
                }
                merged.parts = winnerParts
            } else {
                merged.parts = loserParts
            }
        }
        if merged.chargingState == .unknown && loser.chargingState != .unknown {
            merged.chargingState = loser.chargingState
            merged.chargingConfirmedAtUnix = loser.chargingConfirmedAtUnix
        } else if merged.chargingConfirmedAtUnix == nil, let confirmed = loser.chargingConfirmedAtUnix {
            merged.chargingConfirmedAtUnix = confirmed
        }
        if merged.category == .other && loser.category != .other {
            merged.category = loser.category
        }
        if merged.conflictProcess == nil, let conflict = loser.conflictProcess {
            merged.conflictProcess = conflict
        }
        if loser.lastUpdatedUnix > merged.lastUpdatedUnix && !loser.isStale {
            merged.lastUpdatedUnix = loser.lastUpdatedUnix
        }
        return merged
    }

    private nonisolated static func prefersFirst(
        _ lhs: UnifiedDeviceSnapshot,
        over rhs: UnifiedDeviceSnapshot
    ) -> Bool {
        if lhs.hasKnownReading != rhs.hasKnownReading {
            return lhs.hasKnownReading
        }
        if lhs.isStale != rhs.isStale {
            return !lhs.isStale
        }
        let lhsPresence = presenceRank(lhs.presence)
        let rhsPresence = presenceRank(rhs.presence)
        if lhsPresence != rhsPresence {
            return lhsPresence > rhsPresence
        }
        if (lhs.voltageMv != nil) != (rhs.voltageMv != nil) {
            return lhs.voltageMv != nil
        }
        let lhsPriority = channelPriority(for: lhs.sourceDriver)
        let rhsPriority = channelPriority(for: rhs.sourceDriver)
        if lhsPriority != rhsPriority {
            return lhsPriority > rhsPriority
        }
        return lhs.lastUpdatedUnix >= rhs.lastUpdatedUnix
    }

    private nonisolated static func channelPriority(for sourceDriver: String) -> Int {
        if sourceDriver == "macos::IOPowerSourcesAccessory" {
            return 68
        }
        if sourceDriver.hasPrefix("macos::AppleSmartBattery") || sourceDriver.hasPrefix("macos::IOPowerSources") {
            return 100
        }
        if sourceDriver.hasPrefix("hub_core::") || sourceDriver.hasPrefix("idevice::") {
            return 90
        }
        if sourceDriver.hasPrefix("external::headsetcontrol") {
            return 80
        }
        if sourceDriver == "macos::CoreBluetoothGATT" {
            return 75
        }
        if sourceDriver == "macos::IORegistryHID" {
            return 70
        }
        if sourceDriver == "macos::SPBluetoothDataType" {
            return 65
        }
        if sourceDriver == "macos::ContinuityBLE" {
            return 55
        }
        return 50
    }

    private nonisolated static func presenceRank(_ presence: PresenceState) -> Int {
        switch presence {
        case .online: return 3
        case .asleep: return 2
        case .offline: return 1
        }
    }

    private nonisolated static func areCategoriesCompatible(
        _ lhs: DeviceCategory,
        _ rhs: DeviceCategory
    ) -> Bool {
        if lhs == rhs || lhs == .other || rhs == .other {
            return true
        }
        return (lhs == .earbuds && rhs == .headset) || (lhs == .headset && rhs == .earbuds)
    }

    private nonisolated static func normalizedMatchName(_ raw: String) -> String {
        raw.lowercased()
            .unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init)
            .joined()
    }

    private nonisolated static func airPodsFamilyToken(for normalizedName: String) -> String {
        if normalizedName.contains("airpodspro") { return "airpodspro" }
        if normalizedName.contains("airpodsmax") { return "airpodsmax" }
        if normalizedName.contains("airpods") { return "airpods" }
        if normalizedName.contains("powerbeats") { return "powerbeats" }
        if normalizedName.contains("beatsstudio") { return "beatsstudio" }
        if normalizedName.contains("beatssolo") { return "beatssolo" }
        if normalizedName.contains("beatsfit") { return "beatsfit" }
        if normalizedName.contains("beats") { return "beats" }
        return ""
    }

    // MARK: - Sleep / Wake & Background Polling Lifecycle

    private func registerWorkspaceSleepWakeObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter

        let sleepToken = workspaceCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.handleSystemWillSleep()
            }
        }

        let wakeToken = workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.handleSystemDidWake()
            }
        }

        let screenWakeToken = workspaceCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.handleScreensDidWake()
            }
        }

        lifecycleBag.addWorkspaceObservers([sleepToken, wakeToken, screenWakeToken])
    }

    private func registerPreferenceObserver() {
        let defaultsToken = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.syncPreferencesFromDefaults()
            }
        }
        lifecycleBag.addDefaultObservers([defaultsToken])
    }

    private func handleSystemWillSleep() async {
        isSystemSleeping = true
        pendingDeferredPowerRefresh = false
        lifecycleBag.cancelDeferredPowerRefresh()
        lifecycleBag.cancelPostTriggerRustSyncTask()
        lifecycleBag.cancelPollingTask()
        lifecycleBag.cancelRustWatcherTask()
        await continuityBLECollector.pauseForSleep()
    }

    private func handleSystemDidWake() async {
        isSystemSleeping = false
        await continuityBLECollector.resumeFromSleep()
        await refreshNow(userInitiated: false)
        restartPollingLoop()
    }

    private func handleScreensDidWake() async {
        guard !isSystemSleeping else { return }
        if Date().timeIntervalSince(lastRefreshDate) >= 10 {
            await refreshNow(userInitiated: false)
        }
    }

    private func handlePassivePowerEvent() async {
        guard !isSystemSleeping else { return }
        let elapsed = Date().timeIntervalSince(lastRefreshDate)
        if elapsed >= 2 {
            pendingDeferredPowerRefresh = false
            lifecycleBag.cancelDeferredPowerRefresh()
            await refreshNow(userInitiated: false)
            return
        }
        guard !pendingDeferredPowerRefresh else { return }
        pendingDeferredPowerRefresh = true
        let delay = max(0.25, 2.0 - elapsed)
        let task = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.pendingDeferredPowerRefresh = false
            guard !self.isSystemSleeping else { return }
            await self.refreshNow(userInitiated: false)
        }
        lifecycleBag.replaceDeferredPowerRefresh(task)
    }

    private func syncPreferencesFromDefaults() async {
        let nextInterval = Self.readClampedPollInterval(from: defaults)
        if nextInterval != pollIntervalSeconds {
            updatePollInterval(seconds: nextInterval)
        }

        let nextL1 = defaults.bool(forKey: PreferenceKey.enableL1ContinuityBLE)
        let nextHeadset = defaults.bool(forKey: PreferenceKey.enableExternalHeadsetCLI)
        let nextAutoWiFi = Self.readAutoEnableIOSWiFiSync(from: defaults)
        var shouldRefresh = false

        if nextAutoWiFi != autoEnableIOSWiFiSync {
            autoEnableIOSWiFiSync = nextAutoWiFi
            ideviceBridgeStatus = rustBridge.setAutoEnableIOSWiFiSync(nextAutoWiFi)
        }

        if nextL1 != appliedEnableL1BLE {
            appliedEnableL1BLE = nextL1
            await continuityBLECollector.setEnabled(nextL1)
            shouldRefresh = true
        }
        if nextHeadset != appliedEnableHeadsetCLI {
            appliedEnableHeadsetCLI = nextHeadset
            shouldRefresh = true
        }

        if shouldRefresh && !isSystemSleeping {
            await refreshNow(userInitiated: false)
        }
    }

    private func restartPollingLoop() {
        guard backgroundTasksEnabled, !isSystemSleeping else {
            lifecycleBag.cancelPollingTask()
            lifecycleBag.cancelRustWatcherTask()
            return
        }

        let interval = pollIntervalSeconds
        let task = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(interval))
                } catch {
                    break
                }
                guard let self, !Task.isCancelled else { break }
                if !self.isSystemSleeping {
                    await self.refreshNow(userInitiated: false)
                }
            }
        }
        lifecycleBag.replacePollingTask(task)

        // Lightweight 5s in-memory Rust snapshot watcher so async `idevice-worker` arrivals
        // (`usbmuxd Listen` Wi-Fi wakeups and Apple Watch `companion_proxy` polls) surface
        // promptly instead of waiting up to `pollIntervalSeconds` (`60s`).
        let watchInterval = Self.rustSnapshotWatchIntervalSec
        let watcherTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(watchInterval))
                } catch {
                    break
                }
                guard let self, !Task.isCancelled else { break }
                self.syncRustSnapshotIfChanged()
            }
        }
        lifecycleBag.replaceRustWatcherTask(watcherTask)
    }

    /// Returns retained 24–72h battery history samples for `device` (or showcase preview trajectory).
    public func historySamples(for device: UnifiedDeviceSnapshot) -> [BatteryHistorySample] {
        let refUnix = snapshot.generatedAtUnix > 0
            ? snapshot.generatedAtUnix
            : UInt64(max(0, Date().timeIntervalSince1970))
        if useShowcasePreview {
            return AppleDesignTokens.showcaseHistorySamples(for: device, nowUnix: refUnix)
        }
        return historyStore.samples(for: device.id, nowUnix: refUnix)
    }

    /// Computes a conservative discharge rate and remaining-runtime estimate for `device`.
    public func dischargeEstimate(for device: UnifiedDeviceSnapshot) -> DischargeEstimate? {
        DischargeSlopeEstimator.estimate(from: historySamples(for: device))
    }

    private func commit(next: UnifiedSnapshot) {
        let previous = self.snapshot
        self.snapshot = next
        if !useShowcasePreview {
            historyStore.record(snapshot: next)
            if hasCompletedAppleDiscovery {
                let bridgeStatus = rustBridge.queryIDeviceStatus()
                ideviceBridgeStatus = bridgeStatus
                let reconciled = AppleEcosystemDiscovery.reconcileAppleInventory(
                    activeDevices: next.devices,
                    ideviceStatus: bridgeStatus,
                    coreDevices: cachedDiscoveryCoreDevices,
                    bluetoothDevices: cachedDiscoveryBTDevices
                )
                if reconciled != discoveredAppleDevices {
                    discoveredAppleDevices = reconciled
                }
            }
        }
        alertNotifier.evaluate(snapshot: next, isShowcasePreview: useShowcasePreview)
        try? AppGroupStore.writeSnapshotAtomically(next, previous: previous)
    }

    // MARK: - Preference Keys & Helpers

    private enum PreferenceKey {
        static let enableL1ContinuityBLE = "enableL1ContinuityBLE"
        static let enableExternalHeadsetCLI = "enableExternalHeadsetCLI"
        static let pollIntervalSec = "pollIntervalSec"
        static let lowBatteryThresholdPct = "lowBatteryThresholdPct"
        static let autoEnableIosWifiSync = RustCoreBridge.autoEnableIOSWiFiSyncDefaultsKey
    }

    private static func readAutoEnableIOSWiFiSync(from defaults: UserDefaults) -> Bool {
        RustCoreBridge.defaultAutoEnableIOSWiFiSync(from: defaults)
    }

    private static func readClampedPollInterval(from defaults: UserDefaults) -> Int {
        let stored = defaults.integer(forKey: PreferenceKey.pollIntervalSec)
        return clampPollInterval(stored == 0 ? defaultPollIntervalSec : stored)
    }

    private static func clampPollInterval(_ seconds: Int) -> Int {
        min(max(seconds, minPollIntervalSec), maxPollIntervalSec)
    }

    private static func readLowBatteryThreshold(from defaults: UserDefaults) -> Int {
        let stored = defaults.integer(forKey: PreferenceKey.lowBatteryThresholdPct)
        return (5...50).contains(stored) ? stored : 20
    }
}

// MARK: - Swift 6 Nonisolated Deinit Cleanup Bag

private final class LifecycleObserverBag: @unchecked Sendable {
    private let lock = NSLock()
    private var workspaceTokens: [NSObjectProtocol] = []
    private var defaultTokens: [NSObjectProtocol] = []
    private var pollingTask: Task<Void, Never>?
    private var rustWatcherTask: Task<Void, Never>?
    private var postTriggerRustSyncTask: Task<Void, Never>?
    private var deferredPowerRefreshTask: Task<Void, Never>?

    func addWorkspaceObservers(_ tokens: [NSObjectProtocol]) {
        lock.lock()
        workspaceTokens.append(contentsOf: tokens)
        lock.unlock()
    }

    func addDefaultObservers(_ tokens: [NSObjectProtocol]) {
        lock.lock()
        defaultTokens.append(contentsOf: tokens)
        lock.unlock()
    }

    func replacePollingTask(_ task: Task<Void, Never>) {
        lock.lock()
        let previous = pollingTask
        pollingTask = task
        lock.unlock()
        previous?.cancel()
    }

    func cancelPollingTask() {
        lock.lock()
        let previous = pollingTask
        pollingTask = nil
        lock.unlock()
        previous?.cancel()
    }

    func replaceRustWatcherTask(_ task: Task<Void, Never>) {
        lock.lock()
        let previous = rustWatcherTask
        rustWatcherTask = task
        lock.unlock()
        previous?.cancel()
    }

    func cancelRustWatcherTask() {
        lock.lock()
        let previous = rustWatcherTask
        rustWatcherTask = nil
        lock.unlock()
        previous?.cancel()
    }

    func replacePostTriggerRustSyncTask(_ task: Task<Void, Never>) {
        lock.lock()
        let previous = postTriggerRustSyncTask
        postTriggerRustSyncTask = task
        lock.unlock()
        previous?.cancel()
    }

    func cancelPostTriggerRustSyncTask() {
        lock.lock()
        let previous = postTriggerRustSyncTask
        postTriggerRustSyncTask = nil
        lock.unlock()
        previous?.cancel()
    }

    func replaceDeferredPowerRefresh(_ task: Task<Void, Never>) {
        lock.lock()
        let previous = deferredPowerRefreshTask
        deferredPowerRefreshTask = task
        lock.unlock()
        previous?.cancel()
    }

    func cancelDeferredPowerRefresh() {
        lock.lock()
        let previous = deferredPowerRefreshTask
        deferredPowerRefreshTask = nil
        lock.unlock()
        previous?.cancel()
    }

    deinit {
        lock.lock()
        let wsTokens = workspaceTokens
        let defTokens = defaultTokens
        let task = pollingTask
        let watcherTask = rustWatcherTask
        let postSyncTask = postTriggerRustSyncTask
        let deferredTask = deferredPowerRefreshTask
        workspaceTokens.removeAll()
        defaultTokens.removeAll()
        pollingTask = nil
        rustWatcherTask = nil
        postTriggerRustSyncTask = nil
        deferredPowerRefreshTask = nil
        lock.unlock()

        task?.cancel()
        watcherTask?.cancel()
        postSyncTask?.cancel()
        deferredTask?.cancel()
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for token in wsTokens {
            workspaceCenter.removeObserver(token)
        }
        let defaultCenter = NotificationCenter.default
        for token in defTokens {
            defaultCenter.removeObserver(token)
        }
    }
}
