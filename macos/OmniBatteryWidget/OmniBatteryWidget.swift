import AppIntents
import AppKit
import SwiftUI
import WidgetKit

// MARK: - AppIntents Widget Configuration

/// Configurable sorting and hardware-category focus mode exposed in macOS desktop widget
/// right-click **Edit Widget** (`AppIntentConfiguration`).
///
/// Conforms to `Sendable` so it can be safely evaluated inside non-isolated `WidgetKit`
/// timeline providers under Swift 6 strict concurrency.
enum WidgetDeviceFocusMode: String, AppEnum, CaseIterable, Sendable {
    /// Prioritizes menu bar pinned peripherals first, then sorts lowest-battery active devices first.
    case lowestBatteryFirst
    /// Prioritizes peripherals pinned beside the macOS menu bar icon, followed by lowest battery.
    case pinnedFirst
    /// Shows only 2.4GHz USB receiver peripherals (`TransportKind.usb24g`).
    case wireless24GOnly
    /// Shows only desktop input peripherals (mouse, keyboard, trackpad, controller).
    case peripheralsOnly
    /// Shows only audio devices (AirPods earbuds and wireless headsets).
    case audioOnly
    /// Shows only Apple ecosystem devices (Mac, iPhone, iPad, Apple Watch).
    case appleEcosystemOnly

    /// Bilingual-friendly AppIntents type title displayed in the Widget editor.
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "排序与关注类别 / Focus Mode")

    /// Bilingual-friendly AppIntents display representations for each focus mode option.
    static let caseDisplayRepresentations: [WidgetDeviceFocusMode: DisplayRepresentation] = [
        .lowestBatteryFirst: DisplayRepresentation(
            title: "最低电量优先 / Lowest Battery First",
            subtitle: "优先展示置顶与低电量设备 · Prioritize pinned & low-battery devices"
        ),
        .pinnedFirst: DisplayRepresentation(
            title: "置顶外设优先 / Pinned First",
            subtitle: "优先展示菜单栏已固定外设 · Prioritize menu bar pinned devices"
        ),
        .wireless24GOnly: DisplayRepresentation(
            title: "仅看 2.4G 外设 / 2.4G Wireless Only",
            subtitle: "聚焦 2.4GHz 鼠标、键盘与接收器 · Focus on 2.4GHz receivers"
        ),
        .peripheralsOnly: DisplayRepresentation(
            title: "仅看键鼠外设 / Peripherals Only",
            subtitle: "聚焦鼠标、键盘、触控板与手柄 · Focus on desktop input devices"
        ),
        .audioOnly: DisplayRepresentation(
            title: "仅看音频与耳机 / Audio Only",
            subtitle: "聚焦 AirPods 与无线头戴耳机 · Focus on earbuds & headsets"
        ),
        .appleEcosystemOnly: DisplayRepresentation(
            title: "仅看 Apple 生态 / Apple Devices Only",
            subtitle: "聚焦 Mac、iPhone、iPad 与 Watch · Focus on Apple ecosystem"
        ),
    ]

    /// Compact pill badge label shown in Medium/Large widget headers when a filtered mode is active.
    ///
    /// - Parameter language: Active resolved display language from the shared App Group preference.
    /// - Returns: Localized compact filter badge, or `nil` for the default automatic sort mode.
    func badgeTitle(for language: ResolvedLanguage) -> String? {
        switch self {
        case .lowestBatteryFirst:
            return nil
        case .pinnedFirst:
            return OmniL10n.text(zh: "置顶优先", en: "Pinned", language: language)
        case .wireless24GOnly:
            return OmniL10n.text(zh: "2.4G 外设", en: "2.4G", language: language)
        case .peripheralsOnly:
            return OmniL10n.text(zh: "键鼠外设", en: "Peripherals", language: language)
        case .audioOnly:
            return OmniL10n.text(zh: "音频耳机", en: "Audio", language: language)
        case .appleEcosystemOnly:
            return OmniL10n.text(zh: "Apple 生态", en: "Apple", language: language)
        }
    }

    /// Tests whether `device` satisfies this focus mode's category or transport filter.
    ///
    /// - Parameter device: Normalized device snapshot to evaluate.
    /// - Returns: `true` if `device` passes the mode filter.
    func matches(_ device: UnifiedDeviceSnapshot) -> Bool {
        switch self {
        case .lowestBatteryFirst, .pinnedFirst:
            return true
        case .wireless24GOnly:
            return device.transport == .usb24g
        case .peripheralsOnly:
            switch device.category {
            case .mouse, .keyboard, .trackpad, .controller:
                return true
            default:
                return false
            }
        case .audioOnly:
            return device.category == .earbuds || device.category == .headset
        case .appleEcosystemOnly:
            switch device.category {
            case .mac, .phone, .tablet, .watch:
                return true
            default:
                return false
            }
        }
    }
}

