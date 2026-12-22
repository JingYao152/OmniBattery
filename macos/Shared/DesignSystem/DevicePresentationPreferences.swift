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
    /// Apple ecosystem hosts & first-party accessories (Mac, iPhone, iPad, Apple Watch, AirPods,
    /// Beats, Magic Mouse/Keyboard/Trackpad, Apple Pencil, and HomePod).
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
            return AppleDesignTokens.isAppleEcosystemDevice(device)
        case .lowBattery:
            return device.hasKnownReading
                && device.presence != .offline
                && device.chargingState != .charging
                && device.capacityPct <= 20
        }
    }
}

/// Unified macOS menu bar status item display style eliminating split multi-`NSStatusItem` clutter.
public enum MenuBarDisplayStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    /// Inline pinned peripherals when configured; otherwise compact icon expanding `%` only on low battery.
    case smartCompact = "smart_compact"
    /// Minimalist battery glyph with zero numeric text in the menu bar.
    case iconOnly = "icon_only"
    /// Dynamically displays the lowest known-battery active peripheral's category icon and `%`.
    case lowestDevice = "lowest_device"
    /// Inline readout for 1–2 pinned peripherals, falling back to the compact battery icon when unpinned.
    case pinnedInline = "pinned_inline"

    /// Stable SwiftUI identifier for `ForEach` and `Picker`.
    public var id: String { rawValue }

    /// Localized human-readable label for preferences pickers.
    ///
    /// - Parameter language: Active resolved display language.
    /// - Returns: Localized menu bar style title.
    public func title(for language: ResolvedLanguage) -> String {
        switch self {
        case .smartCompact:
            return OmniL10n.text(
                zh: "智能紧凑（置顶或低电时显示%）",
                en: "Smart Compact (Pinned or Low %)",
                language: language
            )
        case .iconOnly:
            return OmniL10n.text(zh: "极简仅图标", en: "Minimal Icon Only", language: language)
        case .lowestDevice:
            return OmniL10n.text(zh: "始终显示最低电量设备", en: "Lowest Battery Device", language: language)
        case .pinnedInline:
            return OmniL10n.text(zh: "仅显示已固定外设读数", en: "Pinned Devices Inline", language: language)
        }
    }
}

/// Single resolved inline device readout rendered inside the unified `MenuBarExtra` status label.
public struct MenuBarResolvedItem: Equatable, Identifiable, Sendable {
    /// Backing `UnifiedDeviceSnapshot.id`.
    public let id: String
    /// Effective user-facing device name (honoring aliases).
    public let displayName: String
    /// Category SF Symbol name (e.g. `"computermouse.fill"`).
    public let symbolName: String
    /// Formatted tabular percentage or `"—"` for cold-start asleep placeholders.
    public let readoutText: String
    /// `true` when an active confirmed charging bolt should accompany the readout.
    public let isCharging: Bool
    /// `true` when the readout represents a cached asleep, stale, offline, or unknown placeholder state.
    public let isDimmed: Bool
    /// `true` when the device is actively discharging at or below the low-battery warning threshold.
    public let isLowAlert: Bool
    /// `true` when the device is actively discharging in the critical (`<= 10%`) band.
    public let isCriticalAlert: Bool

    /// Creates a resolved inline menu bar readout item.
    public init(
        id: String,
        displayName: String,
        symbolName: String,
        readoutText: String,
        isCharging: Bool,
        isDimmed: Bool,
        isLowAlert: Bool,
        isCriticalAlert: Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.symbolName = symbolName
        self.readoutText = readoutText
        self.isCharging = isCharging
        self.isDimmed = isDimmed
        self.isLowAlert = isLowAlert
        self.isCriticalAlert = isCriticalAlert
    }
}

/// Resolved layout plan for the unified `OmniBattery` `MenuBarExtra` status item.
public struct MenuBarResolvedLayout: Equatable, Sendable {
    /// Fallback battery SF Symbol rendered when `items` is empty (`"battery.100percent"` or `"battery.25percent"`).
    public let fallbackSystemIcon: String
    /// Inline device readouts (0 to 2 items) rendered directly inside the single `MenuBarExtra` button.
    public let items: [MenuBarResolvedItem]

