import Carbon.HIToolbox
import Darwin
import Foundation
import IOKit
import IOKit.ps

/// Connected Bluetooth device identity metadata extracted from `SPBluetoothDataType -json` even
/// when `system_profiler` omits `device_batteryLevel*` fields (common for BLE HID-over-GATT keyboards).
public struct ConnectedBluetoothMetadata: Sendable, Equatable {
    /// Raw Bluetooth MAC address (e.g. `"DE:8B:59:5B:70:CF"`), when present.
    public let address: String?
    /// Authoritative Bluetooth Class-of-Device / Appearance minor type (e.g. `"Keyboard"`).
    public let minorType: String?

    /// Creates connected Bluetooth device metadata.
    public init(address: String?, minorType: String?) {
        self.address = address
        self.minorType = minorType
    }
}

/// Canonical identity record extracted from `SPBluetoothDataType -json` (`device_connected` or
/// `device_not_connected`) used for MAC-indexed accessory power recovery and unpair pruning.
public struct BluetoothDeviceIdentity: Sendable, Equatable {
    /// Canonical `bt:xx:xx:xx:xx:xx:xx` identifier.
    public let canonicalID: String
    /// User-configured or hardware Bluetooth display name (e.g. `"EDIFIER W820NB 双金标版"`).
    public let displayName: String
    /// Raw Bluetooth MAC address (e.g. `"CC:14:BC:D0:62:47"`).
    public let address: String
    /// Optional Bluetooth minor class/appearance string (e.g. `"Headset"`, `"Keyboard"`).
    public let minorType: String?
    /// Optional USB/Bluetooth SIG Vendor ID parsed from `device_vendorID` (e.g. `0x004C` for Apple).
    public let vendorID: UInt16?
    /// Optional Bluetooth Product ID parsed from `device_productID` (e.g. `0x200E` for AirPods Pro).
    public let productID: UInt16?

    /// Creates a `BluetoothDeviceIdentity`.
    public init(
        canonicalID: String,
        displayName: String,
        address: String,
        minorType: String?,
        vendorID: UInt16? = nil,
        productID: UInt16? = nil
    ) {
        self.canonicalID = canonicalID
        self.displayName = displayName
        self.address = address
        self.minorType = minorType
        self.vendorID = vendorID
        self.productID = productID
    }
}

/// Dual-indexed Bluetooth inventory snapshot extracted from `SPBluetoothDataType -json`, supporting
/// both unambiguous name lookup and exact MAC lookup while tracking active vs. paired devices.
public struct BluetoothInventorySnapshot: Sendable, Equatable {
    /// Unambiguous connected Bluetooth metadata keyed by lowercase trimmed display name.
    public let connectedByName: [String: ConnectedBluetoothMetadata]
    /// Connected and paired Bluetooth identities keyed by canonical `bt:xx:xx:xx:xx:xx:xx` ID.
    public let byCanonicalID: [String: BluetoothDeviceIdentity]
    /// Canonical `bt:` identifiers currently present under `device_connected`.
    public let connectedCanonicalIDs: Set<String>
    /// Canonical `bt:` identifiers present under either `device_connected` or `device_not_connected`.
    public let pairedCanonicalIDs: Set<String>
    /// `true` when freshly parsed from a live `SPBluetoothDataType` controller tree; `false` on
    /// empty/timeout fallback so cache reconciliation never prunes paired devices on transient timeouts.
    public let isAuthoritativeProfilerRead: Bool

    /// Empty non-authoritative baseline inventory.
    public static let empty = BluetoothInventorySnapshot(
        connectedByName: [:],
        byCanonicalID: [:],
        connectedCanonicalIDs: [],
        pairedCanonicalIDs: [],
        isAuthoritativeProfilerRead: false
    )

    /// Creates a `BluetoothInventorySnapshot`.
    public init(
        connectedByName: [String: ConnectedBluetoothMetadata],
        byCanonicalID: [String: BluetoothDeviceIdentity],
        connectedCanonicalIDs: Set<String>,
        pairedCanonicalIDs: Set<String>,
        isAuthoritativeProfilerRead: Bool
    ) {
        self.connectedByName = connectedByName
        self.byCanonicalID = byCanonicalID
        self.connectedCanonicalIDs = connectedCanonicalIDs
        self.pairedCanonicalIDs = pairedCanonicalIDs
        self.isAuthoritativeProfilerRead = isAuthoritativeProfilerRead
    }

    /// Produces a safe fallback view when `system_profiler` times out: retains MAC/name/category
    /// lookup tables so active `IOPowerSources` peripherals keep stable IDs and categories, while
    /// clearing live connection assertions and disabling unpair pruning.
    public func degradedForTimeoutFallback() -> BluetoothInventorySnapshot {
        BluetoothInventorySnapshot(
            connectedByName: connectedByName,
            byCanonicalID: byCanonicalID,
            connectedCanonicalIDs: [],
            pairedCanonicalIDs: pairedCanonicalIDs,
            isAuthoritativeProfilerRead: false
        )
    }
}

/// Combined L0 Bluetooth collection output carrying both normalized battery snapshots and the
/// latest connected/paired Bluetooth inventory for `PeripheralBatteryCacheStore` reconciliation.
public struct L0BluetoothCollectionResult: Sendable, Equatable {
    /// Merged L0 Bluetooth battery snapshots.
    public let devices: [UnifiedDeviceSnapshot]
    /// Connected and paired Bluetooth device inventory.
    public let inventory: BluetoothInventorySnapshot

    /// Creates an `L0BluetoothCollectionResult`.
    public init(devices: [UnifiedDeviceSnapshot], inventory: BluetoothInventorySnapshot) {
        self.devices = devices
        self.inventory = inventory
    }
}