/// Selectable tracked-device entity surfaced in the macOS **Edit Widget** picker so users can
/// optionally hand-pick specific peripherals to display.
///
/// Pure immutable value conforming to `Sendable`.
struct WidgetDeviceEntity: AppEntity, Sendable, Equatable {
    /// Stable `UnifiedDeviceSnapshot.id` backing this entity.
    let id: String
    /// Resolved localized display name (honoring user custom aliases).
    let displayName: String
    /// Compact transport subtitle shown in the widget editor picker.
    let transportTitle: String
    /// SF Symbol name representing the device category.
    let symbolName: String

    /// Bilingual-friendly AppIntents type title.
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "设备 / Device")

    /// Query loading selectable devices from the shared App Group snapshot.
    static let defaultQuery = WidgetDeviceEntityQuery()

    /// Rich AppIntents display representation with SF Symbol and transport subtitle.
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(displayName)",
            subtitle: "\(transportTitle)",
            image: .init(systemName: symbolName)
        )
    }
}

/// Stateless `EntityQuery` enumerating tracked devices from `AppGroupStore` (or the Apple HIG
/// showcase dataset before first live sync) for the **Edit Widget** device picker.
///
/// Safe to invoke from any concurrency domain (`Sendable`).
struct WidgetDeviceEntityQuery: EntityQuery, Sendable {
    /// Resolves entities matching the requested device identifiers.
    ///
    /// - Parameter identifiers: Stable `UnifiedDeviceSnapshot.id` values requested by AppIntents.
    /// - Returns: Ordered array of matching `WidgetDeviceEntity` items.
    func entities(for identifiers: [String]) async throws -> [WidgetDeviceEntity] {
        let all = loadAvailableEntities()
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        return identifiers.compactMap { byID[$0] }
    }

    /// Returns all currently known devices (pinned first, alias-resolved) for the macOS widget
    /// configuration popover.
    func suggestedEntities() async throws -> [WidgetDeviceEntity] {
        loadAvailableEntities()
    }

    private func loadAvailableEntities() -> [WidgetDeviceEntity] {
        let lang = OmniL10nStore.currentResolvedLanguage()
        let prefs = DevicePresentationStore.load()
        let rawDevices = AppGroupStore.readSnapshot()?.devices ?? AppleDesignTokens.showcaseDevices(language: lang)
        let sorted = rawDevices.sorted { lhs, rhs in
            let lhsPin = prefs.pinnedDeviceIDs.firstIndex(of: lhs.id)
            let rhsPin = prefs.pinnedDeviceIDs.firstIndex(of: rhs.id)
            switch (lhsPin, rhsPin) {
            case let (l?, r?):
                return l < r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return false
            }
        }
        return sorted.map { device in
            let resolved = prefs.applyingDisplayMetadata(to: device)
            return WidgetDeviceEntity(
                id: resolved.id,
                displayName: resolved.displayName,
                transportTitle: AppleDesignTokens.transportBadgeTitle(for: resolved.transport, language: lang),
                symbolName: AppleDesignTokens.symbolName(for: resolved.category)
            )
        }
    }
}

/// First-party `WidgetConfigurationIntent` powering macOS right-click **Edit Widget** filtering
/// by automatic pinned/lowest-battery sort, hardware focus category, or hand-picked devices.
struct OmniBatteryWidgetConfigurationIntent: WidgetConfigurationIntent {
    /// Bilingual-friendly configuration sheet title.
    static let title: LocalizedStringResource = "配置全设备电量 / Configure Batteries"

    /// Bilingual-friendly configuration sheet description.
    static let description = IntentDescription(
        "选择按置顶与最低电量排序、关注设备类别或手动勾选外设。 Prioritize pinned & low-battery devices, focus on a category, or pick specific devices."
    )

    /// Primary sorting and category focus mode.
    @Parameter(title: "排序与关注类别 / Focus Mode", default: .lowestBatteryFirst)
    var focusMode: WidgetDeviceFocusMode

    /// Optional hand-picked devices overriding automatic category selection.
    @Parameter(title: "手动勾选设备 / Selected Devices")
    var selectedDevices: [WidgetDeviceEntity]?

    /// When enabled, excludes offline peripherals from widget slots.
    @Parameter(title: "隐藏离线设备 / Hide Offline Devices", default: false)
    var hideOfflineDevices: Bool

    /// Creates a default widget configuration intent (`lowestBatteryFirst`, showing all devices).
    init() {
        self.focusMode = .lowestBatteryFirst
        self.selectedDevices = nil
        self.hideOfflineDevices = false
    }

    /// Creates a widget configuration intent with explicit parameters (useful for Xcode previews).
    ///
    /// - Parameters:
    ///   - focusMode: Category or sorting mode.
    ///   - selectedDevices: Optional explicit list of hand-picked devices.
    ///   - hideOfflineDevices: When `true`, filters out `.offline` devices.
    init(
        focusMode: WidgetDeviceFocusMode,
        selectedDevices: [WidgetDeviceEntity]? = nil,
        hideOfflineDevices: Bool = false
    ) {
        self.focusMode = focusMode
        self.selectedDevices = selectedDevices
        self.hideOfflineDevices = hideOfflineDevices
    }
}

