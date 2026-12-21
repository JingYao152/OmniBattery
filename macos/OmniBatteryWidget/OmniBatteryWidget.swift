import AppIntents
import SwiftUI
import WidgetKit

// MARK: - AppIntents Widget Configuration

/// Configurable sorting and hardware-category focus mode exposed in macOS desktop widget
/// right-click **Edit Widget** (`AppIntentConfiguration`).
enum WidgetDeviceFocusMode: String, AppEnum, CaseIterable, Sendable {
    /// Automatically sorts lowest-battery online devices first (Apple default).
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
            subtitle: "优先展示低电量设备 · Prioritize low-battery devices"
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

    /// Tests whether `device` satisfies this focus mode's category/transport filter.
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
struct WidgetDeviceEntityQuery: EntityQuery, Sendable {
    /// Resolves entities matching the requested device identifiers.
    func entities(for identifiers: [String]) async throws -> [WidgetDeviceEntity] {
        let all = loadAvailableEntities()
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        return identifiers.compactMap { byID[$0] }
    }

    /// Returns all currently known devices for selection in the macOS widget configuration popover.
    func suggestedEntities() async throws -> [WidgetDeviceEntity] {
        loadAvailableEntities()
    }

    private func loadAvailableEntities() -> [WidgetDeviceEntity] {
        let lang = OmniL10nStore.currentResolvedLanguage()
        let prefs = DevicePresentationStore.load()
        let rawDevices = AppGroupStore.readSnapshot()?.devices ?? AppleDesignTokens.showcaseDevices(language: lang)
        return rawDevices.map { device in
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
/// by automatic lowest-battery sort, hardware focus category, or hand-picked devices.
struct OmniBatteryWidgetConfigurationIntent: WidgetConfigurationIntent {
    /// Bilingual-friendly configuration sheet title.
    static let title: LocalizedStringResource = "配置全设备电量 / Configure Batteries"

    /// Bilingual-friendly configuration sheet description.
    static let description = IntentDescription(
        "选择按最低电量排序、关注设备类别或手动勾选外设。 Sort by lowest battery, focus on a category, or pick specific devices."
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

/// Timeline entry delivering a filtered, alias-resolved `UnifiedSnapshot` and active
/// `OmniBatteryWidgetConfigurationIntent` to macOS Sonoma / Sequoia desktop widgets.
struct OmniBatteryTimelineEntry: TimelineEntry {
    /// Scheduled timeline presentation date.
    let date: Date
    /// Snapshot containing filtered and ordered devices ready for rendering.
    let snapshot: UnifiedSnapshot
    /// Active user configuration chosen via **Edit Widget**.
    let configuration: OmniBatteryWidgetConfigurationIntent
    /// Optional concise badge describing the active filter mode or manual device pick.
    let activeFilterBadge: String?
    /// Resolved display language synchronized from shared App Group `UserDefaults`.
    let language: ResolvedLanguage
}

/// Sandboxed `AppIntentTimelineProvider` reading atomic JSON snapshots written by `OmniBattery.app`
/// inside the `group.com.jingyao.omnibattery` App Group container and applying user presentation
/// preferences and `OmniBatteryWidgetConfigurationIntent` filtering.
struct OmniBatteryTimelineProvider: AppIntentTimelineProvider {
    /// Returns a placeholder entry using the Apple HIG 7-device showcase dataset.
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

        let manualIDs = (configuration.selectedDevices ?? []).map(\.id)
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
                mode: configuration.focusMode,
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
            language: lang
        )
    }

    private func sortDevices(
        _ devices: [UnifiedDeviceSnapshot],
        mode: WidgetDeviceFocusMode,
        pinnedOrder: [String]
    ) -> [UnifiedDeviceSnapshot] {
        devices.sorted { lhs, rhs in
            if mode == .pinnedFirst {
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
            return 4
        }
        if device.isStale {
            return 3
        }
        if !device.hasKnownReading {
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

// MARK: - Adaptive Apple HIG Widget Views

/// Adaptive Apple HIG desktop widget view sharing the exact `AppleBatteryRingGauge`,
/// `AppleBatteryCapsuleBar`, and `AppleMicroPill` primitives from `Shared/DesignSystem`:
/// - `systemSmall`: Iconic Apple 2×2 4-ring battery grid with zero clipping.
/// - `systemMedium`: 4-column ring strip with SF Pro Rounded tabular percentages and names.
/// - `systemLarge`: Full 7-device Control Center Bento with rings, transport pills, voltage/parts, and capsule bars.
struct OmniBatteryWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    /// Timeline entry rendered by this widget view.
    var entry: OmniBatteryTimelineEntry

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                smallFourRingGrid
            case .systemMedium:
                mediumHorizontalStrip
            default:
                largeBentoDashboard
            }
        }
        .containerBackground(.ultraThinMaterial, for: .widget)
    }

    // MARK: - Small (2×2 Apple Batteries Ring Grid)

    private var smallFourRingGrid: some View {
        let slots = paddedDevices(count: 4)
        return VStack(spacing: 12) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 12) {
                    ForEach(0..<2, id: \.self) { col in
                        let idx = row * 2 + col
                        if let dev = slots[idx] {
                            AppleBatteryRingGauge(
                                device: dev,
                                diameter: 50,
                                lineWidth: 4.8,
                                language: entry.language
                            )
                        } else {
                            emptyRingPlaceholder(diameter: 50, lineWidth: 4.8)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Medium (4-Column Ring + Tabular Readout Strip)

    private var mediumHorizontalStrip: some View {
        let slots = paddedDevices(count: 4)
        return VStack(spacing: 6) {
            if let badge = entry.activeFilterBadge {
                HStack(spacing: 6) {
                    AppleMicroPill(
                        badge,
                        systemImage: "line.3.horizontal.decrease.circle",
                        tint: Color.accentColor,
                        isTintedBackground: true
                    )
                    Spacer()
                    Text(entry.snapshot.hostName)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 4)
            }

            HStack(spacing: 4) {
                ForEach(0..<4, id: \.self) { idx in
                    VStack(spacing: 6) {
                        if let dev = slots[idx] {
                            let ringDiameter: CGFloat = entry.activeFilterBadge == nil ? 52 : 46
                            AppleBatteryRingGauge(
                                device: dev,
                                diameter: ringDiameter,
                                lineWidth: 4.8,
                                language: entry.language
                            )

                            Text(dev.hasKnownReading ? "\(dev.capacityPct)%" : "—")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(percentageColor(for: dev))
                                .lineLimit(1)

                            Text(dev.displayName)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity)
                        } else {
                            let ringDiameter: CGFloat = entry.activeFilterBadge == nil ? 52 : 46
                            emptyRingPlaceholder(diameter: ringDiameter, lineWidth: 4.8)

                            Text("—")
                                .font(.system(size: 13, weight: .medium, design: .rounded))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)

                            Text(OmniL10n.text(zh: "空闲槽位", en: "Empty Slot", language: entry.language))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 2)
    }

    // MARK: - Large (7-Device Complete Control Center Bento)

    private var largeBentoDashboard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Label(
                    OmniL10n.text(zh: "全生态电量", en: "Batteries", language: entry.language),
                    systemImage: "battery.100percent"
                )
                    .font(.system(size: 12.5, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if let badge = entry.activeFilterBadge {
                    AppleMicroPill(badge, tint: Color.accentColor, isTintedBackground: true)
                }

                Spacer(minLength: 4)

                Text(entry.snapshot.hostName)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            if entry.snapshot.devices.isEmpty {
                Spacer(minLength: 8)
                VStack(spacing: 8) {
                    Image(systemName: "battery.100percent.bolt")
                        .font(.system(size: 24, weight: .light))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                    Text(emptyStateMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                }
                .frame(maxWidth: .infinity)
                Spacer(minLength: 8)
            } else {
                VStack(spacing: 6) {
                    ForEach(Array(entry.snapshot.devices.prefix(7))) { dev in
                        largeBentoDeviceRow(dev)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 2)
    }

    private func largeBentoDeviceRow(_ dev: UnifiedDeviceSnapshot) -> some View {
        let tint = AppleDesignTokens.batteryTint(
            percentage: dev.capacityPct,
            chargingState: dev.chargingState,
            presence: dev.presence,
            isStale: dev.isStale,
            hasKnownReading: dev.hasKnownReading
        )

        return HStack(spacing: 9) {
            AppleBatteryRingGauge(
                device: dev,
                diameter: 28,
                lineWidth: 3.0,
                language: entry.language
            )

            VStack(alignment: .leading, spacing: 3.5) {
                HStack(alignment: .center, spacing: 5) {
                    Text(dev.displayName)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(2)

                    AppleMicroPill(
                        AppleDesignTokens.transportBadgeTitle(for: dev.transport, language: entry.language)
                    )

                    if !dev.hasKnownReading {
                        AppleMicroPill(
                            AppleDesignTokens.asleepPlaceholderStatusText(for: entry.language),
                            systemImage: "moon.zzz.fill"
                        )
                    } else if let secondary = compactDetailBadge(for: dev, language: entry.language) {
                        AppleMicroPill(secondary)
                    }

                    Spacer(minLength: 4)

                    Text(dev.hasKnownReading ? "\(dev.capacityPct)%" : "—")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(percentageColor(for: dev))
                        .lineLimit(1)
                        .layoutPriority(3)
                }

                AppleBatteryCapsuleBar(
                    percentage: dev.hasKnownReading ? dev.capacityPct : 0,
                    tint: tint,
                    height: 5,
                    hasKnownReading: dev.hasKnownReading
                )
            }
        }
        .padding(.vertical, 1)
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

    private func compactDetailBadge(for dev: UnifiedDeviceSnapshot, language lang: ResolvedLanguage) -> String? {
        if let parts = dev.parts {
            var segments: [String] = []
            if let l = parts.left { segments.append("L\(l)") }
            if let r = parts.right { segments.append("R\(r)") }
            if let c = parts.case {
                segments.append(OmniL10n.text(zh: "盒\(c)", en: "C\(c)", language: lang))
            }
            if !segments.isEmpty {
                return segments.joined(separator: "·")
            }
        }
        if let mv = dev.voltageMv {
            return "\(mv)mV"
        }
        if dev.presence == .asleep {
            return OmniL10n.text(zh: "浅休眠", en: "Asleep", language: lang)
        }
        return nil
    }

    private func percentageColor(for dev: UnifiedDeviceSnapshot) -> Color {
        if !dev.hasKnownReading || dev.presence == .offline || dev.isStale {
            return .secondary
        }
        if dev.chargingState != .charging && dev.capacityPct <= 20 {
            return AppleDesignTokens.batteryTint(
                percentage: dev.capacityPct,
                chargingState: dev.chargingState,
                presence: dev.presence,
                isStale: dev.isStale,
                hasKnownReading: dev.hasKnownReading
            )
        }
        return .primary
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
                Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.08),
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

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: OmniBatteryWidgetConfigurationIntent.self,
            provider: OmniBatteryTimelineProvider()
        ) { entry in
            OmniBatteryWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("OmniBattery 电量 / Batteries")
        .description("原生控制中心风格全设备电量圆环与进度条，支持右键编辑小组件筛选类别或置顶外设。 Apple-style battery rings & bars with Edit Widget filtering.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - Xcode Canvas Previews

#Preview("Small — 2×2 Rings", as: .systemSmall) {
    OmniBatteryWidget()
} timeline: {
    OmniBatteryTimelineEntry(
        date: .now,
        snapshot: UnifiedSnapshot(
            schemaVersion: UnifiedSnapshot.currentSchemaVersion,
            generatedAtUnix: UInt64(Date().timeIntervalSince1970),
            hostName: "Mac mini M4",
            devices: AppleDesignTokens.showcaseDevices(language: .zhHans)
        ),
        configuration: OmniBatteryWidgetConfigurationIntent(),
        activeFilterBadge: nil,
        language: .zhHans
    )
}

#Preview("Medium — 4-Ring Strip (EN)", as: .systemMedium) {
    OmniBatteryWidget()
} timeline: {
    OmniBatteryTimelineEntry(
        date: .now,
        snapshot: UnifiedSnapshot(
            schemaVersion: UnifiedSnapshot.currentSchemaVersion,
            generatedAtUnix: UInt64(Date().timeIntervalSince1970),
            hostName: "Mac mini M4",
            devices: AppleDesignTokens.showcaseDevices(language: .en)
        ),
        configuration: OmniBatteryWidgetConfigurationIntent(focusMode: .wireless24GOnly),
        activeFilterBadge: "2.4G",
        language: .en
    )
}

#Preview("Large — 7-Device Bento", as: .systemLarge) {
    OmniBatteryWidget()
} timeline: {
    OmniBatteryTimelineEntry(
        date: .now,
        snapshot: UnifiedSnapshot(
            schemaVersion: UnifiedSnapshot.currentSchemaVersion,
            generatedAtUnix: UInt64(Date().timeIntervalSince1970),
            hostName: "Mac mini M4",
            devices: AppleDesignTokens.showcaseDevices(language: .zhHans)
        ),
        configuration: OmniBatteryWidgetConfigurationIntent(),
        activeFilterBadge: nil,
        language: .zhHans
    )
}
