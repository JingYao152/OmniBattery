import AppIntents
import AppKit
import SwiftUI
import WidgetKit

// MARK: - AppIntents Widget Configuration

/// Configurable desktop widget layout style exposed in macOS right-click **Edit Widget**
/// (`AppIntentConfiguration`).
///
/// Conforms to `Sendable` so it can be safely evaluated inside non-isolated `WidgetKit`
/// timeline providers under Swift 6 strict concurrency.
enum WidgetLayoutStyle: String, AppEnum, CaseIterable, Sendable {
    /// Adaptive Apple Control Center presentation: Hero spotlight for 1 device on Small,
    /// 2×2 four-card Bento grid on Medium (spacious rows for `<= 2` devices), and full Control
    /// Center rows with AirPods pills & 72h sparklines on Large.
    case adaptiveBento
    /// Iconic Apple Batteries ring matrices: 2×2 rings with short names on Small, 1×4 horizontal
    /// four-ring strip on Medium, and 1×4 ring hero + detail rows on Large.
    case classicRings
    /// Telemetry-forward layout pairing inline 72h `AppleBatterySparkline` curves and conservative
    /// `DischargeSlopeEstimator` remaining runtime alongside every eligible device.
    case telemetrySparklines

    /// Bilingual-friendly AppIntents type title displayed in the Widget editor.
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "布局风格 / Layout Style")

    /// Bilingual-friendly AppIntents display representations for each layout style.
    static let caseDisplayRepresentations: [WidgetLayoutStyle: DisplayRepresentation] = [
        .adaptiveBento: DisplayRepresentation(
            title: "自适应控制中心 / Adaptive Control Center",
            subtitle: "单设备聚光灯与 2×2 四卡 Bento 网格 · Hero spotlight & 2×2 Bento grid"
        ),
        .classicRings: DisplayRepresentation(
            title: "经典圆环矩阵 / Classic Battery Rings",
            subtitle: "2×2 与 1×4 Apple 原生电量圆环带 · Classic 2×2 & 1×4 ring strips"
        ),
        .telemetrySparklines: DisplayRepresentation(
            title: "放电趋势与续航 / Sparklines & Runtime",
            subtitle: "内联 72h 放电折线与保守剩余续航 · Inline 72h sparklines & estimates"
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
    /// Shows all Apple ecosystem devices and first-party accessories (Mac, iPhone, iPad, Watch,
    /// AirPods, Beats, Magic Mouse/Keyboard/Trackpad, Apple Pencil, and HomePod).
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
            subtitle: "聚焦 Mac、iPhone、Watch、AirPods 与妙控配件 · Focus on Apple ecosystem"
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
    /// Hardware-refined SF Symbol name representing the device.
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
                symbolName: AppleDesignTokens.symbolName(for: resolved)
            )
        }
    }
}

/// First-party `WidgetConfigurationIntent` powering macOS right-click **Edit Widget** layout style,
/// automatic pinned/lowest-battery sort, hardware focus category, or hand-picked device selection.
struct OmniBatteryWidgetConfigurationIntent: WidgetConfigurationIntent {
    /// Bilingual-friendly configuration sheet title.
    static let title: LocalizedStringResource = "配置全设备电量 / Configure Batteries"

    /// Bilingual-friendly configuration sheet description.
    static let description = IntentDescription(
        "选择布局风格、按置顶与最低电量排序、关注设备类别或手动勾选外设。 Choose a layout style, focus on a category, or pick specific devices."
    )

    /// Desktop widget visual layout style (`.adaptiveBento` by default).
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

    /// Creates a default widget configuration intent (`adaptiveBento`, `lowestBatteryFirst`, showing all devices).
    init() {
        self.layoutStyle = .adaptiveBento
        self.focusMode = .lowestBatteryFirst
        self.selectedDevices = nil
        self.hideOfflineDevices = false
    }

    /// Creates a widget configuration intent with explicit parameters (backward-compatible with
    /// earlier callers and convenient for Xcode Canvas previews).
    ///
    /// - Parameters:
    ///   - focusMode: Category or sorting mode.
    ///   - selectedDevices: Optional explicit list of hand-picked devices.
    ///   - hideOfflineDevices: When `true`, filters out `.offline` devices.
    ///   - layoutStyle: Visual layout mode (defaults to `.adaptiveBento`).
    init(
        focusMode: WidgetDeviceFocusMode,
        selectedDevices: [WidgetDeviceEntity]? = nil,
        hideOfflineDevices: Bool = false,
        layoutStyle: WidgetLayoutStyle = .adaptiveBento
    ) {
        self.layoutStyle = layoutStyle
        self.focusMode = focusMode
        self.selectedDevices = selectedDevices
        self.hideOfflineDevices = hideOfflineDevices
    }
}

// MARK: - Timeline Entry & AppIntentTimelineProvider

/// Timeline entry delivering a filtered, alias-resolved, pinned-prioritized `UnifiedSnapshot`,
/// preloaded read-only 72h battery history trajectories, conservative discharge estimates, and
/// active `OmniBatteryWidgetConfigurationIntent` to macOS Sonoma / Sequoia desktop widgets.
struct OmniBatteryTimelineEntry: TimelineEntry {
    /// Scheduled timeline presentation date used as the reference clock for relative age labels.
    let date: Date
    /// Snapshot containing filtered and ordered devices ready for rendering.
    let snapshot: UnifiedSnapshot
    /// Active user configuration chosen via **Edit Widget**.
    let configuration: OmniBatteryWidgetConfigurationIntent
    /// Optional concise badge describing the active filter mode or manual device pick.
    let activeFilterBadge: String?
    /// Resolved display language synchronized from shared App Group `UserDefaults` or `ui-language.v1.json`.
    let language: ResolvedLanguage
    /// Set of device identifiers currently pinned beside the macOS menu bar icon.
    let pinnedDeviceIDs: Set<String>
    /// Preloaded 72h chronological battery samples keyed by `UnifiedDeviceSnapshot.id` (zero I/O in `View.body`).
    let historyByDeviceID: [String: [BatteryHistorySample]]
    /// Precomputed conservative discharge runtime estimates keyed by `UnifiedDeviceSnapshot.id`.
    let estimatesByDeviceID: [String: DischargeEstimate]

    /// Creates a desktop widget timeline entry.
    ///
    /// - Parameters:
    ///   - date: Scheduled presentation timestamp.
    ///   - snapshot: Alias-resolved, filtered, and ordered device snapshot.
    ///   - configuration: Active `WidgetConfigurationIntent`.
    ///   - activeFilterBadge: Optional localized header filter pill label.
    ///   - language: Active resolved display language.
    ///   - pinnedDeviceIDs: Set of pinned device identifiers for subtle pin badges.
    ///   - historyByDeviceID: Preloaded chronological samples keyed by device ID.
    ///   - estimatesByDeviceID: Precomputed conservative discharge estimates keyed by device ID.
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

/// Sandboxed `AppIntentTimelineProvider` reading atomic JSON snapshots, device presentation
/// preferences, language mirror settings, and read-only `BatteryHistoryStore(autoPersist: false)`
/// telemetry written by `OmniBattery.app` inside `group.com.jingyao.omnibattery`.
///
/// Stateless value type safe for non-isolated `WidgetKit` execution (`Sendable`).
struct OmniBatteryTimelineProvider: AppIntentTimelineProvider, Sendable {
    /// Returns a placeholder entry using the Apple HIG showcase dataset and synthetic trajectories.
    func placeholder(in context: Context) -> OmniBatteryTimelineEntry {
        let intent = OmniBatteryWidgetConfigurationIntent()
        let lang = OmniL10nStore.currentResolvedLanguage()
        return makeEntry(
            from: previewSnapshot(language: lang),
            configuration: intent,
            language: lang,
            useShowcaseHistory: true
        )
    }