// MARK: - Timeline Entry & AppIntentTimelineProvider

/// Timeline entry delivering a filtered, alias-resolved, pinned-prioritized `UnifiedSnapshot`
/// and active `OmniBatteryWidgetConfigurationIntent` to macOS Sonoma / Sequoia desktop widgets.
struct OmniBatteryTimelineEntry: TimelineEntry {
    /// Scheduled timeline presentation date used as the reference clock for relative age labels.
    let date: Date
    /// Snapshot containing filtered and ordered devices ready for rendering.
    let snapshot: UnifiedSnapshot
    /// Active user configuration chosen via **Edit Widget**.
    let configuration: OmniBatteryWidgetConfigurationIntent
    /// Optional concise badge describing the active filter mode or manual device pick.
    let activeFilterBadge: String?
    /// Resolved display language synchronized from shared App Group `UserDefaults`.
    let language: ResolvedLanguage
    /// Set of device identifiers currently pinned beside the macOS menu bar icon.
    let pinnedDeviceIDs: Set<String>

    /// Creates a desktop widget timeline entry.
    ///
    /// - Parameters:
    ///   - date: Scheduled presentation timestamp.
    ///   - snapshot: Alias-resolved, filtered, and ordered device snapshot.
    ///   - configuration: Active `WidgetConfigurationIntent`.
    ///   - activeFilterBadge: Optional localized header filter pill label.
    ///   - language: Active resolved display language.
    ///   - pinnedDeviceIDs: Set of pinned device identifiers for subtle pin badges.
    init(
        date: Date,
        snapshot: UnifiedSnapshot,
        configuration: OmniBatteryWidgetConfigurationIntent,
        activeFilterBadge: String?,
        language: ResolvedLanguage,
        pinnedDeviceIDs: Set<String> = []
    ) {
        self.date = date
        self.snapshot = snapshot
        self.configuration = configuration
        self.activeFilterBadge = activeFilterBadge
        self.language = language
        self.pinnedDeviceIDs = pinnedDeviceIDs
    }
}

/// Sandboxed `AppIntentTimelineProvider` reading atomic JSON snapshots written by `OmniBattery.app`
/// inside the `group.com.jingyao.omnibattery` App Group container and applying shared
/// `DevicePresentationStore` aliases, hidden filters, pinned-first sorting, and
/// `OmniBatteryWidgetConfigurationIntent` category rules.
///
/// Stateless value type safe for non-isolated `WidgetKit` execution (`Sendable`).
struct OmniBatteryTimelineProvider: AppIntentTimelineProvider, Sendable {
    /// Returns a placeholder entry using the Apple HIG showcase dataset.
    func placeholder(in context: Context) -> OmniBatteryTimelineEntry {
        let intent = OmniBatteryWidgetConfigurationIntent()
        let lang = OmniL10nStore.currentResolvedLanguage()
        return makeEntry(from: previewSnapshot(language: lang), configuration: intent, language: lang)
    }

    /// Returns an immediate snapshot entry for widget gallery previews and live refreshes.
    func snapshot(
        for configuration: OmniBatteryWidgetConfigurationIntent,
        in context: Context
    ) async -> OmniBatteryTimelineEntry {
        let lang = OmniL10nStore.currentResolvedLanguage()
        let raw = AppGroupStore.readSnapshot() ?? (context.isPreview ? previewSnapshot(language: lang) : .empty())
        return makeEntry(from: raw, configuration: configuration, language: lang)
    }

