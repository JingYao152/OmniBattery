import AppKit
import SwiftUI

/// Primary Apple Control-Center-style Liquid Glass popover presenting an adaptive unified spotlight
/// & segmented filter deck (`overviewDeck`), high-density `AppleGlassDeviceCard` rows with sheet-free
/// in-place inline alias editing, native `.contextMenu` actions, and a collapsible hidden-device tray.
///
/// Remains strictly sheet-free at `340pt` Control Center width, keeps `headerBar` trailing chrome
/// restricted exclusively to `arrow.clockwise` (`⌘R`), runs on `@MainActor` as a SwiftUI `View`,
/// and coordinates with `DevicePresentationPreferences` and `PinnedMenuBarStatusController`.
struct MenuBarPopoverView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// Reactive hardware battery dashboard store injected from `OmniBatteryApp`.
    @Bindable var store: BatteryDashboardStore
    /// Observable user presentation preferences (pinned menu bar items, custom aliases, hidden devices).
    @Bindable var preferences: DevicePresentationPreferences
    /// Observable bilingual localization controller enabling instant restart-free switching.
    @Bindable var l10n: OmniL10n

    @State private var selectedFilter: DeviceFilterCategory = .all
    @State private var isHiddenSectionExpanded = false
    @State private var expandedDeviceIDs: Set<String> = []
    @State private var isOptionPeekActive = false
    @State private var keyEventMonitor: PopoverKeyboardMonitor?
    @State private var renamingDeviceID: String?
    @State private var hoveredRingDeviceID: String?
    @State private var toastMessage: String?
    @State private var toastDismissTask: Task<Void, Never>?

    /// Creates the Liquid Glass Control Center menu bar popover view.
    ///
    /// - Parameters:
    ///   - store: Reactive battery dashboard store.
    ///   - preferences: Presentation preference store (defaults to `.shared`).
    ///   - l10n: Observable localization controller (defaults to `.shared`).
    init(
        store: BatteryDashboardStore,
        preferences: DevicePresentationPreferences = .shared,
        l10n: OmniL10n = .shared
    ) {
        self.store = store
        self.preferences = preferences
        self.l10n = l10n
    }

    private var lang: ResolvedLanguage {
        l10n.resolved
    }

    private var allDevices: [UnifiedDeviceSnapshot] {
        store.snapshot.devices
    }

    private var visibleDevices: [UnifiedDeviceSnapshot] {
        let visible = allDevices.filter { !preferences.isHidden($0.id) }
        return visible.sorted { lhs, rhs in
            let lhsPinIdx = preferences.pinnedDeviceIDs.firstIndex(of: lhs.id)
            let rhsPinIdx = preferences.pinnedDeviceIDs.firstIndex(of: rhs.id)
            switch (lhsPinIdx, rhsPinIdx) {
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
    }

    private var hiddenDevices: [UnifiedDeviceSnapshot] {
        allDevices.filter { preferences.isHidden($0.id) }
    }

    private var filteredVisibleDevices: [UnifiedDeviceSnapshot] {
        visibleDevices.filter { selectedFilter.matches($0) }
    }

    private var availableFilters: [DeviceFilterCategory] {
        var result: [DeviceFilterCategory] = [.all]
        for category in DeviceFilterCategory.allCases where category != .all {
            if visibleDevices.contains(where: { category.matches($0) }) || selectedFilter == category {
                result.append(category)
            }
        }
        return result
    }

    private var lowBatteryCount: Int {
        visibleDevices.filter {
            $0.hasKnownReading
                && $0.presence != .offline
                && $0.chargingState != .charging
                && $0.capacityPct <= 20
        }.count
    }

    private var chargingCount: Int {
        visibleDevices.filter {
            $0.hasKnownReading
                && $0.presence != .offline
                && !$0.isStale
                && $0.chargingState == .charging
        }.count
    }

    private var activePinnedCount: Int {
        visibleDevices.filter { preferences.isPinned($0.id) }.count
    }

    private var shouldShowRings: Bool {
        PopoverDensityPlanner.shouldShowFeaturedRings(visibleDeviceCount: visibleDevices.count)
    }

    private var shouldShowFilters: Bool {
        PopoverDensityPlanner.shouldShowCategoryFilters(
            visibleDeviceCount: visibleDevices.count,
            availableFilterCount: availableFilters.count,
            selectedFilter: selectedFilter
        )
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 8.5) {
                headerBar

                if store.useShowcasePreview {
                    showcaseActiveBanner
                }

                if shouldShowRings || shouldShowFilters {
                    overviewDeck
                }

                deviceCardsSection

                if !hiddenDevices.isEmpty {
                    hiddenDevicesSection
                }

                footerBar
            }
            .padding(AppleDesignTokens.modulePadding)
            .frame(width: AppleDesignTokens.popoverWidth)

            if let toastMessage {
                toastBanner(toastMessage)
                    .padding(.bottom, 34)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear {
            syncPinnedStatusBar()
            installKeyboardMonitor()
        }
        .onDisappear {
            toastDismissTask?.cancel()
            toastDismissTask = nil
            renamingDeviceID = nil
            isOptionPeekActive = false
            keyEventMonitor?.stop()
            keyEventMonitor = nil
        }
        .onChange(of: store.snapshot.devices) { _, _ in
            syncPinnedStatusBar()
            reconcileActiveRenameTarget()
        }
        .onChange(of: preferences.pinnedDeviceIDs) { _, _ in
            syncPinnedStatusBar()
        }
        .onChange(of: preferences.customAliases) { _, _ in
            syncPinnedStatusBar()
        }
        .onChange(of: preferences.hiddenDeviceIDs) { _, _ in
            syncPinnedStatusBar()
            reconcileActiveRenameTarget()
        }
        .onChange(of: selectedFilter) { _, _ in
            reconcileActiveRenameTarget()
        }
        .onChange(of: isHiddenSectionExpanded) { _, _ in
            reconcileActiveRenameTarget()
        }
        .onChange(of: l10n.language) { _, _ in
            syncPinnedStatusBar()
            if store.useShowcasePreview {
                Task { await store.refreshNow(userInitiated: false) }
            }
        }
    }

    // MARK: - Compact Liquid Glass Control Center Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text(l10n.text(zh: "设备电量", en: "Batteries"))
                        .font(.system(size: 13.5, weight: .semibold))

                    if lowBatteryCount > 0 {
                        AppleMicroPill(
                            l10n.text(zh: "\(lowBatteryCount) 低电", en: "\(lowBatteryCount) Low"),
                            systemImage: "exclamationmark.circle.fill",
                            tint: Color(nsColor: .systemOrange),
                            isTintedBackground: true
                        )
                    } else if chargingCount > 0 {
                        AppleMicroPill(
                            l10n.text(zh: "\(chargingCount) 充电", en: "\(chargingCount) Charging"),
                            systemImage: "bolt.fill",
                            tint: Color(nsColor: .systemGreen),
                            isTintedBackground: true
                        )
                    }

                    if activePinnedCount > 0 {
                        AppleMicroPill(
                            l10n.text(zh: "置顶 \(activePinnedCount)", en: "Pin \(activePinnedCount)"),
                            systemImage: "pin.fill",
                            tint: Color.accentColor,
                            isTintedBackground: true
                        )
                    }
                }

                Text(subtitleText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            HeaderIconButton(
                systemImage: "arrow.clockwise",
                isActive: false,
                isSpinning: store.isRefreshing && !reduceMotion,
                helpText: l10n.text(zh: "立即刷新全部通道 (⌘R)", en: "Refresh All Channels (⌘R)"),
                shortcutKey: "r"
            ) {
                Task { await store.refreshNow(userInitiated: true) }
            }
        }
    }

    private var showcaseActiveBanner: some View {
        AppleGlassSurface(
            cornerRadius: AppleDesignTokens.recessedCornerRadius,
            isHighlighted: true,
            style: .recessed,
            accentTint: Color.accentColor
        ) {
            HStack(spacing: 7) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(
                    l10n.text(
                        zh: "演示数据预览中（非真机电量）",
                        en: "Viewing Showcase Demo Data"
                    )
                )
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)

                Spacer(minLength: 4)

                Button(l10n.text(zh: "切回真机", en: "Exit Demo")) {
                    store.useShowcasePreview = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .focusEffectDisabled()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5.5)
        }
    }

    private var subtitleText: String {
        if store.useShowcasePreview {
            return l10n.text(
                zh: "Liquid Glass 预览 · \(visibleDevices.count) 台设备",
                en: "Liquid Glass Preview · \(visibleDevices.count) \(visibleDevices.count == 1 ? "Device" : "Devices")"
            )
        }
        return l10n.text(
            zh: "\(store.snapshot.hostName) · \(visibleDevices.count) 台外设",
            en: "\(store.snapshot.hostName) · \(visibleDevices.count) \(visibleDevices.count == 1 ? "Device" : "Devices")"
        )
    }

    // MARK: - Unified Liquid Glass Spotlight & Segmented Filter Deck

    private var overviewDeck: some View {
        AppleGlassSurface {
            VStack(alignment: .leading, spacing: 0) {
                if shouldShowRings {
                    spotlightRingsRow
                        .padding(.top, 8)
                        .padding(.bottom, shouldShowFilters ? 7 : 8)
                        .padding(.horizontal, 6)
                }

                if shouldShowRings && shouldShowFilters {
                    Rectangle()
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06))
                        .frame(height: AppleDesignTokens.hairlineWidth)
                        .padding(.horizontal, 8)
                }

                if shouldShowFilters {
                    segmentedFilterRail
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5.5)
                }
            }
        }
    }

    private var spotlightRingsRow: some View {
        HStack(spacing: 3) {
            ForEach(Array(visibleDevices.prefix(4))) { dev in
                let resolvedName = preferences.resolvedName(for: dev)
                let shortLabel = AppleDesignTokens.compactRingLabel(for: resolvedName)
                let pinned = preferences.isPinned(dev.id)
                let isSelectedRing = expandedDeviceIDs.contains(dev.id)
                let isHoveredRing = hoveredRingDeviceID == dev.id
                let dimmed = !dev.hasKnownReading || dev.presence == .offline || dev.isStale || dev.presence == .asleep

                VStack(spacing: 3.5) {
                    AppleBatteryRingGauge(
                        device: dev,
                        diameter: 39,
                        lineWidth: 3.7,
                        displayNameOverride: resolvedName,
                        language: lang
                    )

                    HStack(spacing: 2) {
                        if pinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 7, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                        Text(dev.hasKnownReading ? "\(dev.capacityPct)%" : "—")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(dimmed ? .secondary : .primary)
                    }

                    Text(shortLabel)
                        .font(.system(size: 9.5, weight: isSelectedRing ? .semibold : .regular))
                        .foregroundStyle(isSelectedRing ? Color.accentColor : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 68)
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
                .background {
                    if isSelectedRing || isHoveredRing {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(
                                isSelectedRing
                                    ? Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.10)
                                    : Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045)
                            )
                    }
                }
                .contentShape(Rectangle())
                .onHover { hovering in
                    hoveredRingDeviceID = hovering ? dev.id : (hoveredRingDeviceID == dev.id ? nil : hoveredRingDeviceID)
                }
                .onTapGesture {
                    toggleCardExpansion(for: dev.id)
                }
                .contextMenu {
                    deviceContextMenuItems(for: dev, isHidden: false)
                }
            }
        }
    }

    private var segmentedFilterRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(availableFilters) { category in
                    let count = visibleDevices.filter { category.matches($0) }.count
                    let isSelected = selectedFilter == category
                    SegmentedFilterPill(
                        category: category,
                        title: category.title(for: lang),
                        count: count,
                        isSelected: isSelected
                    ) {
                        if reduceMotion {
                            selectedFilter = category
                        } else {
                            withAnimation(.snappy(duration: 0.16)) {
                                selectedFilter = category
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 1)
        }
    }

    // MARK: - Compact Device Cards List & Empty States

    @ViewBuilder
    private var deviceCardsSection: some View {
        if allDevices.isEmpty {
            AppleGlassSurface {
                VStack(spacing: 7) {
                    Image(systemName: "battery.100percent.bolt")
                        .font(.system(size: 24, weight: .light))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                    Text(l10n.text(zh: "暂未检测到活动电量快照", en: "No Active Battery Readings"))
                        .font(.system(size: 12, weight: .medium))
                    Text(
                        l10n.text(
                            zh: "移动 2.4G 鼠标唤醒接收器，或点击下方预览多设备布局。",
                            en: "Move your 2.4G mouse to wake its receiver, or preview the demo layout below."
                        )
                    )
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    Button(l10n.text(zh: "预览多设备演示布局", en: "Preview Demo Layout")) {
                        store.useShowcasePreview = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .focusEffectDisabled()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .padding(.horizontal, 12)
            }
        } else if visibleDevices.isEmpty {
            AppleGlassSurface {
                VStack(spacing: 7) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 20, weight: .light))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                    Text(
                        l10n.text(
                            zh: "全部 \(hiddenDevices.count) 台设备已隐藏",
                            en: "All \(hiddenDevices.count) Devices Hidden"
                        )
                    )
                    .font(.system(size: 12, weight: .medium))
                    Button(l10n.text(zh: "恢复显示全部设备", en: "Show All Devices")) {
                        if let activeID = renamingDeviceID, preferences.isHidden(activeID) {
                            exitInlineRename()
                        }
                        preferences.unhideAll()
                        selectedFilter = .all
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .focusEffectDisabled()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .padding(.horizontal, 12)
            }
        } else if filteredVisibleDevices.isEmpty {
            AppleGlassSurface(style: .recessed) {
                HStack(spacing: 9) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(
                            l10n.text(
                                zh: "「\(selectedFilter.title(for: lang))」暂无匹配设备",
                                en: "No Devices in “\(selectedFilter.title(for: lang))”"
                            )
                        )
                        .font(.system(size: 11.5, weight: .medium))
                        Text(
                            l10n.text(
                                zh: "切换筛选分类或查看全部设备。",
                                en: "Choose another filter or view all devices."
                            )
                        )
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(l10n.text(zh: "全部", en: "All")) {
                        selectedFilter = .all
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .focusEffectDisabled()
                }
                .padding(10)
            }
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 5.5) {
                    ForEach(filteredVisibleDevices) { dev in
                        AppleGlassDeviceCard(
                            device: dev,
                            displayNameOverride: preferences.resolvedName(for: dev),
                            isPinned: preferences.isPinned(dev.id),
                            isHiddenDevice: false,
                            isExpanded: expandedDeviceIDs.contains(dev.id) || isOptionPeekActive,
                            macDiagnostics: macDiagnosticsSummary(for: dev),
                            historySamples: store.historySamples(for: dev),
                            dischargeEstimate: store.dischargeEstimate(for: dev),
                            onToggleExpand: {
                                toggleCardExpansion(for: dev.id)
                            },
                            actions: cardActions(for: dev, isHidden: false),
                            isRenaming: renamingDeviceID == dev.id,
                            currentAlias: preferences.customAlias(for: dev.id),
                            recognizedName: preferences.recognizedNameSuggestion(for: dev),
                            onCommitRename: { newAlias in
                                commitInlineRename(newAlias, for: dev)
                            },
                            onCancelRename: {
                                exitInlineRename()
                            },
                            language: lang
                        )
                    }
                }
            }
            .frame(maxHeight: hiddenDevices.isEmpty ? 336 : 276)
        }
    }

    // MARK: - Hidden Devices Collapsible Recessed Tray

    private var hiddenDevicesSection: some View {
        AppleGlassSurface(
            cornerRadius: AppleDesignTokens.recessedCornerRadius,
            style: .recessed
        ) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Button {
                        if reduceMotion {
                            isHiddenSectionExpanded.toggle()
                        } else {
                            withAnimation(.snappy(duration: 0.18)) {
                                isHiddenSectionExpanded.toggle()
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .rotationEffect(.degrees(isHiddenSectionExpanded ? 90 : 0))
                                .foregroundStyle(.secondary)
                            Image(systemName: "eye.slash")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text(l10n.text(zh: "已隐藏设备", en: "Hidden Devices"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            AppleMicroPill("\(hiddenDevices.count)")
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()

                    Button(l10n.text(zh: "全部恢复", en: "Show All")) {
                        if let activeID = renamingDeviceID, preferences.isHidden(activeID) {
                            exitInlineRename()
                        }
                        preferences.unhideAll()
                        isHiddenSectionExpanded = false
                        showToast(l10n.text(zh: "已恢复显示全部隐藏设备", en: "Restored all hidden devices"))
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                }

                if isHiddenSectionExpanded {
                    VStack(spacing: 5) {
                        ForEach(hiddenDevices) { dev in
                            AppleGlassDeviceCard(
                                device: dev,
                                displayNameOverride: preferences.resolvedName(for: dev),
                                isPinned: false,
                                isHiddenDevice: true,
                                isExpanded: expandedDeviceIDs.contains(dev.id) || isOptionPeekActive,
                                macDiagnostics: macDiagnosticsSummary(for: dev),
                                historySamples: store.historySamples(for: dev),
                                dischargeEstimate: store.dischargeEstimate(for: dev),
                                onToggleExpand: {
                                    toggleCardExpansion(for: dev.id)
                                },
                                actions: cardActions(for: dev, isHidden: true),
                                isRenaming: renamingDeviceID == dev.id,
                                currentAlias: preferences.customAlias(for: dev.id),
                                recognizedName: preferences.recognizedNameSuggestion(for: dev),
                                onCommitRename: { newAlias in
                                    commitInlineRename(newAlias, for: dev)
                                },
                                onCancelRename: {
                                    exitInlineRename()
                                },
                                language: lang
                            )
                        }
                    }
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6.5)
        }
    }

    // MARK: - Minimal Translucent Footer

    private var footerBar: some View {
        HStack {
            Button {
                openPreferencesWindow()
            } label: {
                Label(l10n.text(zh: "设置…", en: "Settings…"), systemImage: "gearshape")
                    .font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .foregroundStyle(.secondary)
            .keyboardShortcut(",", modifiers: .command)
            .help(l10n.text(zh: "打开偏好设置 (⌘,)", en: "Open Settings (⌘,)"))

            Spacer()

            Text(
                renamingDeviceID != nil
                    ? l10n.text(zh: "⏎ 保存别名 · Esc 取消", en: "⏎ Save · Esc Cancel")
                    : (isOptionPeekActive
                        ? l10n.text(zh: "⌥ 硬件遥测透视中", en: "⌥ Telemetry Active")
                        : l10n.text(zh: "点击或按住 ⌥ 查看详情", en: "Click or hold ⌥ for details"))
            )
            .font(.system(size: 9.5, weight: (isOptionPeekActive || renamingDeviceID != nil) ? .medium : .regular))
            .foregroundStyle((isOptionPeekActive || renamingDeviceID != nil) ? Color.accentColor : .secondary.opacity(0.75))
            .lineLimit(1)

            Spacer()

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Text(l10n.text(zh: "退出", en: "Quit"))
                    .font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .foregroundStyle(.secondary)
            .keyboardShortcut("q", modifiers: .command)
            .help(l10n.text(zh: "退出 OmniBattery (⌘Q)", en: "Quit OmniBattery (⌘Q)"))
        }
        .padding(.top, 1)
    }

    // MARK: - Progressive Disclosure & Keyboard Helpers

    private func toggleCardExpansion(for deviceID: String) {
        let mutate = {
            if expandedDeviceIDs.contains(deviceID) {
                expandedDeviceIDs.remove(deviceID)
            } else {
                expandedDeviceIDs.insert(deviceID)
            }
        }
        if reduceMotion {
            mutate()
        } else {
            withAnimation(.snappy(duration: 0.17)) {
                mutate()
            }
        }
    }

    private func macDiagnosticsSummary(for device: UnifiedDeviceSnapshot) -> AppleMacDiagnosticsSummary? {
        guard device.category == .mac else { return nil }
        if store.useShowcasePreview {
            return .showcaseSample
        }
        guard let diag = store.macBatteryDiagnostics else { return nil }
        return AppleMacDiagnosticsSummary(
            healthPercent: diag.healthPercent,
            cycleCount: diag.cycleCount,
            nominalChargeCapacityMah: diag.nominalChargeCapacityMah,
            designCapacityMah: diag.designCapacityMah,
            adapterWatts: diag.adapterWatts,
            isExternalConnected: diag.isExternalConnected
        )
    }

    private func installKeyboardMonitor() {
        keyEventMonitor?.stop()
        let monitor = PopoverKeyboardMonitor()
        monitor.start(
            onOptionChanged: { held in
                if renamingDeviceID != nil {
                    if isOptionPeekActive {
                        isOptionPeekActive = false
                    }
                    return
                }
                guard held != isOptionPeekActive else { return }
                if reduceMotion {
                    isOptionPeekActive = held
                } else {
                    withAnimation(.snappy(duration: 0.14)) {
                        isOptionPeekActive = held
                    }
                }
            },
            onEscapePressed: {
                if renamingDeviceID != nil {
                    exitInlineRename()
                    return true
                }
                guard !expandedDeviceIDs.isEmpty || isHiddenSectionExpanded else {
                    return false
                }
                if reduceMotion {
                    expandedDeviceIDs.removeAll()
                    isHiddenSectionExpanded = false
                } else {
                    withAnimation(.snappy(duration: 0.16)) {
                        expandedDeviceIDs.removeAll()
                        isHiddenSectionExpanded = false
                    }
                }
                return true
            },
            onOpenSettings: {
                openPreferencesWindow()
                return true
            }
        )
        keyEventMonitor = monitor
    }

    private func openPreferencesWindow() {
        exitInlineRename()
        let dismissAction = dismiss
        SettingsWindowController.shared.show(
            rootView: SettingsView(store: store, preferences: preferences, l10n: l10n),
            l10n: l10n,
            dismissPopover: {
                dismissAction()
            }
        )
    }

    private func beginInlineRename(for device: UnifiedDeviceSnapshot) {
        let mutate = {
            isOptionPeekActive = false
            if preferences.isHidden(device.id) {
                isHiddenSectionExpanded = true
            } else if selectedFilter != .all && !selectedFilter.matches(device) {
                selectedFilter = .all
            }
            renamingDeviceID = device.id
        }
        if reduceMotion {
            mutate()
        } else {
            withAnimation(.snappy(duration: 0.18)) {
                mutate()
            }
        }
    }

    private func exitInlineRename() {
        guard renamingDeviceID != nil else { return }
        if reduceMotion {
            renamingDeviceID = nil
        } else {
            withAnimation(.snappy(duration: 0.16)) {
                renamingDeviceID = nil
            }
        }
    }

    private func isDeviceRenderedForRename(_ deviceID: String) -> Bool {
        if filteredVisibleDevices.contains(where: { $0.id == deviceID }) {
            return true
        }
        if isHiddenSectionExpanded && hiddenDevices.contains(where: { $0.id == deviceID }) {
            return true
        }
        return false
    }

    private func reconcileActiveRenameTarget() {
        guard let activeRenameID = renamingDeviceID else { return }
        if !isDeviceRenderedForRename(activeRenameID) {
            renamingDeviceID = nil
        }
    }

    private func commitInlineRename(_ newAlias: String?, for device: UnifiedDeviceSnapshot) {
        let hadAlias = !preferences.customAlias(for: device.id)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
        preferences.setAlias(newAlias, for: device.id)
        exitInlineRename()
        let trimmed = newAlias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            if hadAlias {
                showToast(
                    l10n.text(
                        zh: "已恢复原始名称「\(device.displayName)」",
                        en: "Restored “\(device.displayName)”"
                    )
                )
            }
        } else {
            let effective = preferences.resolvedName(for: device)
            showToast(
                l10n.text(
                    zh: "已将设备名称更新为「\(effective)」",
                    en: "Renamed to “\(effective)”"
                )
            )
        }
    }

    // MARK: - Context Menu & Action Helpers

    private func cardActions(for device: UnifiedDeviceSnapshot, isHidden: Bool) -> AppleDeviceCardActions {
        AppleDeviceCardActions(
            onTogglePin: {
                let wasPinned = preferences.isPinned(device.id)
                preferences.togglePin(for: device.id)
                let name = preferences.resolvedName(for: device)
                showToast(
                    wasPinned
                        ? l10n.text(zh: "已取消固定「\(name)」", en: "Unpinned “\(name)”")
                        : l10n.text(zh: "已固定「\(name)」到菜单栏", en: "Pinned “\(name)” to Menu Bar")
                )
            },
            onRename: {
                beginInlineRename(for: device)
            },
            onToggleHide: {
                if renamingDeviceID == device.id {
                    exitInlineRename()
                }
                let name = preferences.resolvedName(for: device)
                preferences.setHidden(!isHidden, for: device.id)
                showToast(
                    isHidden
                        ? l10n.text(zh: "已恢复显示「\(name)」", en: "Showing “\(name)”")
                        : l10n.text(zh: "已隐藏「\(name)」", en: "Hidden “\(name)”")
                )
            },
            onCopyDiagnostics: {
                copyDiagnostics(for: device)
            }
        )
    }

    @ViewBuilder
    private func deviceContextMenuItems(for device: UnifiedDeviceSnapshot, isHidden: Bool) -> some View {
        let actions = cardActions(for: device, isHidden: isHidden)
        let pinned = preferences.isPinned(device.id)

        if !isHidden {
            Button {
                actions.onTogglePin()
            } label: {
                Label(
                    pinned
                        ? l10n.text(zh: "取消固定菜单栏", en: "Unpin from Menu Bar")
                        : l10n.text(zh: "固定到菜单栏", en: "Pin to Menu Bar"),
                    systemImage: pinned ? "pin.slash" : "pin"
                )
            }
        }

        Button {
            actions.onRename()
        } label: {
            Label(l10n.text(zh: "自定义设备别名", en: "Rename Device"), systemImage: "pencil")
        }

        Button {
            actions.onToggleHide()
        } label: {
            Label(
                isHidden
                    ? l10n.text(zh: "取消隐藏设备", en: "Show Device")
                    : l10n.text(zh: "隐藏此设备", en: "Hide Device"),
                systemImage: isHidden ? "eye" : "eye.slash"
            )
        }

        Divider()

        Button {
            actions.onCopyDiagnostics()
        } label: {
            Label(l10n.text(zh: "复制单设备诊断信息", en: "Copy Diagnostics"), systemImage: "doc.on.doc")
        }
    }

    private func copyDiagnostics(for device: UnifiedDeviceSnapshot) {
        let resolvedName = preferences.resolvedName(for: device)
        let summary = AppleDesignTokens.diagnosticSummary(
            for: device,
            resolvedName: resolvedName,
            macDiagnostics: macDiagnosticsSummary(for: device),
            language: lang
        )
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(summary, forType: .string)
        showToast(
            l10n.text(
                zh: "已复制「\(resolvedName)」诊断信息",
                en: "Copied diagnostics for “\(resolvedName)”"
            )
        )
    }

    private func showToast(_ message: String) {
        toastDismissTask?.cancel()
        if reduceMotion {
            toastMessage = message
        } else {
            withAnimation(.snappy(duration: 0.2)) {
                toastMessage = message
            }
        }
        toastDismissTask = Task {
            try? await Task.sleep(for: .seconds(2.1))
            guard !Task.isCancelled else { return }
            if reduceMotion {
                toastMessage = nil
            } else {
                withAnimation(.easeOut(duration: 0.2)) {
                    toastMessage = nil
                }
            }
        }
    }

    private func toastBanner(_ message: String) -> some View {
        AppleGlassSurface(
            cornerRadius: 16,
            isHighlighted: true,
            style: .elevated
        ) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(nsColor: .systemGreen))
                Text(message)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
        }
    }

    private func syncPinnedStatusBar() {
        PinnedMenuBarStatusController.shared.sync(
            devices: store.snapshot.devices,
            preferences: preferences
        )
    }
}

/// Scoped `@MainActor` AppKit local keyboard monitor active solely while `MenuBarPopoverView` is open.
///
/// Tracks `⌥` (`Option`) modifier holds for zero-click telemetry peeking and handles `Esc` (`keyCode == 53`)
/// in priority order: exit active inline alias editing first, then collapse expanded drawers and hidden
/// section, before allowing `MenuBarExtra` to dismiss the window.
@MainActor
private final class PopoverKeyboardMonitor {
    private var token: Any?

    func start(
        onOptionChanged: @escaping @MainActor (Bool) -> Void,
        onEscapePressed: @escaping @MainActor () -> Bool,
        onOpenSettings: @escaping @MainActor () -> Bool
    ) {
        stop()
        token = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { event in
            let eventType = event.type
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let optionDown = modifiers.contains(.option)
            let isPureCommand = modifiers == .command
            let charsIgnoringMods = event.charactersIgnoringModifiers
            let keyCode = event.keyCode
            let consumed: Bool = MainActor.assumeIsolated {
                if eventType == .flagsChanged {
                    onOptionChanged(optionDown)
                    return false
                }
                if eventType == .keyDown {
                    if let textView = NSApp.keyWindow?.firstResponder as? NSTextView,
                       textView.hasMarkedText() {
                        return false
                    }
                    if isPureCommand && charsIgnoringMods == "," {
                        return onOpenSettings()
                    }
                    if keyCode == 53 {
                        return onEscapePressed()
                    }
                }
                return false
            }
            return consumed ? nil : event
        }
    }

    func stop() {
        if let token {
            NSEvent.removeMonitor(token)
            self.token = nil
        }
    }
}

/// Circular Liquid Glass header action button with subtle prismatic hover ring feedback.
private struct HeaderIconButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isHovered = false

    let systemImage: String
    let isActive: Bool
    var isSpinning: Bool = false
    let helpText: String
    var shortcutKey: KeyEquivalent? = nil
    let action: () -> Void

    var body: some View {
        let button = Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11.5, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(isActive ? Color.accentColor : .primary)
                .rotationEffect(.degrees(isSpinning ? 360 : 0))
                .animation(
                    isSpinning ? .linear(duration: 0.85).repeatForever(autoreverses: false) : .default,
                    value: isSpinning
                )
                .frame(width: 26, height: 26)
                .background {
                    Circle()
                        .fill(
                            isActive
                                ? Color.accentColor.opacity(0.16)
                                : (isHovered
                                    ? Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.07)
                                    : Color.primary.opacity(reduceTransparency ? 0.0 : (colorScheme == .dark ? 0.05 : 0.03)))
                        )
                }
                .overlay {
                    Circle()
                        .strokeBorder(
                            Color.primary.opacity(isHovered ? 0.16 : 0.07),
                            lineWidth: AppleDesignTokens.hairlineWidth
                        )
                }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { isHovered = $0 }
        .help(helpText)

        if let shortcutKey {
            button.keyboardShortcut(shortcutKey, modifiers: .command)
        } else {
            button
        }
    }
}

