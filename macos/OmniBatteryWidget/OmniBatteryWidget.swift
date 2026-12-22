import AppIntents
import AppKit
import SwiftUI
import WidgetKit

// MARK: - AppIntents Widget Configuration

/// Configurable desktop widget layout density and visual style exposed in macOS right-click
/// **Edit Widget** (`AppIntentConfiguration`).
///
/// Conforms to `Sendable` for Swift 6 non-isolated `WidgetKit` timeline provider evaluation.
enum WidgetLayoutStyle: String, AppEnum, CaseIterable, Sendable {
    /// Adaptive Liquid Glass Bento layout: 1-device Hero Spotlight on Small, 2×2 4-card Bento grid
    /// on Medium (`>= 3` devices), and full telemetry + sparkline rows on Large.
    case adaptiveBento
    /// Iconic Apple Batteries ring matrices (2×2 on Small with short labels, 1×4 horizontal strip on Medium).
    case classicRings
    /// Emphasizes local 24–72h discharge sparklines and conservative runtime estimates.
    case telemetrySparklines

    /// Bilingual-friendly AppIntents type title displayed in the Widget editor.
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "布局风格 / Layout Style")

    /// Bilingual-friendly AppIntents display representations for each layout option.
    static let caseDisplayRepresentations: [WidgetLayoutStyle: DisplayRepresentation] = [
        .adaptiveBento: DisplayRepresentation(
            title: "自适应 Liquid Glass Bento / Adaptive Bento",
            subtitle: "单设备聚光灯、中号 2×2 四卡网格与大号全量面板 · Hero spotlight & 2×2 Bento grid"
        ),
        .classicRings: DisplayRepresentation(
            title: "经典圆环矩阵 / Classic Rings",
            subtitle: "Apple 标志性 2×2 与 1×4 圆环速览带 · Iconic 2×2 & 1×4 battery rings"
        ),
        .telemetrySparklines: DisplayRepresentation(
            title: "放电趋势与续航 / Trend & Runtime",
            subtitle: "优先内联展示 72h 放电曲线与剩余续航 · Inline 72h sparklines & runtime"
        ),
    ]
}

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
    /// Shows all Apple ecosystem devices (Mac, iPhone, iPad, Watch, AirPods, Beats, Magic, Pencil).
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
            subtitle: "聚焦 Mac、iPhone、iPad、Watch、AirPods 与妙控配件 · Full Apple ecosystem"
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
            return OmniL10n.text(zh: "置顶", en: "Pinned", language: language)
        case .wireless24GOnly:
            return "2.4G"
        case .peripheralsOnly:
            return OmniL10n.text(zh: "键鼠", en: "Input", language: language)
        case .audioOnly:
            return OmniL10n.text(zh: "音频", en: "Audio", language: language)
        case .appleEcosystemOnly:
            return "Apple"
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
            return AppleDesignTokens.isAppleEcosystemDevice(device)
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
    /// SF Symbol name representing the device hardware.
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
                symbolName: AppleDesignTokens.symbolName(for: resolved)
            )
        }
    }
}

/// First-party `WidgetConfigurationIntent` powering macOS right-click **Edit Widget** layout
/// selection, automatic pinned/lowest-battery sort, hardware focus category, or hand-picked devices.
struct OmniBatteryWidgetConfigurationIntent: WidgetConfigurationIntent {
    /// Bilingual-friendly configuration sheet title.
    static let title: LocalizedStringResource = "配置全设备电量 / Configure Batteries"

    /// Bilingual-friendly configuration sheet description.
    static let description = IntentDescription(
        "选择 Liquid Glass 布局风格、按置顶与最低电量排序或手动勾选外设。 Choose Liquid Glass layout style, focus category, or pick specific devices."
    )

    /// Visual layout density style (`adaptiveBento`, `classicRings`, or `telemetrySparklines`).
    @Parameter(title: "布局风格 / Layout Style", default: .adaptiveBento)
    var layoutStyle: WidgetLayoutStyle

    /// Primary sorting and category focus mode.
    @Parameter(title: "排序与关注类别 / Focus Mode", default: .lowestBatteryFirst)
    var focusMode: WidgetDeviceFocusMode

    /// Optional hand-picked devices overriding automatic category selection.
    @Parameter(title: "手动勾选设备 / Selected Devices")
    var selectedDevices: [WidgetDeviceEntity]?