    /// Returns an immediate snapshot entry for widget gallery previews and live refreshes.
    func snapshot(
        for configuration: OmniBatteryWidgetConfigurationIntent,
        in context: Context
    ) async -> OmniBatteryTimelineEntry {
        let lang = OmniL10nStore.currentResolvedLanguage()
        let liveSnapshot = AppGroupStore.readSnapshot()
        let useShowcase = (liveSnapshot == nil && context.isPreview)
        let raw = liveSnapshot ?? (useShowcase ? previewSnapshot(language: lang) : .empty())
        return makeEntry(
            from: raw,
            configuration: configuration,
            language: lang,
            useShowcaseHistory: useShowcase
        )
    }

    /// Builds a 15-minute throttled timeline aligned with `AppGroupStore.widgetReloadMinIntervalSec`.
    func timeline(
        for configuration: OmniBatteryWidgetConfigurationIntent,
        in context: Context
    ) async -> Timeline<OmniBatteryTimelineEntry> {
        let lang = OmniL10nStore.currentResolvedLanguage()
        let raw = AppGroupStore.readSnapshot() ?? .empty()
        let entry = makeEntry(
            from: raw,
            configuration: configuration,
            language: lang,
            useShowcaseHistory: false
        )
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: .now)
            ?? .now.addingTimeInterval(900)
        return Timeline(entries: [entry], policy: .after(nextRefresh))
    }

    private func makeEntry(
        from rawSnapshot: UnifiedSnapshot,
        configuration: OmniBatteryWidgetConfigurationIntent,
        language lang: ResolvedLanguage,
        useShowcaseHistory: Bool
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

        let nowUnix = max(
            rawSnapshot.generatedAtUnix,
            UInt64(max(0, Date().timeIntervalSince1970))
        )
        let (historyByID, estimatesByID) = loadTelemetryHistory(
            for: filtered,
            nowUnix: nowUnix,
            useShowcaseHistory: useShowcaseHistory
        )

        return OmniBatteryTimelineEntry(
            date: .now,
            snapshot: transformed,
            configuration: configuration,
            activeFilterBadge: badge,
            language: lang,
            pinnedDeviceIDs: pinnedSet,
            historyByDeviceID: historyByID,
            estimatesByDeviceID: estimatesByID
        )
    }

    private func loadTelemetryHistory(
        for devices: [UnifiedDeviceSnapshot],
        nowUnix: UInt64,
        useShowcaseHistory: Bool
    ) -> ([String: [BatteryHistorySample]], [String: DischargeEstimate]) {
        guard !devices.isEmpty else { return ([:], [:]) }

        var historyByID: [String: [BatteryHistorySample]] = [:]
        var estimatesByID: [String: DischargeEstimate] = [:]

        if useShowcaseHistory {
            for dev in devices {
                let samples = AppleDesignTokens.showcaseHistorySamples(for: dev, nowUnix: nowUnix)
                guard !samples.isEmpty else { continue }
                historyByID[dev.id] = samples
                if isEligibleForRuntimeEstimate(dev),
                   let est = DischargeSlopeEstimator.estimate(from: samples)
                {
                    estimatesByID[dev.id] = est
                }
            }
            return (historyByID, estimatesByID)
        }

        // Read-only BatteryHistoryStore (autoPersist: false) avoids any write in sandboxed widgets.
        let store = BatteryHistoryStore(autoPersist: false)
        for dev in devices {
            let samples = store.samples(for: dev.id, nowUnix: nowUnix)
            guard !samples.isEmpty else { continue }
            historyByID[dev.id] = samples
            if isEligibleForRuntimeEstimate(dev),
               let est = DischargeSlopeEstimator.estimate(from: samples)
            {
                estimatesByID[dev.id] = est
            }
        }
        return (historyByID, estimatesByID)
    }