/// L0 Zero-TCC Bluetooth battery collector combining:
/// 1. Direct IORegistry fast-read (`AppleDeviceManagementHIDEventService` / `IOBluetoothHIDDriver`)
///    for Apple Magic Keyboard / Magic Mouse / Magic Trackpad and classic Bluetooth HID peripherals
///    without opening any `IOHIDDevice` handle (zero Input Monitoring TCC dialogs).
/// 2. `IOKit` Accessory Power Sources (`IOPSCopyPowerSourcesByType(4)` / `pmset -g accps` fallback)
///    for third-party BLE HID-over-GATT keyboards, mice, gamepads, and styluses (such as
///    `AULA-S99-5.2-1`, `Keychron`, `NuPhy`, `Logitech MX`, `Xbox`, and `DualSense`) whose battery
///    percentages are published by macOS `powerd` rather than `SPBluetoothDataType`.
/// 3. Asynchronous, timeout-guarded (`<= 3s`) `system_profiler SPBluetoothDataType -json` parsing
///    for connected AirPods / Beats (Left / Right / Case breakdown) and connected device MAC /
///    `device_minorType` metadata enrichment (correcting composite NKRO+MouseKeys BLE keyboards
///    that `powerd` tags as `"Mouse"`).
///
/// Also exposes `isSecureEventInputActive()` so active BLE HID++ writes can be paused when a macOS
/// secure password field holds `IsSecureEventInputEnabled()`.
public actor SystemBTCollector {
    private static let systemProfilerURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
    private static let pmsetURL = URL(fileURLWithPath: "/usr/bin/pmset")
    private static let profilerTimeoutSeconds: TimeInterval = 4.5
    private static let pmsetTimeoutSeconds: TimeInterval = 2.0
    /// `IOPowerSourcesPrivate.h` `kIOPSSourceOnlyAccessories` selector (`4`).
    private static let iopsSourceOnlyAccessories: Int32 = 4

    /// Latest unambiguous `"0xVID:0xPID" -> cleanModelName` catalog extracted from `SPBluetoothDataType -json`
    /// for cross-transport 2.4GHz USB receiver model recognition.
    public private(set) var latestVIDPIDModelCatalog: [String: String] = [:]
    /// Last valid Bluetooth inventory retained across transient `system_profiler` timeouts so
    /// active `IOPowerSources` peripherals never suffer canonical ID or category flip-flops.
    private var lastKnownInventory: BluetoothInventorySnapshot?

    /// Creates a new L0 zero-TCC `SystemBTCollector` actor instance.
    public init() {}

    /// Reports whether macOS Secure Event Input (e.g. a password prompt or terminal secure entry)
    /// is currently active. Callers must pause active BLE HID++ writes while this returns `true`.
    public nonisolated static func isSecureEventInputActive() -> Bool {
        IsSecureEventInputEnabled()
    }

    /// Executes an asynchronous L0 Bluetooth collection pass combining `SPBluetoothDataType -json`,
    /// `IOKit` Accessory Power Sources (`IOPSCopyPowerSourcesByType(4)` / `pmset -g accps` fallback),
    /// and fast `IORegistry` Magic peripheral reads.
    ///
    /// - Returns: Merged and normalized `UnifiedDeviceSnapshot` list for all connected L0 Bluetooth
    ///   peripherals reporting battery levels.
    public func collect() async -> [UnifiedDeviceSnapshot] {
        await collectWithInventory().devices
    }

    /// Executes an asynchronous L0 Bluetooth collection pass and returns both merged battery
    /// snapshots and the connected/paired Bluetooth inventory for offline cache reconciliation.
    public func collectWithInventory() async -> L0BluetoothCollectionResult {
        let now = UInt64(Date().timeIntervalSince1970)
        let ioregDevices = Self.collectIORegistryMagicPeripherals(nowUnix: now)
        let (profilerDevices, inventory) = await collectSystemProfilerBluetoothAndInventory(nowUnix: now)
        let accessoryDevices = await collectAccessoryPowerSources(
            connectedMetadata: inventory.connectedByName,
            inventory: inventory,
            nowUnix: now
        )

        let merged = Self.mergeL0BluetoothSnapshots(
            profilerDevices: profilerDevices,
            accessoryDevices: accessoryDevices,
            ioregDevices: ioregDevices
        )
        return L0BluetoothCollectionResult(devices: merged, inventory: inventory)
    }

    /// Merges L0 Bluetooth snapshots across `SPBluetoothDataType`, `IOPowerSources` accessories,
    /// and `IORegistry` HID drivers while preserving split AirPods `parts` and authoritative categories.
    ///
    /// - Parameters:
    ///   - profilerDevices: Snapshots decoded directly from `SPBluetoothDataType -json`.
    ///   - accessoryDevices: Snapshots decoded from `IOPSCopyPowerSourcesByType(4)` or `pmset -g accps`.
    ///   - ioregDevices: Snapshots decoded from `AppleDeviceManagementHIDEventService` / `IOBluetoothHIDDriver`.
    /// - Returns: Deduplicated L0 Bluetooth snapshots keyed by canonical `id`.
    public nonisolated static func mergeL0BluetoothSnapshots(
        profilerDevices: [UnifiedDeviceSnapshot],
        accessoryDevices: [UnifiedDeviceSnapshot],
        ioregDevices: [UnifiedDeviceSnapshot]
    ) -> [UnifiedDeviceSnapshot] {
        var mergedById: [String: UnifiedDeviceSnapshot] = [:]
        for dev in profilerDevices {
            mergedById[dev.id] = dev
        }
        for dev in accessoryDevices {
            if var existing = mergedById[dev.id] {
                if existing.parts != nil {
                    if existing.chargingState == .unknown && dev.chargingState != .unknown {
                        existing.chargingState = dev.chargingState
                        existing.chargingConfirmedAtUnix = dev.chargingConfirmedAtUnix
                    }
                    mergedById[dev.id] = existing
                } else {
                    var enriched = dev
                    if enriched.category == .other && existing.category != .other {
                        enriched.category = existing.category
                    }
                    mergedById[dev.id] = enriched
                }
            } else {
                mergedById[dev.id] = dev
            }
        }
        // Prefer direct IORegistry readings for Magic peripherals (fresher than system_profiler),
        // while preserving any AirPods split-earbud parts and charging states.
        for dev in ioregDevices {
            if let existing = mergedById[dev.id] {
                var enriched = dev
                if enriched.parts == nil {
                    enriched.parts = existing.parts
                }
                if enriched.category == .other && existing.category != .other {
                    enriched.category = existing.category
                }
                if enriched.chargingState == .unknown && existing.chargingState != .unknown {
                    enriched.chargingState = existing.chargingState
                    enriched.chargingConfirmedAtUnix = existing.chargingConfirmedAtUnix
                }
                mergedById[dev.id] = enriched
            } else {
                mergedById[dev.id] = dev
            }
        }
        return Array(mergedById.values)
    }

    /// Performs a fast, non-TCC IORegistry read of Apple Magic peripherals and Bluetooth HID
    /// devices exposing `BatteryPercent` under `AppleDeviceManagementHIDEventService` and
    /// `IOBluetoothHIDDriver`.
    ///
    /// - Parameter nowUnix: Current Unix timestamp in seconds applied to emitted snapshots.
    /// - Returns: Normalized snapshots for peripherals publishing `BatteryPercent` in IORegistry.
    public nonisolated static func collectIORegistryMagicPeripherals(
        nowUnix: UInt64 = UInt64(Date().timeIntervalSince1970)
    ) -> [UnifiedDeviceSnapshot] {
        let serviceClasses = [
            "AppleDeviceManagementHIDEventService",
            "IOBluetoothHIDDriver",
        ]

        var byId: [String: UnifiedDeviceSnapshot] = [:]
        for className in serviceClasses {
            guard let matching = IOServiceMatching(className) else { continue }
            var iterator: io_iterator_t = IO_OBJECT_NULL
            let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
            guard kr == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iterator) }

            var service = IOIteratorNext(iterator)
            while service != IO_OBJECT_NULL {
                defer {
                    IOObjectRelease(service)
                    service = IOIteratorNext(iterator)
                }

                var unmanagedProps: Unmanaged<CFMutableDictionary>?
                let propStatus = IORegistryEntryCreateCFProperties(
                    service,
                    &unmanagedProps,
                    kCFAllocatorDefault,
                    0
                )
                guard propStatus == KERN_SUCCESS,
                      let props = unmanagedProps?.takeRetainedValue() as? [String: Any],
                      let snapshot = parseIORegistryBatteryProperties(props, nowUnix: nowUnix)
                else {
                    continue
                }
                if byId[snapshot.id] == nil {
                    byId[snapshot.id] = snapshot
                }
            }
        }
        return Array(byId.values)
    }

    /// Runs `/usr/sbin/system_profiler SPBluetoothDataType -json` asynchronously with a hard
    /// `<= 3s` watchdog timeout and decodes connected Bluetooth battery telemetry.
    ///
    /// - Parameter nowUnix: Current Unix timestamp in seconds applied to emitted snapshots.
    /// - Returns: Decoded snapshots, or `[]` if `system_profiler` fails or times out.
    public func collectSystemProfilerBluetooth(
        nowUnix: UInt64 = UInt64(Date().timeIntervalSince1970)
    ) async -> [UnifiedDeviceSnapshot] {
        let (snapshots, _) = await collectSystemProfilerBluetoothAndInventory(nowUnix: nowUnix)
        return snapshots
    }

    private func collectSystemProfilerBluetoothAndInventory(
        nowUnix: UInt64
    ) async -> ([UnifiedDeviceSnapshot], BluetoothInventorySnapshot) {
        let result = await SubprocessRunner.run(
            executableURL: Self.systemProfilerURL,
            arguments: ["SPBluetoothDataType", "-json"],
            timeoutSeconds: Self.profilerTimeoutSeconds
        )
        guard !result.timedOut, result.terminationStatus == 0, !result.stdout.isEmpty else {
            let fallback = lastKnownInventory?.degradedForTimeoutFallback() ?? .empty
            return ([], fallback)
        }
        let snapshots = Self.parseSystemProfilerJSON(result.stdout, nowUnix: nowUnix)
        let vidPidCatalog = DeviceNameRecognizer.extractBluetoothVIDPIDCatalog(from: result.stdout)
        if !vidPidCatalog.isEmpty {
            for (k, v) in vidPidCatalog {
                latestVIDPIDModelCatalog[k] = v
            }
        }
        let inventory = Self.extractBluetoothInventory(result.stdout)
        if inventory.isAuthoritativeProfilerRead {
            lastKnownInventory = inventory
            return (snapshots, inventory)
        }
        let fallback = lastKnownInventory?.degradedForTimeoutFallback() ?? inventory
        return (snapshots, fallback)
    }

    /// Reads connected macOS Accessory Power Sources via `IOPSCopyPowerSourcesByType(4)` (`< 0.3ms`,
    /// zero TCC), falling back to `/usr/bin/pmset -g accps` only when the symbol is unavailable.
    ///
    /// - Parameters:
    ///   - connectedMetadata: Connected Bluetooth MAC & `device_minorType` lookup keyed by lowercase name.
    ///   - inventory: Optional dual-indexed Bluetooth inventory enabling MAC-based empty-name recovery.
    ///   - nowUnix: Current Unix timestamp in seconds.
    /// - Returns: Normalized accessory snapshots.
    public func collectAccessoryPowerSources(
        connectedMetadata: [String: ConnectedBluetoothMetadata] = [:],
        inventory: BluetoothInventorySnapshot? = nil,
        nowUnix: UInt64 = UInt64(Date().timeIntervalSince1970)
    ) async -> [UnifiedDeviceSnapshot] {
        if let descriptions = Self.copyAccessoryPowerSourceDescriptions() {
            var byId: [String: UnifiedDeviceSnapshot] = [:]
            for desc in descriptions {
                if let snap = Self.parseAccessoryPowerSourceDescription(
                    desc,
                    connectedMetadata: connectedMetadata,
                    inventory: inventory,
                    nowUnix: nowUnix
                ), byId[snap.id] == nil {
                    byId[snap.id] = snap
                }
            }
            return Array(byId.values)
        }

        let pmsetResult = await SubprocessRunner.run(
            executableURL: Self.pmsetURL,
            arguments: ["-g", "accps"],
            timeoutSeconds: Self.pmsetTimeoutSeconds
        )
        guard !pmsetResult.timedOut,
              pmsetResult.terminationStatus == 0,
              let text = String(data: pmsetResult.stdout, encoding: .utf8),
              !text.isEmpty
        else {
            return []
        }
        return Self.parsePmsetAccessoryOutput(
            text,
            connectedMetadata: connectedMetadata,
            nowUnix: nowUnix
        )
    }

    private typealias CopyByTypeFn = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?

    private static let copyPowerSourcesByTypeFn: CopyByTypeFn? = {
        let path = "/System/Library/Frameworks/IOKit.framework/IOKit"
        guard let handle = dlopen(path, RTLD_LAZY | RTLD_NOLOAD) ?? dlopen(path, RTLD_LAZY),
              let sym = dlsym(handle, "IOPSCopyPowerSourcesByType")
        else {
            return nil
        }
        return unsafeBitCast(sym, to: CopyByTypeFn.self)
    }()

    private nonisolated static func copyAccessoryPowerSourceDescriptions() -> [[String: Any]]? {
        guard let copyByType = copyPowerSourcesByTypeFn else {
            return nil
        }
        guard let blob = copyByType(iopsSourceOnlyAccessories)?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else {
            return []
        }

        var descriptions: [[String: Any]] = []
        descriptions.reserveCapacity(sources.count)
        for source in sources {
            if let desc = IOPSGetPowerSourceDescription(blob, source)?
                .takeUnretainedValue() as? [String: Any]
            {
                descriptions.append(desc)
            }
        }
        return descriptions
    }

    // MARK: - Deterministic Parsers

    /// Parses a single `IOPowerSources` accessory dictionary (such as a connected BLE keyboard,
    /// mouse, controller, or Apple Pencil from `IOPSCopyPowerSourcesByType(4)`) into a
    /// `UnifiedDeviceSnapshot`, enriching ID and category with `SPBluetoothDataType` metadata.
    ///
    /// - Parameters:
    ///   - desc: Raw `IOPSGetPowerSourceDescription` dictionary.
    ///   - connectedMetadata: Unambiguous connected Bluetooth metadata keyed by lowercase trimmed name.
    ///   - nowUnix: Current Unix timestamp in seconds.
    /// - Returns: Normalized `UnifiedDeviceSnapshot`, or `nil` if the entry is not a valid accessory battery.
    public nonisolated static func parseAccessoryPowerSourceDescription(
        _ desc: [String: Any],
        connectedMetadata: [String: ConnectedBluetoothMetadata] = [:],
        inventory: BluetoothInventorySnapshot? = nil,
        nowUnix: UInt64 = UInt64(Date().timeIntervalSince1970)
    ) -> UnifiedDeviceSnapshot? {
        if let isPresent = desc[kIOPSIsPresentKey as String] as? Bool, !isPresent {
            return nil
        }

        let transportRaw = ((desc[kIOPSTransportTypeKey as String] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let powerType = ((desc[kIOPSTypeKey as String] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Internal batteries and UPS units belong exclusively to `MacPowerCollector`.
        if transportRaw == (kIOPSInternalType as String)
            || powerType == (kIOPSInternalBatteryType as String)
            || powerType == (kIOPSUPSType as String)
        {
            return nil
        }

        guard let cur = integerValue(desc[kIOPSCurrentCapacityKey as String]),
              let max = integerValue(desc[kIOPSMaxCapacityKey as String]),
              max > 0,
              cur >= 0
        else {
            return nil
        }

        let pctInt = Int((Double(cur) / Double(max) * 100.0).rounded())
        guard (0...100).contains(pctInt) else { return nil }
        let pct = UInt8(pctInt)

        let rawAccID = (desc["Accessory Identifier"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let canonicalAccMAC: String? = {
            guard let rawAccID, !rawAccID.isEmpty else { return nil }
            let hexOnly = rawAccID.filter(\.isHexDigit)
            guard hexOnly.count == 12, !rawAccID.contains("-") else { return nil }
            return canonicalBluetoothID(from: rawAccID, fallbackName: rawAccID)
        }()

        let identityByMAC = canonicalAccMAC.flatMap { inventory?.byCanonicalID[$0] }
        let rawName = ((desc[kIOPSNameKey as String] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveName = !rawName.isEmpty
            ? rawName
            : (identityByMAC?.displayName.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        guard !effectiveName.isEmpty else {
            return nil
        }

        let nameLookupMap = connectedMetadata.isEmpty
            ? (inventory?.connectedByName ?? [:])
            : connectedMetadata
        let metaByName = nameLookupMap[normalizedBluetoothLookupKey(effectiveName)]
            ?? nameLookupMap[effectiveName.lowercased()]
        let resolvedAddress = identityByMAC?.address ?? metaByName?.address
        let resolvedMinorType = identityByMAC?.minorType ?? metaByName?.minorType

        let normalizedId: String
        if let addr = resolvedAddress?.trimmingCharacters(in: .whitespacesAndNewlines), !addr.isEmpty {
            normalizedId = canonicalBluetoothID(from: addr, fallbackName: effectiveName)
        } else if let canonicalAccMAC {
            normalizedId = canonicalAccMAC
        } else if let accID = rawAccID, !accID.isEmpty {
            normalizedId = "bt:acc:\(accID.lowercased())"
        } else {
            normalizedId = canonicalBluetoothID(from: effectiveName, fallbackName: effectiveName)
        }

        let transportLower = transportRaw.lowercased()
        let transport: TransportKind
        if transportLower.contains("usb") {
            transport = .usbWired
        } else if transportLower.contains("le") || transportLower.contains("lowenergy") {
            transport = .bluetoothLe
        } else if transportLower.contains("bluetooth") {
            transport = .bluetoothClassic
        } else {
            transport = .bluetoothLe
        }

        let accessoryCategory = (desc["Accessory Category"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let vendorID = integerValue(desc["Vendor ID"])
        let productID = integerValue(desc["Product ID"])
        let category = resolveAccessoryCategory(
            name: effectiveName,
            bluetoothMinorType: resolvedMinorType,
            accessoryCategory: accessoryCategory,
            vendorID: vendorID,
            productID: productID
        )

        let isCharging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
        let isCharged = (desc[kIOPSIsChargedKey as String] as? Bool) ?? false
        let psState = (desc[kIOPSPowerSourceStateKey as String] as? String) ?? ""
        let onAC = psState == (kIOPSACPowerValue as String)
        let onBattery = psState == (kIOPSBatteryPowerValue as String)

        let chargingState: ChargingState
        if isCharged && (onAC || isCharging) {
            chargingState = .full
        } else if isCharging || onAC {
            chargingState = pct >= 100 ? .full : .charging
        } else if onBattery {
            chargingState = .discharging
        } else {
            chargingState = .unknown
        }

        return UnifiedDeviceSnapshot(
            id: normalizedId,
            displayName: effectiveName,
            category: category,
            transport: transport,
            sourceDriver: "macos::IOPowerSourcesAccessory",
            capacityPct: pct,
            voltageMv: nil,
            parts: nil,
            chargingState: chargingState,
            chargingConfirmedAtUnix: (chargingState == .charging || chargingState == .full) ? nowUnix : nil,
            presence: .online,
            lastUpdatedUnix: nowUnix,
            isStale: false
        )
    }

    /// Fallback text parser for `/usr/bin/pmset -g accps` output lines (e.g.
    /// `" -AULA-S99-5.2-1 (id=25105291)\t86%;"`).
    ///
    /// - Parameters:
    ///   - text: Raw stdout string from `pmset -g accps`.
    ///   - connectedMetadata: Unambiguous connected Bluetooth metadata keyed by lowercase trimmed name.
    ///   - nowUnix: Current Unix timestamp in seconds.
    /// - Returns: Array of parsed accessory `UnifiedDeviceSnapshot` items.
    public nonisolated static func parsePmsetAccessoryOutput(
        _ text: String,
        connectedMetadata: [String: ConnectedBluetoothMetadata] = [:],
        nowUnix: UInt64 = UInt64(Date().timeIntervalSince1970)
    ) -> [UnifiedDeviceSnapshot] {
        var results: [UnifiedDeviceSnapshot] = []
        var seenIDs: Set<String> = []

        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("-") else { continue }
            let body = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
            guard let tabRange = body.range(of: "\t") ?? body.range(of: "  ", options: .backwards) else { continue }

            var namePart = String(body[..<tabRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            if let idRange = namePart.range(of: " (id=", options: .backwards),
               namePart.hasSuffix(")")
            {
                namePart = String(namePart[..<idRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            guard !namePart.isEmpty else { continue }

            let statusPart = String(body[tabRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            let tokens = statusPart.components(separatedBy: ";").map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let firstToken = tokens.first,
                  let pct = parsePercent(firstToken)
            else {
                continue
            }

            let lowerTokens = tokens.map { $0.lowercased() }
            let chargingState: ChargingState
            if lowerTokens.contains(where: { $0 == "charged" || $0 == "finishing charge" }) {
                chargingState = .full
            } else if lowerTokens.contains(where: { $0 == "charging" || $0.contains("ac attached") }) {
                chargingState = pct >= 100 ? .full : .charging
            } else if lowerTokens.contains(where: { $0 == "discharging" }) {
                chargingState = .discharging
            } else {
                chargingState = .discharging
            }

            let meta = connectedMetadata[normalizedBluetoothLookupKey(namePart)]
            let id: String
            if let addr = meta?.address?.trimmingCharacters(in: .whitespacesAndNewlines), !addr.isEmpty {
                id = canonicalBluetoothID(from: addr, fallbackName: namePart)
            } else {
                id = canonicalBluetoothID(from: namePart, fallbackName: namePart)
            }
            guard seenIDs.insert(id).inserted else { continue }

            let category = resolveAccessoryCategory(
                name: namePart,
                bluetoothMinorType: meta?.minorType,
                accessoryCategory: nil,
                vendorID: nil,
                productID: nil
            )

            results.append(
                UnifiedDeviceSnapshot(
                    id: id,
                    displayName: namePart,
                    category: category,
                    transport: .bluetoothLe,
                    sourceDriver: "macos::IOPowerSourcesAccessory",
                    capacityPct: pct,
                    voltageMv: nil,
                    parts: nil,
                    chargingState: chargingState,
                    chargingConfirmedAtUnix: (chargingState == .charging || chargingState == .full) ? nowUnix : nil,
                    presence: .online,
                    lastUpdatedUnix: nowUnix,
                    isStale: false
                )
            )
        }
        return results
    }

    /// Extracts unambiguous connected Bluetooth device metadata (`device_address` and
    /// `device_minorType`) keyed by lowercase trimmed device name from `SPBluetoothDataType -json`.
    ///
    /// If two simultaneously connected devices share the exact same display name, that name key is
    /// omitted to prevent cross-device MAC collisions.
    ///
    /// - Parameter data: Raw JSON bytes from `system_profiler SPBluetoothDataType -json`.
    /// - Returns: Dictionary mapping lowercase trimmed name to `ConnectedBluetoothMetadata`.
    public nonisolated static func extractConnectedBluetoothMetadata(
        _ data: Data
    ) -> [String: ConnectedBluetoothMetadata] {
        extractBluetoothInventory(data).connectedByName
    }

    /// Extracts a dual-indexed `BluetoothInventorySnapshot` (by canonical MAC and unambiguous
    /// connected name) across both `device_connected` and `device_not_connected` sections of
    /// `system_profiler SPBluetoothDataType -json`.
    ///
    /// - Parameter data: Raw JSON bytes from `system_profiler SPBluetoothDataType -json`.
    /// - Returns: Normalized `BluetoothInventorySnapshot`.
    public nonisolated static func extractBluetoothInventory(
        _ data: Data
    ) -> BluetoothInventorySnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["SPBluetoothDataType"] as? [[String: Any]],
              !items.isEmpty
        else {
            return .empty
        }

        var byName: [String: ConnectedBluetoothMetadata] = [:]
        var ambiguousNames: Set<String> = []
        var byCanonicalID: [String: BluetoothDeviceIdentity] = [:]
        var connectedIDs: Set<String> = []
        var pairedIDs: Set<String> = []

        for controller in items {
            if let connectedList = controller["device_connected"] as? [[String: [String: Any]]] {
                for entry in connectedList {
                    for (rawName, attrs) in entry {
                        let trimmedName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let key = normalizedBluetoothLookupKey(trimmedName)
                        let rawAddr = (attrs["device_address"] as? String)?
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let minor = (attrs["device_minorType"] as? String)?
                            .trimmingCharacters(in: .whitespacesAndNewlines)

                        if !key.isEmpty && !ambiguousNames.contains(key) {
                            let meta = ConnectedBluetoothMetadata(address: rawAddr, minorType: minor)
                            if byName[key] != nil {
                                byName.removeValue(forKey: key)
                                ambiguousNames.insert(key)
                            } else {
                                byName[key] = meta
                            }
                        }

                        if let rawAddr, !rawAddr.isEmpty {
                            let canonical = canonicalBluetoothID(from: rawAddr, fallbackName: trimmedName)
                            let vendorID = parseHexOrInteger(attrs["device_vendorID"])
                                .flatMap { (0...Int(UInt16.max)).contains($0) ? UInt16($0) : nil }
                            let productID = parseHexOrInteger(attrs["device_productID"])
                                .flatMap { (0...Int(UInt16.max)).contains($0) ? UInt16($0) : nil }
                            connectedIDs.insert(canonical)
                            pairedIDs.insert(canonical)
                            byCanonicalID[canonical] = BluetoothDeviceIdentity(
                                canonicalID: canonical,
                                displayName: trimmedName,
                                address: rawAddr,
                                minorType: minor,
                                vendorID: vendorID,
                                productID: productID
                            )
                        }
                    }
                }
            }

            if let disconnectedList = controller["device_not_connected"] as? [[String: [String: Any]]] {
                for entry in disconnectedList {
                    for (rawName, attrs) in entry {
                        let trimmedName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard let rawAddr = (attrs["device_address"] as? String)?
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                              !rawAddr.isEmpty
                        else {
                            continue
                        }
                        let minor = (attrs["device_minorType"] as? String)?
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let vendorID = parseHexOrInteger(attrs["device_vendorID"])
                            .flatMap { (0...Int(UInt16.max)).contains($0) ? UInt16($0) : nil }
                        let productID = parseHexOrInteger(attrs["device_productID"])
                            .flatMap { (0...Int(UInt16.max)).contains($0) ? UInt16($0) : nil }
                        let canonical = canonicalBluetoothID(from: rawAddr, fallbackName: trimmedName)
                        pairedIDs.insert(canonical)
                        if byCanonicalID[canonical] == nil {
                            byCanonicalID[canonical] = BluetoothDeviceIdentity(
                                canonicalID: canonical,
                                displayName: trimmedName,
                                address: rawAddr,
                                minorType: minor,
                                vendorID: vendorID,
                                productID: productID
                            )
                        }
                    }
                }
            }
        }

        return BluetoothInventorySnapshot(
            connectedByName: byName,
            byCanonicalID: byCanonicalID,
            connectedCanonicalIDs: connectedIDs,
            pairedCanonicalIDs: pairedIDs,
            isAuthoritativeProfilerRead: true
        )
    }

    /// Parses an IORegistry property dictionary from `AppleDeviceManagementHIDEventService` or
    /// `IOBluetoothHIDDriver` into a `UnifiedDeviceSnapshot` when `BatteryPercent` is present.
    ///
    /// - Parameters:
    ///   - props: IORegistry entry property dictionary.
    ///   - nowUnix: Current Unix timestamp in seconds.
    /// - Returns: A normalized `UnifiedDeviceSnapshot`, or `nil` if no valid battery percentage exists.
    public nonisolated static func parseIORegistryBatteryProperties(
        _ props: [String: Any],
        nowUnix: UInt64 = UInt64(Date().timeIntervalSince1970)
    ) -> UnifiedDeviceSnapshot? {
        guard let rawPct = integerValue(props["BatteryPercent"]),
              (0...100).contains(rawPct)
        else {
            return nil
        }

        let name = (props["Product"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? (props["DeviceName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? "Bluetooth Peripheral"

        let rawAddress = (props["DeviceAddress"] as? String)
            ?? (props["SerialNumber"] as? String)
            ?? name
        let normalizedId = canonicalBluetoothID(from: rawAddress, fallbackName: name)

        let transportRaw = ((props["Transport"] as? String) ?? "").lowercased()
        let transport: TransportKind
        if transportRaw.contains("usb") {
            transport = .usbWired
        } else if transportRaw.contains("lowenergy") || transportRaw.contains("le") {
            transport = .bluetoothLe
        } else {
            transport = .bluetoothClassic
        }

        let primaryUsage = integerValue(props["PrimaryUsage"])
        let vendorID = integerValue(props["VendorID"])
        let productID = integerValue(props["ProductID"])
        let category = inferCategory(
            name: name,
            minorType: nil,
            primaryUsage: primaryUsage,
            hasParts: false,
            vendorID: vendorID,
            productID: productID
        )

        let chargingState: ChargingState
        if let flags = integerValue(props["BatteryStatusFlags"]), (flags & 0x01) != 0 {
            chargingState = .charging
        } else if transport == .usbWired {
            chargingState = rawPct >= 100 ? .full : .charging
        } else {
            chargingState = .unknown
        }

        return UnifiedDeviceSnapshot(
            id: normalizedId,
            displayName: name,
            category: category,
            transport: transport,
            sourceDriver: "macos::IORegistryHID",
            capacityPct: UInt8(rawPct),
            voltageMv: nil,
            parts: nil,
            chargingState: chargingState,
            chargingConfirmedAtUnix: (chargingState == .charging || chargingState == .full) ? nowUnix : nil,
            presence: .online,
            lastUpdatedUnix: nowUnix,
            isStale: false
        )
    }

    /// Parses percentage strings (such as `"85%"` or `"100"`) or numeric JSON values into `UInt8`.
    ///
    /// - Parameter raw: Raw JSON value from `SPBluetoothDataType`.
    /// - Returns: Clamped percentage in `0...100`, or `nil` when absent or invalid.
    public nonisolated static func parsePercent(_ raw: Any?) -> UInt8? {
        if let intVal = integerValue(raw), (0...100).contains(intVal) {
            return UInt8(intVal)
        }
        guard let text = raw as? String else { return nil }
        let digits = text.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
        guard let val = Int(digits), (0...100).contains(val) else { return nil }
        return UInt8(val)
    }

    /// Decodes the JSON output of `system_profiler SPBluetoothDataType -json` into normalized
    /// `UnifiedDeviceSnapshot` records for all connected devices exposing battery attributes.
    ///
    /// - Parameters:
    ///   - data: Raw JSON output bytes from `system_profiler`.
    ///   - nowUnix: Current Unix timestamp in seconds.
    /// - Returns: Array of connected Bluetooth device snapshots.
    public nonisolated static func parseSystemProfilerJSON(
        _ data: Data,
        nowUnix: UInt64 = UInt64(Date().timeIntervalSince1970)
    ) -> [UnifiedDeviceSnapshot] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["SPBluetoothDataType"] as? [[String: Any]]
        else {
            return []
        }

        var snapshots: [UnifiedDeviceSnapshot] = []
        for controller in items {
            guard let connectedList = controller["device_connected"] as? [[String: [String: Any]]] else {
                continue
            }
            for entry in connectedList {
                for (name, attrs) in entry {
                    let main = parsePercent(attrs["device_batteryLevelMain"])
                    let left = parsePercent(attrs["device_batteryLevelLeft"])
                    let right = parsePercent(attrs["device_batteryLevelRight"])
                    let casePct = parsePercent(attrs["device_batteryLevelCase"])
                    guard main != nil || left != nil || right != nil || casePct != nil else {
                        continue
                    }

                    let primary = main ?? [left, right].compactMap { $0 }.min() ?? casePct ?? 0
                    let parts = (left != nil || right != nil || casePct != nil)
                        ? EarbudParts(left: left, right: right, caseLevel: casePct)
                        : nil
                    let addr = (attrs["device_address"] as? String) ?? name
                    let minorType = attrs["device_minorType"] as? String
                    let vendorID = parseHexOrInteger(attrs["device_vendorID"])
                    let productID = parseHexOrInteger(attrs["device_productID"])
                    let category = inferCategory(
                        name: name,
                        minorType: minorType,
                        primaryUsage: nil,
                        hasParts: parts != nil,
                        vendorID: vendorID,
                        productID: productID
                    )

                    snapshots.append(
                        UnifiedDeviceSnapshot(
                            id: canonicalBluetoothID(from: addr, fallbackName: name),
                            displayName: name,
                            category: category,
                            transport: .bluetoothLe,
                            sourceDriver: "macos::SPBluetoothDataType",
                            capacityPct: primary,
                            voltageMv: nil,
                            parts: parts,
                            chargingState: .unknown,
                            chargingConfirmedAtUnix: nil,
                            presence: .online,
                            lastUpdatedUnix: nowUnix,
                            isStale: false
                        )
                    )
                }
            }
        }
        return snapshots
    }

    // MARK: - Canonical Normalization Helpers

    /// Normalizes a Bluetooth MAC address or serial string into a canonical `bt:` identifier so
    /// `IORegistry`, `IOPowerSources`, and `SPBluetoothDataType` records deduplicate cleanly.
    public nonisolated static func canonicalBluetoothID(from rawAddress: String, fallbackName: String) -> String {
        let trimmed = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hexOnly = trimmed.filter { $0.isHexDigit }
        if hexOnly.count == 12 {
            let pairs = stride(from: 0, to: 12, by: 2).map { offset -> String in
                let start = hexOnly.index(hexOnly.startIndex, offsetBy: offset)
                let end = hexOnly.index(start, offsetBy: 2)
                return String(hexOnly[start..<end])
            }
            return "bt:\(pairs.joined(separator: ":"))"
        }
        let fallback = trimmed.isEmpty ? fallbackName.lowercased() : trimmed
        return "bt:\(fallback)"
    }

    private nonisolated static func normalizedBluetoothLookupKey(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private nonisolated static func isStylusOrApplePencil(
        name: String,
        minorType: String?,
        vendorID: Int?,
        productID: Int?
    ) -> Bool {
        if vendorID == 0x004C && productID == 0x014C {
            return true
        }
        let combined = normalizedBluetoothLookupKey("\(name) \(minorType ?? "")")
        return combined.contains("pencil")
            || combined.contains("stylus")
            || combined.contains("手写笔")
            || combined.contains("触控笔")
    }

    private nonisolated static func resolveAccessoryCategory(
        name: String,
        bluetoothMinorType: String?,
        accessoryCategory: String?,
        vendorID: Int? = nil,
        productID: Int? = nil
    ) -> DeviceCategory {
        // Apple Pencil (0x004C:0x014C) reports `device_minorType = "Keyboard"` in macOS Bluetooth;
        // short-circuit to `.other` before inspecting `bluetoothMinorType` or `accessoryCategory`.
        if isStylusOrApplePencil(
            name: name,
            minorType: accessoryCategory,
            vendorID: vendorID,
            productID: productID
        ) {
            return .other
        }
        let fromName = inferCategory(
            name: name,
            minorType: nil,
            primaryUsage: nil,
            hasParts: false,
            vendorID: vendorID,
            productID: productID
        )
        if fromName != .other {
            return fromName
        }
        if let minor = bluetoothMinorType, !minor.isEmpty {
            let fromMinor = inferCategory(
                name: "",
                minorType: minor,
                primaryUsage: nil,
                hasParts: false,
                vendorID: nil,
                productID: nil
            )
            if fromMinor != .other {
                return fromMinor
            }
        }
        if let acc = accessoryCategory, !acc.isEmpty {
            let fromAcc = inferCategory(
                name: "",
                minorType: acc,
                primaryUsage: nil,
                hasParts: false,
                vendorID: nil,
                productID: nil
            )
            if fromAcc != .other {
                return fromAcc
            }
        }
        return .other
    }

    private nonisolated static func inferCategory(
        name: String,
        minorType: String?,
        primaryUsage: Int?,
        hasParts: Bool,
        vendorID: Int? = nil,
        productID: Int? = nil
    ) -> DeviceCategory {
        if hasParts {
            return .earbuds
        }
        if isStylusOrApplePencil(
            name: name,
            minorType: minorType,
            vendorID: vendorID,
            productID: productID
        ) {
            return .other
        }
        let combined = normalizedBluetoothLookupKey("\(name) \(minorType ?? "")")
        if combined.contains("airpods max") {
            return .headset
        }
        if combined.contains("airpods") || combined.contains("earbud") || combined.contains("buds") || combined.contains("beats fit") {
            return .earbuds
        }
        if combined.contains("trackpad") || combined.contains("触控板") || combined.contains("妙控板") {
            return .trackpad
        }
        if combined.contains("keyboard") || combined.contains("键盘") || combined.contains("kbd") || primaryUsage == 6 {
            return .keyboard
        }
        if combined.contains("mouse") || combined.contains("鼠标") || primaryUsage == 2 {
            return .mouse
        }
        if combined.contains("headset") || combined.contains("headphone") || combined.contains("beats") || combined.contains("耳机") {
            return .headset
        }
        if combined.contains("gamepad") || combined.contains("controller") || combined.contains("xbox")
            || combined.contains("dualsense") || combined.contains("dualshock") || combined.contains("手柄")
            || primaryUsage == 5
        {
            return .controller
        }
        return .other
    }

    private nonisolated static func parseHexOrInteger(_ raw: Any?) -> Int? {
        if let intVal = integerValue(raw) {
            return intVal
        }
        guard let text = raw as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("0x") || trimmed.hasPrefix("0X") {
            return Int(trimmed.dropFirst(2), radix: 16)
        }
        return Int(trimmed, radix: 10)
    }

    private nonisolated static func integerValue(_ raw: Any?) -> Int? {
        if let intVal = raw as? Int {
            return intVal
        }
        if let number = raw as? NSNumber {
            return number.intValue
        }
        return nil
    }
}