    /// Creates a `MenuBarResolvedLayout`.
    public init(fallbackSystemIcon: String, items: [MenuBarResolvedItem]) {
        self.fallbackSystemIcon = fallbackSystemIcon
        self.items = items
    }
}

/// Pure, deterministic layout planner for the unified menu bar status item and adaptive popover density.
public enum MenuBarLayoutPlanner: Sendable {
    /// Computes the single-slot menu bar presentation for `devices` and `preferences`.
    ///
    /// - Parameters:
    ///   - devices: Current normalized battery snapshots.
    ///   - preferences: Immutable user presentation preferences.
    ///   - lowBatteryThresholdPct: User-configured low-battery threshold percentage (default `20`).
    /// - Returns: Deterministic `MenuBarResolvedLayout` with zero secondary `NSStatusItem` side effects.
    public static func resolve(
        devices: [UnifiedDeviceSnapshot],
        preferences: DevicePresentationSnapshot,
        lowBatteryThresholdPct: Int = 20
    ) -> MenuBarResolvedLayout {
        let visibleDevices = devices.filter { !preferences.isHidden($0.id) }
        let lowestAlert = visibleDevices
            .filter {
                $0.hasKnownReading
                    && $0.presence != .offline
                    && $0.chargingState != .charging
                    && Int($0.capacityPct) <= lowBatteryThresholdPct
            }
            .min(by: { $0.capacityPct < $1.capacityPct })

        let fallbackIcon = lowestAlert != nil ? "battery.25percent" : "battery.100percent"
        let byID = Dictionary(visibleDevices.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let pinnedDevices: [UnifiedDeviceSnapshot] = preferences.pinnedDeviceIDs
            .prefix(AppleDesignTokens.maxPinnedMenuBarDevices)
            .compactMap { id in
                guard let dev = byID[id] else { return nil }
                if preferences.hideOfflinePinnedInMenuBar && dev.presence == .offline {
                    return nil
                }
                return dev
            }

        func makeItem(for dev: UnifiedDeviceSnapshot) -> MenuBarResolvedItem {
            let readout = dev.hasKnownReading ? "\(dev.capacityPct)%" : "—"
            let charging = dev.hasKnownReading
                && dev.presence != .offline
                && !dev.isStale
                && dev.chargingState == .charging
            let dimmed = !dev.hasKnownReading
                || dev.presence == .offline
                || dev.isStale
                || dev.presence == .asleep
            let dischargingActive = dev.hasKnownReading
                && dev.presence != .offline
                && dev.chargingState != .charging
            return MenuBarResolvedItem(
                id: dev.id,
                displayName: preferences.displayName(for: dev),
                symbolName: AppleDesignTokens.symbolName(for: dev),
                readoutText: readout,
                isCharging: charging,
                isDimmed: dimmed,
                isLowAlert: dischargingActive && Int(dev.capacityPct) <= lowBatteryThresholdPct,
                isCriticalAlert: dischargingActive && dev.capacityPct <= 10
            )
        }

        switch preferences.menuBarStyle {
        case .iconOnly:
            return MenuBarResolvedLayout(fallbackSystemIcon: fallbackIcon, items: [])

        case .pinnedInline:
            return MenuBarResolvedLayout(
                fallbackSystemIcon: fallbackIcon,
                items: pinnedDevices.map(makeItem)
            )

        case .lowestDevice:
            let lowestKnown = visibleDevices
                .filter { $0.hasKnownReading && $0.presence != .offline }
                .min { lhs, rhs in
                    if lhs.capacityPct != rhs.capacityPct {
                        return lhs.capacityPct < rhs.capacityPct
                    }
                    return lhs.displayName < rhs.displayName
                }
            if let lowestKnown {
                return MenuBarResolvedLayout(
                    fallbackSystemIcon: fallbackIcon,
                    items: [makeItem(for: lowestKnown)]
                )
            }
            return MenuBarResolvedLayout(fallbackSystemIcon: fallbackIcon, items: [])

        case .smartCompact:
            if !pinnedDevices.isEmpty {
                return MenuBarResolvedLayout(
                    fallbackSystemIcon: fallbackIcon,
                    items: pinnedDevices.map(makeItem)
                )
            }
            if let lowestAlert {
                return MenuBarResolvedLayout(
                    fallbackSystemIcon: fallbackIcon,
                    items: [makeItem(for: lowestAlert)]
                )
            }
            return MenuBarResolvedLayout(fallbackSystemIcon: fallbackIcon, items: [])
        }
    }
}

/// Pure adaptive density rules avoiding 4-ring + card visual duplication on 1–3 device setups.
public enum PopoverDensityPlanner: Sendable {
    /// Minimum number of visible devices (`4`) required before rendering the top 4-ring Bento overview.
    public static let minimumDevicesForRingOverview: Int = 4

