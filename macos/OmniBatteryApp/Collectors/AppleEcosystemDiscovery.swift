import Foundation

/// Honest four-state onboarding and telemetry readiness classification for a local Apple ecosystem device.
public enum AppleOnboardingState: String, Codable, Equatable, Sendable {
    /// Device is currently reporting live battery telemetry inside `UnifiedSnapshot`.
    case activeLive
    /// Device is present in `UnifiedSnapshot` as asleep or stale/cached (e.g. locked iPhone/Watch).
    case sleepingCached
    /// Paired iPhone, iPad, or Apple Watch not yet seen via `usbmuxd` Wi-Fi Sync; one USB plug-in
    /// + Trust unlocks wireless battery polling.
    case needsFirstUSBWiFiActivation
    /// Paired Bluetooth Apple peripheral (AirPods, Beats, Magic accessory, or Apple Pencil) currently
    /// disconnected or on standby.
    case bluetoothStandby

    /// Sort priority ordering live devices before cached, USB setup guidance, and Bluetooth standby.
    fileprivate var sortRank: Int {
        switch self {
        case .activeLive: return 0
        case .sleepingCached: return 1
        case .needsFirstUSBWiFiActivation: return 2
        case .bluetoothStandby: return 3
        }
    }
}

/// Local read-only telemetry or pairing source that contributed to a `DiscoveredAppleDevice`.
public enum AppleDiscoverySource: String, Codable, Equatable, Sendable {
    /// Active `UnifiedSnapshot` collected by OmniBattery.
    case liveSnapshot
    /// Rust `usbmuxd` / `idevice_status` diagnostic bridge.
    case ideviceBridge
    /// Local `xcrun devicectl list devices --json-output` CoreDevice pairing inventory.
    case coreDevice
    /// Local `system_profiler SPBluetoothDataType -json` paired/connected Bluetooth inventory.
    case systemBluetooth
}

/// Pure, `Sendable` record decoded from `xcrun devicectl list devices --json-output`.
public struct CoreDevicePairedRecord: Equatable, Sendable {
    /// Unique Apple hardware device identifier (`hardwareProperties.udid`).
    public let udid: String
    /// User-assigned device name (`deviceProperties.name`).
    public let displayName: String
    /// Hardware product identifier (e.g. `"iPhone14,3"`, `"iPad13,16"`).
    public let productType: String?
    /// Human-readable marketing model name (e.g. `"iPhone 13 Pro Max"`, `"iPad Air"`).
    public let modelDisplayName: String?
    /// Installed OS version string (e.g. `"18.4"`).
    public let osVersion: String?
    /// Normalized hardware category (`.phone`, `.tablet`, or `.watch`).
    public let category: DeviceCategory
    /// `true` when `connectionProperties.pairingState == "paired"`.
    public let isPaired: Bool
    /// Raw transport reported by CoreDevice (e.g. `"wired"`, `"localNetwork"`), when present.
    public let transportType: String?

    /// Creates a decoded CoreDevice paired device record.
    public init(
        udid: String,
        displayName: String,
        productType: String?,
        modelDisplayName: String?,
        osVersion: String?,
        category: DeviceCategory,
        isPaired: Bool,
        transportType: String? = nil
    ) {
        self.udid = udid
        self.displayName = displayName
        self.productType = productType
        self.modelDisplayName = modelDisplayName
        self.osVersion = osVersion
        self.category = category
        self.isPaired = isPaired
        self.transportType = transportType
    }
}

/// Pure, `Sendable` record representing an Apple first-party Bluetooth device parsed from
/// `system_profiler SPBluetoothDataType -json` (`device_connected` or `device_not_connected`).
public struct BluetoothAppleAccessoryRecord: Equatable, Sendable {
    /// Normalized user-facing display name with non-breaking spaces (`\u{00A0}`) replaced by ASCII spaces.
    public let displayName: String
    /// Canonical Bluetooth MAC address if exposed by `SPBluetoothDataType`.
    public let address: String?
    /// USB/Bluetooth SIG Vendor ID (`0x004C` for Apple Inc.), when exposed.
    public let vendorID: UInt16?
    /// Product ID (e.g. `0x200E` for AirPods Pro, `0x014C` for Apple Pencil), when exposed.
    public let productID: UInt16?
    /// Raw `device_minorType` string reported by macOS Bluetooth stack.
    public let minorType: String?
    /// Normalized hardware category (`Apple Pencil` is always `.other`, never `.keyboard`).
    public let category: DeviceCategory
    /// `true` when listed under `device_connected`; `false` under `device_not_connected`.
    public let isConnected: Bool

    /// Creates a decoded Apple Bluetooth accessory record.
    public init(
        displayName: String,
        address: String?,
        vendorID: UInt16?,
        productID: UInt16?,
        minorType: String?,
        category: DeviceCategory,
        isConnected: Bool
    ) {
        self.displayName = displayName
        self.address = address
        self.vendorID = vendorID
        self.productID = productID
        self.minorType = minorType
        self.category = category
        self.isConnected = isConnected
    }
}

/// Reconciled local Apple ecosystem device rendered inside `AppleEcosystemSettingsSection`.
public struct DiscoveredAppleDevice: Equatable, Identifiable, Sendable {
    /// Stable deduplicated identifier across discovery passes.
    public let id: String
    /// Normalized user-facing display name.
    public let displayName: String
    /// Hardware category driving SF Symbol selection and onboarding guidance.
    public let category: DeviceCategory
    /// Optional human-readable model / OS subtitle (e.g. `"iPhone 13 Pro Max · iOS 18.4"`).
    public let modelSubtitle: String?
    /// Optional OS version string (e.g. `"18.4"`).
    public let osVersion: String?
    /// Optional Apple hardware product type (e.g. `"iPhone14,3"`).
    public let productType: String?
    /// Optional Apple device UDID.
    public let udid: String?
    /// Optional canonical Bluetooth MAC address.
    public let bluetoothAddress: String?
    /// Reconciled four-state onboarding readiness status.
    public let onboardingState: AppleOnboardingState
    /// Latest known battery percentage (`0...100`) when `.activeLive` or `.sleepingCached`.
    public let capacityPct: UInt8?
    /// Underlying telemetry transport when known.
    public let transport: TransportKind?
    /// Latest charging direction when matched to an active snapshot.
    public let chargingState: ChargingState?
    /// Unix timestamp (seconds) of the latest known reading or bridge heartbeat.
    public let lastUpdatedUnix: UInt64?
    /// Whether `com.apple.mobile.wireless_lockdown` `EnableWifiConnections` was reported enabled.
    public let wifiSyncEnabled: Bool?
    /// Ordered list of local sources that contributed to this device entry.
    public let sources: [AppleDiscoverySource]

