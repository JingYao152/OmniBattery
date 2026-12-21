import Foundation
import OmniBatteryCoreFFI

/// Lifecycle state reported by the Rust 30-second unknown 2.4GHz HID scanner state machine.
public enum UnknownScanStatus: String, Codable, Equatable, Sendable {
    /// No scan session is currently active.
    case idle
    /// Actively capturing Vendor-Defined (`>= 0xFF00`) HID frames within the countdown window.
    case scanning
    /// Countdown elapsed normally and final candidate metadata is ready.
    case completed
    /// Scan was stopped early by the caller.
    case stopped
    /// Request JSON was malformed, unsupported, or failed validation (such as `< 0xFF00`).
    case error
}

/// Unrecognized Vendor-Defined (`>= 0xFF00`) 2.4GHz HID receiver candidate discovered by Rust.
public struct UnknownScanDeviceCandidate: Codable, Equatable, Identifiable, Sendable {
    /// Stable receiver identifier (e.g. `hid:1a2c:7fff`).
    public let id: String
    /// USB Vendor ID.
    public let vendorId: UInt16
    /// USB Product ID.
    public let productId: UInt16
    /// Canonical uppercase hex string for `vendorId` (e.g. `"0x1A2C"`).
    public let vendorHex: String
    /// Canonical uppercase hex string for `productId` (e.g. `"0x7FFF"`).
    public let productHex: String
    /// Product descriptor string reported by the USB receiver.
    public let productName: String
    /// Manufacturer descriptor string reported by the USB receiver.
    public let manufacturer: String
    /// Distinct Vendor-Defined HID Usage Pages (`>= 0xFF00`) exposed by this receiver.
    public let usagePages: [UInt16]
    /// Number of Vendor-Defined HID collections observed on this receiver.
    public let observedCollections: Int
    /// Diagnostic confidence tag describing why this receiver was surfaced.
    public let confidence: String
    /// Estimated battery percentage (`0...100`) if a byte candidate was extracted.
    public let estimatedCapacityPct: UInt8?
}

/// Candidate battery byte offset extracted by `hub_core_fork::drivers::inspector::UnknownDeviceInspector`
/// from real Vendor-Defined (`>= 0xFF00`) HID frames.
public struct UnknownScanByteCandidate: Codable, Equatable, Identifiable, Sendable {
    /// USB Vendor ID of the scanned receiver.
    public let vendorId: UInt16
    /// USB Product ID of the scanned receiver.
    public let productId: UInt16
    /// Canonical uppercase hex string for `vendorId` (e.g. `"0x1A2C"`).
    public let vendorHex: String
    /// Canonical uppercase hex string for `productId` (e.g. `"0x7FFF"`).
    public let productHex: String
    /// Resolved product name of the scanned receiver.
    public let productName: String
    /// Vendor-Defined HID Usage Page (`>= 0xFF00`) where this frame was captured.
    public let usagePage: UInt16
    /// HID Usage ID within `usagePage`.
    public let usage: UInt16
    /// HID report transport kind (`"input"` or `"feature"`).
    public let reportKind: String
    /// HID Report ID (`bytes[0]`).
    public let reportId: UInt8
    /// Observed HID report length in bytes.
    public let readLength: Int
    /// Zero-based byte offset holding the candidate battery value.
    public let byteOffset: Int
    /// Raw byte observed at `byteOffset`.
    public let rawValue: UInt8
    /// Linearly scaled battery percentage (`1...100`).
    public let percent: UInt8
    /// Space-separated lowercase hexadecimal dump of the captured frame.
    public let sampleHex: String
    /// `true` when this byte offset changed relative to the pre-power-cycle baseline frame.
    public let changedFromBaseline: Bool
    /// Number of observations matching this candidate during the scan window.
    public let observationCount: UInt64

    /// Stable composite identifier uniquely identifying this byte candidate across refreshes.
    public var id: String {
        let pageHex = String(format: "0x%04X", usagePage)
        let usageHex = String(format: "0x%04X", usage)
        return "\(vendorHex):\(productHex):\(pageHex):\(usageHex):\(reportKind):\(reportId):\(byteOffset)"
    }