    private func isEligibleForRuntimeEstimate(_ device: UnifiedDeviceSnapshot) -> Bool {
        device.hasKnownReading
            && device.presence != .offline
            && !device.isStale
            && !DischargeSlopeEstimator.isExternalPowerState(device.chargingState)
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
    private static let maxCompactMinutes: Double = 999.0 * 24.0 * 60.0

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

    /// Resolves the dynamic semantic foreground color for a device's percentage readout, adapting
    /// cleanly to macOS `.vibrant` / `.accented` desktop tint rendering.
    ///
    /// Cold-start placeholders (`!hasKnownReading`), asleep, stale, and offline readings always
    /// return `.secondary` and never trigger low-battery red/orange alert tinting.
    ///
    /// - Parameters:
    ///   - device: Normalized device snapshot.
    ///   - isVibrantOrAccented: `true` when macOS desktop wallpaper tinting is active.
    /// - Returns: Dynamic SwiftUI `Color` calibrated for Light, Dark, High Contrast, and Vibrant modes.
    static func percentageColor(
        for device: UnifiedDeviceSnapshot,
        isVibrantOrAccented: Bool = false
    ) -> Color {
        if isDimmedReadout(for: device) {
            return .secondary
        }
        if isVibrantOrAccented {
            return .primary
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

    /// Produces a compact, human-scannable short name for tight widget slots (e.g. `systemSmall`
    /// 2×2 rings and `systemMedium` 2×2 Bento / 1×4 ring strips) by trimming redundant receiver
    /// boilerplate such as `"2.4G Receiver"` or `"Compx "` without losing device identity.
    ///
    /// - Parameter rawName: Resolved device display name (or custom user alias).
    /// - Returns: Concise non-empty display label suitable for single-line truncation.
    static func shortDeviceName(for rawName: String) -> String {
        var name = rawName
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return rawName }

        let trailingBoilerplate = [
            " 2.4g receiver",
            " 2.4g 接收器",
            " receiver",
            " 接收器",
            " dongle",
        ]
        var lower = name.lowercased()
        for suffix in trailingBoilerplate {
            if lower.hasSuffix(suffix) {
                let candidate = String(name.dropLast(suffix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty {
                    name = candidate
                    lower = name.lowercased()
                }
            }
        }

        if lower.hasPrefix("compx ") {
            let candidate = String(name.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty {
                name = candidate
            }
        }
        return name
    }

    /// Formats a conservative remaining-runtime estimate into a compact tabular token (`~45m`,
    /// `~14h`, or `~3d`) calibrated for inline widget sparkline rows.
    ///
    /// - Parameter estimate: Validated conservative estimate from `DischargeSlopeEstimator`.
    /// - Returns: Compact tabular remaining-time string (never emits `nan` or `inf`).
    static func compactRemainingText(for estimate: DischargeEstimate) -> String {
        let safeSeconds = estimate.estimatedRemainingSeconds.isFinite
            ? max(0.0, estimate.estimatedRemainingSeconds)
            : 0.0
        let clampedMinutes = min(maxCompactMinutes, (safeSeconds / 60.0).rounded())
        let totalMinutes = Int(clampedMinutes)
        if totalMinutes <= 0 {
            return "<1m"
        }
        if totalMinutes < 60 {
            return "~\(totalMinutes)m"
        }
        let totalHours = totalMinutes / 60
        if totalHours < 24 {
            return "~\(totalHours)h"
        }
        let days = totalHours / 24
        return "~\(days)d"
    }

    /// Produces an ultra-compact status or transport micro-label for 2×2 Bento cells and 1×4 ring columns.
    ///
    /// - Parameters:
    ///   - device: Normalized device snapshot.
    ///   - language: Active resolved display language.
    /// - Returns: Concise localized tag (`充电中` / `Charging`, `浅休眠` / `Asleep`, `L92 R89`, or bus badge).
    static func compactSlotStatus(
        for device: UnifiedDeviceSnapshot,
        language: ResolvedLanguage
    ) -> WidgetRowSubtitle {
        if !device.hasKnownReading {
            return WidgetRowSubtitle(
                text: OmniL10n.text(zh: "待唤醒", en: "Asleep", language: language),
                isChargingHighlight: false
            )
        }
        if device.presence == .offline {
            return WidgetRowSubtitle(
                text: OmniL10n.text(zh: "离线缓存", en: "Offline", language: language),
                isChargingHighlight: false
            )
        }
        if device.isStale {
            return WidgetRowSubtitle(
                text: OmniL10n.text(zh: "数据过期", en: "Stale", language: language),
                isChargingHighlight: false
            )
        }
        if let parts = device.parts {
            var segs: [String] = []
            if let left = parts.left { segs.append("L\(left)") }
            if let right = parts.right { segs.append("R\(right)") }
            if segs.isEmpty, let casePct = parts.case {
                segs.append(OmniL10n.text(zh: "盒\(casePct)", en: "C\(casePct)", language: language))
            }
            if !segs.isEmpty {
                return WidgetRowSubtitle(text: segs.joined(separator: " "), isChargingHighlight: false)
            }
        }
        if device.chargingState == .charging {
            return WidgetRowSubtitle(
                text: OmniL10n.text(zh: "充电中", en: "Charging", language: language),
                isChargingHighlight: true
            )
        }
        if device.chargingState == .full {
            return WidgetRowSubtitle(
                text: OmniL10n.text(zh: "已充满", en: "Charged", language: language),
                isChargingHighlight: false
            )
        }
        if device.presence == .asleep {
            return WidgetRowSubtitle(
                text: OmniL10n.text(zh: "浅休眠", en: "Asleep", language: language),
                isChargingHighlight: false
            )
        }
        return WidgetRowSubtitle(
            text: AppleDesignTokens.transportBadgeTitle(for: device.transport, language: language),
            isChargingHighlight: false
        )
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

// MARK: - Vibrant-Aware Widget Ring Gauge

/// Widget-specialized circular battery gauge using hardware-refined `AppleDesignTokens.symbolName(for device:)`
/// and full `@Environment(\.widgetRenderingMode)` adaptation (`.vibrant` / `.accented` strip opaque
/// badge plates and shadows while marking the battery arc with `.widgetAccentable()`).
///
/// Runs on `@MainActor` as a SwiftUI `View`.
@MainActor
private struct WidgetBatteryRing: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// Normalized device snapshot rendered by this ring.
    let device: UnifiedDeviceSnapshot
    /// Outer ring diameter in points.
    let diameter: CGFloat
    /// Stroke thickness of the track and progress arc in points.
    let lineWidth: CGFloat

    private var isVibrantOrAccented: Bool {
        renderingMode != .fullColor
    }

    private var isHighContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var progress: CGFloat {
        guard device.hasKnownReading else { return 0 }
        return CGFloat(min(max(Int(device.capacityPct), 0), 100)) / 100.0
    }

    private var arcTint: Color {
        if isVibrantOrAccented {
            return WidgetHonestyFormatter.isDimmedReadout(for: device) ? .secondary : .primary
        }
        return AppleDesignTokens.batteryTint(
            percentage: device.capacityPct,
            chargingState: device.chargingState,
            presence: device.presence,
            isStale: device.isStale,
            hasKnownReading: device.hasKnownReading
        )
    }

    private var trackColor: Color {
        if !device.hasKnownReading {
            return Color.secondary.opacity(isVibrantOrAccented ? 0.22 : 0.25)
        }
        if isVibrantOrAccented {
            return Color.primary.opacity(isHighContrast ? 0.28 : 0.16)
        }
        return Color.primary.opacity(
            AppleDesignTokens.ringTrackOpacity(
                for: colorScheme,
                isHighContrast: isHighContrast
            )
        )
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                Circle()
                    .stroke(trackColor, lineWidth: lineWidth)

                if progress > 0 {
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(
                            arcTint,
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .widgetAccentable()
                }

                Image(systemName: AppleDesignTokens.symbolName(for: device))
                    .font(.system(size: diameter * 0.36, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(
                        !device.hasKnownReading || device.presence == .offline || device.isStale
                            ? .secondary
                            : .primary
                    )
            }
            .frame(width: diameter, height: diameter)

            if let badge = statusBadgeSymbol {
                statusBadgeView(badge)
                    .offset(x: diameter * 0.04, y: diameter * 0.04)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func statusBadgeView(_ badge: (name: String, color: Color, accentable: Bool)) -> some View {
        let badgeDiameter = max(12, diameter * 0.34)
        ZStack {
            if isVibrantOrAccented {
                Circle()
                    .strokeBorder(
                        Color.primary.opacity(isHighContrast ? 0.35 : 0.20),
                        lineWidth: AppleDesignTokens.hairlineWidth
                    )
            } else {
                if reduceTransparency {
                    Circle()
                        .fill(Color(nsColor: .windowBackgroundColor))
                } else {
                    Circle()
                        .fill(.regularMaterial)
                        .overlay {
                            Circle()
                                .fill(
                                    Color(nsColor: .windowBackgroundColor)
                                        .opacity(colorScheme == .dark ? 0.55 : 0.78)
                                )
                        }
                }
                Circle()
                    .strokeBorder(
                        Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10),
                        lineWidth: AppleDesignTokens.hairlineWidth
                    )
            }

            Image(systemName: badge.name)
                .font(.system(size: badgeDiameter * 0.56, weight: .bold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(isVibrantOrAccented ? .primary : badge.color)
                .widgetAccentable(badge.accentable)
        }
        .frame(width: badgeDiameter, height: badgeDiameter)
        .shadow(
            color: isVibrantOrAccented
                ? .clear
                : Color.black.opacity(colorScheme == .dark ? 0.28 : 0.10),
            radius: 1.5,
            x: 0,
            y: 0.5
        )
    }

    private var statusBadgeSymbol: (name: String, color: Color, accentable: Bool)? {
        if device.isStale || device.presence == .offline {
            return ("exclamationmark.circle.fill", .secondary, false)
        }
        if !device.hasKnownReading {
            return ("moon.zzz.fill", .secondary, false)
        }
        if device.chargingState == .charging || device.chargingState == .full {
            return ("bolt.fill", Color(nsColor: .systemGreen), true)
        }
        if device.presence == .asleep {
            return ("moon.zzz.fill", .secondary, false)
        }
        return nil
    }
}

// MARK: - Adaptive Sonoma / Sequoia Apple HIG Widget Views

/// Adaptive macOS Sonoma / Sequoia Apple HIG desktop widget view supporting three user-configurable
/// `WidgetLayoutStyle` presentations (`adaptiveBento`, `classicRings`, `telemetrySparklines`),
/// preloaded 72h `AppleBatterySparkline` + conservative discharge runtime, AirPods `L / R / Case`
/// semantic micro-pills, and complete adaptation for `@Environment(\.widgetRenderingMode)`
/// (`.vibrant` / `.accented`), `Reduce Transparency`, and `Increase Contrast`.
///
/// Runs on `@MainActor` as a SwiftUI `View` with zero disk I/O inside `body`.
@MainActor
struct OmniBatteryWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// Timeline entry rendered by this widget view.
    var entry: OmniBatteryTimelineEntry

    private var isHighContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var isVibrantOrAccented: Bool {
        renderingMode != .fullColor
    }

    private var layoutStyle: WidgetLayoutStyle {
        entry.configuration.layoutStyle
    }

    /// Adaptive widget hierarchy wrapped in a wallpaper-vibrant & accessibility-calibrated container.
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

    // MARK: - Accessibility & Vibrant-Calibrated Container & Card Surfaces

    @ViewBuilder
    private var widgetContainerBackground: some View {
        if isVibrantOrAccented {
            Color.clear
                .overlay {
                    if isHighContrast {
                        ContainerRelativeShape()
                            .strokeBorder(Color.primary.opacity(0.30), lineWidth: 1.0)
                    }
                }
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
    private func cardSurfaceBackground(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if isVibrantOrAccented {
            Color.clear
        } else if reduceTransparency {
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

    @ViewBuilder
    private func cardSurfaceStroke(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if isVibrantOrAccented {
            shape.strokeBorder(
                Color.primary.opacity(isHighContrast ? 0.36 : 0.16),
                lineWidth: isHighContrast ? 1.0 : AppleDesignTokens.hairlineWidth
            )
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
                AppleDesignTokens.glassBorderGradient(
                    for: colorScheme,
                    isHighlighted: false,
                    isHighContrast: false
                ),
                lineWidth: AppleDesignTokens.hairlineWidth
            )
        }
    }

    // MARK: - Small (`systemSmall`: Hero Single-Device Spotlight & 2×2 Short-Name Rings)

    @ViewBuilder
    private var smallWidgetBody: some View {
        let devices = entry.snapshot.devices
        if devices.isEmpty {
            emptyWidgetStateView(compact: true)
        } else if layoutStyle != .classicRings, devices.count == 1, let hero = devices.first {
            smallHeroSpotlight(hero)
        } else {
            smallFourRingGrid
        }
    }

    private func smallHeroSpotlight(_ dev: UnifiedDeviceSnapshot) -> some View {
        let samples = entry.historyByDeviceID[dev.id] ?? []
        let estimate = entry.estimatesByDeviceID[dev.id]
        let subtitle = WidgetHonestyFormatter.compactSubtitle(
            for: dev,
            referenceDate: entry.date,
            language: entry.language
        )
        let isPinned = entry.pinnedDeviceIDs.contains(dev.id)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                WidgetBatteryRing(
                    device: dev,
                    diameter: 52,
                    lineWidth: 5.0
                )

                Spacer(minLength: 2)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(WidgetHonestyFormatter.percentageText(for: dev))
                        .font(.system(size: 25, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.72)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                        .foregroundStyle(
                            WidgetHonestyFormatter.percentageColor(
                                for: dev,
                                isVibrantOrAccented: isVibrantOrAccented
                            )
                        )
                        .widgetAccentable()

                    HStack(spacing: 3) {
                        if isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 7.5, weight: .semibold))
                                .foregroundStyle(isVibrantOrAccented ? .primary : Color.accentColor)
                                .widgetAccentable()
                        }
                        widgetMicroPill(
                            AppleDesignTokens.transportBadgeTitle(for: dev.transport, language: entry.language),
                            tint: isHighContrast ? .primary : .secondary,
                            isTintedBackground: false
                        )
                    }
                }
            }

            Text(dev.displayName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 0)

            if let parts = dev.parts, hasVisibleEarbudParts(parts) {
                earbudPartPills(
                    parts,
                    isDimmed: WidgetHonestyFormatter.isDimmedReadout(for: dev),
                    compact: true
                )
            } else if samples.count >= 2 {
                HStack(spacing: 5) {
                    widgetSparkline(for: dev, samples: samples, estimate: estimate, height: 14)
                    if let estimate {
                        Text(WidgetHonestyFormatter.compactRemainingText(for: estimate))
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
            } else {
                Text(subtitle.text)
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(
                        subtitle.isChargingHighlight && !isVibrantOrAccented
                            ? Color(nsColor: .systemGreen)
                            : .secondary
                    )
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dev.displayName)
        .accessibilityValue(rowAccessibilityValue(for: dev, subtitle: subtitle.text, estimate: estimate))
    }

    private var smallFourRingGrid: some View {
        let slots = paddedDevices(count: 4)
        return VStack(spacing: 3) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(0..<2, id: \.self) { col in
                        smallRingSlot(slots[row * 2 + col])
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func smallRingSlot(_ device: UnifiedDeviceSnapshot?) -> some View {
        VStack(spacing: 1.5) {
            if let dev = device {
                let shortName = WidgetHonestyFormatter.shortDeviceName(for: dev.displayName)
                WidgetBatteryRing(
                    device: dev,
                    diameter: 35,
                    lineWidth: 3.5
                )

                HStack(spacing: 1.5) {
                    if entry.pinnedDeviceIDs.contains(dev.id) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 6.5, weight: .semibold))
                            .foregroundStyle(isVibrantOrAccented ? .primary : Color.accentColor)
                            .widgetAccentable()
                            .accessibilityHidden(true)
                    }
                    Text(WidgetHonestyFormatter.percentageText(for: dev))
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(
                            WidgetHonestyFormatter.percentageColor(
                                for: dev,
                                isVibrantOrAccented: isVibrantOrAccented
                            )
                        )
                        .lineLimit(1)
                }

                Text(shortName)
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(isHighContrast ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                emptyRingPlaceholder(diameter: 35, lineWidth: 2.2)

                Text("—")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(isHighContrast ? .secondary : .tertiary)
                    .lineLimit(1)

                Text(" ")
                    .font(.system(size: 8.5))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(device?.displayName ?? "")
        .accessibilityValue(
            device.map {
                rowAccessibilityValue(
                    for: $0,
                    subtitle: WidgetHonestyFormatter.compactSlotStatus(for: $0, language: entry.language).text,
                    estimate: entry.estimatesByDeviceID[$0.id]
                )
            } ?? ""
        )
        .accessibilityHidden(device == nil)
    }

    // MARK: - Medium (`systemMedium`: <= 138pt Budget Across 3 Layout Styles)

    @ViewBuilder
    private var mediumWidgetBody: some View {
        let devices = entry.snapshot.devices
        switch layoutStyle {
        case .adaptiveBento:
            if devices.count >= 3 {
                mediumBentoFourGrid(devices)
            } else {
                mediumSpaciousAdaptiveList(devices)
            }
        case .classicRings:
            mediumFourRingStrip(devices)
        case .telemetrySparklines:
            mediumTelemetrySparklineList(devices)
        }
    }

    private func mediumSpaciousAdaptiveList(_ devices: [UnifiedDeviceSnapshot]) -> some View {
        let visible = Array(devices.prefix(2))
        let overflowCount = max(0, devices.count - visible.count)

        return VStack(alignment: .leading, spacing: 4) {
            widgetHeaderBar(overflowCount: overflowCount, compactTitle: true)

            if visible.isEmpty {
                emptyWidgetStateView(compact: true)
            } else {
                VStack(spacing: 5) {
                    ForEach(visible) { dev in
                        mediumSpaciousDeviceCard(dev)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 1)
    }

    private func mediumSpaciousDeviceCard(_ dev: UnifiedDeviceSnapshot) -> some View {
        let samples = entry.historyByDeviceID[dev.id] ?? []
        let estimate = entry.estimatesByDeviceID[dev.id]
        let subtitle = WidgetHonestyFormatter.compactSubtitle(
            for: dev,
            referenceDate: entry.date,
            language: entry.language
        )
        let isPinned = entry.pinnedDeviceIDs.contains(dev.id)
        let cornerRadius: CGFloat = 10

        return HStack(spacing: 9) {
            WidgetBatteryRing(
                device: dev,
                diameter: 32,
                lineWidth: 3.3
            )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(isVibrantOrAccented ? .primary : Color.accentColor)
                            .widgetAccentable()
                    }
                    Text(dev.displayName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                if !WidgetHonestyFormatter.isDimmedReadout(for: dev),
                   let parts = dev.parts,
                   hasVisibleEarbudParts(parts)
                {
                    earbudPartPills(parts, isDimmed: false, compact: true)
                } else {
                    Text(subtitle.text)
                        .font(.system(size: 9.5, weight: .regular, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(
                            subtitle.isChargingHighlight && !isVibrantOrAccented
                                ? Color(nsColor: .systemGreen)
                                : .secondary
                        )
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 4)

            if samples.count >= 2 {
                widgetSparkline(for: dev, samples: samples, estimate: estimate, height: 15)
                    .frame(width: 44, height: 15)
            }

            VStack(alignment: .trailing, spacing: 0.5) {
                Text(WidgetHonestyFormatter.percentageText(for: dev))
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(
                        WidgetHonestyFormatter.percentageColor(
                            for: dev,
                            isVibrantOrAccented: isVibrantOrAccented
                        )
                    )
                    .lineLimit(1)

                if let estimate {
                    Text(WidgetHonestyFormatter.compactRemainingText(for: estimate))
                        .font(.system(size: 8.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .layoutPriority(2)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background { cardSurfaceBackground(cornerRadius: cornerRadius) }
        .overlay { cardSurfaceStroke(cornerRadius: cornerRadius) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dev.displayName)
        .accessibilityValue(rowAccessibilityValue(for: dev, subtitle: subtitle.text, estimate: estimate))
    }

    private func mediumBentoFourGrid(_ devices: [UnifiedDeviceSnapshot]) -> some View {
        let visible = Array(devices.prefix(4))
        let overflowCount = max(0, devices.count - visible.count)
        let slots = paddedDevices(from: visible, count: 4)

        return VStack(alignment: .leading, spacing: 4) {
            widgetHeaderBar(overflowCount: overflowCount, compactTitle: true)

            VStack(spacing: 4.5) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 5) {
                        ForEach(0..<2, id: \.self) { col in
                            mediumBentoCell(slots[row * 2 + col])
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 1)
    }

    @ViewBuilder
    private func mediumBentoCell(_ device: UnifiedDeviceSnapshot?) -> some View {
        let cornerRadius: CGFloat = 10
        if let dev = device {
            let shortName = WidgetHonestyFormatter.shortDeviceName(for: dev.displayName)
            let slotStatus = WidgetHonestyFormatter.compactSlotStatus(for: dev, language: entry.language)
            let isPinned = entry.pinnedDeviceIDs.contains(dev.id)

            HStack(spacing: 6.5) {
                WidgetBatteryRing(
                    device: dev,
                    diameter: 27,
                    lineWidth: 2.9
                )

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 2.5) {
                        if isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 7, weight: .semibold))
                                .foregroundStyle(isVibrantOrAccented ? .primary : Color.accentColor)
                                .widgetAccentable()
                        }
                        Text(shortName)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Text(slotStatus.text)
                        .font(.system(size: 8.5, weight: .regular, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(
                            slotStatus.isChargingHighlight && !isVibrantOrAccented
                                ? Color(nsColor: .systemGreen)
                                : .secondary
                        )
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .layoutPriority(1)

                Spacer(minLength: 2)

                Text(WidgetHonestyFormatter.percentageText(for: dev))
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(
                        WidgetHonestyFormatter.percentageColor(
                            for: dev,
                            isVibrantOrAccented: isVibrantOrAccented
                        )
                    )
                    .lineLimit(1)
                    .layoutPriority(2)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 48, maxHeight: 48, alignment: .leading)
            .background { cardSurfaceBackground(cornerRadius: cornerRadius) }
            .overlay { cardSurfaceStroke(cornerRadius: cornerRadius) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(dev.displayName)
            .accessibilityValue(
                rowAccessibilityValue(
                    for: dev,
                    subtitle: slotStatus.text,
                    estimate: entry.estimatesByDeviceID[dev.id]
                )
            )
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    Color.primary.opacity(isHighContrast ? 0.16 : 0.08),
                    style: StrokeStyle(lineWidth: AppleDesignTokens.hairlineWidth, dash: [3, 3])
                )
                .frame(maxWidth: .infinity, minHeight: 48, maxHeight: 48)
                .accessibilityHidden(true)
        }
    }

    private func mediumFourRingStrip(_ devices: [UnifiedDeviceSnapshot]) -> some View {
        let visible = Array(devices.prefix(4))
        let overflowCount = max(0, devices.count - visible.count)

        return VStack(alignment: .leading, spacing: 4) {
            widgetHeaderBar(overflowCount: overflowCount, compactTitle: true)

            if visible.isEmpty {
                emptyWidgetStateView(compact: true)
            } else {
                Spacer(minLength: 1)
                horizontalFourRingBand(visible, ringDiameter: 40, ringLineWidth: 3.8)
                Spacer(minLength: 1)
            }
        }
        .padding(.horizontal, 1)
    }

    private func horizontalFourRingBand(
        _ devices: [UnifiedDeviceSnapshot],
        ringDiameter: CGFloat,
        ringLineWidth: CGFloat
    ) -> some View {
        let slots = paddedDevices(from: devices, count: 4)
        return HStack(spacing: 6) {
            ForEach(0..<4, id: \.self) { idx in
                if let dev = slots[idx] {
                    let shortName = WidgetHonestyFormatter.shortDeviceName(for: dev.displayName)
                    let slotStatus = WidgetHonestyFormatter.compactSlotStatus(for: dev, language: entry.language)

                    VStack(spacing: 2.5) {
                        WidgetBatteryRing(
                            device: dev,
                            diameter: ringDiameter,
                            lineWidth: ringLineWidth
                        )

                        HStack(spacing: 2) {
                            if entry.pinnedDeviceIDs.contains(dev.id) {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 6.5, weight: .semibold))
                                    .foregroundStyle(isVibrantOrAccented ? .primary : Color.accentColor)
                                    .widgetAccentable()
                            }
                            Text(WidgetHonestyFormatter.percentageText(for: dev))
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(
                                    WidgetHonestyFormatter.percentageColor(
                                        for: dev,
                                        isVibrantOrAccented: isVibrantOrAccented
                                    )
                                )
                                .lineLimit(1)
                        }

                        Text(shortName)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Text(slotStatus.text)
                            .font(.system(size: 8, weight: .regular, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(
                                slotStatus.isChargingHighlight && !isVibrantOrAccented
                                    ? Color(nsColor: .systemGreen)
                                    : .secondary
                            )
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(dev.displayName)
                    .accessibilityValue(
                        rowAccessibilityValue(
                            for: dev,
                            subtitle: slotStatus.text,
                            estimate: entry.estimatesByDeviceID[dev.id]
                        )
                    )
                } else {
                    VStack(spacing: 2.5) {
                        emptyRingPlaceholder(diameter: ringDiameter, lineWidth: 2.2)
                        Text("—")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(isHighContrast ? .secondary : .tertiary)
                            .lineLimit(1)
                        Text(" ")
                            .font(.system(size: 9))
                            .lineLimit(1)
                        Text(" ")
                            .font(.system(size: 8))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                }
            }
        }
    }

    private func mediumTelemetrySparklineList(_ devices: [UnifiedDeviceSnapshot]) -> some View {
        let visible = Array(devices.prefix(3))
        let overflowCount = max(0, devices.count - visible.count)

        return VStack(alignment: .leading, spacing: 3.5) {
            widgetHeaderBar(overflowCount: overflowCount, compactTitle: true)

            if visible.isEmpty {
                emptyWidgetStateView(compact: true)
            } else {
                VStack(spacing: 3) {
                    ForEach(visible) { dev in
                        telemetryDeviceRow(
                            dev,
                            ringDiameter: 25,
                            ringLineWidth: 2.7,
                            titleFontSize: 10.5,
                            subtitleFontSize: 8.5,
                            percentageFontSize: 11.5,
                            verticalPadding: 2.5,
                            sparklineSize: CGSize(width: 42, height: 14),
                            useEarbudPills: false
                        )
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 1)
    }

    // MARK: - Large (`systemLarge`: <= 344pt Control Center Summary, AirPods Pills & 72h Sparklines)

    private var largeWidgetBody: some View {
        let devices = entry.snapshot.devices
        let maxVisible: Int = (layoutStyle == .telemetrySparklines) ? 6 : 7
        let visible = Array(devices.prefix(maxVisible))
        let overflowCount = max(0, devices.count - visible.count)

        return VStack(alignment: .leading, spacing: 5) {
            largeSummaryHeaderBar(allDevices: devices, overflowCount: overflowCount)

            if visible.isEmpty {
                emptyWidgetStateView(compact: false)
            } else if layoutStyle == .classicRings, visible.count >= 4 {
                let topFour = Array(visible.prefix(4))
                let remainder = Array(visible.dropFirst(4).prefix(3))

                VStack(spacing: 6) {
                    horizontalFourRingBand(topFour, ringDiameter: 42, ringLineWidth: 4.0)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 6)
                        .background { cardSurfaceBackground(cornerRadius: 11) }
                        .overlay { cardSurfaceStroke(cornerRadius: 11) }

                    if !remainder.isEmpty {
                        VStack(spacing: 4) {
                            ForEach(remainder) { dev in
                                telemetryDeviceRow(
                                    dev,
                                    ringDiameter: 28,
                                    ringLineWidth: 3.0,
                                    titleFontSize: 11.5,
                                    subtitleFontSize: 9.5,
                                    percentageFontSize: 12.5,
                                    verticalPadding: 4.0,
                                    sparklineSize: CGSize(width: 46, height: 15),
                                    useEarbudPills: true
                                )
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            } else {
                VStack(spacing: layoutStyle == .telemetrySparklines ? 4.5 : 3.5) {
                    ForEach(visible) { dev in
                        telemetryDeviceRow(
                            dev,
                            ringDiameter: 28,
                            ringLineWidth: 3.0,
                            titleFontSize: 11.5,
                            subtitleFontSize: 9.5,
                            percentageFontSize: 12.5,
                            verticalPadding: layoutStyle == .telemetrySparklines ? 4.5 : 3.5,
                            sparklineSize: CGSize(width: 46, height: 15),
                            useEarbudPills: true
                        )
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 1)
    }

    // MARK: - Shared Headers, Telemetry Row, Earbud Pills & Sparkline Primitives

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
                widgetMicroPill(
                    badge,
                    systemImage: "line.3.horizontal.decrease.circle",
                    tint: Color.accentColor,
                    isTintedBackground: true,
                    isAccentable: true
                )
            }

            if overflowCount > 0 {
                widgetMicroPill(
                    "+\(overflowCount)",
                    tint: isHighContrast ? .primary : .secondary,
                    isTintedBackground: false
                )
            }

            Spacer(minLength: 4)

            Text(entry.snapshot.hostName)
                .font(.system(size: compactTitle ? 9.5 : 10))
                .foregroundStyle(isHighContrast ? .secondary : .tertiary)
                .lineLimit(1)
        }
    }

    private func largeSummaryHeaderBar(
        allDevices: [UnifiedDeviceSnapshot],
        overflowCount: Int
    ) -> some View {
        let onlineCount = allDevices.filter { $0.presence != .offline }.count
        let chargingCount = allDevices.filter {
            $0.hasKnownReading && $0.presence != .offline && !$0.isStale && $0.chargingState == .charging
        }.count
        let lowCount = allDevices.filter {
            $0.hasKnownReading
                && $0.presence != .offline
                && !$0.isStale
                && $0.chargingState != .charging
                && $0.capacityPct <= 20
        }.count

        return HStack(spacing: 5) {
            Label(
                OmniL10n.text(zh: "全生态电量", en: "Batteries", language: entry.language),
                systemImage: "battery.100percent"
            )
            .font(.system(size: 12, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(isHighContrast ? .primary : .secondary)
            .lineLimit(1)

            if let badge = entry.activeFilterBadge {
                widgetMicroPill(
                    badge,
                    systemImage: "line.3.horizontal.decrease.circle",
                    tint: Color.accentColor,
                    isTintedBackground: true,
                    isAccentable: true
                )
            }

            if overflowCount > 0 {
                widgetMicroPill(
                    "+\(overflowCount)",
                    tint: isHighContrast ? .primary : .secondary,
                    isTintedBackground: false
                )
            }

            Spacer(minLength: 4)

            if allDevices.isEmpty {
                Text(entry.snapshot.hostName)
                    .font(.system(size: 10))
                    .foregroundStyle(isHighContrast ? .secondary : .tertiary)
                    .lineLimit(1)
            } else {
                HStack(spacing: 4) {
                    if lowCount > 0 {
                        widgetMicroPill(
                            OmniL10n.text(zh: "低电 \(lowCount)", en: "\(lowCount) Low", language: entry.language),
                            systemImage: "exclamationmark.triangle.fill",
                            tint: Color(nsColor: .systemOrange),
                            isTintedBackground: true,
                            isAccentable: true
                        )
                    }
                    if chargingCount > 0 {
                        widgetMicroPill(
                            "\(chargingCount)",
                            systemImage: "bolt.fill",
                            tint: Color(nsColor: .systemGreen),
                            isTintedBackground: true,
                            isAccentable: true
                        )
                    }
                    widgetMicroPill(
                        OmniL10n.text(zh: "\(onlineCount) 在线", en: "\(onlineCount) Online", language: entry.language),
                        tint: isHighContrast ? .primary : .secondary,
                        isTintedBackground: false
                    )
                }
            }
        }
    }

    private func telemetryDeviceRow(
        _ dev: UnifiedDeviceSnapshot,
        ringDiameter: CGFloat,
        ringLineWidth: CGFloat,
        titleFontSize: CGFloat,
        subtitleFontSize: CGFloat,
        percentageFontSize: CGFloat,
        verticalPadding: CGFloat,
        sparklineSize: CGSize,
        useEarbudPills: Bool
    ) -> some View {
        let subtitle = WidgetHonestyFormatter.compactSubtitle(
            for: dev,
            referenceDate: entry.date,
            language: entry.language
        )
        let samples = entry.historyByDeviceID[dev.id] ?? []
        let estimate = entry.estimatesByDeviceID[dev.id]
        let isPinned = entry.pinnedDeviceIDs.contains(dev.id)
        let cornerRadius: CGFloat = 9

        return HStack(spacing: 8) {
            WidgetBatteryRing(
                device: dev,
                diameter: ringDiameter,
                lineWidth: ringLineWidth
            )

            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .center, spacing: 4) {
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(isVibrantOrAccented ? .primary : Color.accentColor)
                            .widgetAccentable()
                            .accessibilityHidden(true)
                    }

                    Text(dev.displayName)
                        .font(.system(size: titleFontSize, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                if useEarbudPills,
                   !WidgetHonestyFormatter.isDimmedReadout(for: dev),
                   let parts = dev.parts,
                   hasVisibleEarbudParts(parts)
                {
                    earbudPartPills(parts, isDimmed: false, compact: false)
                } else {
                    Text(subtitle.text)
                        .font(.system(size: subtitleFontSize, weight: .regular, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(
                            subtitle.isChargingHighlight && !isVibrantOrAccented
                                ? Color(nsColor: .systemGreen)
                                : .secondary
                        )
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 3)

            if samples.count >= 2 {
                widgetSparkline(for: dev, samples: samples, estimate: estimate, height: sparklineSize.height)
                    .frame(width: sparklineSize.width, height: sparklineSize.height)
            }

            VStack(alignment: .trailing, spacing: 0) {
                Text(WidgetHonestyFormatter.percentageText(for: dev))
                    .font(.system(size: percentageFontSize, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(
                        WidgetHonestyFormatter.percentageColor(
                            for: dev,
                            isVibrantOrAccented: isVibrantOrAccented
                        )
                    )
                    .lineLimit(1)

                if let estimate {
                    Text(WidgetHonestyFormatter.compactRemainingText(for: estimate))
                        .font(.system(size: 8.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .layoutPriority(2)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, verticalPadding)
        .background { cardSurfaceBackground(cornerRadius: cornerRadius) }
        .overlay { cardSurfaceStroke(cornerRadius: cornerRadius) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dev.displayName)
        .accessibilityValue(rowAccessibilityValue(for: dev, subtitle: subtitle.text, estimate: estimate))
    }

    private func hasVisibleEarbudParts(_ parts: EarbudParts) -> Bool {
        parts.left != nil || parts.right != nil || parts.case != nil
    }

    private func earbudPartPills(
        _ parts: EarbudParts,
        isDimmed: Bool,
        compact: Bool
    ) -> some View {
        HStack(spacing: compact ? 3 : 4) {
            if let left = parts.left {
                let isAlert = !isDimmed && left <= 20
                let tint: Color = isDimmed ? .secondary : AppleDesignTokens.partPillTint(for: left)
                widgetMicroPill(
                    "L \(left)%",
                    tint: tint,
                    isTintedBackground: isAlert,
                    isAccentable: isAlert,
                    compact: compact
                )
            }
            if let right = parts.right {
                let isAlert = !isDimmed && right <= 20
                let tint: Color = isDimmed ? .secondary : AppleDesignTokens.partPillTint(for: right)
                widgetMicroPill(
                    "R \(right)%",
                    tint: tint,
                    isTintedBackground: isAlert,
                    isAccentable: isAlert,
                    compact: compact
                )
            }
            if let casePct = parts.case {
                let isAlert = !isDimmed && casePct <= 20
                let tint: Color = isDimmed ? .secondary : AppleDesignTokens.partPillTint(for: casePct)
                widgetMicroPill(
                    OmniL10n.text(zh: "盒 \(casePct)%", en: "C \(casePct)%", language: entry.language),
                    tint: tint,
                    isTintedBackground: isAlert,
                    isAccentable: isAlert,
                    compact: compact
                )
            }
        }
    }

    private func widgetSparkline(
        for dev: UnifiedDeviceSnapshot,
        samples: [BatteryHistorySample],
        estimate: DischargeEstimate?,
        height: CGFloat
    ) -> some View {
        let tint: Color = isVibrantOrAccented
            ? .primary
            : AppleDesignTokens.batteryTint(
                percentage: dev.capacityPct,
                chargingState: dev.chargingState,
                presence: dev.presence,
                isStale: dev.isStale,
                hasKnownReading: dev.hasKnownReading
            )
        return AppleBatterySparkline(
            samples: samples,
            tint: tint,
            height: height,
            lineWidth: 1.35,
            showAreaFill: !isVibrantOrAccented,
            showTerminalDot: true,
            estimate: estimate,
            language: entry.language
        )
        .widgetAccentable()
    }

    private func widgetMicroPill(
        _ text: String,
        systemImage: String? = nil,
        tint: Color = .secondary,
        isTintedBackground: Bool = false,
        isAccentable: Bool = false,
        compact: Bool = false
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let effectiveForeground: Color = isVibrantOrAccented
            ? (isAccentable ? .primary : .secondary)
            : tint

        return HStack(spacing: 2.5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: compact ? 7.5 : 8, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
            }
            Text(text)
                .font(.system(size: compact ? 8.5 : 9, weight: .medium, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(effectiveForeground)
        .widgetAccentable(isAccentable)
        .padding(.horizontal, compact ? 4.5 : 5.5)
        .padding(.vertical, compact ? 1.5 : 1.75)
        .background {
            if !isVibrantOrAccented {
                shape.fill(
                    isTintedBackground
                        ? tint.opacity(colorScheme == .dark ? 0.18 : 0.13)
                        : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.065)
                )
            }
        }
        .overlay {
            if isVibrantOrAccented || isHighContrast || reduceTransparency {
                shape.strokeBorder(
                    isVibrantOrAccented
                        ? Color.primary.opacity(isHighContrast ? 0.34 : 0.18)
                        : (isTintedBackground
                            ? tint.opacity(0.45)
                            : Color.primary.opacity(isHighContrast ? 0.28 : 0.16)),
                    lineWidth: AppleDesignTokens.hairlineWidth
                )
            }
        }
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
        subtitle: String,
        estimate: DischargeEstimate?
    ) -> String {
        let base: String
        if device.hasKnownReading {
            base = OmniL10n.text(
                zh: "\(device.capacityPct)%，\(subtitle)",
                en: "\(device.capacityPct)%, \(subtitle)",
                language: entry.language
            )
        } else {
            base = subtitle
        }
        if let estimate {
            let remaining = BatterySparklineFormatter.remainingTimeText(for: estimate, language: entry.language)
            return OmniL10n.text(
                zh: "\(base)，预计续航\(remaining)",
                en: "\(base), estimated \(remaining)",
                language: entry.language
            )
        }
        return base
    }

    private func paddedDevices(count: Int) -> [UnifiedDeviceSnapshot?] {
        paddedDevices(from: entry.snapshot.devices, count: count)
    }

    private func paddedDevices(
        from source: [UnifiedDeviceSnapshot],
        count: Int
    ) -> [UnifiedDeviceSnapshot?] {
        var list: [UnifiedDeviceSnapshot?] = Array(source.prefix(count)).map { Optional($0) }
        while list.count < count {
            list.append(nil)
        }
        return list
    }

    private func emptyRingPlaceholder(diameter: CGFloat, lineWidth: CGFloat) -> some View {
        Circle()
            .stroke(
                Color.primary.opacity(
                    isHighContrast ? 0.22 : (colorScheme == .dark ? 0.12 : 0.09)
                ),
                style: StrokeStyle(lineWidth: lineWidth, dash: [3, 3])
            )
            .frame(width: diameter, height: diameter)
    }
}

// MARK: - Widget Entry Point

/// Sandboxed macOS desktop widget bundle exposing Small, Medium, and Large Sonoma / Sequoia
/// Apple HIG battery views backed by first-party `AppIntentConfiguration`.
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
        .description("原生 Sonoma / Sequoia 风格全设备电量：支持单设备聚光灯、2×2 Bento 四卡、1×4 圆环带、72h 放电折线与壁纸 Vibrant 融合。 Native Sonoma/Sequoia battery rings, 2×2 Bento cards, 72h sparklines, and Vibrant wallpaper tinting.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - Xcode Canvas Previews

private func previewEntry(
    devices: [UnifiedDeviceSnapshot],
    language: ResolvedLanguage,
    layoutStyle: WidgetLayoutStyle = .adaptiveBento,
    pinnedDeviceIDs: Set<String> = ["hid:3554:f503:vgn-dragonfly"]
) -> OmniBatteryTimelineEntry {
    let nowUnix = UInt64(Date().timeIntervalSince1970)
    var history: [String: [BatteryHistorySample]] = [:]
    var estimates: [String: DischargeEstimate] = [:]
    for dev in devices {
        let samples = AppleDesignTokens.showcaseHistorySamples(for: dev, nowUnix: nowUnix)
        if !samples.isEmpty {
            history[dev.id] = samples
            if dev.chargingState != .charging && dev.chargingState != .full,
               let est = DischargeSlopeEstimator.estimate(from: samples)
            {
                estimates[dev.id] = est
            }
        }
    }
    return OmniBatteryTimelineEntry(
        date: .now,
        snapshot: UnifiedSnapshot(
            schemaVersion: UnifiedSnapshot.currentSchemaVersion,
            generatedAtUnix: nowUnix,
            hostName: "Mac mini M4",
            devices: devices
        ),
        configuration: OmniBatteryWidgetConfigurationIntent(
            focusMode: .lowestBatteryFirst,
            layoutStyle: layoutStyle
        ),
        activeFilterBadge: nil,
        language: language,
        pinnedDeviceIDs: pinnedDeviceIDs,
        historyByDeviceID: history,
        estimatesByDeviceID: estimates
    )
}

#Preview("Small — Hero Spotlight", as: .systemSmall) {
    OmniBatteryWidget()
} timeline: {
    let devices = Array(AppleDesignTokens.showcaseDevices(language: .zhHans).prefix(1))
    previewEntry(devices: devices, language: .zhHans, layoutStyle: .adaptiveBento)
}

#Preview("Small — 2×2 Short-Name Rings", as: .systemSmall) {
    OmniBatteryWidget()
} timeline: {
    let devices = Array(AppleDesignTokens.showcaseDevices(language: .zhHans).prefix(4))
    previewEntry(devices: devices, language: .zhHans, layoutStyle: .classicRings)
}

#Preview("Medium — 2×2 Bento 4-Card", as: .systemMedium) {
    OmniBatteryWidget()
} timeline: {
    let devices = Array(AppleDesignTokens.showcaseDevices(language: .zhHans).prefix(4))
    previewEntry(devices: devices, language: .zhHans, layoutStyle: .adaptiveBento)
}

#Preview("Medium — 1×4 Classic Rings", as: .systemMedium) {
    OmniBatteryWidget()
} timeline: {
    let devices = Array(AppleDesignTokens.showcaseDevices(language: .en).prefix(4))
    previewEntry(devices: devices, language: .en, layoutStyle: .classicRings)
}

#Preview("Medium — 3-Row Telemetry Sparklines", as: .systemMedium) {
    OmniBatteryWidget()
} timeline: {
    let devices = AppleDesignTokens.showcaseDevices(language: .en)
    previewEntry(devices: devices, language: .en, layoutStyle: .telemetrySparklines)
}

#Preview("Large — Control Center Bento + Sparklines", as: .systemLarge) {
    OmniBatteryWidget()
} timeline: {
    let devices = AppleDesignTokens.showcaseDevices(language: .zhHans)
    previewEntry(
        devices: devices,
        language: .zhHans,
        layoutStyle: .adaptiveBento,
        pinnedDeviceIDs: ["hid:3554:f503:vgn-dragonfly", "bt:airpods-pro-2"]
    )
}