    /// When enabled, excludes offline peripherals from widget slots.
    @Parameter(title: "隐藏离线设备 / Hide Offline Devices", default: false)
    var hideOfflineDevices: Bool

    /// Creates a default widget configuration intent (`adaptiveBento`, `lowestBatteryFirst`).
    init() {
        self.layoutStyle = .adaptiveBento
        self.focusMode = .lowestBatteryFirst
        self.selectedDevices = nil
        self.hideOfflineDevices = false
    }

    /// Creates a widget configuration intent with explicit parameters (useful for Xcode previews).
    init(
        layoutStyle: WidgetLayoutStyle = .adaptiveBento,
        focusMode: WidgetDeviceFocusMode = .lowestBatteryFirst,
        selectedDevices: [WidgetDeviceEntity]? = nil,
        hideOfflineDevices: Bool = false
    ) {
        self.layoutStyle = layoutStyle
        self.focusMode = focusMode
        self.selectedDevices = selectedDevices
        self.hideOfflineDevices = hideOfflineDevices
    }
}

// MARK: - Timeline Entry & AppIntentTimelineProvider

/// Timeline entry delivering a filtered, alias-resolved, pinned-prioritized `UnifiedSnapshot`,
/// preloaded read-only 72h sparkline trajectories, and active `OmniBatteryWidgetConfigurationIntent`
/// to macOS Sonoma / Sequoia desktop widgets.
struct OmniBatteryTimelineEntry: TimelineEntry {
    /// Scheduled timeline presentation date used as the reference clock for relative age labels.
    let date: Date
    /// Snapshot containing filtered and ordered devices ready for rendering.
    let snapshot: UnifiedSnapshot
    /// Active user configuration chosen via **Edit Widget**.
    let configuration: OmniBatteryWidgetConfigurationIntent
    /// Optional concise badge describing the active filter mode or manual device pick.
    let activeFilterBadge: String?
    /// Resolved display language synchronized from shared App Group / `ui-language.v1.json`.
    let language: ResolvedLanguage
    /// Set of device identifiers currently pinned beside the macOS menu bar icon.
    let pinnedDeviceIDs: Set<String>
    /// Preloaded read-only historical battery samples keyed by `UnifiedDeviceSnapshot.id`.
    let historyByDeviceID: [String: [BatteryHistorySample]]
    /// Precomputed conservative discharge estimates keyed by `UnifiedDeviceSnapshot.id`.
    let estimatesByDeviceID: [String: DischargeEstimate]

    /// Creates a desktop widget timeline entry.
    init(
        date: Date,
        snapshot: UnifiedSnapshot,
        configuration: OmniBatteryWidgetConfigurationIntent,
        activeFilterBadge: String?,
        language: ResolvedLanguage,
        pinnedDeviceIDs: Set<String> = [],
        historyByDeviceID: [String: [BatteryHistorySample]] = [:],
        estimatesByDeviceID: [String: DischargeEstimate] = [:]
    ) {
        self.date = date
        self.snapshot = snapshot
        self.configuration = configuration
        self.activeFilterBadge = activeFilterBadge
        self.language = language
        self.pinnedDeviceIDs = pinnedDeviceIDs
        self.historyByDeviceID = historyByDeviceID
        self.estimatesByDeviceID = estimatesByDeviceID
    }
}

/// Sandboxed `AppIntentTimelineProvider` reading atomic JSON snapshots (`snapshot.v1.json`),
/// presentation preferences (`device-preferences.v1.json`), language mirrors (`ui-language.v1.json`),
/// and read-only 72h battery history (`battery-history.v1.json`) inside the shared App Group container.
///
/// Stateless value type safe for non-isolated `WidgetKit` execution (`Sendable`).
struct OmniBatteryTimelineProvider: AppIntentTimelineProvider, Sendable {
    /// Returns a placeholder entry using the Apple HIG showcase dataset.
    func placeholder(in context: Context) -> OmniBatteryTimelineEntry {
        let intent = OmniBatteryWidgetConfigurationIntent()
        let lang = OmniL10nStore.currentResolvedLanguage()
        return makeEntry(
            from: previewSnapshot(language: lang),
            configuration: intent,
            language: lang,
            useSyntheticHistory: true
        )
    }

