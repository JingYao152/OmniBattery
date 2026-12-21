import Foundation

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
        guard enabled, let binaryURL = detectInstalledBinary() else {
            return []
        }

        let result = await SubprocessRunner.run(
            executableURL: binaryURL,
            arguments: ["-o", "json"],
            timeoutSeconds: Self.commandTimeoutSeconds
        )
        guard !result.timedOut, result.terminationStatus == 0, !result.stdout.isEmpty else {
            return []
        }
        return Self.parseHeadsetControlJSON(result.stdout)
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
        guard let envelope = try? JSONDecoder().decode(HeadsetControlOutput.self, from: data) else {
            return []
        }

        var snapshots: [UnifiedDeviceSnapshot] = []
        for device in envelope.devices ?? [] {
            guard let battery = device.battery else { continue }
            let rawStatus = (battery.status ?? "").uppercased()

            // Reject error/unavailable/timeout statuses or negative levels to avoid bogus 0% cards.
            guard let rawLevel = battery.level, (0...100).contains(rawLevel) else {
                continue
            }
            if rawStatus.contains("UNAVAILABLE") || rawStatus.contains("ERROR") || rawStatus.contains("TIMEOUT") {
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

            let displayName = resolvedDisplayName(for: device)
            let identifier = canonicalHeadsetID(for: device, displayName: displayName)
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
        return snapshots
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
