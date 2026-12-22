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

/// Diagnostic summary for a single iOS, iPadOS, or paired Apple Watch record tracked by the
/// Rust `idevice-worker` (`usbmuxd` Lockdown + `idevice-cache.v1.json`).
public struct IDeviceBridgeDeviceStatus: Codable, Equatable, Identifiable, Sendable {
    /// Unique Apple hardware UDID.
    public let udid: String
    /// Localized user-facing device name reported by Lockdown.
    public let displayName: String
    /// Optional Apple hardware product identifier (e.g. `"iPhone14,3"`, `"iPad13,16"`).
    public let productType: String?
    /// Normalized hardware category (`.phone`, `.tablet`, or `.watch`).
    public let category: DeviceCategory
    /// Most recently observed transport bus (`.usbWired`, `.wifiLockdown`, `.wifiCompanion`), if known.
    public let lastTransport: TransportKind?
    /// Whether `com.apple.mobile.wireless_lockdown` `EnableWifiConnections` was observed enabled.
    public let wifiSyncEnabled: Bool?
    /// Count of paired Apple Watch companions observed via `companion_proxy`.
    public let pairedWatchCount: Int
    /// Unix timestamp (seconds) of the last successful poll or cache update.
    public let lastSeenUnix: UInt64
    /// Latest reachability state reported by `idevice-worker` (`.online`, `.asleep`, or `.offline`).
    public let presence: PresenceState

    /// Stable `Identifiable` key backed by `udid`.
    public var id: String { udid }

    /// Creates an `IDeviceBridgeDeviceStatus` record directly (for tests and previews).
    public init(
        udid: String,
        displayName: String,
        productType: String? = nil,
        category: DeviceCategory = .phone,
        lastTransport: TransportKind? = nil,
        wifiSyncEnabled: Bool? = nil,
        pairedWatchCount: Int = 0,
        lastSeenUnix: UInt64 = 0,
        presence: PresenceState = .offline
    ) {
        self.udid = udid
        self.displayName = displayName
        self.productType = productType
        self.category = category
        self.lastTransport = lastTransport
        self.wifiSyncEnabled = wifiSyncEnabled
        self.pairedWatchCount = pairedWatchCount
        self.lastSeenUnix = lastSeenUnix
        self.presence = presence
    }

    private enum CodingKeys: String, CodingKey {
        case udid
        case displayName
        case productType
        case category
        case lastTransport
        case wifiSyncEnabled
        case pairedWatchCount
        case lastSeenUnix
        case presence
    }

    /// Decodes an `IDeviceBridgeDeviceStatus` with forward-compatible defaults for optional fields.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.udid = try c.decode(String.self, forKey: .udid)
        self.displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        self.productType = try c.decodeIfPresent(String.self, forKey: .productType)
        if let rawCat = try c.decodeIfPresent(String.self, forKey: .category),
           let parsedCat = DeviceCategory(rawValue: rawCat) {
            self.category = parsedCat
        } else {
            self.category = .phone
        }
        if let rawTransport = try c.decodeIfPresent(String.self, forKey: .lastTransport) {
            self.lastTransport = TransportKind(rawValue: rawTransport)
        } else {
            self.lastTransport = nil
        }
        self.wifiSyncEnabled = try c.decodeIfPresent(Bool.self, forKey: .wifiSyncEnabled)
        self.pairedWatchCount = try c.decodeIfPresent(Int.self, forKey: .pairedWatchCount) ?? 0
        self.lastSeenUnix = try c.decodeIfPresent(UInt64.self, forKey: .lastSeenUnix) ?? 0
        if let rawPresence = try c.decodeIfPresent(String.self, forKey: .presence),
           let parsedPresence = PresenceState(rawValue: rawPresence) {
            self.presence = parsedPresence
        } else {
            self.presence = .offline
        }
    }
}

/// Forward-compatible diagnostic response returned by `ob_engine_unknown_scan_step_json` for
/// `"idevice_status"` and `"set_idevice_wifi_auto_enable"` control actions.
public struct IDeviceBridgeStatus: Codable, Equatable, Sendable {
    /// Bridge status tag (`"ok"` when supported by Rust; `"unsupported"` on graceful fallback).
    public let status: String
    /// Effective auto-enable Wi-Fi Sync flag applied on trusted USB iPhone/iPad sessions.
    public let autoEnableIosWifiSync: Bool
    /// Cached and live iOS / iPadOS / watchOS entries currently tracked by `idevice-worker`.
    public let devices: [IDeviceBridgeDeviceStatus]