    /// Determines whether the top 4-ring Bento summary strip should appear.
    ///
    /// - Parameter visibleDeviceCount: Count of non-hidden devices.
    /// - Returns: `true` only when `visibleDeviceCount >= 4` so 1–3 devices are never duplicated twice.
    public static func shouldShowFeaturedRings(visibleDeviceCount: Int) -> Bool {
        visibleDeviceCount >= minimumDevicesForRingOverview
    }

    /// Determines whether the horizontal category filter strip should appear.
    ///
    /// - Parameters:
    ///   - visibleDeviceCount: Count of non-hidden devices.
    ///   - availableFilterCount: Number of non-empty filter categories (including `.all`).
    ///   - selectedFilter: Currently active filter category.
    /// - Returns: `true` when at least 4 devices span multiple categories or a non-`.all` filter is active.
    public static func shouldShowCategoryFilters(
        visibleDeviceCount: Int,
        availableFilterCount: Int,
        selectedFilter: DeviceFilterCategory
    ) -> Bool {
        if selectedFilter != .all {
            return true
        }
        return visibleDeviceCount >= minimumDevicesForRingOverview && availableFilterCount >= 3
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
    /// Selected unified macOS menu bar status item display style.
    public var menuBarStyle: MenuBarDisplayStyle
    /// When `true` (default), offline pinned devices auto-hide from the menu bar strip.
    public var hideOfflinePinnedInMenuBar: Bool
    /// When `true` (default), automatically normalizes raw Bluetooth/USB hardware strings and
    /// cross-transport `0xVID:0xPID` descriptors into concise peripheral model names whenever no
    /// manual custom alias is configured.
    public var autoRecognizeDeviceNames: Bool
    /// Persisted cross-transport hardware model catalog keyed by `device.id` or canonical `"0xVID:0xPID"`.
    public var recognizedHardwareNames: [String: String]

    /// Creates a presentation preference snapshot.
    public init(
        pinnedDeviceIDs: [String] = [],
        customAliases: [String: String] = [:],
        hiddenDeviceIDs: Set<String> = [],
        boundHIDRules: [BoundUnknownHIDRule] = [],
        menuBarStyle: MenuBarDisplayStyle = .smartCompact,
        hideOfflinePinnedInMenuBar: Bool = true,
        autoRecognizeDeviceNames: Bool = true,
        recognizedHardwareNames: [String: String] = [:]
    ) {
        self.pinnedDeviceIDs = pinnedDeviceIDs
        self.customAliases = customAliases
        self.hiddenDeviceIDs = hiddenDeviceIDs
        self.boundHIDRules = boundHIDRules
        self.menuBarStyle = menuBarStyle
        self.hideOfflinePinnedInMenuBar = hideOfflinePinnedInMenuBar
        self.autoRecognizeDeviceNames = autoRecognizeDeviceNames
        self.recognizedHardwareNames = recognizedHardwareNames
    }

    private enum CodingKeys: String, CodingKey {
        case pinnedDeviceIDs
        case customAliases
        case hiddenDeviceIDs
        case boundHIDRules
        case menuBarStyle
        case hideOfflinePinnedInMenuBar
        case autoRecognizeDeviceNames
        case recognizedHardwareNames
    }

    /// Decodes `DevicePresentationSnapshot` with backward-compatible defaults for older saved files.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.pinnedDeviceIDs = try c.decodeIfPresent([String].self, forKey: .pinnedDeviceIDs) ?? []
        self.customAliases = try c.decodeIfPresent([String: String].self, forKey: .customAliases) ?? [:]
        self.hiddenDeviceIDs = try c.decodeIfPresent(Set<String>.self, forKey: .hiddenDeviceIDs) ?? []
        self.boundHIDRules = try c.decodeIfPresent([BoundUnknownHIDRule].self, forKey: .boundHIDRules) ?? []
        self.menuBarStyle = try c.decodeIfPresent(MenuBarDisplayStyle.self, forKey: .menuBarStyle) ?? .smartCompact
        self.hideOfflinePinnedInMenuBar = try c.decodeIfPresent(Bool.self, forKey: .hideOfflinePinnedInMenuBar) ?? true
        self.autoRecognizeDeviceNames = try c.decodeIfPresent(Bool.self, forKey: .autoRecognizeDeviceNames) ?? true
        self.recognizedHardwareNames = try c.decodeIfPresent([String: String].self, forKey: .recognizedHardwareNames) ?? [:]
    }

