import Foundation

/// Per-earbud and charging-case state-of-charge breakdown (`0...100%`).
public struct EarbudParts: Codable, Equatable, Sendable {
    /// Left earbud battery percentage.
    public var left: UInt8?
    /// Right earbud battery percentage.
    public var right: UInt8?
    /// Charging case battery percentage.
    public var `case`: UInt8?

    /// Creates a new split-component battery breakdown.
    public init(left: UInt8? = nil, right: UInt8? = nil, caseLevel: UInt8? = nil) {
        self.left = left
        self.right = right
        self.case = caseLevel
    }
}

/// Semantic hardware category governing SF Symbols 6 glyph selection and sort priority.
public enum DeviceCategory: String, Codable, Sendable {
    case mac
    case ups
    case phone
    case tablet
    case watch
    case earbuds
    case headset
    case mouse
    case keyboard
    case trackpad
    case controller
    case other
}

/// Physical or logical bus over which the battery telemetry was obtained.
public enum TransportKind: String, Codable, Sendable {
    case `internal`
    case usb24g = "usb_2_4g"
    case usbWired = "usb_wired"
    case wifiLockdown = "wifi_lockdown"
    case wifiCompanion = "wifi_companion"
    case bluetoothClassic = "bluetooth_classic"
    case bluetoothLe = "bluetooth_le"
    case remoteLan = "remote_lan"
}

/// Normalized charging direction of a tracked device.
public enum ChargingState: String, Codable, Sendable {
    case charging
    case discharging
    case full
    case unknown
}

/// Live reachability state of a wireless peripheral.
public enum PresenceState: String, Codable, Sendable {
    case online
    case asleep
    case offline
}

/// Cross-target device battery record shared identically across Rust FFI, `OmniBattery.app`,
/// and the sandboxed `OmniBatteryWidgetExtension`.
public struct UnifiedDeviceSnapshot: Codable, Equatable, Identifiable, Sendable {
    /// Stable deduplication key across polling cycles (e.g. `hid:3554:f503:vgn-mouse`).
    public var id: String
    /// Localized user-facing device name.
    public var displayName: String
    /// Hardware category driving SF Symbol icon selection.
    public var category: DeviceCategory
    /// Underlying transport badge kind.
    public var transport: TransportKind
    /// Diagnostic identifier of the producing driver module.
    public var sourceDriver: String
    /// Clamped battery percentage (`0...100`).
    public var capacityPct: UInt8
    /// Optional raw pack voltage in millivolts (`mV`).
    public var voltageMv: UInt32?
    /// Optional Left / Right / Case breakdown for split earbuds.
    public var parts: EarbudParts?
    /// Normalized charging direction.
    public var chargingState: ChargingState
    /// Unix timestamp (seconds) when charging was last confirmed by a live event or `%` rise.
    public var chargingConfirmedAtUnix: UInt64?
    /// Online, light-sleep, or disconnected status.
    public var presence: PresenceState
    /// Unix timestamp (seconds) of the last successful hardware read.
    public var lastUpdatedUnix: UInt64
    /// `true` when the reading exceeded its freshness window.
    public var isStale: Bool
}

/// Top-level versioned JSON snapshot persisted in `group.com.jingyao.omnibattery/snapshot.v1.json`.
public struct UnifiedSnapshot: Codable, Equatable, Sendable {
    /// Wire-format schema version (`1`).
    public static let currentSchemaVersion: UInt32 = 1

    /// Schema version integer for forward/backward compatibility.
    public var schemaVersion: UInt32
    /// Unix timestamp (seconds) when this aggregate snapshot was assembled.
    public var generatedAtUnix: UInt64
    /// Localized hostname of the collecting Mac.
    public var hostName: String
    /// Ordered list of normalized device battery cards.
    public var devices: [UnifiedDeviceSnapshot]

    /// Constructs an empty baseline snapshot for `hostName`.
    public static func empty(hostName: String = Host.current().localizedName ?? "Mac") -> UnifiedSnapshot {
        UnifiedSnapshot(
            schemaVersion: currentSchemaVersion,
            generatedAtUnix: UInt64(Date().timeIntervalSince1970),
            hostName: hostName,
            devices: []
        )
    }
}
