import Foundation

/// Structured outcome of an external `headsetcontrol -o json` polling cycle, separating live
/// online headset readings from connected USB 2.4GHz headset receivers whose wireless headset is
/// currently powered off or in standby (`BATTERY_UNAVAILABLE`).
public struct HeadsetCLICollectionResult: Sendable, Equatable {
    /// Headsets currently reporting a valid `0...100%` battery percentage.
    public let devices: [UnifiedDeviceSnapshot]
    /// Canonical headset identifiers (`headset:<vid>:<pid>:<slug>`) whose USB receiver is attached
    /// while the headset itself reported `BATTERY_UNAVAILABLE` / standby.
    public let standbyReceiverIDs: Set<String>

    /// Creates a `HeadsetCLICollectionResult`.
    public init(devices: [UnifiedDeviceSnapshot], standbyReceiverIDs: Set<String> = []) {
        self.devices = devices
        self.standbyReceiverIDs = standbyReceiverIDs
    }
}

/// Process-isolated external CLI bridge for user-installed `headsetcontrol` (GPL-3.0).
///
/// Never bundled or linked into `OmniBattery.app`; invokes an externally installed binary
/// (e.g. `/opt/homebrew/bin/headsetcontrol -o json`) asynchronously with a strict `<= 3s`
/// watchdog timeout only when explicitly enabled by the user in Settings.
public actor HeadsetCLIBridge {
    /// Standard Homebrew installation paths probed when locating a user-installed `headsetcontrol`.
    public static let defaultBinaryPaths = [
        "/opt/homebrew/bin/headsetcontrol",
        "/usr/local/bin/headsetcontrol",
    ]

    private static let commandTimeoutSeconds: TimeInterval = 3.0
    private let searchPaths: [String]

    /// Creates a new `HeadsetCLIBridge` actor instance.
    ///
    /// - Parameter searchPaths: Candidate executable paths checked in order; defaults to Homebrew paths.
    public init(searchPaths: [String] = HeadsetCLIBridge.defaultBinaryPaths) {
        self.searchPaths = searchPaths
    }

    /// Probes standard installation directories for an executable `headsetcontrol` binary.
    ///
    /// - Returns: File URL of the first executable binary found, or `nil` if not installed.
    public func detectInstalledBinary() -> URL? {
        for path in searchPaths where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    /// Executes `headsetcontrol -o json` asynchronously with a `<= 3s` watchdog timeout and
    /// decodes connected wireless headset battery states.
    ///
    /// - Parameter enabled: User opt-in flag (`enableExternalHeadsetCLI`); returns `[]` immediately
    ///   without spawning any subprocess when `false`.
    /// - Returns: Normalized `UnifiedDeviceSnapshot` array for headsets reporting valid telemetry.
    public func collect(enabled: Bool = true) async -> [UnifiedDeviceSnapshot] {
        await collectWithPresence(enabled: enabled).devices
    }

    /// Executes `headsetcontrol -o json` asynchronously (`<= 3s` watchdog) and returns both live
    /// headset battery snapshots and attached USB 2.4GHz receivers currently in wireless standby.
    ///
    /// - Parameter enabled: User opt-in flag (`enableExternalHeadsetCLI`).
    /// - Returns: Structured `HeadsetCLICollectionResult`.
    public func collectWithPresence(enabled: Bool = true) async -> HeadsetCLICollectionResult {
        guard enabled, let binaryURL = detectInstalledBinary() else {
            return HeadsetCLICollectionResult(devices: [], standbyReceiverIDs: [])
        }

        let result = await SubprocessRunner.run(
            executableURL: binaryURL,
            arguments: ["-o", "json"],
            timeoutSeconds: Self.commandTimeoutSeconds
        )
        guard !result.timedOut, result.terminationStatus == 0, !result.stdout.isEmpty else {
            return HeadsetCLICollectionResult(devices: [], standbyReceiverIDs: [])
        }
        return Self.parseHeadsetControlResult(result.stdout)
    }

    /// Decodes the JSON payload emitted by `headsetcontrol -o json` into normalized
    /// `UnifiedDeviceSnapshot` records.
    ///
    /// Gracefully skips devices whose battery status is `BATTERY_UNAVAILABLE`, `BATTERY_HIDERROR`,
    /// or `BATTERY_TIMEOUT`, or whose `level` is negative, preventing false `0%` low-battery alerts.
    ///
    /// - Parameters:
    ///   - data: Raw UTF-8 JSON output bytes from `headsetcontrol -o json`.
    ///   - nowUnix: Current Unix timestamp in seconds applied to emitted snapshots.
    /// - Returns: Decoded headset battery snapshots.
    public nonisolated static func parseHeadsetControlJSON(
        _ data: Data,
        nowUnix: UInt64 = UInt64(Date().timeIntervalSince1970)
    ) -> [UnifiedDeviceSnapshot] {
        parseHeadsetControlResult(data, nowUnix: nowUnix).devices
    }

    /// Decodes `headsetcontrol -o json` output into both online snapshots and standby receiver IDs.
    ///
    /// - Parameters:
    ///   - data: Raw UTF-8 JSON output bytes from `headsetcontrol -o json`.
    ///   - nowUnix: Current Unix timestamp in seconds applied to emitted snapshots.
    /// - Returns: Structured `HeadsetCLICollectionResult`.
    public nonisolated static func parseHeadsetControlResult(
        _ data: Data,
        nowUnix: UInt64 = UInt64(Date().timeIntervalSince1970)
    ) -> HeadsetCLICollectionResult {
        guard let envelope = try? JSONDecoder().decode(HeadsetControlOutput.self, from: data) else {
            return HeadsetCLICollectionResult(devices: [], standbyReceiverIDs: [])
        }

        var snapshots: [UnifiedDeviceSnapshot] = []
        var standbyIDs: Set<String> = []
        for device in envelope.devices ?? [] {
            let displayName = resolvedDisplayName(for: device)
            let identifier = canonicalHeadsetID(for: device, displayName: displayName)
            guard let battery = device.battery else { continue }
            let rawStatus = (battery.status ?? "").uppercased()

            // Track attached USB 2.4GHz receivers whose headset is powered off / asleep while
            // strictly rejecting error/unavailable/timeout statuses or negative levels from live cards.
            if rawStatus.contains("UNAVAILABLE") {
                standbyIDs.insert(identifier)
                continue
            }
            guard let rawLevel = battery.level, (0...100).contains(rawLevel) else {
                continue
            }
            if rawStatus.contains("ERROR") || rawStatus.contains("TIMEOUT") {
                continue
            }

            let chargingState: ChargingState
            if rawStatus.contains("CHARGING") {
                chargingState = .charging
            } else if rawStatus.contains("AVAILABLE") {
                chargingState = .discharging
            } else {
                chargingState = .unknown
            }

            let voltageMv: UInt32? = (battery.voltageMv ?? 0) > 0
                ? UInt32(clamping: battery.voltageMv ?? 0)
                : nil

            snapshots.append(
                UnifiedDeviceSnapshot(
                    id: identifier,
                    displayName: displayName,
                    category: .headset,
                    transport: .usb24g,
                    sourceDriver: "external::headsetcontrol",
                    capacityPct: UInt8(rawLevel),
                    voltageMv: voltageMv,
                    parts: nil,
                    chargingState: chargingState,
                    chargingConfirmedAtUnix: chargingState == .charging ? nowUnix : nil,
                    presence: .online,
                    lastUpdatedUnix: nowUnix,
                    isStale: false
                )
            )
        }
        return HeadsetCLICollectionResult(devices: snapshots, standbyReceiverIDs: standbyIDs)
    }

    // MARK: - Private JSON Schema & Helpers

    private struct HeadsetControlOutput: Decodable {
        let devices: [HeadsetDeviceEntry]?
    }

    private struct HeadsetDeviceEntry: Decodable {
        let status: String?
        let device: String?
        let vendor: String?
        let product: String?
        let idVendor: String?
        let idProduct: String?
        let battery: HeadsetBatteryEntry?

        enum CodingKeys: String, CodingKey {
            case status
            case device
            case vendor
            case product
            case idVendor = "id_vendor"
            case idProduct = "id_product"
            case battery
        }
    }

    private struct HeadsetBatteryEntry: Decodable {
        let status: String?
        let level: Int?
        let voltageMv: Int?

        enum CodingKeys: String, CodingKey {
            case status
            case level
            case voltageMv = "voltage_mv"
        }
    }

    private nonisolated static func resolvedDisplayName(for entry: HeadsetDeviceEntry) -> String {
        if let name = entry.device?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        let parts = [entry.vendor, entry.product]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !parts.isEmpty {
            return parts.joined(separator: " ")
        }
        return "Wireless Headset"
    }

    private nonisolated static func canonicalHeadsetID(for entry: HeadsetDeviceEntry, displayName: String) -> String {
        let vid = normalizeHexID(entry.idVendor)
        let pid = normalizeHexID(entry.idProduct)
        let slug = displayName
            .lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let cleanSlug = String(slug)
            .split(separator: "-", omittingEmptySubsequences: true)
            .joined(separator: "-")

        if let vid, let pid {
            return "headset:\(vid):\(pid):\(cleanSlug)"
        }
        return "headset:\(cleanSlug)"
    }

    private nonisolated static func normalizeHexID(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let stripped = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "0x", with: "")
        guard !stripped.isEmpty, stripped.allSatisfy(\.isHexDigit) else {
            return nil
        }
        return stripped
    }
}