    /// Resolves the effective display name for `device`, preferring any non-empty custom alias,
    /// followed by auto-recognized peripheral model naming when `autoRecognizeDeviceNames` is enabled.
    ///
    /// - Parameter device: Hardware battery snapshot.
    /// - Returns: Trimmed custom alias if configured, otherwise recognized or raw `device.displayName`.
    public func displayName(for device: UnifiedDeviceSnapshot) -> String {
        if let alias = customAliases[device.id]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !alias.isEmpty {
            return alias
        }
        if autoRecognizeDeviceNames {
            return DeviceNameRecognizer.resolvedDisplayName(
                for: device,
                recognizedCatalog: recognizedHardwareNames
            )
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
        let path = Bundle.main.bundlePath
        if (path.hasSuffix(".app") || path.hasSuffix(".appex")),
           let data = try? Data(contentsOf: fileURL()),
           let decoded = try? JSONDecoder().decode(DevicePresentationSnapshot.self, from: data) {
            return decoded
        }
        if let groupData = UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)?.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(DevicePresentationSnapshot.self, from: groupData) {
            return decoded
        }
        if let stdData = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(DevicePresentationSnapshot.self, from: stdData) {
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

        UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)?.set(data, forKey: defaultsKey)
        UserDefaults.standard.set(data, forKey: defaultsKey)

        let path = Bundle.main.bundlePath
        if path.hasSuffix(".app") || path.hasSuffix(".appex") {
            let dir = AppGroupStore.containerURL()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: fileURL(), options: .atomic)
        }

        if reloadWidgets,
           ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}

/// `@MainActor` observable presentation preference manager driving unified menu bar display styles,
/// inline peripheral pinning, custom device aliases, hidden device visibility, and unknown-HID rules.
@MainActor
@Observable
public final class DevicePresentationPreferences {
    /// Shared app-wide singleton backed by `DevicePresentationStore`.
    public static let shared = DevicePresentationPreferences()

    /// Ordered IDs of peripherals currently pinned in the macOS menu bar status item (maximum 2).
    public private(set) var pinnedDeviceIDs: [String]
    /// Custom user aliases keyed by device identifier.
    public private(set) var customAliases: [String: String]
    /// Set of device identifiers hidden from the main popover list.
    public private(set) var hiddenDeviceIDs: Set<String>
    /// Locally persisted 2.4GHz unknown-HID battery byte rules.
    public private(set) var boundHIDRules: [BoundUnknownHIDRule]
    /// Selected unified macOS menu bar status item display style.
    public var menuBarStyle: MenuBarDisplayStyle {
        didSet {
            if menuBarStyle != oldValue {
                persist(reloadWidgets: false)
            }
        }
    }
    /// Automatically hides offline pinned devices from the unified menu bar status item when `true`.
    public var hideOfflinePinnedInMenuBar: Bool {
        didSet {
            if hideOfflinePinnedInMenuBar != oldValue {
                persist(reloadWidgets: false)
            }
        }
    }
    /// Automatically recognizes and applies concise peripheral model names when no custom alias is set.
    public var autoRecognizeDeviceNames: Bool {
        didSet {
            if autoRecognizeDeviceNames != oldValue {
                persist(reloadWidgets: true)
            }
        }
    }
    /// Persisted cross-transport `"0xVID:0xPID"` and `device.id` model name catalog.
    public private(set) var recognizedHardwareNames: [String: String]

    private let shouldPersist: Bool

