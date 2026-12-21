import Foundation
import Observation
import WidgetKit

/// High-level hardware filter groups surfaced as interactive capsules in `MenuBarPopoverView`.
public enum DeviceFilterCategory: String, CaseIterable, Identifiable, Sendable {
    /// Display all non-hidden devices.
    case all
    /// 2.4GHz wireless dongle receivers and low-latency RF peripherals.
    case wireless24G
    /// Mice, keyboards, trackpads, and game controllers.
    case peripherals
    /// Split earbuds and wireless headsets.
    case audio
    /// Apple ecosystem devices (Mac, iPhone, iPad, Apple Watch).
    case appleEcosystem
    /// Online discharging devices at or below the low-battery threshold (`<= 20%`).
    case lowBattery

    /// Stable identifier for SwiftUI `ForEach`.
    public var id: String { rawValue }

    /// Concise localized capsule title resolved using the persisted language preference.
    public var title: String {
        title(for: OmniL10nStore.currentResolvedLanguage())
    }

    /// Concise localized capsule title for an explicit resolved display language.
    ///
    /// - Parameter language: Active resolved display language.
    /// - Returns: Localized filter capsule title.
    public func title(for language: ResolvedLanguage) -> String {
        switch self {
        case .all:
            return OmniL10n.text(zh: "全部", en: "All", language: language)
        case .wireless24G:
            return "2.4G"
        case .peripherals:
            return OmniL10n.text(zh: "键鼠外设", en: "Peripherals", language: language)
        case .audio:
            return OmniL10n.text(zh: "音频", en: "Audio", language: language)
        case .appleEcosystem:
            return OmniL10n.text(zh: "Apple 生态", en: "Apple", language: language)
        case .lowBattery:
            return OmniL10n.text(zh: "低电量", en: "Low", language: language)
        }
    }

    /// Optional SF Symbols glyph for the filter capsule.
    public var symbolName: String {
        switch self {
        case .all:
            return "square.grid.2x2"
        case .wireless24G:
            return "antenna.radiowaves.left.and.right"
        case .peripherals:
            return "computermouse.fill"
        case .audio:
            return "airpodspro"
        case .appleEcosystem:
            return "applelogo"
        case .lowBattery:
            return "battery.25percent"
        }
    }

    /// Evaluates whether `device` belongs to this filter group.
    ///
    /// - Parameter device: Normalized battery snapshot to test.
    /// - Returns: `true` if `device` matches the filter predicate.
    public func matches(_ device: UnifiedDeviceSnapshot) -> Bool {
        switch self {
        case .all:
            return true
        case .wireless24G:
            return device.transport == .usb24g
        case .peripherals:
            switch device.category {
            case .mouse, .keyboard, .trackpad, .controller:
                return true
            default:
                return false
            }
        case .audio:
            return device.category == .earbuds || device.category == .headset
        case .appleEcosystem:
            switch device.category {
            case .mac, .phone, .tablet, .watch:
                return true
            default:
                return false
            }
        case .lowBattery:
            return device.hasKnownReading
                && device.presence != .offline
                && device.chargingState != .charging
                && device.capacityPct <= 20
        }
    }
}

/// Persisted local binding rule created by the 30-second unknown 2.4GHz HID scanner wizard.
public struct BoundUnknownHIDRule: Codable, Equatable, Identifiable, Sendable {
    /// Stable rule key (`vidPidHex:usagePageHex:reportIdHex:byteOffset`).
    public var id: String
    /// User-facing or detected device label.
    public var deviceLabel: String
    /// Formatted Vendor/Product ID string (e.g. `0x1A2C:0x7FFF`).
    public var vidPidHex: String
    /// Vendor-Defined Usage Page (`0xFF00..0xFFFF`).
    public var usagePageHex: String
    /// HID Report ID in hexadecimal (e.g. `0x08`).
    public var reportIdHex: String
    /// Zero-based payload byte offset holding the battery percentage (`0...100`).
    public var byteOffset: Int
    /// Last confirmed battery percentage (`0...100`) at binding time.
    public var confirmedPercentage: UInt8
    /// Unix timestamp (seconds) when the user saved this rule.
    public var savedAtUnix: UInt64

    /// Creates a new persisted local HID battery byte rule.
    public init(
        id: String,
        deviceLabel: String,
        vidPidHex: String,
        usagePageHex: String,
        reportIdHex: String,
        byteOffset: Int,
        confirmedPercentage: UInt8,
        savedAtUnix: UInt64 = UInt64(Date().timeIntervalSince1970)
    ) {
        self.id = id
        self.deviceLabel = deviceLabel
        self.vidPidHex = vidPidHex
        self.usagePageHex = usagePageHex
        self.reportIdHex = reportIdHex
        self.byteOffset = byteOffset
        self.confirmedPercentage = confirmedPercentage
        self.savedAtUnix = savedAtUnix
    }
}