    /// Creates a `UnknownScanByteCandidate` directly (useful for previews and unit tests).
    public init(
        vendorId: UInt16,
        productId: UInt16,
        vendorHex: String,
        productHex: String,
        productName: String,
        usagePage: UInt16,
        usage: UInt16,
        reportKind: String,
        reportId: UInt8,
        readLength: Int,
        byteOffset: Int,
        rawValue: UInt8,
        percent: UInt8,
        sampleHex: String,
        changedFromBaseline: Bool,
        observationCount: UInt64 = 1
    ) {
        self.vendorId = vendorId
        self.productId = productId
        self.vendorHex = vendorHex
        self.productHex = productHex
        self.productName = productName
        self.usagePage = usagePage
        self.usage = usage
        self.reportKind = reportKind
        self.reportId = reportId
        self.readLength = readLength
        self.byteOffset = byteOffset
        self.rawValue = rawValue
        self.percent = percent
        self.sampleHex = sampleHex
        self.changedFromBaseline = changedFromBaseline
        self.observationCount = observationCount
    }

    private enum CodingKeys: String, CodingKey {
        case vendorId
        case productId
        case vendorHex
        case productHex
        case productName
        case usagePage
        case usage
        case reportKind
        case reportId
        case readLength
        case byteOffset
        case rawValue
        case percent
        case sampleHex
        case changedFromBaseline
        case observationCount
    }

    /// Decodes a `UnknownScanByteCandidate`, defaulting omitted `observationCount` to `1`.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.vendorId = try c.decode(UInt16.self, forKey: .vendorId)
        self.productId = try c.decode(UInt16.self, forKey: .productId)
        self.vendorHex = try c.decode(String.self, forKey: .vendorHex)
        self.productHex = try c.decode(String.self, forKey: .productHex)
        self.productName = try c.decode(String.self, forKey: .productName)
        self.usagePage = try c.decode(UInt16.self, forKey: .usagePage)
        self.usage = try c.decode(UInt16.self, forKey: .usage)
        self.reportKind = try c.decode(String.self, forKey: .reportKind)
        self.reportId = try c.decode(UInt8.self, forKey: .reportId)
        self.readLength = try c.decode(Int.self, forKey: .readLength)
        self.byteOffset = try c.decode(Int.self, forKey: .byteOffset)
        self.rawValue = try c.decode(UInt8.self, forKey: .rawValue)
        self.percent = try c.decode(UInt8.self, forKey: .percent)
        self.sampleHex = try c.decode(String.self, forKey: .sampleHex)
        self.changedFromBaseline = try c.decode(Bool.self, forKey: .changedFromBaseline)
        self.observationCount = try c.decodeIfPresent(UInt64.self, forKey: .observationCount) ?? 1
    }

    /// Converts this candidate into a calibrated `CustomHIDProfile` compatible with
    /// `hub_core_fork::drivers::generic::Generic`.
    public func toCustomProfile(scaleMin: Double = 0.0, scaleMax: Double = 100.0) -> CustomHIDProfile {
        let isInput = reportKind.lowercased() != "feature"
        return CustomHIDProfile(
            usagePage: usagePage,
            usage: usage == 0 ? nil : usage,
            reportKind: isInput ? "input" : "feature",
            reportId: reportId,
            readLength: readLength,
            trigger: isInput ? Array(repeating: 0, count: 17) : nil,
            byteOffset: byteOffset,
            scaleMin: scaleMin,
            scaleMax: scaleMax
        )
    }
}

/// Calibrated extraction profile mirroring `hub_core_fork::Profile` for `Generic` HID polling.
public struct CustomHIDProfile: Codable, Equatable, Sendable {
    /// Target Vendor-Defined HID Usage Page (`>= 0xFF00`).
    public let usagePage: UInt16
    /// Optional target HID Usage ID within `usagePage`.
    public let usage: UInt16?
    /// Report transport kind: `"input"` or `"feature"`.
    public let reportKind: String
    /// HID Report ID (`0` for unnumbered reports).
    public let reportId: UInt8
    /// Buffer length requested when reading feature reports.
    public let readLength: Int
    /// Optional output trigger payload written before listening for input reports.
    public let trigger: [UInt8]?
    /// Zero-based byte offset within the raw HID report.
    public let byteOffset: Int
    /// Raw byte value representing `0%`.
    public let scaleMin: Double
    /// Raw byte value representing `100%`.
    public let scaleMax: Double