    /// Initializes the observable preference store.
    ///
    /// - Parameters:
    ///   - initial: Optional initial snapshot (defaults to loading from `DevicePresentationStore`).
    ///   - shouldPersist: Set to `false` in SwiftUI `#Preview` or unit tests to avoid disk mutation.
    public init(initial: DevicePresentationSnapshot? = nil, shouldPersist: Bool = true) {
        let loaded = initial ?? (shouldPersist ? DevicePresentationStore.load() : DevicePresentationSnapshot())
        self.pinnedDeviceIDs = Array(loaded.pinnedDeviceIDs.prefix(AppleDesignTokens.maxPinnedMenuBarDevices))
        self.customAliases = loaded.customAliases
        self.hiddenDeviceIDs = loaded.hiddenDeviceIDs
        self.boundHIDRules = loaded.boundHIDRules
        self.menuBarStyle = loaded.menuBarStyle
        self.hideOfflinePinnedInMenuBar = loaded.hideOfflinePinnedInMenuBar
        self.autoRecognizeDeviceNames = loaded.autoRecognizeDeviceNames
        self.recognizedHardwareNames = loaded.recognizedHardwareNames
        self.shouldPersist = shouldPersist
        let bundlePath = Bundle.main.bundlePath
        if shouldPersist,
           (bundlePath.hasSuffix(".app") || bundlePath.hasSuffix(".appex")),
           ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1",
           !FileManager.default.fileExists(atPath: DevicePresentationStore.fileURL().path)
        {
            DevicePresentationStore.save(loaded, reloadWidgets: false)
        }
    }

    /// Value-type snapshot of the current presentation preferences.
    public var snapshotValue: DevicePresentationSnapshot {
        DevicePresentationSnapshot(
            pinnedDeviceIDs: pinnedDeviceIDs,
            customAliases: customAliases,
            hiddenDeviceIDs: hiddenDeviceIDs,
            boundHIDRules: boundHIDRules,
            menuBarStyle: menuBarStyle,
            hideOfflinePinnedInMenuBar: hideOfflinePinnedInMenuBar,
            autoRecognizeDeviceNames: autoRecognizeDeviceNames,
            recognizedHardwareNames: recognizedHardwareNames
        )
    }

    /// Computes the auto-recognized clean peripheral model name for `device` (ignoring `autoRecognizeDeviceNames`
    /// toggle state so inline rename and scanner auto-fill actions always offer the best suggestion).
    public func recognizedNameSuggestion(for device: UnifiedDeviceSnapshot) -> String {
        DeviceNameRecognizer.resolvedDisplayName(
            for: device,
            recognizedCatalog: recognizedHardwareNames
        )
    }

    /// Merges newly discovered cross-transport `"0xVID:0xPID" -> modelName` entries into
    /// `recognizedHardwareNames`, persisting only when at least one mapping changed.
    ///
    /// - Parameter discovered: Collision-free `"0xVID:0xPID"` or `device.id` model mappings.
    public func mergeRecognizedHardwareNames(_ discovered: [String: String]) {
        guard !discovered.isEmpty else { return }
        var changed = false
        for (key, rawValue) in discovered {
            let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !trimmed.isEmpty else { continue }
            if recognizedHardwareNames[key] != trimmed {
                recognizedHardwareNames[key] = trimmed
                changed = true
            }
        }
        if changed {
            persist(reloadWidgets: true)
        }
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

    /// Indicates whether `deviceID` is currently pinned in the menu bar status item.
    public func isPinned(_ deviceID: String) -> Bool {
        pinnedDeviceIDs.contains(deviceID)
    }

    /// Pins or unpins `deviceID` in the unified macOS menu bar status item (FIFO capped at 2 devices).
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

    /// Unpins all devices currently shown in the menu bar status item.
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
        persist(reloadWidgets: false)
    }

    /// Removes a previously saved unknown-HID battery byte rule by identifier.
    public func removeBoundHIDRule(id: String) {
        boundHIDRules.removeAll { $0.id == id }
        persist(reloadWidgets: false)
    }

    private func persist(reloadWidgets: Bool = true) {
        guard shouldPersist else { return }
        DevicePresentationStore.save(snapshotValue, reloadWidgets: reloadWidgets)
    }
}