/// Immutable, `Sendable` presentation preference snapshot shared between `OmniBattery.app`
/// and `OmniBatteryWidgetExtension`.
public struct DevicePresentationSnapshot: Codable, Equatable, Sendable {
    /// Ordered list of up to `AppleDesignTokens.maxPinnedMenuBarDevices` pinned device IDs.
    public var pinnedDeviceIDs: [String]
    /// Custom user-defined aliases keyed by `UnifiedDeviceSnapshot.id`.
    public var customAliases: [String: String]
    /// Device IDs hidden from the primary popover list and default widget views.
    public var hiddenDeviceIDs: Set<String>
    /// User-bound local unknown-HID battery byte mapping rules.
    public var boundHIDRules: [BoundUnknownHIDRule]

    /// Creates a presentation preference snapshot.
    public init(
        pinnedDeviceIDs: [String] = [],
        customAliases: [String: String] = [:],
        hiddenDeviceIDs: Set<String> = [],
        boundHIDRules: [BoundUnknownHIDRule] = []
    ) {
        self.pinnedDeviceIDs = pinnedDeviceIDs
        self.customAliases = customAliases
        self.hiddenDeviceIDs = hiddenDeviceIDs
        self.boundHIDRules = boundHIDRules
    }

    /// Resolves the effective display name for `device`, preferring any non-empty custom alias.
    ///
    /// - Parameter device: Hardware battery snapshot.
    /// - Returns: Trimmed custom alias if configured, otherwise `device.displayName`.
    public func displayName(for device: UnifiedDeviceSnapshot) -> String {
        if let alias = customAliases[device.id]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !alias.isEmpty {
            return alias
        }
        return device.displayName
    }

    /// Returns a copy of `device` whose `displayName` reflects any configured custom alias.
    ///
    /// - Parameter device: Original snapshot.
    /// - Returns: Snapshot with resolved display name.
    public func applyingDisplayMetadata(to device: UnifiedDeviceSnapshot) -> UnifiedDeviceSnapshot {
        var copy = device
        copy.displayName = displayName(for: device)
        return copy
    }

    /// Indicates whether `deviceID` is currently pinned beside the menu bar icon.
    public func isPinned(_ deviceID: String) -> Bool {
        pinnedDeviceIDs.contains(deviceID)
    }

    /// Indicates whether `deviceID` is hidden from primary views.
    public func isHidden(_ deviceID: String) -> Bool {
        hiddenDeviceIDs.contains(deviceID)
    }
}

/// Cross-target persistence bridge storing `DevicePresentationSnapshot` inside the shared App Group
/// container (`device-preferences.v1.json`) and mirroring to `UserDefaults` for fast reads.
///
/// All methods are thread-safe value-type operations safe to call from non-isolated `WidgetKit`
/// timeline providers as well as `@MainActor` SwiftUI views.
public enum DevicePresentationStore: Sendable {
    private static let fileName = "device-preferences.v1.json"
    private static let defaultsKey = "omnibattery.devicePresentation.v1"

    /// Resolves the shared JSON preference file URL inside `AppGroupStore.containerURL()`.
    public static func fileURL() -> URL {
        AppGroupStore.containerURL().appendingPathComponent(fileName, isDirectory: false)
    }

    /// Loads the latest persisted presentation preferences, returning an empty default if absent.
    public static func load() -> DevicePresentationSnapshot {
        if let data = try? Data(contentsOf: fileURL()),
           let decoded = try? JSONDecoder().decode(DevicePresentationSnapshot.self, from: data) {
            return decoded
        }
        let defaults = UserDefaults(suiteName: AppGroupStore.appGroupIdentifier) ?? .standard
        if let data = defaults.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(DevicePresentationSnapshot.self, from: data) {
            return decoded
        }
        return DevicePresentationSnapshot()
    }

    /// Atomically persists `snapshot` and requests a `WidgetKit` timeline refresh so desktop widgets
    /// immediately reflect aliases, pins, and visibility updates.
    ///
    /// - Parameters:
    ///   - snapshot: Updated presentation preferences.
    ///   - reloadWidgets: When `true`, notifies `WidgetCenter.shared.reloadAllTimelines()`.
    public static func save(_ snapshot: DevicePresentationSnapshot, reloadWidgets: Bool = true) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }

        let defaults = UserDefaults(suiteName: AppGroupStore.appGroupIdentifier) ?? .standard
        defaults.set(data, forKey: defaultsKey)

        let dir = AppGroupStore.containerURL()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: fileURL(), options: .atomic)

        if reloadWidgets {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}

/// `@MainActor` observable presentation preference manager driving menu bar pinning, custom device
/// aliases, hidden device visibility, and saved unknown-HID binding rules.
@MainActor
@Observable
public final class DevicePresentationPreferences {
    /// Shared app-wide singleton backed by `DevicePresentationStore`.
    public static let shared = DevicePresentationPreferences()

    /// Ordered IDs of peripherals currently pinned beside the macOS menu bar icon (maximum 2).
    public private(set) var pinnedDeviceIDs: [String]
    /// Custom user aliases keyed by device identifier.
    public private(set) var customAliases: [String: String]
    /// Set of device identifiers hidden from the main popover list.
    public private(set) var hiddenDeviceIDs: Set<String>
    /// Locally persisted 2.4GHz unknown-HID battery byte rules.
    public private(set) var boundHIDRules: [BoundUnknownHIDRule]