    /// Creates a calibrated `CustomHIDProfile`.
    public init(
        usagePage: UInt16,
        usage: UInt16? = nil,
        reportKind: String,
        reportId: UInt8,
        readLength: Int = 0,
        trigger: [UInt8]? = nil,
        byteOffset: Int,
        scaleMin: Double = 0.0,
        scaleMax: Double = 100.0
    ) {
        self.usagePage = usagePage
        self.usage = usage
        self.reportKind = reportKind
        self.reportId = reportId
        self.readLength = readLength
        self.trigger = trigger
        self.byteOffset = byteOffset
        self.scaleMin = scaleMin
        self.scaleMax = scaleMax
    }
}

/// Persisted custom `Generic` HID receiver rule stored in `custom-profiles.v1.json`.
public struct CustomHIDRule: Codable, Equatable, Identifiable, Sendable {
    /// Stable canonical rule key (`"hid:<vid4>:<pid4>"`).
    public let id: String
    /// USB Vendor ID of the bound receiver.
    public let vendorId: UInt16
    /// USB Product ID of the bound receiver.
    public let productId: UInt16
    /// Canonical uppercase hex string for `vendorId` (e.g. `"0x1A2C"`).
    public let vendorHex: String
    /// Canonical uppercase hex string for `productId` (e.g. `"0x7FFF"`).
    public let productHex: String
    /// User-visible device label associated with this receiver.
    public let deviceLabel: String
    /// Calibrated `Generic` driver extraction profile.
    public let profile: CustomHIDProfile
    /// Unix timestamp (seconds) when this rule was saved.
    public let savedAtUnix: UInt64
}

/// Structured JSON response returned by `ob_engine_unknown_scan_step_json`.
public struct UnknownScanStepResponse: Codable, Equatable, Sendable {
    /// Current state-machine status.
    public let status: UnknownScanStatus
    /// Remaining countdown seconds (`0` when idle, stopped, completed, or errored).
    public let remainingSec: UInt64
    /// Configured total scan window duration in seconds.
    public let durationSec: UInt64
    /// Elapsed seconds since the scan started.
    public let elapsedSec: UInt64
    /// Total real Vendor-Defined (`>= 0xFF00`) HID frames captured during this scan session.
    public let capturedFrames: UInt64
    /// Discovered unrecognized Vendor-Defined receiver candidates.
    public let candidates: [UnknownScanDeviceCandidate]
    /// Extracted battery byte offset candidates from `UnknownDeviceInspector`.
    public let byteCandidates: [UnknownScanByteCandidate]
    /// Currently persisted custom `Generic` HID rules.
    public let customRules: [CustomHIDRule]
    /// Applied background polling interval in seconds when synchronized via `set_poll_interval`.
    public let pollIntervalSec: UInt64?
    /// Optional human-readable error message when `status == .error`.
    public let error: String?

    private enum CodingKeys: String, CodingKey {
        case status
        case remainingSec
        case durationSec
        case elapsedSec
        case capturedFrames
        case candidates
        case byteCandidates
        case customRules
        case pollIntervalSec
        case error
    }

    /// Decodes an `UnknownScanStepResponse` with backward-compatible defaults for newly added fields.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.status = try c.decode(UnknownScanStatus.self, forKey: .status)
        self.remainingSec = try c.decode(UInt64.self, forKey: .remainingSec)
        self.durationSec = try c.decode(UInt64.self, forKey: .durationSec)
        self.elapsedSec = try c.decode(UInt64.self, forKey: .elapsedSec)
        self.capturedFrames = try c.decodeIfPresent(UInt64.self, forKey: .capturedFrames) ?? 0
        self.candidates = try c.decodeIfPresent([UnknownScanDeviceCandidate].self, forKey: .candidates) ?? []
        self.byteCandidates = try c.decodeIfPresent([UnknownScanByteCandidate].self, forKey: .byteCandidates) ?? []
        self.customRules = try c.decodeIfPresent([CustomHIDRule].self, forKey: .customRules) ?? []
        self.pollIntervalSec = try c.decodeIfPresent(UInt64.self, forKey: .pollIntervalSec)
        self.error = try c.decodeIfPresent(String.self, forKey: .error)
    }
}