    /// Creates a reconciled `DiscoveredAppleDevice` value.
    public init(
        id: String,
        displayName: String,
        category: DeviceCategory,
        modelSubtitle: String? = nil,
        osVersion: String? = nil,
        productType: String? = nil,
        udid: String? = nil,
        bluetoothAddress: String? = nil,
        onboardingState: AppleOnboardingState,
        capacityPct: UInt8? = nil,
        transport: TransportKind? = nil,
        chargingState: ChargingState? = nil,
        lastUpdatedUnix: UInt64? = nil,
        wifiSyncEnabled: Bool? = nil,
        sources: [AppleDiscoverySource] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.category = category
        self.modelSubtitle = modelSubtitle
        self.osVersion = osVersion
        self.productType = productType
        self.udid = udid
        self.bluetoothAddress = bluetoothAddress
        self.onboardingState = onboardingState
        self.capacityPct = capacityPct
        self.transport = transport
        self.chargingState = chargingState
        self.lastUpdatedUnix = lastUpdatedUnix
        self.wifiSyncEnabled = wifiSyncEnabled
        self.sources = sources
    }

    /// Context-aware SF Symbols 6 icon identifier accurately distinguishing Apple Pencil, AirPods Max,
    /// AirPods Pro, and standard Apple ecosystem categories.
    public var symbolName: String {
        let lower = AppleEcosystemDiscovery.normalizeSpaces(displayName).lowercased()
        if lower.contains("pencil") || lower.contains("stylus") || lower.contains("手写笔") {
            return "applepencil"
        }
        if lower.contains("airpods max") {
            return "airpodsmax"
        }
        if lower.contains("airpods pro") {
            return "airpodspro"
        }
        if lower.contains("airpods") {
            return "airpods"
        }
        return AppleDesignTokens.symbolName(for: category)
    }
}