    private let shouldPersist: Bool

    /// Initializes the observable preference store.
    ///
    /// - Parameters:
    ///   - initial: Optional initial snapshot (defaults to loading from `DevicePresentationStore`).
    ///   - shouldPersist: Set to `false` in SwiftUI `#Preview` blocks to avoid mutating disk state.
    public init(initial: DevicePresentationSnapshot? = nil, shouldPersist: Bool = true) {
        let loaded = initial ?? (shouldPersist ? DevicePresentationStore.load() : DevicePresentationSnapshot())
        self.pinnedDeviceIDs = Array(loaded.pinnedDeviceIDs.prefix(AppleDesignTokens.maxPinnedMenuBarDevices))
        self.customAliases = loaded.customAliases
        self.hiddenDeviceIDs = loaded.hiddenDeviceIDs
        self.boundHIDRules = loaded.boundHIDRules
        self.shouldPersist = shouldPersist
    }

    /// Value-type snapshot of the current presentation preferences.
    public var snapshotValue: DevicePresentationSnapshot {
        DevicePresentationSnapshot(
            pinnedDeviceIDs: pinnedDeviceIDs,
            customAliases: customAliases,
            hiddenDeviceIDs: hiddenDeviceIDs,
            boundHIDRules: boundHIDRules
        )
    }

    /// Resolves the effective display name for `device`, honoring any user-defined alias.
    public func resolvedName(for device: UnifiedDeviceSnapshot) -> String {
        snapshotValue.displayName(for: device)
    }

    /// Returns the raw custom alias string for `deviceID`, or an empty string if unset.
    public func customAlias(for deviceID: String) -> String {
        customAliases[deviceID] ?? ""
    }

    /// Updates or clears the custom alias for `deviceID`.
    ///
    /// - Parameters:
    ///   - alias: New alias text; whitespace-only or `nil` clears the override and restores hardware naming.
    ///   - deviceID: Target `UnifiedDeviceSnapshot.id`.
    public func setAlias(_ alias: String?, for deviceID: String) {
        let trimmed = alias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            customAliases.removeValue(forKey: deviceID)
        } else {
            customAliases[deviceID] = trimmed
        }
        persist()
    }

    /// Indicates whether `deviceID` is currently pinned beside the menu bar icon.
    public func isPinned(_ deviceID: String) -> Bool {
        pinnedDeviceIDs.contains(deviceID)
    }

    /// Pins or unpins `deviceID` beside the macOS menu bar icon (FIFO capped at 2 devices).
    ///
    /// Pinning a previously hidden device automatically restores its visibility.
    ///
    /// - Parameter deviceID: Target `UnifiedDeviceSnapshot.id`.
    public func togglePin(for deviceID: String) {
        if let idx = pinnedDeviceIDs.firstIndex(of: deviceID) {
            pinnedDeviceIDs.remove(at: idx)
        } else {
            hiddenDeviceIDs.remove(deviceID)
            if pinnedDeviceIDs.count >= AppleDesignTokens.maxPinnedMenuBarDevices {
                pinnedDeviceIDs.removeFirst()
            }
            pinnedDeviceIDs.append(deviceID)
        }
        persist()
    }

    /// Removes `deviceID` from the pinned menu bar list if present.
    public func unpin(_ deviceID: String) {
        guard let idx = pinnedDeviceIDs.firstIndex(of: deviceID) else { return }
        pinnedDeviceIDs.remove(at: idx)
        persist()
    }

    /// Unpins all devices currently shown beside the menu bar icon.
    public func unpinAll() {
        guard !pinnedDeviceIDs.isEmpty else { return }
        pinnedDeviceIDs.removeAll()
        persist()
    }

    /// Indicates whether `deviceID` is hidden from the primary popover list.
    public func isHidden(_ deviceID: String) -> Bool {
        hiddenDeviceIDs.contains(deviceID)
    }

    /// Hides or unhides `deviceID`. Hiding a pinned device automatically unpins it from the menu bar.
    public func setHidden(_ hidden: Bool, for deviceID: String) {
        if hidden {
            hiddenDeviceIDs.insert(deviceID)
            pinnedDeviceIDs.removeAll { $0 == deviceID }
        } else {
            hiddenDeviceIDs.remove(deviceID)
        }
        persist()
    }

    /// Restores visibility for all hidden devices.
    public func unhideAll() {
        guard !hiddenDeviceIDs.isEmpty else { return }
        hiddenDeviceIDs.removeAll()
        persist()
    }

    /// Inserts or replaces a locally bound unknown-HID battery byte rule.
    public func saveBoundHIDRule(_ rule: BoundUnknownHIDRule) {
        boundHIDRules.removeAll { $0.id == rule.id || $0.vidPidHex == rule.vidPidHex }
        boundHIDRules.insert(rule, at: 0)
        persist()
    }

    /// Removes a previously saved unknown-HID battery byte rule by identifier.
    public func removeBoundHIDRule(id: String) {
        boundHIDRules.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        guard shouldPersist else { return }
        DevicePresentationStore.save(snapshotValue, reloadWidgets: true)
    }
}