    /// Builds a 15-minute throttled timeline aligned with `AppGroupStore.widgetReloadMinIntervalSec`.
    func timeline(
        for configuration: OmniBatteryWidgetConfigurationIntent,
        in context: Context
    ) async -> Timeline<OmniBatteryTimelineEntry> {
        let lang = OmniL10nStore.currentResolvedLanguage()
        let raw = AppGroupStore.readSnapshot() ?? .empty()
        let entry = makeEntry(from: raw, configuration: configuration, language: lang)
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: .now)
            ?? .now.addingTimeInterval(900)
        return Timeline(entries: [entry], policy: .after(nextRefresh))
    }

    private func makeEntry(
        from rawSnapshot: UnifiedSnapshot,
        configuration: OmniBatteryWidgetConfigurationIntent,
        language lang: ResolvedLanguage
    ) -> OmniBatteryTimelineEntry {
        let prefs = DevicePresentationStore.load()
        let resolvedDevices = rawSnapshot.devices.map { prefs.applyingDisplayMetadata(to: $0) }
        let pinnedSet = Set(prefs.pinnedDeviceIDs)

        var seenManualIDs: Set<String> = []
        let manualIDs = (configuration.selectedDevices ?? [])
            .map(\.id)
            .filter { seenManualIDs.insert($0).inserted }
        let filtered: [UnifiedDeviceSnapshot]
        let badge: String?

        if !manualIDs.isEmpty {
            let byID = Dictionary(
                resolvedDevices.map { ($0.id, $0) },
                uniquingKeysWith: { _, latest in latest }
            )
            filtered = manualIDs.compactMap { id in
                guard let dev = byID[id] else { return nil }
                if configuration.hideOfflineDevices && dev.presence == .offline {
                    return nil
                }
                return dev
            }
            badge = OmniL10n.text(
                zh: "自选 \(filtered.count)",
                en: "Selected \(filtered.count)",
                language: lang
            )
        } else {
            let candidateDevices = resolvedDevices.filter { dev in
                guard !prefs.isHidden(dev.id) else { return false }
                if configuration.hideOfflineDevices && dev.presence == .offline {
                    return false
                }
                return configuration.focusMode.matches(dev)
            }
            filtered = sortDevices(
                candidateDevices,
                pinnedOrder: prefs.pinnedDeviceIDs
            )
            badge = configuration.focusMode.badgeTitle(for: lang)
        }

        let transformed = UnifiedSnapshot(
            schemaVersion: rawSnapshot.schemaVersion,
            generatedAtUnix: rawSnapshot.generatedAtUnix,
            hostName: rawSnapshot.hostName,
            devices: filtered
        )

        return OmniBatteryTimelineEntry(
            date: .now,
            snapshot: transformed,
            configuration: configuration,
            activeFilterBadge: badge,
            language: lang,
            pinnedDeviceIDs: pinnedSet
        )
    }

    private func sortDevices(
        _ devices: [UnifiedDeviceSnapshot],
        pinnedOrder: [String]
    ) -> [UnifiedDeviceSnapshot] {
        devices.sorted { lhs, rhs in
            let lhsPin = pinnedOrder.firstIndex(of: lhs.id)
            let rhsPin = pinnedOrder.firstIndex(of: rhs.id)
            switch (lhsPin, rhsPin) {
            case let (l?, r?):
                return l < r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                break
            }

            let lhsRank = availabilitySortRank(for: lhs)
            let rhsRank = availabilitySortRank(for: rhs)
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            if lhs.capacityPct != rhs.capacityPct {
                return lhs.capacityPct < rhs.capacityPct
            }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }
    }

    private func availabilitySortRank(for device: UnifiedDeviceSnapshot) -> Int {
        if device.presence == .offline {
            return 5
        }
        if device.isStale {
            return 4
        }
        if !device.hasKnownReading {
            return 3
        }
        if device.presence == .asleep {
            return 2
        }
        if device.chargingState == .charging || device.chargingState == .full {
            return 1
        }
        return 0
    }

    private func previewSnapshot(language lang: ResolvedLanguage) -> UnifiedSnapshot {
        UnifiedSnapshot(
            schemaVersion: UnifiedSnapshot.currentSchemaVersion,
            generatedAtUnix: UInt64(Date().timeIntervalSince1970),
            hostName: "Mac mini M4",
            devices: AppleDesignTokens.showcaseDevices(language: lang)
        )
    }
}

// MARK: - Honest State Presentation Helpers

/// Pure presentation metadata computed for a single compact widget row subtitle.
///
/// Immutable value type conforming to `Sendable`.
struct WidgetRowSubtitle: Equatable, Sendable {
    /// Localized compact subtitle text (AirPods `L / R / Case` breakdown or transport + status/age).
    let text: String
    /// `true` when the device is actively charging on a fresh online reading.
    let isChargingHighlight: Bool
}

/// Pure, `Sendable` honesty and formatting helpers shared across Small, Medium, and Large
/// `OmniBatteryWidget` layouts to guarantee parity with `AppleGlassDeviceCard`.
enum WidgetHonestyFormatter: Sendable {
    /// Returns `true` when a device's numeric reading should be dimmed to `.secondary` because it is
    /// an unknown cold-start placeholder, asleep cache, stale cache, or offline device.
    ///
    /// - Parameter device: Normalized device snapshot.
    /// - Returns: `true` if the percentage readout MUST be rendered in secondary gray.
    static func isDimmedReadout(for device: UnifiedDeviceSnapshot) -> Bool {
        !device.hasKnownReading
            || device.presence == .offline
            || device.isStale
            || device.presence == .asleep
    }

    /// Formats the numeric battery readout, rendering a neutral `"—"` for `!hasKnownReading`
    /// cold-start placeholders so `0%` is never misrepresented as a depleted battery.
    ///
    /// - Parameter device: Normalized device snapshot.
    /// - Returns: Tabular percentage string (e.g. `"85%"`) or `"—"`.
    static func percentageText(for device: UnifiedDeviceSnapshot) -> String {
        device.hasKnownReading ? "\(device.capacityPct)%" : "—"
    }

    /// Resolves the dynamic semantic foreground color for a device's percentage readout.
    ///
    /// Cold-start placeholders (`!hasKnownReading`), asleep, stale, and offline readings always
    /// return `.secondary` and never trigger low-battery red/orange alert tinting.
    ///
    /// - Parameter device: Normalized device snapshot.
    /// - Returns: Dynamic SwiftUI `Color` calibrated for Light, Dark, and High Contrast modes.
    static func percentageColor(for device: UnifiedDeviceSnapshot) -> Color {
        if isDimmedReadout(for: device) {
            return .secondary
        }
        if device.chargingState != .charging && device.capacityPct <= 20 {
            return AppleDesignTokens.batteryTint(
                percentage: device.capacityPct,
                chargingState: device.chargingState,
                presence: device.presence,
                isStale: device.isStale,
                hasKnownReading: device.hasKnownReading
            )
        }
        return .primary
    }

