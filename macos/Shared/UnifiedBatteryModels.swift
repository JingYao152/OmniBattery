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
    /// `true` when `capacityPct` reflects a live or cached hardware battery reading; `false` for
    /// cold-start light-sleep receiver placeholders awaiting first peripheral wake.
    public var hasKnownReading: Bool
    /// Optional read-only name of a conflicting official vendor driver process (e.g. `lghub_agent`,
    /// `Razer Synapse 3`) surfaced when a 2.4GHz HID poll timed out or was refused.
    public var conflictProcess: String?

    /// Creates a normalized cross-target device battery snapshot.
    ///
    /// - Parameters:
    ///   - id: Stable deduplication primary key across polling cycles.
    ///   - displayName: Localized user-facing device name.
    ///   - category: Semantic hardware category driving SF Symbol icon selection.
    ///   - transport: Underlying transport badge kind.
    ///   - sourceDriver: Diagnostic identifier of the producing driver module.
    ///   - capacityPct: Clamped battery percentage (`0...100`).
    ///   - voltageMv: Optional raw pack voltage in millivolts (`mV`).
    ///   - parts: Optional Left / Right / Case breakdown for split earbuds.
    ///   - chargingState: Normalized charging direction.
    ///   - chargingConfirmedAtUnix: Unix timestamp when charging was last confirmed.
    ///   - presence: Online, light-sleep, or disconnected status.
    ///   - lastUpdatedUnix: Unix timestamp of the last successful hardware read or receiver check.
    ///   - isStale: `true` when the reading exceeded its freshness window.
    ///   - hasKnownReading: `true` for real/cached readings; `false` for cold-start asleep placeholders.
    ///   - conflictProcess: Optional read-only vendor companion daemon holding the HID interface.
    public init(
        id: String,
        displayName: String,
        category: DeviceCategory,
        transport: TransportKind,
        sourceDriver: String,
        capacityPct: UInt8,
        voltageMv: UInt32?,
        parts: EarbudParts?,
        chargingState: ChargingState,
        chargingConfirmedAtUnix: UInt64?,
        presence: PresenceState,
        lastUpdatedUnix: UInt64,
        isStale: Bool,
        hasKnownReading: Bool = true,
        conflictProcess: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.category = category
        self.transport = transport
        self.sourceDriver = sourceDriver
        self.capacityPct = capacityPct
        self.voltageMv = voltageMv
        self.parts = parts
        self.chargingState = chargingState
        self.chargingConfirmedAtUnix = chargingConfirmedAtUnix
        self.presence = presence
        self.lastUpdatedUnix = lastUpdatedUnix
        self.isStale = isStale
        self.hasKnownReading = hasKnownReading
        self.conflictProcess = conflictProcess
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case displayName
        case category
        case transport
        case sourceDriver
        case capacityPct
        case voltageMv
        case parts
        case chargingState
        case chargingConfirmedAtUnix
        case presence
        case lastUpdatedUnix
        case isStale
        case hasKnownReading
        case conflictProcess
    }

    /// Decodes a `UnifiedDeviceSnapshot` while defaulting omitted `hasKnownReading` keys to `true`
    /// for backward compatibility with older `snapshot.v1.json` payloads.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.displayName = try container.decode(String.self, forKey: .displayName)
        self.category = try container.decode(DeviceCategory.self, forKey: .category)
        self.transport = try container.decode(TransportKind.self, forKey: .transport)
        self.sourceDriver = try container.decode(String.self, forKey: .sourceDriver)
        self.capacityPct = try container.decode(UInt8.self, forKey: .capacityPct)
        self.voltageMv = try container.decodeIfPresent(UInt32.self, forKey: .voltageMv)
        self.parts = try container.decodeIfPresent(EarbudParts.self, forKey: .parts)
        self.chargingState = try container.decode(ChargingState.self, forKey: .chargingState)
        self.chargingConfirmedAtUnix = try container.decodeIfPresent(UInt64.self, forKey: .chargingConfirmedAtUnix)
        self.presence = try container.decode(PresenceState.self, forKey: .presence)
        self.lastUpdatedUnix = try container.decode(UInt64.self, forKey: .lastUpdatedUnix)
        self.isStale = try container.decode(Bool.self, forKey: .isStale)
        self.hasKnownReading = try container.decodeIfPresent(Bool.self, forKey: .hasKnownReading) ?? true
        self.conflictProcess = try container.decodeIfPresent(String.self, forKey: .conflictProcess)
    }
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