    /// Returns an immediate snapshot entry for widget gallery previews and live refreshes.
    func snapshot(
        for configuration: OmniBatteryWidgetConfigurationIntent,
        in context: Context
    ) async -> OmniBatteryTimelineEntry {
        let lang = OmniL10nStore.currentResolvedLanguage()
        if let live = AppGroupStore.readSnapshot() {
            return makeEntry(from: live, configuration: configuration, language: lang, useSyntheticHistory: false)
        }
        if context.isPreview {
            return makeEntry(
                from: previewSnapshot(language: lang),
                configuration: configuration,
                language: lang,
                useSyntheticHistory: true
            )
        }
        return makeEntry(from: .empty(), configuration: configuration, language: lang, useSyntheticHistory: false)
    }

    /// Builds a 15-minute throttled timeline aligned with `AppGroupStore.widgetReloadMinIntervalSec`.
    func timeline(
        for configuration: OmniBatteryWidgetConfigurationIntent,
        in context: Context
    ) async -> Timeline<OmniBatteryTimelineEntry> {
        let lang = OmniL10nStore.currentResolvedLanguage()
        let raw = AppGroupStore.readSnapshot() ?? .empty()
        let entry = makeEntry(from: raw, configuration: configuration, language: lang, useSyntheticHistory: false)
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: .now)
            ?? .now.addingTimeInterval(900)
        return Timeline(entries: [entry], policy: .after(nextRefresh))
    }

    private func makeEntry(
        from rawSnapshot: UnifiedSnapshot,
        configuration: OmniBatteryWidgetConfigurationIntent,
        language lang: ResolvedLanguage,
        useSyntheticHistory: Bool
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
                en: "Picked \(filtered.count)",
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

        var historyMap: [String: [BatteryHistorySample]] = [:]
        var estimateMap: [String: DischargeEstimate] = [:]

        if useSyntheticHistory {
            let nowUnix = rawSnapshot.generatedAtUnix > 0
                ? rawSnapshot.generatedAtUnix
                : UInt64(Date().timeIntervalSince1970)
            for dev in filtered {
                let samples = AppleDesignTokens.showcaseHistorySamples(for: dev, nowUnix: nowUnix)
                if !samples.isEmpty {
                    historyMap[dev.id] = samples
                    if let est = DischargeSlopeEstimator.estimate(from: samples) {
                        estimateMap[dev.id] = est
                    }
                }
            }
        } else if !filtered.isEmpty {
            let nowUnix = UInt64(max(0, Date().timeIntervalSince1970))
            let historyStore = BatteryHistoryStore(autoPersist: false)
            for dev in filtered {
                let samples = historyStore.samples(for: dev.id, nowUnix: nowUnix)
                if !samples.isEmpty {
                    historyMap[dev.id] = samples
                    if let est = historyStore.estimateDischarge(for: dev.id, nowUnix: nowUnix) {
                        estimateMap[dev.id] = est
                    }
                }
            }
        }

        return OmniBatteryTimelineEntry(
            date: .now,
            snapshot: transformed,
            configuration: configuration,
            activeFilterBadge: badge,
            language: lang,
            pinnedDeviceIDs: pinnedSet,
            historyByDeviceID: historyMap,
            estimatesByDeviceID: estimateMap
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
    static func isDimmedReadout(for device: UnifiedDeviceSnapshot) -> Bool {
        !device.hasKnownReading
            || device.presence == .offline
            || device.isStale
            || device.presence == .asleep
    }

    /// Formats the numeric battery readout, rendering a neutral `"—"` for `!hasKnownReading`
    /// cold-start placeholders so `0%` is never misrepresented as a depleted battery.
    static func percentageText(for device: UnifiedDeviceSnapshot) -> String {
        device.hasKnownReading ? "\(device.capacityPct)%" : "—"
    }

    /// Resolves the dynamic semantic foreground color for a device's percentage readout.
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

    /// Builds a compact single-line contextual subtitle for Medium and Large widget rows.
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
            let status = OmniL10n.text(zh: "离线", en: "Offline", language: language)
            let segments = [bus, status, age].compactMap { $0 }
            return WidgetRowSubtitle(text: segments.joined(separator: " · "), isChargingHighlight: false)
        }

        if device.isStale {
            let status = OmniL10n.text(zh: "过期", en: "Stale", language: language)
            let segments = [bus, status, age].compactMap { $0 }
            return WidgetRowSubtitle(text: segments.joined(separator: " · "), isChargingHighlight: false)
        }

        if device.presence == .asleep {
            let status = OmniL10n.text(zh: "休眠", en: "Asleep", language: language)
            let segments = [bus, status, age].compactMap { $0 }
            return WidgetRowSubtitle(text: segments.joined(separator: " · "), isChargingHighlight: false)
        }

        if device.chargingState == .charging {
            let status = OmniL10n.text(zh: "充电中", en: "Charging", language: language)
            return WidgetRowSubtitle(text: "\(bus) · \(status)", isChargingHighlight: true)
        }

        if device.chargingState == .full {
            let status = OmniL10n.text(zh: "已充满", en: "Charged", language: language)
            return WidgetRowSubtitle(text: "\(bus) · \(status)", isChargingHighlight: false)
        }

        let tail = age ?? OmniL10n.text(zh: "在线", en: "Active", language: language)
        return WidgetRowSubtitle(text: "\(bus) · \(tail)", isChargingHighlight: false)
    }
}