/// Swift 6 RAII wrapper around the opaque C-FFI `OmniBatteryEngine` handle exported by
/// `libomnibattery_core.a`.
///
/// - Important: All underlying `HidDevice` handles stay confined to the dedicated Rust poller
///   thread; this bridge only exchanges serialized UTF-8 JSON snapshots and control signals.
///   Internal handle lifetime is synchronized via `NSLock` so concurrent reads and teardown
///   remain data-race-free under Swift 6 Strict Concurrency.
public final class RustCoreBridge: @unchecked Sendable {
    private let lock = NSLock()
    private var enginePtr: OpaquePointer?

    private struct EngineInitConfig: Encodable {
        let hostName: String
        let cachePath: String?
        let customProfilesPath: String?
        let startWorkers: Bool
    }

    private struct ScanActionCommand: Encodable {
        let action: String
        let durationSec: Int?
        let vendorId: UInt16?
        let productId: UInt16?
        let deviceLabel: String?
        let profile: CustomHIDProfile?
        let ruleId: String?
        let intervalSec: Int?
    }

    /// Creates and starts the native Rust background polling engine.
    ///
    /// - Parameters:
    ///   - hostName: Localized Mac host name embedded into emitted `UnifiedSnapshot` payloads.
    ///   - cachePath: Optional local JSON path (`hid-cache.v1.json`) for persisting 2.4GHz HID
    ///     battery readings across restarts. Defaults to the shared App Group container path.
    ///   - customProfilesPath: Optional local JSON path (`custom-profiles.v1.json`) for persisting
    ///     user-bound `Generic` HID rules. Defaults to the shared App Group container path.
    ///   - startWorkers: Set to `false` in offline unit tests to skip spawning live hardware threads.
    public init(
        hostName: String = Host.current().localizedName ?? "Mac",
        cachePath: String? = AppGroupStore.containerURL()
            .appendingPathComponent("hid-cache.v1.json", isDirectory: false)
            .path,
        customProfilesPath: String? = AppGroupStore.containerURL()
            .appendingPathComponent("custom-profiles.v1.json", isDirectory: false)
            .path,
        startWorkers: Bool = true
    ) {
        let normalizedCache = cachePath?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedProfiles = customProfilesPath?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let payload = EngineInitConfig(
            hostName: hostName,
            cachePath: (normalizedCache?.isEmpty == false) ? normalizedCache : nil,
            customProfilesPath: (normalizedProfiles?.isEmpty == false) ? normalizedProfiles : nil,
            startWorkers: startWorkers
        )
        let cfgJSON: String
        if let data = try? JSONEncoder().encode(payload),
           let encoded = String(data: data, encoding: .utf8) {
            cfgJSON = encoded
        } else {
            cfgJSON = "{}"
        }
        self.enginePtr = cfgJSON.withCString { ob_engine_create($0) }
    }

    deinit {
        lock.lock()
        let ptr = enginePtr
        enginePtr = nil
        lock.unlock()
        if let ptr {
            ob_engine_destroy(ptr)
        }
    }

    /// Signals the Rust background engine to execute an immediate debounced poll cycle.
    ///
    /// - Parameter includeIDevice: When `true`, also triggers an immediate `usbmuxd` iOS/watchOS query.
    public func triggerRefresh(includeIDevice: Bool = false) {
        lock.lock()
        let ptr = enginePtr
        lock.unlock()
        guard let ptr else { return }
        ob_engine_trigger_refresh(ptr, includeIDevice)
    }

    /// Performs a non-blocking read of the latest `UnifiedSnapshot` from the Rust engine.
    ///
    /// - Returns: Decoded `UnifiedSnapshot` from the Rust static library, or `nil` if unavailable.
    public func readSnapshot() -> UnifiedSnapshot? {
        lock.lock()
        let ptr = enginePtr
        lock.unlock()
        guard let ptr, let raw = ob_engine_read_snapshot_json(ptr) else {
            return nil
        }
        defer { ob_string_free(raw) }
        let json = String(cString: raw)
        return try? JSONDecoder().decode(UnifiedSnapshot.self, from: Data(json.utf8))
    }