    /// Builds a compact single-line contextual subtitle for Medium and Large widget rows:
    /// - Cold-start placeholder (`!hasKnownReading`): transport + receiver-asleep status text.
    /// - Split earbuds (`parts != nil`): `L / R / Case` breakdown (with transport or relative age).
    /// - Offline / Stale / Asleep: transport + concise state label + `AppleDesignTokens.relativeUpdatedText`.
    /// - Online charging / full / active: transport + concise status or `AppleDesignTokens.relativeUpdatedText`.
    ///
    /// - Parameters:
    ///   - device: Normalized device snapshot.
    ///   - referenceDate: Timeline entry date used for deterministic relative age formatting.
    ///   - language: Active resolved display language.
    /// - Returns: Structured `WidgetRowSubtitle` ready for single-line rendering.
    static func compactSubtitle(
        for device: UnifiedDeviceSnapshot,
        referenceDate: Date,
        language: ResolvedLanguage
    ) -> WidgetRowSubtitle {
        let bus = AppleDesignTokens.transportBadgeTitle(for: device.transport, language: language)
        let age: String? = device.lastUpdatedUnix > 0
            ? AppleDesignTokens.relativeUpdatedText(
                for: device.lastUpdatedUnix,
                now: referenceDate,
                language: language
            )
            : nil

        if !device.hasKnownReading {
            return WidgetRowSubtitle(
                text: "\(bus) · \(AppleDesignTokens.asleepPlaceholderStatusText(for: language))",
                isChargingHighlight: false
            )
        }

        if let parts = device.parts {
            var partSegments: [String] = []
            if let left = parts.left {
                partSegments.append("L \(left)%")
            }
            if let right = parts.right {
                partSegments.append("R \(right)%")
            }
            if let casePct = parts.case {
                partSegments.append(
                    OmniL10n.text(zh: "盒 \(casePct)%", en: "Case \(casePct)%", language: language)
                )
            }
            if !partSegments.isEmpty {
                var segments: [String] = []
                if device.presence == .offline || device.isStale || device.presence == .asleep {
                    segments.append(contentsOf: partSegments)
                    if let age {
                        segments.append(age)
                    } else {
                        let fallbackStatus: String
                        if device.presence == .offline {
                            fallbackStatus = OmniL10n.text(zh: "离线缓存", en: "Offline", language: language)
                        } else if device.isStale {
                            fallbackStatus = OmniL10n.text(zh: "数据过期", en: "Stale", language: language)
                        } else {
                            fallbackStatus = OmniL10n.text(zh: "浅休眠", en: "Asleep", language: language)
                        }
                        segments.append(fallbackStatus)
                    }
                } else {
                    segments.append(bus)
                    segments.append(contentsOf: partSegments)
                }
                return WidgetRowSubtitle(
                    text: segments.joined(separator: " · "),
                    isChargingHighlight: false
                )
            }
        }

        if device.presence == .offline {
            let status = OmniL10n.text(zh: "离线缓存", en: "Offline", language: language)
            let segments = [bus, status, age].compactMap { $0 }
            return WidgetRowSubtitle(text: segments.joined(separator: " · "), isChargingHighlight: false)
        }

        if device.isStale {
            let status = OmniL10n.text(zh: "数据过期", en: "Stale", language: language)
            let segments = [bus, status, age].compactMap { $0 }
            return WidgetRowSubtitle(text: segments.joined(separator: " · "), isChargingHighlight: false)
        }

        if device.presence == .asleep {
            let status = OmniL10n.text(zh: "浅休眠", en: "Asleep", language: language)
            let segments = [bus, status, age].compactMap { $0 }
            return WidgetRowSubtitle(text: segments.joined(separator: " · "), isChargingHighlight: false)
        }

        if device.chargingState == .charging {
            let status = OmniL10n.text(zh: "充电中", en: "Charging", language: language)
            let segments = [bus, status, age].compactMap { $0 }
            return WidgetRowSubtitle(text: segments.joined(separator: " · "), isChargingHighlight: true)
        }

        if device.chargingState == .full {
            let status = OmniL10n.text(zh: "已充满", en: "Charged", language: language)
            let segments = [bus, status, age].compactMap { $0 }
            return WidgetRowSubtitle(text: segments.joined(separator: " · "), isChargingHighlight: false)
        }

        let tail = age ?? OmniL10n.text(zh: "在线", en: "Active", language: language)
        return WidgetRowSubtitle(text: "\(bus) · \(tail)", isChargingHighlight: false)
    }
}

// MARK: - Adaptive Apple HIG Widget Views

