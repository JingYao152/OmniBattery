import Carbon.HIToolbox
import Foundation
import IOKit

/// L0 Zero-TCC Bluetooth battery collector combining:
/// 1. Direct IORegistry fast-read (`AppleDeviceManagementHIDEventService` / `IOBluetoothHIDDriver`)
///    for Apple Magic Keyboard / Magic Mouse / Magic Trackpad and standard Bluetooth HID peripherals
///    without opening any `IOHIDDevice` handle (zero Input Monitoring TCC dialogs).
/// 2. Asynchronous, timeout-guarded (`<= 3s`) `system_profiler SPBluetoothDataType -json` parsing
///    for connected AirPods / Beats (Left / Right / Case breakdown) and Bluetooth audio/input devices.
///
/// Also exposes `isSecureEventInputActive()` so active BLE HID++ writes can be paused when a macOS
/// secure password field holds `IsSecureEventInputEnabled()`.
public actor SystemBTCollector {
    private static let systemProfilerURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
    private static let profilerTimeoutSeconds: TimeInterval = 3.0

    /// Creates a new L0 zero-TCC `SystemBTCollector` actor instance.
    public init() {}

    /// Reports whether macOS Secure Event Input (e.g. a password prompt or terminal secure entry)
    /// is currently active. Callers must pause active BLE HID++ writes while this returns `true`.
    public nonisolated static func isSecureEventInputActive() -> Bool {
        IsSecureEventInputEnabled()
    }

    /// Executes an asynchronous L0 Bluetooth collection pass combining fast `IORegistry` Magic
    /// peripheral reads and timeout-guarded `system_profiler SPBluetoothDataType -json`.
    ///
    /// - Returns: Merged and normalized `UnifiedDeviceSnapshot` list for all connected L0 Bluetooth
    ///   peripherals reporting battery levels.
    public func collect() async -> [UnifiedDeviceSnapshot] {
        let now = UInt64(Date().timeIntervalSince1970)
        let ioregDevices = Self.collectIORegistryMagicPeripherals(nowUnix: now)
        let profilerDevices = await collectSystemProfilerBluetooth(nowUnix: now)

        var mergedById: [String: UnifiedDeviceSnapshot] = [:]
        for dev in profilerDevices {
            mergedById[dev.id] = dev
        }
        // Prefer direct IORegistry readings for Magic peripherals (fresher than system_profiler),
        // while preserving any AirPods split-earbud parts from SPBluetoothDataType.
        for dev in ioregDevices {
            if let existing = mergedById[dev.id] {
                var enriched = dev
                if enriched.parts == nil {
                    enriched.parts = existing.parts
                }
                if enriched.category == .other && existing.category != .other {
                    enriched.category = existing.category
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
        let result = await SubprocessRunner.run(
            executableURL: Self.systemProfilerURL,
            arguments: ["SPBluetoothDataType", "-json"],
            timeoutSeconds: Self.profilerTimeoutSeconds
        )
        guard !result.timedOut, result.terminationStatus == 0, !result.stdout.isEmpty else {
            return []
        }
        return Self.parseSystemProfilerJSON(result.stdout, nowUnix: nowUnix)
    }

    // MARK: - Deterministic Parsers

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
        let category = inferCategory(name: name, minorType: nil, primaryUsage: primaryUsage, hasParts: false)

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
                    let category = inferCategory(
                        name: name,
                        minorType: minorType,
                        primaryUsage: nil,
                        hasParts: parts != nil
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
    /// `IORegistry` and `SPBluetoothDataType` records deduplicate cleanly on the same key.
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

    private nonisolated static func inferCategory(
        name: String,
        minorType: String?,
        primaryUsage: Int?,
        hasParts: Bool
    ) -> DeviceCategory {
        if hasParts {
            return .earbuds
        }
        let combined = "\(name) \(minorType ?? "")".lowercased()
        if combined.contains("airpods max") {
            return .headset
        }
        if combined.contains("airpods") || combined.contains("earbud") || combined.contains("buds") || combined.contains("beats fit") {
            return .earbuds
        }
        if combined.contains("trackpad") || combined.contains("触控板") {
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