    /// Sends a raw JSON control action to `ob_engine_unknown_scan_step_json` and decodes the response.
    ///
    /// - Parameter actionJSON: Optional UTF-8 JSON command string (`nil` performs a read-only status query).
    /// - Returns: Decoded `UnknownScanStepResponse`, or `nil` if the engine handle is unavailable.
    public func stepUnknownScan(actionJSON: String? = nil) -> UnknownScanStepResponse? {
        lock.lock()
        let ptr = enginePtr
        lock.unlock()
        guard let ptr else { return nil }

        let raw: UnsafeMutablePointer<CChar>?
        if let actionJSON {
            raw = actionJSON.withCString { ob_engine_unknown_scan_step_json(ptr, $0) }
        } else {
            raw = ob_engine_unknown_scan_step_json(ptr, nil)
        }
        guard let raw else { return nil }
        defer { ob_string_free(raw) }
        let json = String(cString: raw)
        return try? JSONDecoder().decode(UnknownScanStepResponse.self, from: Data(json.utf8))
    }

    /// Starts a live 30-second Vendor-Defined (`>= 0xFF00`) unknown 2.4GHz HID scan session on the
    /// single-threaded Rust `hid-poller`.
    ///
    /// - Parameters:
    ///   - durationSec: Countdown duration in seconds (clamped to `5...120`, default `30`).
    ///   - vendorID: Optional USB Vendor ID filter.
    ///   - productID: Optional USB Product ID filter.
    /// - Returns: Updated `UnknownScanStepResponse`.
    @discardableResult
    public func startUnknownScan(
        durationSec: Int = 30,
        vendorID: UInt16? = nil,
        productID: UInt16? = nil
    ) -> UnknownScanStepResponse? {
        sendScanCommand(
            ScanActionCommand(
                action: "start",
                durationSec: durationSec,
                vendorId: vendorID,
                productId: productID,
                deviceLabel: nil,
                profile: nil,
                ruleId: nil,
                intervalSec: nil
            )
        )
    }

    /// Polls live captured frame counts and `UnknownDeviceInspector` byte candidates for the active scan.
    ///
    /// - Returns: Latest `UnknownScanStepResponse`.
    public func pollUnknownScan() -> UnknownScanStepResponse? {
        sendScanCommand(
            ScanActionCommand(
                action: "poll",
                durationSec: nil,
                vendorId: nil,
                productId: nil,
                deviceLabel: nil,
                profile: nil,
                ruleId: nil,
                intervalSec: nil
            )
        )
    }

    /// Stops an active unknown-device scan early while retaining captured candidate metadata.
    ///
    /// - Returns: Updated `UnknownScanStepResponse`.
    @discardableResult
    public func stopUnknownScan() -> UnknownScanStepResponse? {
        sendScanCommand(
            ScanActionCommand(
                action: "stop",
                durationSec: nil,
                vendorId: nil,
                productId: nil,
                deviceLabel: nil,
                profile: nil,
                ruleId: nil,
                intervalSec: nil
            )
        )
    }

    /// Resets the unknown-device scanner state machine back to `.idle` and clears captured candidates.
    ///
    /// - Returns: Updated `UnknownScanStepResponse`.
    @discardableResult
    public func resetUnknownScan() -> UnknownScanStepResponse? {
        sendScanCommand(
            ScanActionCommand(
                action: "reset",
                durationSec: nil,
                vendorId: nil,
                productId: nil,
                deviceLabel: nil,
                profile: nil,
                ruleId: nil,
                intervalSec: nil
            )
        )
    }