/// Adaptive Apple HIG desktop widget view aligned with the Control Center main popover's honest
/// status hierarchy and macOS accessibility settings (`Reduce Transparency` + `Increase Contrast`):
/// - `systemSmall`: 2×2 Apple Batteries ring grid with compact tabular percentages (`"—"` for
///   cold-start placeholders, dimmed `.secondary` for asleep/stale/offline readings).
/// - `systemMedium`: Compact 3-row Control Center table with single ring gauge, pin indicator,
///   AirPods `L / R / Case` or bus + relative-age subtitle, and honest percentage readout.
/// - `systemLarge`: Full 7-row Control Center Bento table eliminating redundant dual progress bars.
///
/// Runs on `@MainActor` as a SwiftUI `View`.
@MainActor
struct OmniBatteryWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// Timeline entry rendered by this widget view.
    var entry: OmniBatteryTimelineEntry

    private var isHighContrast: Bool {
        colorSchemeContrast == .increased
    }

    /// Adaptive widget hierarchy wrapped in an accessibility-calibrated container background.
    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                smallFourRingGrid
            case .systemMedium:
                mediumCompactTable
            default:
                largeCompactTable
            }
        }
        .containerBackground(for: .widget) {
            widgetContainerBackground
        }
    }

    // MARK: - Accessibility-Calibrated Container & Row Surfaces

    @ViewBuilder
    private var widgetContainerBackground: some View {
        if reduceTransparency {
            Color(nsColor: .windowBackgroundColor)
                .overlay {
                    if isHighContrast {
                        ContainerRelativeShape()
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1.0)
                    }
                }
        } else {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay {
                    if isHighContrast {
                        ContainerRelativeShape()
                            .strokeBorder(
                                Color.primary.opacity(colorScheme == .dark ? 0.38 : 0.28),
                                lineWidth: 1.0
                            )
                    }
                }
        }
    }

    private func rowSurfaceBackground(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return Group {
            if reduceTransparency {
                shape.fill(Color(nsColor: .controlBackgroundColor))
            } else {
                shape.fill(
                    AppleDesignTokens.glassOverlayTint(
                        for: colorScheme,
                        isHighlighted: false,
                        isRecessed: false
                    )
                )
            }
        }
    }

    private func rowSurfaceStroke(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return Group {
            if isHighContrast {
                shape.strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.42 : 0.30),
                    lineWidth: 1.0
                )
            } else if reduceTransparency {
                shape.strokeBorder(
                    Color(nsColor: .separatorColor).opacity(0.72),
                    lineWidth: AppleDesignTokens.hairlineWidth
                )
            } else {
                shape.strokeBorder(
                    AppleDesignTokens.glassBorderGradient(
                        for: colorScheme,
                        isHighlighted: false,
                        isHighContrast: false
                    ),
                    lineWidth: AppleDesignTokens.hairlineWidth
                )
            }
        }
    }

    // MARK: - Small (2×2 Apple Batteries Ring + Honest Readout Grid)

    private var smallFourRingGrid: some View {
        let slots = paddedDevices(count: 4)
        return VStack(spacing: 6) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(0..<2, id: \.self) { col in
                        let idx = row * 2 + col
                        smallRingSlot(slots[idx])
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func smallRingSlot(_ device: UnifiedDeviceSnapshot?) -> some View {
        VStack(spacing: 3) {
            if let dev = device {
                AppleBatteryRingGauge(
                    device: dev,
                    diameter: 42,
                    lineWidth: 4.0,
                    displayNameOverride: dev.displayName,
                    language: entry.language
                )

                HStack(spacing: 2) {
                    if entry.pinnedDeviceIDs.contains(dev.id) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 7, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    }
                    Text(WidgetHonestyFormatter.percentageText(for: dev))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(WidgetHonestyFormatter.percentageColor(for: dev))
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
            } else {
                emptyRingPlaceholder(diameter: 42, lineWidth: 4.0)

                Text("—")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(isHighContrast ? .secondary : .tertiary)
                    .lineLimit(1)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Medium (Compact 3-Row Control Center Table)

    private var mediumCompactTable: some View {
        let visible = Array(entry.snapshot.devices.prefix(3))
        let overflowCount = max(0, entry.snapshot.devices.count - visible.count)

        return VStack(alignment: .leading, spacing: 3.5) {
            widgetHeaderBar(overflowCount: overflowCount, compactTitle: true)

            if visible.isEmpty {
                emptyWidgetStateView(compact: true)
            } else {
                VStack(spacing: 3) {
                    ForEach(visible) { dev in
                        compactDeviceRow(
                            dev,
                            ringDiameter: 26,
                            ringLineWidth: 2.8,
                            titleFontSize: 11,
                            subtitleFontSize: 9,
                            textSpacing: 0.5,
                            percentageFontSize: 12,
                            verticalPadding: 2.5
                        )
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 1)
    }

    // MARK: - Large (Compact 7-Row Control Center Bento Table)

    private var largeCompactTable: some View {
        let visible = Array(entry.snapshot.devices.prefix(7))
        let overflowCount = max(0, entry.snapshot.devices.count - visible.count)

        return VStack(alignment: .leading, spacing: 5) {
            widgetHeaderBar(overflowCount: overflowCount, compactTitle: false)

            if visible.isEmpty {
                emptyWidgetStateView(compact: false)
            } else {
                VStack(spacing: 3.5) {
                    ForEach(visible) { dev in
                        compactDeviceRow(
                            dev,
                            ringDiameter: 28,
                            ringLineWidth: 3.0,
                            titleFontSize: 11.5,
                            subtitleFontSize: 9.5,
                            textSpacing: 1.0,
                            percentageFontSize: 12.5,
                            verticalPadding: 3.0
                        )
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 1)
    }

    // MARK: - Shared Header, Compact Row & Empty State Primitives

    private func widgetHeaderBar(overflowCount: Int, compactTitle: Bool) -> some View {
        HStack(spacing: 5) {
            Label(
                OmniL10n.text(zh: "全生态电量", en: "Batteries", language: entry.language),
                systemImage: "battery.100percent"
            )
            .font(.system(size: compactTitle ? 11 : 12, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(isHighContrast ? .primary : .secondary)
            .lineLimit(1)

            if let badge = entry.activeFilterBadge {
                AppleMicroPill(
                    badge,
                    systemImage: "line.3.horizontal.decrease.circle",
                    tint: Color.accentColor,
                    isTintedBackground: true
                )
            }

            if overflowCount > 0 {
                AppleMicroPill(
                    "+\(overflowCount)",
                    tint: isHighContrast ? .primary : .secondary
                )
            }

            Spacer(minLength: 4)

            Text(entry.snapshot.hostName)
                .font(.system(size: compactTitle ? 9.5 : 10))
                .foregroundStyle(isHighContrast ? .secondary : .tertiary)
                .lineLimit(1)
        }
    }

    private func compactDeviceRow(
        _ dev: UnifiedDeviceSnapshot,
        ringDiameter: CGFloat,
        ringLineWidth: CGFloat,
        titleFontSize: CGFloat,
        subtitleFontSize: CGFloat,
        textSpacing: CGFloat,
        percentageFontSize: CGFloat,
        verticalPadding: CGFloat
    ) -> some View {
        let subtitle = WidgetHonestyFormatter.compactSubtitle(
            for: dev,
            referenceDate: entry.date,
            language: entry.language
        )
        let isPinned = entry.pinnedDeviceIDs.contains(dev.id)
        let cornerRadius: CGFloat = 9

        return HStack(spacing: 8.5) {
            AppleBatteryRingGauge(
                device: dev,
                diameter: ringDiameter,
                lineWidth: ringLineWidth,
                displayNameOverride: dev.displayName,
                language: entry.language
            )

            VStack(alignment: .leading, spacing: textSpacing) {
                HStack(alignment: .center, spacing: 4) {
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    }

                    Text(dev.displayName)
                        .font(.system(size: titleFontSize, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Text(subtitle.text)
                    .font(.system(size: subtitleFontSize, weight: .regular, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(
                        subtitle.isChargingHighlight
                            ? Color(nsColor: .systemGreen)
                            : .secondary
                    )
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .layoutPriority(1)

            Spacer(minLength: 4)

            Text(WidgetHonestyFormatter.percentageText(for: dev))
                .font(.system(size: percentageFontSize, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(WidgetHonestyFormatter.percentageColor(for: dev))
                .lineLimit(1)
                .layoutPriority(2)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, verticalPadding)
        .background {
            rowSurfaceBackground(cornerRadius: cornerRadius)
        }
        .overlay {
            rowSurfaceStroke(cornerRadius: cornerRadius)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dev.displayName)
        .accessibilityValue(rowAccessibilityValue(for: dev, subtitle: subtitle.text))
    }

    private func emptyWidgetStateView(compact: Bool) -> some View {
        VStack(spacing: compact ? 5 : 8) {
            Spacer(minLength: 4)
            Image(systemName: "battery.100percent.bolt")
                .font(.system(size: compact ? 18 : 24, weight: .light))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
            Text(emptyStateMessage)
                .font(.system(size: compact ? 10.5 : 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(compact ? 2 : 3)
                .padding(.horizontal, compact ? 8 : 12)
            Spacer(minLength: 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Helpers

    private var emptyStateMessage: String {
        if let badge = entry.activeFilterBadge {
            return OmniL10n.text(
                zh: "「\(badge)」筛选条件下暂无设备，可右键小组件调整筛选模式。",
                en: "No devices match “\(badge)”. Right-click the widget to change the filter.",
                language: entry.language
            )
        }
        return OmniL10n.text(
            zh: "启动 OmniBattery 菜单栏主程序以同步 2.4G 与 Apple 设备电量",
            en: "Open OmniBattery in the menu bar to sync 2.4G and Apple device batteries.",
            language: entry.language
        )
    }

    private func rowAccessibilityValue(
        for device: UnifiedDeviceSnapshot,
        subtitle: String
    ) -> String {
        if device.hasKnownReading {
            return OmniL10n.text(
                zh: "\(device.capacityPct)%，\(subtitle)",
                en: "\(device.capacityPct)%, \(subtitle)",
                language: entry.language
            )
        }
        return subtitle
    }

    private func paddedDevices(count: Int) -> [UnifiedDeviceSnapshot?] {
        var list: [UnifiedDeviceSnapshot?] = Array(entry.snapshot.devices.prefix(count)).map { Optional($0) }
        while list.count < count {
            list.append(nil)
        }
        return list
    }

    private func emptyRingPlaceholder(diameter: CGFloat, lineWidth: CGFloat) -> some View {
        Circle()
            .stroke(
                Color.primary.opacity(
                    AppleDesignTokens.ringTrackOpacity(
                        for: colorScheme,
                        isHighContrast: isHighContrast
                    )
                ),
                lineWidth: lineWidth
            )
            .frame(width: diameter, height: diameter)
    }
}

// MARK: - Widget Entry Point

/// Sandboxed macOS desktop widget bundle exposing Small, Medium, and Large Apple HIG battery views
/// backed by first-party `AppIntentConfiguration`.
@main
struct OmniBatteryWidget: Widget {
    /// Unique `WidgetKit` kind identifier registered with `chronod`.
    let kind: String = "OmniBatteryWidget"

    /// Widget configuration binding `OmniBatteryWidgetConfigurationIntent` and
    /// `OmniBatteryTimelineProvider` across Small, Medium, and Large families.
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: OmniBatteryWidgetConfigurationIntent.self,
            provider: OmniBatteryTimelineProvider()
        ) { entry in
            OmniBatteryWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("OmniBattery 电量 / Batteries")
        .description("原生控制中心风格全设备电量圆环与紧凑列表，支持诚实休眠/过期降噪、置顶排序与无障碍高对比适配。 Apple-style battery rings & compact rows with honest cached states and high-contrast support.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - Xcode Canvas Previews

#Preview("Small — 2×2 Honest Rings", as: .systemSmall) {
    OmniBatteryWidget()
} timeline: {
    let nowUnix = UInt64(Date().timeIntervalSince1970)
    let coldStartReceiver = UnifiedDeviceSnapshot(
        id: "hid:1a2c:7fff:cold-start",
        displayName: "2.4G 无线鼠标",
        category: .mouse,
        transport: .usb24g,
        sourceDriver: "hub_core::compx",
        capacityPct: 0,
        voltageMv: nil,
        parts: nil,
        chargingState: .unknown,
        chargingConfirmedAtUnix: nil,
        presence: .asleep,
        lastUpdatedUnix: nowUnix,
        isStale: false,
        hasKnownReading: false
    )
    let sampleDevices = Array(AppleDesignTokens.showcaseDevices(nowUnix: nowUnix, language: .zhHans).prefix(3)) + [coldStartReceiver]
    OmniBatteryTimelineEntry(
        date: .now,
        snapshot: UnifiedSnapshot(
            schemaVersion: UnifiedSnapshot.currentSchemaVersion,
            generatedAtUnix: nowUnix,
            hostName: "Mac mini M4",
            devices: sampleDevices
        ),
        configuration: OmniBatteryWidgetConfigurationIntent(),
        activeFilterBadge: nil,
        language: .zhHans,
        pinnedDeviceIDs: ["hid:3554:f503:vgn-dragonfly"]
    )
}

#Preview("Medium — 3-Row Compact Table (EN)", as: .systemMedium) {
    OmniBatteryWidget()
} timeline: {
    let nowUnix = UInt64(Date().timeIntervalSince1970)
    OmniBatteryTimelineEntry(
        date: .now,
        snapshot: UnifiedSnapshot(
            schemaVersion: UnifiedSnapshot.currentSchemaVersion,
            generatedAtUnix: nowUnix,
            hostName: "Mac mini M4",
            devices: AppleDesignTokens.showcaseDevices(nowUnix: nowUnix, language: .en)
        ),
        configuration: OmniBatteryWidgetConfigurationIntent(),
        activeFilterBadge: nil,
        language: .en,
        pinnedDeviceIDs: ["hid:3554:f503:vgn-dragonfly"]
    )
}

#Preview("Large — 7-Row Control Center Bento", as: .systemLarge) {
    OmniBatteryWidget()
} timeline: {
    let nowUnix = UInt64(Date().timeIntervalSince1970)
    OmniBatteryTimelineEntry(
        date: .now,
        snapshot: UnifiedSnapshot(
            schemaVersion: UnifiedSnapshot.currentSchemaVersion,
            generatedAtUnix: nowUnix,
            hostName: "Mac mini M4",
            devices: AppleDesignTokens.showcaseDevices(nowUnix: nowUnix, language: .zhHans)
        ),
        configuration: OmniBatteryWidgetConfigurationIntent(),
        activeFilterBadge: nil,
        language: .zhHans,
        pinnedDeviceIDs: ["hid:3554:f503:vgn-dragonfly", "bt:airpods-pro-2"]
    )
}