// MARK: - Liquid Glass Adaptive 3-Size Widget Views

/// Adaptive Liquid Glass desktop widget view supporting three `WidgetLayoutStyle` modes
/// (`adaptiveBento`, `classicRings`, `telemetrySparklines`), read-only 72h discharge sparklines,
/// macOS Sonoma/Sequoia `.vibrant` / `.accented` desktop wallpaper fusion, `Reduce Transparency`,
/// and `Increase Contrast`.
///
/// Runs on `@MainActor` as a SwiftUI `View`.
@MainActor
struct OmniBatteryWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var widgetRenderingMode
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// Timeline entry rendered by this widget view.
    var entry: OmniBatteryTimelineEntry

    private var isHighContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var isVibrantWallpaperMode: Bool {
        widgetRenderingMode != .fullColor
    }

    private var layoutStyle: WidgetLayoutStyle {
        entry.configuration.layoutStyle
    }

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                smallWidgetBody
            case .systemMedium:
                mediumWidgetBody
            default:
                largeWidgetBody
            }
        }
        .containerBackground(for: .widget) {
            widgetContainerBackground
        }
    }

    // MARK: - Liquid Glass Container & Tile Surfaces

    @ViewBuilder
    private var widgetContainerBackground: some View {
        if isVibrantWallpaperMode {
            Color.clear
        } else if reduceTransparency {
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
                    AppleDesignTokens.liquidGlassSheenGradient(
                        for: colorScheme,
                        isHighlighted: false
                    )
                }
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

    @ViewBuilder
    private func tileSurfaceBackground(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if isVibrantWallpaperMode {
            shape.fill(Color.primary.opacity(0.06))
        } else if reduceTransparency {
            shape.fill(Color(nsColor: .controlBackgroundColor))
        } else {
            shape
                .fill(
                    AppleDesignTokens.glassOverlayTint(
                        for: colorScheme,
                        isHighlighted: false,
                        isRecessed: false
                    )
                )
                .overlay {
                    shape.fill(
                        AppleDesignTokens.liquidGlassSheenGradient(
                            for: colorScheme,
                            isHighlighted: false
                        )
                    )
                }
        }
    }

    @ViewBuilder
    private func tileSurfaceStroke(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if isVibrantWallpaperMode {
            shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: AppleDesignTokens.hairlineWidth)
        } else if isHighContrast {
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
                AppleDesignTokens.liquidGlassRimGradient(
                    for: colorScheme,
                    isHighlighted: false,
                    isHighContrast: false
                ),
                lineWidth: AppleDesignTokens.hairlineWidth
            )
        }
    }

    // MARK: - Small (`systemSmall`: Hero 1-Device Spotlight OR 2×2 Labeled Liquid Glass Rings)

    @ViewBuilder
    private var smallWidgetBody: some View {
        let devices = entry.snapshot.devices
        if devices.isEmpty {
            emptyWidgetStateView(compact: true)
        } else if devices.count == 1 && layoutStyle != .classicRings, let hero = devices.first {
            smallHeroSpotlight(hero)
        } else {
            smallFourRingGrid
        }
    }

    private func smallHeroSpotlight(_ dev: UnifiedDeviceSnapshot) -> some View {
        let subtitle = WidgetHonestyFormatter.compactSubtitle(
            for: dev,
            referenceDate: entry.date,
            language: entry.language
        )
        let samples = entry.historyByDeviceID[dev.id] ?? []
        let tint = AppleDesignTokens.batteryTint(
            percentage: dev.capacityPct,
            chargingState: dev.chargingState,
            presence: dev.presence,
            isStale: dev.isStale,
            hasKnownReading: dev.hasKnownReading
        )

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                AppleBatteryRingGauge(
                    device: dev,
                    diameter: 46,
                    lineWidth: 4.2,
                    displayNameOverride: dev.displayName,
                    language: entry.language
                )

                Spacer(minLength: 2)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(WidgetHonestyFormatter.percentageText(for: dev))
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(WidgetHonestyFormatter.percentageColor(for: dev))
                        .widgetAccentable()

                    Text(AppleDesignTokens.transportBadgeTitle(for: dev.transport, language: entry.language))
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background {
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.08))
                        }
                }
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 3.5) {
                    if entry.pinnedDeviceIDs.contains(dev.id) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    Text(AppleDesignTokens.compactRingLabel(for: dev.displayName))
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                }

                Text(subtitle.text)
                    .font(.system(size: 9.5, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(subtitle.isChargingHighlight ? Color(nsColor: .systemGreen) : .secondary)
                    .lineLimit(1)
            }

            if samples.count >= 2 {
                AppleBatterySparkline(
                    samples: samples,
                    tint: tint,
                    height: 15,
                    lineWidth: 1.5,
                    showAreaFill: !isVibrantWallpaperMode,
                    estimate: entry.estimatesByDeviceID[dev.id],
                    language: entry.language
                )
            } else {
                AppleBatteryCapsuleBar(
                    percentage: dev.capacityPct,
                    tint: tint,
                    height: 4.5,
                    hasKnownReading: dev.hasKnownReading
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var smallFourRingGrid: some View {
        let slots = paddedDevices(count: 4)
        return VStack(spacing: 5) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 6) {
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
        VStack(spacing: 1.5) {
            if let dev = device {
                AppleBatteryRingGauge(
                    device: dev,
                    diameter: 35,
                    lineWidth: 3.4,
                    displayNameOverride: dev.displayName,
                    language: entry.language
                )

                HStack(spacing: 1.5) {
                    if entry.pinnedDeviceIDs.contains(dev.id) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 6.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    }
                    Text(WidgetHonestyFormatter.percentageText(for: dev))
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(WidgetHonestyFormatter.percentageColor(for: dev))
                        .lineLimit(1)
                        .widgetAccentable()
                        .accessibilityHidden(true)
                }

                Text(AppleDesignTokens.compactRingLabel(for: dev.displayName))
                    .font(.system(size: 8.5, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 62)
                    .accessibilityHidden(true)
            } else {
                emptyRingPlaceholder(diameter: 35, lineWidth: 3.2)

                Text("—")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(isHighContrast ? .secondary : .tertiary)
                    .lineLimit(1)
                    .accessibilityHidden(true)

                Text(" ")
                    .font(.system(size: 8.5))
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Medium (`systemMedium`: 2×2 Bento 4-Card Grid / 1×4 Classic Rings / 3-Row Sparklines)

    @ViewBuilder
    private var mediumWidgetBody: some View {
        let all = entry.snapshot.devices
        if all.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                widgetHeaderBar(overflowCount: 0, compactTitle: true)
                emptyWidgetStateView(compact: true)
            }
        } else {
            switch layoutStyle {
            case .classicRings:
                mediumFourRingStrip
            case .telemetrySparklines:
                mediumSparklineTable
            case .adaptiveBento:
                if all.count >= 3 {
                    mediumTwoByTwoBentoGrid
                } else {
                    mediumSparklineTable
                }
            }
        }
    }

    private var mediumTwoByTwoBentoGrid: some View {
        let visible = Array(entry.snapshot.devices.prefix(4))
        let overflowCount = max(0, entry.snapshot.devices.count - visible.count)

        return VStack(alignment: .leading, spacing: 4) {
            widgetHeaderBar(overflowCount: overflowCount, compactTitle: true)

            VStack(spacing: 4) {
                HStack(spacing: 5) {
                    bentoMiniTile(visible[0])
                    if visible.count > 1 {
                        bentoMiniTile(visible[1])
                    }
                }
                if visible.count > 2 {
                    HStack(spacing: 5) {
                        bentoMiniTile(visible[2])
                        if visible.count > 3 {
                            bentoMiniTile(visible[3])
                        } else {
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 46)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func bentoMiniTile(_ dev: UnifiedDeviceSnapshot) -> some View {
        let subtitle = WidgetHonestyFormatter.compactSubtitle(
            for: dev,
            referenceDate: entry.date,
            language: entry.language
        )
        let isPinned = entry.pinnedDeviceIDs.contains(dev.id)
        let cornerRadius: CGFloat = 9.5

        return HStack(spacing: 6.5) {
            AppleBatteryRingGauge(
                device: dev,
                diameter: 26,
                lineWidth: 2.7,
                displayNameOverride: dev.displayName,
                language: entry.language
            )

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 2.5) {
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 7, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    Text(AppleDesignTokens.compactRingLabel(for: dev.displayName))
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }

                Text(subtitle.text)
                    .font(.system(size: 8.5, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(subtitle.isChargingHighlight ? Color(nsColor: .systemGreen) : .secondary)
                    .lineLimit(1)
            }
            .layoutPriority(1)

            Spacer(minLength: 2)

            Text(WidgetHonestyFormatter.percentageText(for: dev))
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(WidgetHonestyFormatter.percentageColor(for: dev))
                .widgetAccentable()
                .layoutPriority(2)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5.5)
        .frame(maxWidth: .infinity)
        .background { tileSurfaceBackground(cornerRadius: cornerRadius) }
        .overlay { tileSurfaceStroke(cornerRadius: cornerRadius) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dev.displayName)
        .accessibilityValue(rowAccessibilityValue(for: dev, subtitle: subtitle.text))
    }

    private var mediumFourRingStrip: some View {
        let slots = paddedDevices(count: 4)
        let overflowCount = max(0, entry.snapshot.devices.count - min(4, entry.snapshot.devices.count))

        return VStack(alignment: .leading, spacing: 6) {
            widgetHeaderBar(overflowCount: overflowCount, compactTitle: true)

            HStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { idx in
                    if let dev = slots[idx] {
                        VStack(spacing: 3.5) {
                            AppleBatteryRingGauge(
                                device: dev,
                                diameter: 40,
                                lineWidth: 3.8,
                                displayNameOverride: dev.displayName,
                                language: entry.language
                            )
                            Text(WidgetHonestyFormatter.percentageText(for: dev))
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(WidgetHonestyFormatter.percentageColor(for: dev))
                                .widgetAccentable()
                            Text(AppleDesignTokens.compactRingLabel(for: dev.displayName))
                                .font(.system(size: 9, weight: .regular))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity)
                        .background { tileSurfaceBackground(cornerRadius: 10) }
                        .overlay { tileSurfaceStroke(cornerRadius: 10) }
                    } else {
                        VStack(spacing: 3.5) {
                            emptyRingPlaceholder(diameter: 40, lineWidth: 3.5)
                            Text("—")
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(.tertiary)
                            Text(" ")
                                .font(.system(size: 9))
                        }
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var mediumSparklineTable: some View {
        let visible = Array(entry.snapshot.devices.prefix(3))
        let overflowCount = max(0, entry.snapshot.devices.count - visible.count)

        return VStack(alignment: .leading, spacing: 3.5) {
            widgetHeaderBar(overflowCount: overflowCount, compactTitle: true)

            VStack(spacing: 3) {
                ForEach(visible) { dev in
                    compactDeviceRow(
                        dev,
                        ringDiameter: 25,
                        ringLineWidth: 2.6,
                        titleFontSize: 10.5,
                        subtitleFontSize: 8.8,
                        percentageFontSize: 11.5,
                        verticalPadding: 3.0,
                        showSparkline: true,
                        showPartPills: false
                    )
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Large (`systemLarge`: Full Liquid Glass Dashboard + Earbud Semantic Pills + 72h Curves)

    private var largeWidgetBody: some View {
        let visible = Array(entry.snapshot.devices.prefix(6))
        let overflowCount = max(0, entry.snapshot.devices.count - visible.count)

        return VStack(alignment: .leading, spacing: 5) {
            widgetHeaderBar(overflowCount: overflowCount, compactTitle: false, showFleetSummary: true)

            if visible.isEmpty {
                emptyWidgetStateView(compact: false)
            } else {
                VStack(spacing: 4) {
                    ForEach(visible) { dev in
                        compactDeviceRow(
                            dev,
                            ringDiameter: 28,
                            ringLineWidth: 2.9,
                            titleFontSize: 11.5,
                            subtitleFontSize: 9.2,
                            percentageFontSize: 12.5,
                            verticalPadding: 4.0,
                            showSparkline: true,
                            showPartPills: true
                        )
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Shared Header, Liquid Glass Row & Empty State Primitives

    private func widgetHeaderBar(
        overflowCount: Int,
        compactTitle: Bool,
        showFleetSummary: Bool = false
    ) -> some View {
        let chargingCount = entry.snapshot.devices.filter {
            $0.hasKnownReading && $0.presence != .offline && !$0.isStale && $0.chargingState == .charging
        }.count
        let lowCount = entry.snapshot.devices.filter {
            $0.hasKnownReading && $0.presence != .offline && $0.chargingState != .charging && $0.capacityPct <= 20
        }.count

        return HStack(spacing: 5) {
            Label(
                OmniL10n.text(zh: "全生态电量", en: "Batteries", language: entry.language),
                systemImage: "battery.100percent.circle.fill"
            )
            .font(.system(size: compactTitle ? 11 : 12, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(isHighContrast ? .primary : .secondary)
            .lineLimit(1)

            if let badge = entry.activeFilterBadge {
                AppleMicroPill(
                    badge,
                    tint: Color.accentColor,
                    isTintedBackground: !isVibrantWallpaperMode
                )
            }

            if showFleetSummary && lowCount > 0 {
                AppleMicroPill(
                    OmniL10n.text(zh: "\(lowCount) 低电", en: "\(lowCount) Low", language: entry.language),
                    tint: Color(nsColor: .systemOrange),
                    isTintedBackground: !isVibrantWallpaperMode
                )
            } else if showFleetSummary && chargingCount > 0 {
                AppleMicroPill(
                    OmniL10n.text(zh: "\(chargingCount) 充电", en: "\(chargingCount) Charging", language: entry.language),
                    systemImage: "bolt.fill",
                    tint: Color(nsColor: .systemGreen),
                    isTintedBackground: !isVibrantWallpaperMode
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
        percentageFontSize: CGFloat,
        verticalPadding: CGFloat,
        showSparkline: Bool,
        showPartPills: Bool
    ) -> some View {
        let subtitle = WidgetHonestyFormatter.compactSubtitle(
            for: dev,
            referenceDate: entry.date,
            language: entry.language
        )
        let isPinned = entry.pinnedDeviceIDs.contains(dev.id)
        let samples = entry.historyByDeviceID[dev.id] ?? []
        let estimate = entry.estimatesByDeviceID[dev.id]
        let tint = AppleDesignTokens.batteryTint(
            percentage: dev.capacityPct,
            chargingState: dev.chargingState,
            presence: dev.presence,
            isStale: dev.isStale,
            hasKnownReading: dev.hasKnownReading
        )
        let cornerRadius: CGFloat = 9.5

        return HStack(spacing: 8) {
            AppleBatteryRingGauge(
                device: dev,
                diameter: ringDiameter,
                lineWidth: ringLineWidth,
                displayNameOverride: dev.displayName,
                language: entry.language
            )

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(alignment: .center, spacing: 4) {
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 7.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    }

                    Text(dev.displayName)
                        .font(.system(size: titleFontSize, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                if showPartPills, let parts = dev.parts, (parts.left != nil || parts.right != nil || parts.case != nil) {
                    let partsDimmed = !dev.hasKnownReading || dev.presence == .offline || dev.isStale || dev.presence == .asleep
                    HStack(spacing: 3.5) {
                        if let l = parts.left {
                            AppleMicroPill(
                                "L \(l)%",
                                tint: partsDimmed ? .secondary : AppleDesignTokens.partPillTint(for: l),
                                isTintedBackground: !partsDimmed && l <= 20 && !isVibrantWallpaperMode
                            )
                        }
                        if let r = parts.right {
                            AppleMicroPill(
                                "R \(r)%",
                                tint: partsDimmed ? .secondary : AppleDesignTokens.partPillTint(for: r),
                                isTintedBackground: !partsDimmed && r <= 20 && !isVibrantWallpaperMode
                            )
                        }
                        if let c = parts.case {
                            AppleMicroPill(
                                OmniL10n.text(zh: "盒 \(c)%", en: "Case \(c)%", language: entry.language),
                                tint: partsDimmed ? .secondary : AppleDesignTokens.partPillTint(for: c),
                                isTintedBackground: !partsDimmed && c <= 20 && !isVibrantWallpaperMode
                            )
                        }
                    }
                } else {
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
            }
            .layoutPriority(1)

            Spacer(minLength: 4)

            if showSparkline, samples.count >= 2 {
                VStack(alignment: .trailing, spacing: 1) {
                    AppleBatterySparkline(
                        samples: samples,
                        tint: tint,
                        height: 14,
                        lineWidth: 1.4,
                        showAreaFill: !isVibrantWallpaperMode,
                        estimate: estimate,
                        language: entry.language
                    )
                    .frame(width: 44)

                    if let estimate {
                        Text(BatterySparklineFormatter.remainingTimeText(for: estimate, language: entry.language))
                            .font(.system(size: 8, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Text(WidgetHonestyFormatter.percentageText(for: dev))
                .font(.system(size: percentageFontSize, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(WidgetHonestyFormatter.percentageColor(for: dev))
                .widgetAccentable()
                .lineLimit(1)
                .layoutPriority(2)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, verticalPadding)
        .background { tileSurfaceBackground(cornerRadius: cornerRadius) }
        .overlay { tileSurfaceStroke(cornerRadius: cornerRadius) }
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
                .font(.system(size: compact ? 10 : 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(compact ? 2 : 3)
                .padding(.horizontal, compact ? 6 : 12)
            Spacer(minLength: 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Helpers

    private var emptyStateMessage: String {
        if let badge = entry.activeFilterBadge {
            return OmniL10n.text(
                zh: "「\(badge)」暂无匹配设备，右键小组件可切换筛选模式。",
                en: "No devices match “\(badge)”. Right-click to change filter.",
                language: entry.language
            )
        }
        return OmniL10n.text(
            zh: "启动 OmniBattery 菜单栏主程序以同步 2.4G 与 Apple 设备电量",
            en: "Open OmniBattery in the menu bar to sync 2.4G and Apple batteries.",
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
                    ) * 0.75
                ),
                style: StrokeStyle(lineWidth: lineWidth, dash: [3, 3])
            )
            .frame(width: diameter, height: diameter)
    }
}

// MARK: - Widget Entry Point

/// Sandboxed macOS desktop widget bundle exposing Small, Medium, and Large Liquid Glass battery views
/// backed by first-party `AppIntentConfiguration`.
@main
struct OmniBatteryWidget: Widget {
    /// Unique `WidgetKit` kind identifier registered with `chronod`.
    let kind: String = "OmniBatteryWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: OmniBatteryWidgetConfigurationIntent.self,
            provider: OmniBatteryTimelineProvider()
        ) { entry in
            OmniBatteryWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("OmniBattery 电量 / Batteries")
        .description("Liquid Glass 全设备电量圆环、2×2 四卡 Bento 与 72h 放电曲线，支持诚实休眠降噪与壁纸融合模式。 Liquid Glass battery rings, 2×2 Bento grid & 72h sparklines.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - Xcode Canvas Previews

#Preview("Small — 2×2 Labeled Liquid Glass Rings", as: .systemSmall) {
    OmniBatteryWidget()
} timeline: {
    let nowUnix = UInt64(Date().timeIntervalSince1970)
    let sampleDevices = Array(AppleDesignTokens.showcaseDevices(nowUnix: nowUnix, language: .zhHans).prefix(4))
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

#Preview("Medium — 2×2 Bento 4-Card Grid", as: .systemMedium) {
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
        configuration: OmniBatteryWidgetConfigurationIntent(layoutStyle: .adaptiveBento),
        activeFilterBadge: nil,
        language: .zhHans,
        pinnedDeviceIDs: ["hid:3554:f503:vgn-dragonfly"]
    )
}

#Preview("Large — Liquid Glass Telemetry & Sparklines", as: .systemLarge) {
    OmniBatteryWidget()
} timeline: {
    let nowUnix = UInt64(Date().timeIntervalSince1970)
    let devices = AppleDesignTokens.showcaseDevices(nowUnix: nowUnix, language: .zhHans)
    let history = Dictionary(
        uniqueKeysWithValues: devices.map { ($0.id, AppleDesignTokens.showcaseHistorySamples(for: $0, nowUnix: nowUnix)) }
    )
    let estimates = history.compactMapValues { DischargeSlopeEstimator.estimate(from: $0) }
    OmniBatteryTimelineEntry(
        date: .now,
        snapshot: UnifiedSnapshot(
            schemaVersion: UnifiedSnapshot.currentSchemaVersion,
            generatedAtUnix: nowUnix,
            hostName: "Mac mini M4",
            devices: devices
        ),
        configuration: OmniBatteryWidgetConfigurationIntent(),
        activeFilterBadge: nil,
        language: .zhHans,
        pinnedDeviceIDs: ["hid:3554:f503:vgn-dragonfly", "bt:airpods-pro-2"],
        historyByDeviceID: history,
        estimatesByDeviceID: estimates
    )
}