    /// Persists a user-confirmed `Generic` HID rule to `custom-profiles.v1.json` and reloads the
    /// background `hid-poller` so matching receivers immediately report real battery telemetry.
    ///
    /// - Parameters:
    ///   - vendorID: USB Vendor ID of the bound receiver.
    ///   - productID: USB Product ID of the bound receiver.
    ///   - deviceLabel: User-visible label for the bound peripheral.
    ///   - profile: Calibrated `CustomHIDProfile` (must target `usagePage >= 0xFF00`).
    /// - Returns: Updated `UnknownScanStepResponse` carrying the persisted `customRules` list.
    @discardableResult
    public func bindCustomHIDRule(
        vendorID: UInt16,
        productID: UInt16,
        deviceLabel: String,
        profile: CustomHIDProfile
    ) -> UnknownScanStepResponse? {
        sendScanCommand(
            ScanActionCommand(
                action: "bind_rule",
                durationSec: nil,
                vendorId: vendorID,
                productId: productID,
                deviceLabel: deviceLabel,
                profile: profile,
                ruleId: nil,
                intervalSec: nil
            )
        )
    }

    /// Convenience helper binding a discovered `UnknownScanByteCandidate` directly as a custom
    /// `Generic` HID rule.
    ///
    /// - Parameters:
    ///   - candidate: Byte candidate returned by `pollUnknownScan()`.
    ///   - deviceLabel: Optional custom display label (defaults to `candidate.productName`).
    /// - Returns: Updated `UnknownScanStepResponse`.
    @discardableResult
    public func bindCustomHIDCandidate(
        _ candidate: UnknownScanByteCandidate,
        deviceLabel: String? = nil
    ) -> UnknownScanStepResponse? {
        bindCustomHIDRule(
            vendorID: candidate.vendorId,
            productID: candidate.productId,
            deviceLabel: deviceLabel ?? candidate.productName,
            profile: candidate.toCustomProfile()
        )
    }

    /// Removes a persisted custom `Generic` HID rule by canonical `ruleID` or `(vendorID, productID)`.
    ///
    /// - Parameters:
    ///   - ruleID: Optional canonical rule identifier (e.g. `"hid:1a2c:7fff"`).
    ///   - vendorID: Optional USB Vendor ID (must be paired with `productID` when `ruleID` is `nil`).
    ///   - productID: Optional USB Product ID.
    /// - Returns: Updated `UnknownScanStepResponse` carrying the remaining `customRules`.
    @discardableResult
    public func removeCustomHIDRule(
        ruleID: String? = nil,
        vendorID: UInt16? = nil,
        productID: UInt16? = nil
    ) -> UnknownScanStepResponse? {
        sendScanCommand(
            ScanActionCommand(
                action: "remove_rule",
                durationSec: nil,
                vendorId: vendorID,
                productId: productID,
                deviceLabel: nil,
                profile: nil,
                ruleId: ruleID,
                intervalSec: nil
            )
        )
    }

    /// Lists all persisted custom `Generic` HID rules currently loaded by the Rust engine.
    ///
    /// - Returns: Ordered array of `CustomHIDRule` values.
    public func listCustomHIDRules() -> [CustomHIDRule] {
        sendScanCommand(
            ScanActionCommand(
                action: "list_rules",
                durationSec: nil,
                vendorId: nil,
                productId: nil,
                deviceLabel: nil,
                profile: nil,
                ruleId: nil,
                intervalSec: nil
            )
        )?.customRules ?? []
    }

    /// Dynamically updates the Rust `hid-poller` and `idevice-worker` background polling cadence
    /// and immediately wakes both workers once.
    ///
    /// - Parameter seconds: Desired polling interval in seconds.
    /// - Returns: Applied clamped polling interval reported by Rust, or `nil` on error.
    @discardableResult
    public func setPollInterval(seconds: Int) -> Int? {
        let response = sendScanCommand(
            ScanActionCommand(
                action: "set_poll_interval",
                durationSec: nil,
                vendorId: nil,
                productId: nil,
                deviceLabel: nil,
                profile: nil,
                ruleId: nil,
                intervalSec: seconds
            )
        )
        return response?.pollIntervalSec.map(Int.init)
    }

    private func sendScanCommand(_ command: ScanActionCommand) -> UnknownScanStepResponse? {
        guard let data = try? JSONEncoder().encode(command),
              let json = String(data: data, encoding: .utf8)
        else {
            return nil
        }
        return stepUnknownScan(actionJSON: json)
    }
}