/// Sleek segmented filter pill embedded inside the bottom rail of `overviewDeck`, reducing icon
/// noise while highlighting low-battery categories with a semantic status dot.
private struct SegmentedFilterPill: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var isHovered = false

    let category: DeviceFilterCategory
    let title: String
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let shape = Capsule(style: .continuous)
        let isLowCategory = category == .lowBattery
        let isHighContrast = colorSchemeContrast == .increased

        Button(action: action) {
            HStack(spacing: 4) {
                if isLowCategory {
                    Circle()
                        .fill(isSelected ? Color.white : Color(nsColor: .systemOrange))
                        .frame(width: 5.5, height: 5.5)
                } else if isSelected {
                    Image(systemName: category.symbolName)
                        .font(.system(size: 8.5, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                }

                Text(title)
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))

                Text("\(count)")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .opacity(isSelected ? 0.92 : 0.62)
            }
            .foregroundStyle(
                isSelected
                    ? Color.white
                    : (isLowCategory && count > 0 ? Color(nsColor: .systemOrange) : .primary.opacity(0.86))
            )
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background {
                if isSelected {
                    shape.fill(
                        isLowCategory
                            ? Color(nsColor: .systemOrange)
                            : Color.accentColor
                    )
                } else if reduceTransparency {
                    shape.fill(Color(nsColor: .controlBackgroundColor))
                } else {
                    shape.fill(
                        Color.primary.opacity(
                            isHovered
                                ? (colorScheme == .dark ? 0.11 : 0.075)
                                : (colorScheme == .dark ? 0.05 : 0.032)
                        )
                    )
                }
            }
            .overlay {
                shape.strokeBorder(
                    isSelected
                        ? Color.white.opacity(0.24)
                        : Color.primary.opacity(isHighContrast ? 0.28 : (colorScheme == .dark ? 0.10 : 0.06)),
                    lineWidth: AppleDesignTokens.hairlineWidth
                )
            }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { isHovered = $0 }
    }
}

// MARK: - Xcode Canvas Previews

#Preview("MenuBar Popover — Liquid Glass Showcase") {
    let store = BatteryDashboardStore()
    let prefs = DevicePresentationPreferences(
        initial: DevicePresentationSnapshot(
            pinnedDeviceIDs: ["hid:3554:f503:vgn-dragonfly"],
            customAliases: ["hid:3554:f503:vgn-dragonfly": "主力 VGN 鼠标"],
            hiddenDeviceIDs: ["bt:magic-trackpad"]
        ),
        shouldPersist: false
    )
    MenuBarPopoverView(store: store, preferences: prefs)
        .onAppear {
            store.useShowcasePreview = true
        }
}