    /// `true` when the linked Rust static library natively handled `"idevice_status"`.
    public var isSupported: Bool {
        status == "ok"
    }

    /// Creates an `IDeviceBridgeStatus` snapshot directly.
    public init(
        status: String = "ok",
        autoEnableIosWifiSync: Bool = true,
        devices: [IDeviceBridgeDeviceStatus] = []
    ) {
        self.status = status
        self.autoEnableIosWifiSync = autoEnableIosWifiSync
        self.devices = devices
    }

    private enum CodingKeys: String, CodingKey {
        case status
        case autoEnableIosWifiSync
        case devices
    }

    /// Decodes an `IDeviceBridgeStatus` payload with safe defaults for optional keys.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.status = try c.decodeIfPresent(String.self, forKey: .status) ?? "unsupported"
        self.autoEnableIosWifiSync = try c.decodeIfPresent(Bool.self, forKey: .autoEnableIosWifiSync) ?? true
        self.devices = try c.decodeIfPresent([IDeviceBridgeDeviceStatus].self, forKey: .devices) ?? []
    }

    /// Graceful fallback returned when the linked Rust core does not yet expose `idevice_status`.
    ///
    /// - Parameter autoEnableIosWifiSync: Desired Swift-side toggle value to preserve honestly.
    /// - Returns: Non-failing `IDeviceBridgeStatus` with `status == "unsupported"` and empty `devices`.
    public static func unsupportedFallback(autoEnableIosWifiSync: Bool = true) -> IDeviceBridgeStatus {
        IDeviceBridgeStatus(
            status: "unsupported",
            autoEnableIosWifiSync: autoEnableIosWifiSync,
            devices: []
        )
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
    /// Shared `UserDefaults` preference key controlling automatic USB -> Wi-Fi Sync activation.
    public static let autoEnableIOSWiFiSyncDefaultsKey = "autoEnableIosWifiSync"

    private let lock = NSLock()
    private var enginePtr: OpaquePointer?
    private var fallbackAutoEnableIOSWiFiSync: Bool

    private struct EngineInitConfig: Encodable {
        let hostName: String
        let cachePath: String?
        let customProfilesPath: String?
        let ideviceCachePath: String?
        let autoEnableIosWifiSync: Bool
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

    private struct IDeviceControlCommand: Encodable {
        let action: String
        let enabled: Bool?
    }

    /// Reads the persisted `autoEnableIosWifiSync` preference, defaulting to `true` when unset.
    ///
    /// - Parameter defaults: `UserDefaults` domain to inspect (defaults to `.standard`).
    /// - Returns: Stored boolean preference, or `true` if never explicitly written.
    public static func defaultAutoEnableIOSWiFiSync(from defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: autoEnableIOSWiFiSyncDefaultsKey) != nil else {
            return true
        }
        return defaults.bool(forKey: autoEnableIOSWiFiSyncDefaultsKey)
    }

    /// Resolves `fileName` inside `AppGroupStore.containerURL()` when running inside an `.app` or
    /// `.appex` bundle, or returns `nil` in unbundled CLI unit-test binaries.
    ///
    /// - Parameter fileName: Persistence JSON filename inside the shared container.
    /// - Returns: Absolute path string inside `.app`/`.appex` bundles, or `nil` in CLI tests.
    public static func defaultBundledContainerFilePath(_ fileName: String) -> String? {
        let bundlePath = Bundle.main.bundlePath
        guard bundlePath.hasSuffix(".app") || bundlePath.hasSuffix(".appex") else {
            return nil
        }
        return AppGroupStore.containerURL()
            .appendingPathComponent(fileName, isDirectory: false)
            .path
    }

    /// Creates and starts the native Rust background polling engine.
    ///
    /// - Parameters:
    ///   - hostName: Localized Mac host name embedded into emitted `UnifiedSnapshot` payloads.
    ///   - cachePath: Optional local JSON path (`hid-cache.v1.json`) for persisting 2.4GHz HID
    ///     battery readings across restarts. Defaults to the shared App Group container path inside `.app` bundles.
    ///   - customProfilesPath: Optional local JSON path (`custom-profiles.v1.json`) for persisting
    ///     user-bound `Generic` HID rules. Defaults to the shared App Group container path inside `.app` bundles.
    ///   - ideviceCachePath: Optional local JSON path (`idevice-cache.v1.json`) for persisting
    ///     iOS/watchOS sleep-resilient battery caches. Defaults to the shared App Group container path inside `.app` bundles.
    ///   - autoEnableIosWifiSync: Whether trusted USB iOS/iPadOS sessions should automatically
    ///     enable `com.apple.mobile.wireless_lockdown` Wi-Fi Sync. Defaults to persisted preference (`true`).
    ///   - startWorkers: Set to `false` in offline unit tests to skip spawning live hardware threads.
    public init(
        hostName: String = Host.current().localizedName ?? "Mac",
        cachePath: String? = RustCoreBridge.defaultBundledContainerFilePath("hid-cache.v1.json"),
        customProfilesPath: String? = RustCoreBridge.defaultBundledContainerFilePath("custom-profiles.v1.json"),
        ideviceCachePath: String? = RustCoreBridge.defaultBundledContainerFilePath("idevice-cache.v1.json"),
        autoEnableIosWifiSync: Bool = RustCoreBridge.defaultAutoEnableIOSWiFiSync(),
        startWorkers: Bool = true
    ) {
        self.fallbackAutoEnableIOSWiFiSync = autoEnableIosWifiSync
        let normalizedCache = cachePath?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedProfiles = customProfilesPath?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedIDeviceCache = ideviceCachePath?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let payload = EngineInitConfig(
            hostName: hostName,
            cachePath: (normalizedCache?.isEmpty == false) ? normalizedCache : nil,
            customProfilesPath: (normalizedProfiles?.isEmpty == false) ? normalizedProfiles : nil,
            ideviceCachePath: (normalizedIDeviceCache?.isEmpty == false) ? normalizedIDeviceCache : nil,
            autoEnableIosWifiSync: autoEnableIosWifiSync,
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

    /// Queries the Rust `idevice-worker` diagnostic status (`{"action":"idevice_status"}`), returning
    /// a safe `.unsupportedFallback` when the linked Rust core does not yet implement this action.
    ///
    /// - Returns: Decoded `IDeviceBridgeStatus` or graceful fallback preserving the last known toggle.
    public func queryIDeviceStatus() -> IDeviceBridgeStatus {
        let fallback = currentFallbackAutoEnableIOSWiFiSync()
        guard let data = sendRawControlCommand(IDeviceControlCommand(action: "idevice_status", enabled: nil)),
              let decoded = try? JSONDecoder().decode(IDeviceBridgeStatus.self, from: data),
              decoded.isSupported
        else {
            return .unsupportedFallback(autoEnableIosWifiSync: fallback)
        }
        setFallbackAutoEnableIOSWiFiSync(decoded.autoEnableIosWifiSync)
        return decoded
    }

    /// Updates whether trusted USB iOS/iPadOS sessions automatically enable `com.apple.mobile.wireless_lockdown`
    /// Wi-Fi Sync (`{"action":"set_idevice_wifi_auto_enable","enabled":...}`), falling back safely
    /// when the linked Rust core does not yet support this action.
    ///
    /// - Parameter enabled: Desired automatic Wi-Fi Sync activation state.
    /// - Returns: Latest `IDeviceBridgeStatus` or graceful fallback reflecting `enabled`.
    @discardableResult
    public func setAutoEnableIOSWiFiSync(_ enabled: Bool) -> IDeviceBridgeStatus {
        setFallbackAutoEnableIOSWiFiSync(enabled)
        guard let data = sendRawControlCommand(
            IDeviceControlCommand(action: "set_idevice_wifi_auto_enable", enabled: enabled)
        ),
              let decoded = try? JSONDecoder().decode(IDeviceBridgeStatus.self, from: data),
              decoded.isSupported
        else {
            return .unsupportedFallback(autoEnableIosWifiSync: enabled)
        }
        setFallbackAutoEnableIOSWiFiSync(decoded.autoEnableIosWifiSync)
        return decoded
    }

    private func currentFallbackAutoEnableIOSWiFiSync() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return fallbackAutoEnableIOSWiFiSync
    }

    private func setFallbackAutoEnableIOSWiFiSync(_ value: Bool) {
        lock.lock()
        fallbackAutoEnableIOSWiFiSync = value
        lock.unlock()
    }

    private func sendRawControlCommand<T: Encodable>(_ command: T) -> Data? {
        guard let encoded = try? JSONEncoder().encode(command),
              let json = String(data: encoded, encoding: .utf8)
        else {
            return nil
        }

        lock.lock()
        let ptr = enginePtr
        lock.unlock()
        guard let ptr else { return nil }

        guard let raw = json.withCString({ ob_engine_unknown_scan_step_json(ptr, $0) }) else {
            return nil
        }
        defer { ob_string_free(raw) }
        return Data(String(cString: raw).utf8)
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