/// Zero-TCC, offline local discovery actor reconciling paired Apple ecosystem devices from:
/// 1. Optional direct `devicectl list devices --json-output <temp>` (`<= 2.5s` total watchdog,
///    resolved via `DEVELOPER_DIR` / `xcode-select -p` / standard Xcode paths without ever invoking
///    the `/usr/bin/xcrun` shim, silently returning `[]` when Xcode / CLT are absent).
/// 2. `/usr/sbin/system_profiler SPBluetoothDataType -json` (`<= 2.5s` watchdog, extracting both
///    connected and paired-not-connected Apple `0x004C` peripherals while normalizing `\u{00A0}`).
/// 3. Active `UnifiedSnapshot` readings and optional Rust `IDeviceBridgeStatus` diagnostics.
///
/// Never invokes `CoreBluetooth`, never triggers any macOS TCC privacy dialog, and emits zero
/// outbound network symbols.
public actor AppleEcosystemDiscovery {
    /// Apple Inc. Bluetooth SIG Company / Vendor Identifier (`0x004C`).
    public static let appleVendorID: UInt16 = 0x004C
    /// Apple Pencil Bluetooth Product Identifier (`0x014C`).
    public static let applePencilProductID: UInt16 = 0x014C
    /// Hard watchdog deadline (`2.5s`) enforced on each local read-only subprocess probe.
    public static let discoveryTimeoutSeconds: TimeInterval = 2.5

    private static let xcodeSelectURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
    private static let systemProfilerURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
    private static let fallbackDevicectlPaths = [
        "/Applications/Xcode.app/Contents/Developer/usr/bin/devicectl",
        "/Library/Developer/CommandLineTools/usr/bin/devicectl",
    ]

    /// Creates a new zero-TCC `AppleEcosystemDiscovery` actor.
    public init() {}

    /// Runs both local read-only probes concurrently within `<= 2.5s` and reconciles their findings
    /// against `activeSnapshot` and optional `ideviceStatus`.
    ///
    /// - Parameters:
    ///   - activeSnapshot: Current unified battery snapshot collected by `BatteryDashboardStore`.
    ///   - ideviceStatus: Optional Rust `idevice_status` diagnostic snapshot.
    /// - Returns: Deterministically sorted, deduplicated `[DiscoveredAppleDevice]` inventory.
    public func discover(
        activeSnapshot: UnifiedSnapshot,
        ideviceStatus: IDeviceBridgeStatus? = nil
    ) async -> [DiscoveredAppleDevice] {
        await discoverWithInputs(
            activeSnapshot: activeSnapshot,
            ideviceStatus: ideviceStatus
        ).devices
    }

    /// Runs both local read-only probes concurrently within `<= 2.5s` and returns both the
    /// reconciled `[DiscoveredAppleDevice]` list and the raw `CoreDevice` / `SPBluetoothDataType`
    /// inputs so callers can re-reconcile in memory when `UnifiedSnapshot` updates without spawning
    /// extra subprocesses.
    ///
    /// - Parameters:
    ///   - activeSnapshot: Current unified battery snapshot collected by `BatteryDashboardStore`.
    ///   - ideviceStatus: Optional Rust `idevice_status` diagnostic snapshot.
    /// - Returns: Reconciled devices alongside cached raw `coreDevices` and `bluetoothDevices`.
    public func discoverWithInputs(
        activeSnapshot: UnifiedSnapshot,
        ideviceStatus: IDeviceBridgeStatus? = nil
    ) async -> (
        devices: [DiscoveredAppleDevice],
        coreDevices: [CoreDevicePairedRecord],
        bluetoothDevices: [BluetoothAppleAccessoryRecord]
    ) {
        async let coreDevicesTask = collectCoreDevicePairedDevices()
        async let bluetoothDevicesTask = collectSystemBluetoothAppleDevices()

        let coreDevices = await coreDevicesTask
        let bluetoothDevices = await bluetoothDevicesTask

        let devices = Self.reconcileAppleInventory(
            activeDevices: activeSnapshot.devices,
            ideviceStatus: ideviceStatus,
            coreDevices: coreDevices,
            bluetoothDevices: bluetoothDevices
        )
        return (devices, coreDevices, bluetoothDevices)
    }

    private func collectCoreDevicePairedDevices() async -> [CoreDevicePairedRecord] {
        let startTime = Date()
        let devEnv = ProcessInfo.processInfo.environment["DEVELOPER_DIR"]

        // First check explicit DEVELOPER_DIR / standard developer tool locations without spawning
        // `/usr/bin/xcrun` (whose libxcselect shim pops up a GUI "Install Command Line Developer
        // Tools" modal when neither Xcode nor CLT is installed).
        var devicectlURL = Self.resolveDevicectlURL(
            developerDirEnv: devEnv,
            xcodeSelectOutput: nil,
            isExecutable: { FileManager.default.isExecutableFile(atPath: $0) }
        )

        if devicectlURL == nil, FileManager.default.isExecutableFile(atPath: Self.xcodeSelectURL.path) {
            // `xcode-select -p` exits non-zero silently without triggering any GUI install prompt.
            let selectResult = await SubprocessRunner.run(
                executableURL: Self.xcodeSelectURL,
                arguments: ["-p"],
                timeoutSeconds: 0.5
            )
            if !selectResult.timedOut,
               selectResult.terminationStatus == 0,
               let output = String(data: selectResult.stdout, encoding: .utf8)
            {
                devicectlURL = Self.resolveDevicectlURL(
                    developerDirEnv: devEnv,
                    xcodeSelectOutput: output,
                    isExecutable: { FileManager.default.isExecutableFile(atPath: $0) }
                )
            }
        }

        guard let executableURL = devicectlURL else {
            return []
        }

        let remainingBudget = Self.discoveryTimeoutSeconds - Date().timeIntervalSince(startTime)
        guard remainingBudget >= 0.2 else {
            return []
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("omnibattery-devicectl-\(UUID().uuidString).json", isDirectory: false)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let result = await SubprocessRunner.run(
            executableURL: executableURL,
            arguments: ["list", "devices", "--json-output", tempURL.path],
            timeoutSeconds: remainingBudget
        )
        guard !result.timedOut,
              result.terminationStatus == 0,
              let data = try? Data(contentsOf: tempURL),
              !data.isEmpty
        else {
            return []
        }
        return Self.parseDevicectlJSON(data)
    }

    /// Resolves a direct executable `devicectl` binary path without invoking `/usr/bin/xcrun`
    /// (preventing macOS's `libxcselect` shim from displaying an interactive CLT installation alert
    /// on Macs without Xcode).
    ///
    /// - Parameters:
    ///   - developerDirEnv: Optional `DEVELOPER_DIR` environment variable value.
    ///   - xcodeSelectOutput: Optional stdout returned by `/usr/bin/xcode-select -p`.
    ///   - isExecutable: File-executability predicate (injectable for deterministic unit tests).
    /// - Returns: File URL to an executable `devicectl` binary, or `nil` when unavailable.
    public nonisolated static func resolveDevicectlURL(
        developerDirEnv: String?,
        xcodeSelectOutput: String?,
        isExecutable: (String) -> Bool
    ) -> URL? {
        var candidates: [String] = []
        func appendDeveloperDir(_ rawDir: String?) {
            guard let trimmed = rawDir?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty
            else {
                return
            }
            let base = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
            candidates.append("\(base)/usr/bin/devicectl")
            candidates.append("\(base)/Contents/Developer/usr/bin/devicectl")
        }

        appendDeveloperDir(developerDirEnv)
        appendDeveloperDir(xcodeSelectOutput)
        candidates.append(contentsOf: fallbackDevicectlPaths)

        var seen = Set<String>()
        for path in candidates where seen.insert(path).inserted {
            if isExecutable(path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    private func collectSystemBluetoothAppleDevices() async -> [BluetoothAppleAccessoryRecord] {
        let result = await SubprocessRunner.run(
            executableURL: Self.systemProfilerURL,
            arguments: ["SPBluetoothDataType", "-json"],
            timeoutSeconds: Self.discoveryTimeoutSeconds
        )
        guard !result.timedOut,
              result.terminationStatus == 0,
              !result.stdout.isEmpty
        else {
            return []
        }
        return Self.parseSPBluetoothAppleDevices(result.stdout)
    }

    // MARK: - Pure Deterministic Parsers

    /// Parses raw JSON bytes produced by `xcrun devicectl list devices --json-output` into paired
    /// Apple mobile/wearable `CoreDevicePairedRecord` entries (`iPhone`, `iPad`, `Apple Watch`).
    ///
    /// Returns `[]` silently on malformed JSON or unsupported payloads.
    ///
    /// - Parameter data: Raw UTF-8 JSON bytes written by `devicectl`.
    /// - Returns: Paired `iPhone` / `iPad` / `Apple Watch` records deduplicated by UDID.
    public nonisolated static func parseDevicectlJSON(_ data: Data) -> [CoreDevicePairedRecord] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = root["result"] as? [String: Any],
              let devices = result["devices"] as? [[String: Any]]
        else {
            return []
        }

        var records: [CoreDevicePairedRecord] = []
        var seenUDIDs: Set<String> = []

        for entry in devices {
            let connectionProps = entry["connectionProperties"] as? [String: Any]
            let pairingState = ((connectionProps?["pairingState"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard pairingState == "paired" else { continue }

            let deviceProps = entry["deviceProperties"] as? [String: Any]
            let hardwareProps = entry["hardwareProperties"] as? [String: Any]

            let rawUDID = ((hardwareProps?["udid"] as? String) ?? (entry["identifier"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawUDID.isEmpty else { continue }

            let udidKey = rawUDID.lowercased()
            guard seenUDIDs.insert(udidKey).inserted else { continue }

            let rawName = ((deviceProps?["name"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let productType = (hardwareProps?["productType"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let deviceType = (hardwareProps?["deviceType"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let marketingName = (hardwareProps?["marketingName"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let osVersion = (deviceProps?["osVersionNumber"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let transportType = (connectionProps?["transportType"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard let category = inferCoreDeviceCategory(
                productType: productType,
                deviceType: deviceType,
                name: rawName
            ) else {
                continue
            }

            let resolvedModel = (marketingName?.isEmpty == false ? marketingName : nil)
                ?? productType.flatMap { humanReadableModelName(for: $0) }
                ?? productType
            let normalizedName = normalizeSpaces(rawName)
            let displayName = normalizedName.isEmpty
                ? (resolvedModel ?? AppleDesignTokens.categoryDisplayName(for: category))
                : normalizedName

            records.append(
                CoreDevicePairedRecord(
                    udid: rawUDID,
                    displayName: displayName,
                    productType: productType,
                    modelDisplayName: resolvedModel,
                    osVersion: (osVersion?.isEmpty == false) ? osVersion : nil,
                    category: category,
                    isPaired: true,
                    transportType: (transportType?.isEmpty == false) ? transportType : nil
                )
            )
        }
        return records
    }

    /// Parses raw JSON bytes from `system_profiler SPBluetoothDataType -json` (both `device_connected`
    /// and `device_not_connected`), filtering strictly for Apple first-party ecosystem devices
    /// (`device_vendorID == 0x004C` or recognized Apple product families) and normalizing `\u{00A0}`.
    ///
    /// - Parameter data: Raw UTF-8 JSON bytes from `system_profiler SPBluetoothDataType -json`.
    /// - Returns: Deduplicated Apple Bluetooth ecosystem records.
    public nonisolated static func parseSPBluetoothAppleDevices(_ data: Data) -> [BluetoothAppleAccessoryRecord] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]]
        else {
            return []
        }

        var recordsByKey: [String: BluetoothAppleAccessoryRecord] = [:]
        var orderedKeys: [String] = []

        func ingest(_ list: [[String: [String: Any]]], isConnected: Bool) {
            for entry in list {
                for (rawName, attrs) in entry {
                    let normalizedName = normalizeSpaces(rawName)
                    guard !normalizedName.isEmpty else { continue }

                    let vendorID = parseHexUInt16(attrs["device_vendorID"])
                    let productID = parseHexUInt16(attrs["device_productID"])
                    let minorType = (attrs["device_minorType"] as? String)
                        .map { normalizeSpaces($0) }
                    let rawAddress = (attrs["device_address"] as? String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let address = canonicalMAC(from: rawAddress)

                    guard isAppleFirstPartyBluetoothDevice(
                        name: normalizedName,
                        vendorID: vendorID,
                        minorType: minorType
                    ) else {
                        continue
                    }

                    let category = inferAppleBluetoothCategory(
                        name: normalizedName,
                        minorType: minorType,
                        vendorID: vendorID,
                        productID: productID
                    )
                    let record = BluetoothAppleAccessoryRecord(
                        displayName: normalizedName,
                        address: address,
                        vendorID: vendorID,
                        productID: productID,
                        minorType: minorType,
                        category: category,
                        isConnected: isConnected
                    )

                    let dedupKey = address ?? "name:\(normalizeMatchKey(normalizedName))"
                    if let existing = recordsByKey[dedupKey] {
                        if !existing.isConnected && record.isConnected {
                            recordsByKey[dedupKey] = record
                        }
                    } else {
                        recordsByKey[dedupKey] = record
                        orderedKeys.append(dedupKey)
                    }
                }
            }
        }

        for controller in controllers {
            if let connected = controller["device_connected"] as? [[String: [String: Any]]] {
                ingest(connected, isConnected: true)
            }
            if let notConnected = controller["device_not_connected"] as? [[String: [String: Any]]] {
                ingest(notConnected, isConnected: false)
            }
        }

        return orderedKeys.compactMap { recordsByKey[$0] }
    }

    /// Reconciles active `UnifiedSnapshot` devices, optional Rust `IDeviceBridgeStatus`, `CoreDevice`
    /// paired entries, and `SPBluetoothDataType` Apple entries into a deduplicated four-state inventory.
    ///
    /// - Parameters:
    ///   - activeDevices: Current `UnifiedSnapshot.devices` collected across all channels.
    ///   - ideviceStatus: Optional Rust `idevice_status` payload.
    ///   - coreDevices: Paired `iPhone` / `iPad` / `Apple Watch` records from `devicectl`.
    ///   - bluetoothDevices: Paired/connected Apple Bluetooth records from `SPBluetoothDataType`.
    /// - Returns: Deterministically sorted `[DiscoveredAppleDevice]` list.
    public nonisolated static func reconcileAppleInventory(
        activeDevices: [UnifiedDeviceSnapshot],
        ideviceStatus: IDeviceBridgeStatus? = nil,
        coreDevices: [CoreDevicePairedRecord],
        bluetoothDevices: [BluetoothAppleAccessoryRecord]
    ) -> [DiscoveredAppleDevice] {
        var entries: [MutableDiscoveryEntry] = []

        // 1. Seed paired iPhone / iPad / Apple Watch records from CoreDevice (`devicectl`).
        for core in coreDevices where core.isPaired {
            entries.append(
                MutableDiscoveryEntry(
                    displayName: core.displayName,
                    category: core.category,
                    modelDisplayName: core.modelDisplayName,
                    osVersion: core.osVersion,
                    productType: core.productType,
                    udid: core.udid,
                    bluetoothAddress: nil,
                    wifiSyncEnabled: nil,
                    bridgePresence: nil,
                    bridgeTransport: nil,
                    bridgeLastSeenUnix: nil,
                    activeSnapshot: nil,
                    sources: [.coreDevice]
                )
            )
        }

        // 2. Merge paired/connected Apple first-party Bluetooth entries (`SPBluetoothDataType`).
        for bt in bluetoothDevices {
            if let idx = findMatchingEntryIndex(
                udid: nil,
                bluetoothAddress: bt.address,
                displayName: bt.displayName,
                category: bt.category,
                allowAudioFamilyMatch: false,
                in: entries
            ) {
                if entries[idx].bluetoothAddress == nil {
                    entries[idx].bluetoothAddress = bt.address
                }
                if entries[idx].category == .other && bt.category != .other {
                    entries[idx].category = bt.category
                }
                entries[idx].addSource(.systemBluetooth)
            } else {
                entries.append(
                    MutableDiscoveryEntry(
                        displayName: bt.displayName,
                        category: bt.category,
                        modelDisplayName: bluetoothModelSubtitle(for: bt),
                        osVersion: nil,
                        productType: nil,
                        udid: nil,
                        bluetoothAddress: bt.address,
                        wifiSyncEnabled: nil,
                        bridgePresence: nil,
                        bridgeTransport: nil,
                        bridgeLastSeenUnix: nil,
                        activeSnapshot: nil,
                        sources: [.systemBluetooth]
                    )
                )
            }
        }

        // 3. Merge Rust `idevice_status` diagnostic records when the bridge supports it.
        if let bridgeDevices = ideviceStatus?.devices {
            for dev in bridgeDevices {
                if let idx = findMatchingEntryIndex(
                    udid: dev.udid,
                    bluetoothAddress: nil,
                    displayName: dev.displayName,
                    category: dev.category,
                    allowAudioFamilyMatch: false,
                    in: entries
                ) {
                    if entries[idx].udid == nil {
                        entries[idx].udid = dev.udid
                    }
                    if entries[idx].productType == nil, let pt = dev.productType {
                        entries[idx].productType = pt
                        if entries[idx].modelDisplayName == nil {
                            entries[idx].modelDisplayName = humanReadableModelName(for: pt) ?? pt
                        }
                    }
                    if let wifi = dev.wifiSyncEnabled {
                        entries[idx].wifiSyncEnabled = wifi
                    }
                    entries[idx].bridgePresence = dev.presence
                    entries[idx].bridgeTransport = dev.lastTransport
                    if dev.lastSeenUnix > 0 {
                        entries[idx].bridgeLastSeenUnix = dev.lastSeenUnix
                    }
                    entries[idx].addSource(.ideviceBridge)
                } else {
                    let normalizedName = normalizeSpaces(dev.displayName)
                    let fallbackName = normalizedName.isEmpty
                        ? AppleDesignTokens.categoryDisplayName(for: dev.category)
                        : normalizedName
                    entries.append(
                        MutableDiscoveryEntry(
                            displayName: fallbackName,
                            category: dev.category,
                            modelDisplayName: dev.productType.flatMap { humanReadableModelName(for: $0) ?? $0 },
                            osVersion: nil,
                            productType: dev.productType,
                            udid: dev.udid,
                            bluetoothAddress: nil,
                            wifiSyncEnabled: dev.wifiSyncEnabled,
                            bridgePresence: dev.presence,
                            bridgeTransport: dev.lastTransport,
                            bridgeLastSeenUnix: dev.lastSeenUnix > 0 ? dev.lastSeenUnix : nil,
                            activeSnapshot: nil,
                            sources: [.ideviceBridge]
                        )
                    )
                }
            }
        }

        // 4. Reconcile against active `UnifiedSnapshot` devices.
        // Attempt UDID / canonical MAC / name matching against already-seeded Apple entries *before*
        // filtering on display-name keywords so custom-renamed 0x004C peripherals (e.g. "Desk Mouse"
        // or "My Pencil") reconcile to `.activeLive` by MAC instead of staying stuck in `.bluetoothStandby`.
        for snap in activeDevices where snap.category != .mac && snap.category != .ups {
            let snapUDID = extractIDeviceUDID(from: snap.id)
            let snapMAC = extractBluetoothMAC(from: snap.id)
            let allowFamilyMatch = snap.sourceDriver == "macos::ContinuityBLE"

            if let idx = findMatchingEntryIndex(
                udid: snapUDID,
                bluetoothAddress: snapMAC,
                displayName: snap.displayName,
                category: snap.category,
                allowAudioFamilyMatch: allowFamilyMatch,
                in: entries
            ) {
                entries[idx].adoptSnapshot(snap, udid: snapUDID, mac: snapMAC)
            } else if isAppleActiveSnapshot(snap) {
                let normalizedName = normalizeSpaces(snap.displayName)
                entries.append(
                    MutableDiscoveryEntry(
                        displayName: normalizedName.isEmpty ? snap.displayName : normalizedName,
                        category: snap.category,
                        modelDisplayName: nil,
                        osVersion: nil,
                        productType: nil,
                        udid: snapUDID,
                        bluetoothAddress: snapMAC,
                        wifiSyncEnabled: nil,
                        bridgePresence: nil,
                        bridgeTransport: nil,
                        bridgeLastSeenUnix: nil,
                        activeSnapshot: snap,
                        sources: [.liveSnapshot]
                    )
                )
            }
        }

        // 5. Finalize four-state classification and deterministic sort order.
        return entries
            .map { $0.build() }
            .sorted { lhs, rhs in
                if lhs.onboardingState.sortRank != rhs.onboardingState.sortRank {
                    return lhs.onboardingState.sortRank < rhs.onboardingState.sortRank
                }
                let lhsCat = categorySortRank(lhs.category)
                let rhsCat = categorySortRank(rhs.category)
                if lhsCat != rhsCat {
                    return lhsCat < rhsCat
                }
                return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
            }
    }

    /// Maps an Apple hardware `productType` identifier (e.g. `"iPhone14,3"`, `"iPad13,16"`) to a
    /// concise, human-readable marketing model name.
    ///
    /// - Parameter productType: Raw Apple `hw.model` / `productType` identifier.
    /// - Returns: Human-readable model string, or `nil` when unrecognized.
    public nonisolated static func humanReadableModelName(for productType: String) -> String? {
        let trimmed = productType.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let exactMap: [String: String] = [
            // iPhone 12 - 16 families
            "iPhone13,1": "iPhone 12 mini",
            "iPhone13,2": "iPhone 12",
            "iPhone13,3": "iPhone 12 Pro",
            "iPhone13,4": "iPhone 12 Pro Max",
            "iPhone14,2": "iPhone 13 Pro",
            "iPhone14,3": "iPhone 13 Pro Max",
            "iPhone14,4": "iPhone 13 mini",
            "iPhone14,5": "iPhone 13",
            "iPhone14,6": "iPhone SE (3rd Gen)",
            "iPhone14,7": "iPhone 14",
            "iPhone14,8": "iPhone 14 Plus",
            "iPhone15,2": "iPhone 14 Pro",
            "iPhone15,3": "iPhone 14 Pro Max",
            "iPhone15,4": "iPhone 15",
            "iPhone15,5": "iPhone 15 Plus",
            "iPhone16,1": "iPhone 15 Pro",
            "iPhone16,2": "iPhone 15 Pro Max",
            "iPhone17,1": "iPhone 16 Pro",
            "iPhone17,2": "iPhone 16 Pro Max",
            "iPhone17,3": "iPhone 16",
            "iPhone17,4": "iPhone 16 Plus",
            "iPhone17,5": "iPhone 16e",
            // iPad Air / Pro / mini families
            "iPad13,1": "iPad Air (4th Gen)",
            "iPad13,2": "iPad Air (4th Gen)",
            "iPad13,4": "iPad Pro 11\"",
            "iPad13,5": "iPad Pro 11\"",
            "iPad13,6": "iPad Pro 11\"",
            "iPad13,7": "iPad Pro 11\"",
            "iPad13,8": "iPad Pro 12.9\"",
            "iPad13,9": "iPad Pro 12.9\"",
            "iPad13,10": "iPad Pro 12.9\"",
            "iPad13,11": "iPad Pro 12.9\"",
            "iPad13,16": "iPad Air",
            "iPad13,17": "iPad Air",
            "iPad13,18": "iPad (10th Gen)",
            "iPad13,19": "iPad (10th Gen)",
            "iPad14,1": "iPad mini (6th Gen)",
            "iPad14,2": "iPad mini (6th Gen)",
            "iPad14,3": "iPad Pro 11\" (M2)",
            "iPad14,4": "iPad Pro 11\" (M2)",
            "iPad14,5": "iPad Pro 12.9\" (M2)",
            "iPad14,6": "iPad Pro 12.9\" (M2)",
            "iPad14,8": "iPad Air 11\" (M2)",
            "iPad14,9": "iPad Air 11\" (M2)",
            "iPad14,10": "iPad Air 13\" (M2)",
            "iPad14,11": "iPad Air 13\" (M2)",
            "iPad16,1": "iPad mini (A17 Pro)",
            "iPad16,2": "iPad mini (A17 Pro)",
            "iPad16,3": "iPad Pro 11\" (M4)",
            "iPad16,4": "iPad Pro 11\" (M4)",
            "iPad16,5": "iPad Pro 13\" (M4)",
            "iPad16,6": "iPad Pro 13\" (M4)",
        ]
        if let mapped = exactMap[trimmed] {
            return mapped
        }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("iphone") { return "iPhone" }
        if lower.hasPrefix("ipad") { return "iPad" }
        if lower.hasPrefix("watch") { return "Apple Watch" }
        return nil
    }

    /// Generates a deterministic Apple ecosystem onboarding showcase list covering all four states
    /// for `store.useShowcasePreview == true` and Xcode Canvas previews.
    ///
    /// - Parameters:
    ///   - language: Active resolved UI language.
    ///   - nowUnix: Reference Unix timestamp in seconds.
    /// - Returns: Deterministic 5-device showcase onboarding list.
    public nonisolated static func showcaseDevices(
        language: ResolvedLanguage = OmniL10nStore.currentResolvedLanguage(),
        nowUnix: UInt64 = UInt64(Date().timeIntervalSince1970)
    ) -> [DiscoveredAppleDevice] {
        [
            DiscoveredAppleDevice(
                id: "showcase:iphone",
                displayName: OmniL10n.text(zh: "我的 iPhone", en: "My iPhone", language: language),
                category: .phone,
                modelSubtitle: "iPhone 13 Pro Max · iOS 18.4",
                osVersion: "18.4",
                productType: "iPhone14,3",
                udid: "00008110-SHOWCASE-IPHONE",
                onboardingState: .activeLive,
                capacityPct: 94,
                transport: .wifiLockdown,
                chargingState: .charging,
                lastUpdatedUnix: nowUnix - 12,
                wifiSyncEnabled: true,
                sources: [.coreDevice, .ideviceBridge, .liveSnapshot]
            ),
            DiscoveredAppleDevice(
                id: "showcase:airpods-pro",
                displayName: "AirPods Pro",
                category: .earbuds,
                modelSubtitle: OmniL10n.text(zh: "蓝牙已连接", en: "Bluetooth Connected", language: language),
                onboardingState: .activeLive,
                capacityPct: 89,
                transport: .bluetoothLe,
                chargingState: .discharging,
                lastUpdatedUnix: nowUnix - 8,
                sources: [.systemBluetooth, .liveSnapshot]
            ),
            DiscoveredAppleDevice(
                id: "showcase:apple-watch",
                displayName: "Apple Watch",
                category: .watch,
                modelSubtitle: "watchOS 11",
                osVersion: "11",
                onboardingState: .sleepingCached,
                capacityPct: 68,
                transport: .wifiCompanion,
                chargingState: .discharging,
                lastUpdatedUnix: nowUnix - 360,
                sources: [.ideviceBridge, .liveSnapshot]
            ),
            DiscoveredAppleDevice(
                id: "showcase:ipad-air",
                displayName: OmniL10n.text(zh: "我的 iPad Air", en: "My iPad Air", language: language),
                category: .tablet,
                modelSubtitle: "iPad Air · iPadOS 18.4",
                osVersion: "18.4",
                productType: "iPad13,16",
                udid: "00008103-SHOWCASE-IPAD",
                onboardingState: .needsFirstUSBWiFiActivation,
                wifiSyncEnabled: false,
                sources: [.coreDevice]
            ),
            DiscoveredAppleDevice(
                id: "showcase:apple-pencil",
                displayName: "Apple Pencil",
                category: .other,
                modelSubtitle: "Apple Pencil",
                onboardingState: .bluetoothStandby,
                sources: [.systemBluetooth]
            ),
        ]
    }

    // MARK: - Internal Normalization & Matching Helpers

    /// Replaces Unicode non-breaking spaces (`\u{00A0}`, `\u{202F}`) with regular spaces and trims.
    public nonisolated static func normalizeSpaces(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private nonisolated static func normalizeMatchKey(_ raw: String) -> String {
        normalizeSpaces(raw)
            .lowercased()
            .unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init)
            .joined()
    }

    private nonisolated static func parseHexUInt16(_ raw: Any?) -> UInt16? {
        if let intVal = raw as? Int, (0...Int(UInt16.max)).contains(intVal) {
            return UInt16(intVal)
        }
        if let number = raw as? NSNumber {
            let val = number.intValue
            if (0...Int(UInt16.max)).contains(val) {
                return UInt16(val)
            }
        }
        guard let str = raw as? String else { return nil }
        let cleaned = str.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("0x") || cleaned.hasPrefix("0X") {
            return UInt16(cleaned.dropFirst(2), radix: 16)
        }
        return UInt16(cleaned, radix: 10) ?? UInt16(cleaned, radix: 16)
    }

    private nonisolated static func canonicalMAC(from raw: String?) -> String? {
        guard let raw else { return nil }
        let hexOnly = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .filter(\.isHexDigit)
        guard hexOnly.count == 12 else { return nil }
        let pairs = stride(from: 0, to: 12, by: 2).map { offset -> String in
            let start = hexOnly.index(hexOnly.startIndex, offsetBy: offset)
            let end = hexOnly.index(start, offsetBy: 2)
            return String(hexOnly[start..<end])
        }
        return pairs.joined(separator: ":")
    }

    private nonisolated static func extractIDeviceUDID(from snapshotID: String) -> String? {
        let lower = snapshotID.lowercased()
        if lower.hasPrefix("idevice:ios:") {
            let raw = String(snapshotID.dropFirst("idevice:ios:".count))
            return raw.isEmpty ? nil : raw
        }
        if lower.hasPrefix("idevice:watch:") {
            let raw = String(snapshotID.dropFirst("idevice:watch:".count))
            return raw.isEmpty ? nil : raw
        }
        if lower.hasPrefix("idevice:") {
            let raw = String(snapshotID.dropFirst("idevice:".count))
            return raw.isEmpty ? nil : raw
        }
        return nil
    }

    private nonisolated static func extractBluetoothMAC(from snapshotID: String) -> String? {
        let lower = snapshotID.lowercased()
        guard lower.hasPrefix("bt:") else { return nil }
        return canonicalMAC(from: String(lower.dropFirst(3)))
    }

    private nonisolated static func inferCoreDeviceCategory(
        productType: String?,
        deviceType: String?,
        name: String
    ) -> DeviceCategory? {
        let combined = "\(productType ?? "") \(deviceType ?? "") \(normalizeSpaces(name))".lowercased()
        if combined.contains("appletv") || combined.contains("realitydevice") {
            return nil
        }
        if combined.contains("iphone") {
            return .phone
        }
        if combined.contains("ipad") {
            return .tablet
        }
        if combined.contains("watch") {
            return .watch
        }
        return nil
    }

    private nonisolated static func isAppleFirstPartyBluetoothDevice(
        name: String,
        vendorID: UInt16?,
        minorType: String?
    ) -> Bool {
        if vendorID == appleVendorID {
            return true
        }
        let lower = normalizeSpaces("\(name) \(minorType ?? "")").lowercased()
        let appleKeywords = [
            "iphone",
            "ipad",
            "apple watch",
            "airpods",
            "beats",
            "powerbeats",
            "magic mouse",
            "magic keyboard",
            "magic trackpad",
            "妙控鼠标",
            "妙控键盘",
            "妙控板",
            "apple pencil",
        ]
        return appleKeywords.contains(where: { lower.contains($0) })
    }

    private nonisolated static func inferAppleBluetoothCategory(
        name: String,
        minorType: String?,
        vendorID: UInt16?,
        productID: UInt16?
    ) -> DeviceCategory {
        let lowerName = normalizeSpaces(name).lowercased()
        let lowerMinor = normalizeSpaces(minorType ?? "").lowercased()

        // Explicit Apple Pencil / Stylus priority before `minorType == "Keyboard"`.
        if (vendorID == appleVendorID && productID == applePencilProductID)
            || lowerName.contains("pencil")
            || lowerName.contains("stylus")
            || lowerName.contains("手写笔")
        {
            return .other
        }
        if lowerName.contains("iphone") {
            return .phone
        }
        if lowerName.contains("ipad") {
            return .tablet
        }
        if lowerName.contains("apple watch") || lowerMinor.contains("watch") {
            return .watch
        }
        if lowerName.contains("airpods max") {
            return .headset
        }
        if lowerName.contains("airpods")
            || lowerName.contains("powerbeats")
            || lowerName.contains("beats fit")
            || lowerName.contains("beats studio buds")
            || lowerName.contains("beats solo buds")
            || lowerName.contains("beats flex")
            || lowerName.contains("beatsx")
        {
            return .earbuds
        }
        if lowerName.contains("beats") {
            return .headset
        }
        if lowerName.contains("trackpad") || lowerName.contains("触控板") || lowerName.contains("妙控板") || lowerMinor.contains("trackpad") {
            return .trackpad
        }
        if lowerName.contains("keyboard") || lowerName.contains("键盘") || lowerMinor.contains("keyboard") {
            return .keyboard
        }
        if lowerName.contains("mouse") || lowerName.contains("鼠标") || lowerMinor.contains("mouse") {
            return .mouse
        }
        if lowerMinor.contains("headphone") || lowerMinor.contains("headset") {
            return .headset
        }
        return .other
    }

    private nonisolated static func isAppleActiveSnapshot(_ device: UnifiedDeviceSnapshot) -> Bool {
        if device.category == .mac || device.category == .ups {
            return false
        }
        if device.sourceDriver.hasPrefix("idevice::")
            || device.id.lowercased().hasPrefix("idevice:")
            || device.sourceDriver == "macos::ContinuityBLE"
        {
            return true
        }
        if device.category == .phone || device.category == .tablet || device.category == .watch {
            return true
        }
        return isAppleFirstPartyBluetoothDevice(name: device.displayName, vendorID: nil, minorType: nil)
    }

    private nonisolated static func bluetoothModelSubtitle(for record: BluetoothAppleAccessoryRecord) -> String? {
        let lower = record.displayName.lowercased()
        if lower.contains("pencil") || (record.vendorID == appleVendorID && record.productID == applePencilProductID) {
            return "Apple Pencil"
        }
        if record.category == .phone || record.category == .tablet || record.category == .watch {
            return AppleDesignTokens.categoryDisplayName(for: record.category)
        }
        return nil
    }

    private nonisolated static func audioFamilyToken(for normalizedName: String) -> String {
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

    private nonisolated static func areCategoriesCompatible(_ lhs: DeviceCategory, _ rhs: DeviceCategory) -> Bool {
        if lhs == rhs || lhs == .other || rhs == .other {
            return true
        }
        return (lhs == .earbuds && rhs == .headset) || (lhs == .headset && rhs == .earbuds)
    }

    private nonisolated static func findMatchingEntryIndex(
        udid: String?,
        bluetoothAddress: String?,
        displayName: String,
        category: DeviceCategory,
        allowAudioFamilyMatch: Bool,
        in entries: [MutableDiscoveryEntry]
    ) -> Int? {
        if let udidLower = udid?.lowercased(), !udidLower.isEmpty {
            if let idx = entries.firstIndex(where: { $0.udid?.lowercased() == udidLower }) {
                return idx
            }
        }
        if let mac = canonicalMAC(from: bluetoothAddress) {
            if let idx = entries.firstIndex(where: { $0.bluetoothAddress == mac }) {
                return idx
            }
        }

        let nameKey = normalizeMatchKey(displayName)
        if !nameKey.isEmpty {
            if let idx = entries.firstIndex(where: { entry in
                areCategoriesCompatible(entry.category, category)
                    && normalizeMatchKey(entry.displayName) == nameKey
            }) {
                return idx
            }
        }

        if allowAudioFamilyMatch && (category == .earbuds || category == .headset) {
            let token = audioFamilyToken(for: nameKey)
            if !token.isEmpty {
                let matches = entries.indices.filter { idx in
                    let entry = entries[idx]
                    guard entry.category == .earbuds || entry.category == .headset else { return false }
                    return audioFamilyToken(for: normalizeMatchKey(entry.displayName)) == token
                }
                if matches.count == 1 {
                    return matches[0]
                }
            }
        }
        return nil
    }

    private nonisolated static func categorySortRank(_ category: DeviceCategory) -> Int {
        switch category {
        case .phone: return 0
        case .tablet: return 1
        case .watch: return 2
        case .earbuds: return 3
        case .headset: return 4
        case .keyboard: return 5
        case .mouse: return 6
        case .trackpad: return 7
        case .other: return 8
        case .controller: return 9
        case .mac: return 10
        case .ups: return 11
        }
    }

    private struct MutableDiscoveryEntry {
        var displayName: String
        var category: DeviceCategory
        var modelDisplayName: String?
        var osVersion: String?
        var productType: String?
        var udid: String?
        var bluetoothAddress: String?
        var wifiSyncEnabled: Bool?
        var bridgePresence: PresenceState?
        var bridgeTransport: TransportKind?
        var bridgeLastSeenUnix: UInt64?
        var activeSnapshot: UnifiedDeviceSnapshot?
        var sources: [AppleDiscoverySource]

        mutating func addSource(_ source: AppleDiscoverySource) {
            if !sources.contains(source) {
                sources.append(source)
            }
        }

        mutating func adoptSnapshot(_ snap: UnifiedDeviceSnapshot, udid: String?, mac: String?) {
            if self.udid == nil { self.udid = udid }
            if self.bluetoothAddress == nil { self.bluetoothAddress = mac }
            if self.category == .other && snap.category != .other {
                self.category = snap.category
            }
            if let existing = activeSnapshot {
                if !existing.hasKnownReading && snap.hasKnownReading {
                    activeSnapshot = snap
                } else if existing.presence != .online && snap.presence == .online {
                    activeSnapshot = snap
                } else if snap.lastUpdatedUnix > existing.lastUpdatedUnix && !snap.isStale {
                    activeSnapshot = snap
                }
            } else {
                activeSnapshot = snap
            }
            addSource(.liveSnapshot)
        }

        func build() -> DiscoveredAppleDevice {
            let state: AppleOnboardingState
            let capacityPct: UInt8?
            let transport: TransportKind?
            let chargingState: ChargingState?
            let lastUpdatedUnix: UInt64?

            if let snap = activeSnapshot, snap.hasKnownReading {
                if snap.presence == .online && !snap.isStale {
                    state = .activeLive
                } else {
                    state = .sleepingCached
                }
                capacityPct = snap.capacityPct
                transport = snap.transport
                chargingState = snap.chargingState
                lastUpdatedUnix = snap.lastUpdatedUnix
            } else if let presence = bridgePresence, presence == .online || presence == .asleep {
                state = (presence == .online) ? .activeLive : .sleepingCached
                capacityPct = nil
                transport = bridgeTransport
                chargingState = nil
                lastUpdatedUnix = bridgeLastSeenUnix
            } else if category == .phone || category == .tablet || category == .watch {
                state = .needsFirstUSBWiFiActivation
                capacityPct = nil
                transport = bridgeTransport
                chargingState = nil
                lastUpdatedUnix = bridgeLastSeenUnix
            } else {
                state = .bluetoothStandby
                capacityPct = nil
                transport = nil
                chargingState = nil
                lastUpdatedUnix = nil
            }

            let subtitle = formatModelSubtitle(
                model: modelDisplayName,
                osVersion: osVersion,
                category: category
            )

            let stableID: String
            if let udid, !udid.isEmpty {
                stableID = "apple:udid:\(udid.lowercased())"
            } else if let mac = bluetoothAddress, !mac.isEmpty {
                stableID = "apple:bt:\(mac)"
            } else {
                stableID = "apple:\(category.rawValue):\(AppleEcosystemDiscovery.normalizeMatchKey(displayName))"
            }

            return DiscoveredAppleDevice(
                id: stableID,
                displayName: displayName,
                category: category,
                modelSubtitle: subtitle,
                osVersion: osVersion,
                productType: productType,
                udid: udid,
                bluetoothAddress: bluetoothAddress,
                onboardingState: state,
                capacityPct: capacityPct,
                transport: transport,
                chargingState: chargingState,
                lastUpdatedUnix: lastUpdatedUnix,
                wifiSyncEnabled: wifiSyncEnabled,
                sources: sources
            )
        }

        private func formatModelSubtitle(
            model: String?,
            osVersion: String?,
            category: DeviceCategory
        ) -> String? {
            let trimmedModel = model?.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedOS = osVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
            let osLabel: String?
            if let trimmedOS, !trimmedOS.isEmpty {
                switch category {
                case .phone: osLabel = "iOS \(trimmedOS)"
                case .tablet: osLabel = "iPadOS \(trimmedOS)"
                case .watch: osLabel = "watchOS \(trimmedOS)"
                default: osLabel = trimmedOS
                }
            } else {
                osLabel = nil
            }

            switch (trimmedModel?.isEmpty == false ? trimmedModel : nil, osLabel) {
            case let (m?, o?):
                return "\(m) · \(o)"
            case let (m?, nil):
                return m
            case let (nil, o?):
                return o
            case (nil, nil):
                return nil
            }
        }
    }
}
