import AppKit
import SwiftUI

/// Primary Apple Control-Center-style popover presenting a 4-ring quick summary Bento card,
/// category filter capsules, interactive `AppleGlassDeviceCard` rows with native `.contextMenu`
/// controls, a collapsible hidden-device management section, and one-tap 2.4GHz unknown-device scanning.
///
/// Runs on `@MainActor` as a SwiftUI `View` and coordinates with `DevicePresentationPreferences`
/// and `PinnedMenuBarStatusController`.
struct MenuBarPopoverView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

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
    @State private var showUnknownScanSheet = false
    @State private var renamingDevice: UnifiedDeviceSnapshot?
    @State private var toastMessage: String?
    @State private var toastDismissTask: Task<Void, Never>?

    /// Creates the Control Center menu bar popover view.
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

    private var activePinnedCount: Int {
        visibleDevices.filter { preferences.isPinned($0.id) }.count
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 11) {
                headerBar

                if store.useShowcasePreview {
                    showcaseActiveBanner
                }

                if PopoverDensityPlanner.shouldShowFeaturedRings(visibleDeviceCount: visibleDevices.count) {
                    featuredRingsStrip
                }

                if PopoverDensityPlanner.shouldShowCategoryFilters(
                    visibleDeviceCount: visibleDevices.count,
                    availableFilterCount: availableFilters.count,
                    selectedFilter: selectedFilter
                ) {
                    categoryFilterStrip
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
                    .padding(.bottom, 36)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $showUnknownScanSheet) {
            UnknownDeviceScanSheet(
                preferences: preferences,
                l10n: l10n,
                isShowcasePreview: store.useShowcasePreview,
                driver: makeUnknownScanDriver()
            )
        }
        .sheet(item: $renamingDevice) { device in
            DeviceAliasEditorSheet(
                device: device,
                currentAlias: preferences.customAlias(for: device.id),
                l10n: l10n,
                onSave: { newAlias in
                    preferences.setAlias(newAlias, for: device.id)
                    let effective = preferences.resolvedName(for: device)
                    showToast(
                        l10n.text(
                            zh: "已将设备名称更新为「\(effective)」",
                            en: "Renamed to “\(effective)”"
                        )
                    )
                }
            )
        }
        .onAppear {
            syncPinnedStatusBar()
            installKeyboardMonitor()
        }
        .onDisappear {
            toastDismissTask?.cancel()
            toastDismissTask = nil
            isOptionPeekActive = false
            keyEventMonitor?.stop()
            keyEventMonitor = nil
        }
        .onChange(of: store.snapshot.devices) { _, _ in
            syncPinnedStatusBar()
        }
        .onChange(of: preferences.pinnedDeviceIDs) { _, _ in
            syncPinnedStatusBar()
        }
        .onChange(of: preferences.customAliases) { _, _ in
            syncPinnedStatusBar()
        }
        .onChange(of: preferences.hiddenDeviceIDs) { _, _ in
            syncPinnedStatusBar()
        }
        .onChange(of: l10n.language) { _, _ in
            syncPinnedStatusBar()
            if store.useShowcasePreview {
                Task { await store.refreshNow(userInitiated: false) }
            }
        }
    }

    // MARK: - Control Center Top Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(l10n.text(zh: "设备电量", en: "Batteries"))
                        .font(.system(size: 14, weight: .semibold))
                    if lowBatteryCount > 0 {
                        AppleMicroPill(
                            l10n.text(zh: "\(lowBatteryCount) 低电量", en: "\(lowBatteryCount) Low"),
                            tint: Color(nsColor: .systemOrange),
                            isTintedBackground: true
                        )
                    }
                    if activePinnedCount > 0 {
                        AppleMicroPill(
                            l10n.text(zh: "固定 \(activePinnedCount)", en: "Pinned \(activePinnedCount)"),
                            systemImage: "pin.fill",
                            tint: Color.accentColor,
                            isTintedBackground: true
                        )
                    }
                }
                Text(subtitleText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            HeaderIconButton(
                systemImage: "sensor.tag.radiowaves.forward.fill",
                isActive: showUnknownScanSheet,
                helpText: l10n.text(
                    zh: "30 秒未知 2.4G 接收器特征扫描向导",
                    en: "30-Second Unknown 2.4G Receiver Scanner"
                )
            ) {
                showUnknownScanSheet = true
            }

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
            style: .recessed
        ) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(
                    l10n.text(
                        zh: "演示数据预览中（非真机电量）",
                        en: "Viewing Showcase Demo Data"
                    )
                )
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)

                Spacer(minLength: 4)

                Button(l10n.text(zh: "切回真机", en: "Exit Demo")) {
                    store.useShowcasePreview = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
    }

    private var subtitleText: String {
        if store.useShowcasePreview {
            return l10n.text(
                zh: "Apple HIG 设计预览 · \(visibleDevices.count) 台展示设备",
                en: "Apple HIG Preview · \(visibleDevices.count) Showcase \(visibleDevices.count == 1 ? "Device" : "Devices")"
            )
        }
        return l10n.text(
            zh: "\(store.snapshot.hostName) · \(visibleDevices.count) 台外设",
            en: "\(store.snapshot.hostName) · \(visibleDevices.count) \(visibleDevices.count == 1 ? "Device" : "Devices")"
        )
    }

    // MARK: - Iconic Apple 4-Ring Bento Strip

    private var featuredRingsStrip: some View {
        AppleGlassSurface {
            HStack(spacing: 0) {
                ForEach(Array(visibleDevices.prefix(4))) { dev in
                    let resolvedName = preferences.resolvedName(for: dev)
                    let pinned = preferences.isPinned(dev.id)
                    let isSelectedRing = expandedDeviceIDs.contains(dev.id)
                    let dimmed = !dev.hasKnownReading || dev.presence == .offline || dev.isStale || dev.presence == .asleep
                    VStack(spacing: 5) {
                        AppleBatteryRingGauge(
                            device: dev,
                            diameter: 45,
                            lineWidth: 4.4,
                            displayNameOverride: resolvedName,
                            language: lang
                        )
                        HStack(spacing: 2) {
                            if pinned {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 7.5, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                            Text(dev.hasKnownReading ? "\(dev.capacityPct)%" : "—")
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(dimmed ? .secondary : .primary)
                        }
                        Text(resolvedName)
                            .font(.system(size: 10, weight: isSelectedRing ? .semibold : .regular))
                            .foregroundStyle(isSelectedRing ? Color.accentColor : .secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: 68)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        toggleCardExpansion(for: dev.id)
                    }
                    .contextMenu {
                        deviceContextMenuItems(for: dev, isHidden: false)
                    }
                }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 6)
        }
    }

    // MARK: - Category Filter Capsule Strip

    private var categoryFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(availableFilters) { category in
                    let count = visibleDevices.filter { category.matches($0) }.count
                    let isSelected = selectedFilter == category
                    FilterCapsuleButton(
                        title: category.title(for: lang),
                        systemImage: category.symbolName,
                        count: count,
                        isSelected: isSelected
                    ) {
                        if reduceMotion {
                            selectedFilter = category
                        } else {
                            withAnimation(.snappy(duration: 0.18)) {
                                selectedFilter = category
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 1)
            .padding(.vertical, 1)
        }
    }

    // MARK: - Device Detail Rows / Empty States

    @ViewBuilder
    private var deviceCardsSection: some View {
        if allDevices.isEmpty {
            AppleGlassSurface {
                VStack(spacing: 8) {
                    Image(systemName: "battery.100percent.bolt")
                        .font(.system(size: 26, weight: .light))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                    Text(l10n.text(zh: "暂未检测到活动电量快照", en: "No Active Battery Readings"))
                        .font(.system(size: 12.5, weight: .medium))
                    Text(
                        l10n.text(
                            zh: "移动 2.4G 鼠标唤醒接收器，或点击下方按钮预览多设备演示布局。",
                            en: "Move your 2.4G mouse to wake its receiver, or preview the multi-device demo layout below."
                        )
                    )
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button(l10n.text(zh: "预览多设备演示布局", en: "Preview Demo Layout")) {
                        store.useShowcasePreview = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
                .padding(.horizontal, 14)
            }
        } else if visibleDevices.isEmpty {
            AppleGlassSurface {
                VStack(spacing: 8) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 22, weight: .light))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                    Text(
                        l10n.text(
                            zh: "全部 \(hiddenDevices.count) 台设备已隐藏",
                            en: "All \(hiddenDevices.count) Devices Hidden"
                        )
                    )
                        .font(.system(size: 12.5, weight: .medium))
                    Button(l10n.text(zh: "恢复显示全部设备", en: "Show All Devices")) {
                        preferences.unhideAll()
                        selectedFilter = .all
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .padding(.horizontal, 14)
            }
        } else if filteredVisibleDevices.isEmpty {
            AppleGlassSurface(style: .recessed) {
                HStack(spacing: 10) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(
                            l10n.text(
                                zh: "「\(selectedFilter.title(for: lang))」分类暂无匹配设备",
                                en: "No Devices in “\(selectedFilter.title(for: lang))”"
                            )
                        )
                            .font(.system(size: 12, weight: .medium))
                        Text(
                            l10n.text(
                                zh: "切换其他筛选胶囊或查看全部设备。",
                                en: "Choose another filter or view all devices."
                            )
                        )
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(l10n.text(zh: "全部", en: "All")) {
                        selectedFilter = .all
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(11)
            }
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 7) {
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
                            language: lang
                        )
                    }
                }
            }
            .frame(maxHeight: hiddenDevices.isEmpty ? 320 : 260)
        }
    }

    // MARK: - Hidden Devices Collapsible Disclosure Section

    private var hiddenDevicesSection: some View {
        AppleGlassSurface(
            cornerRadius: AppleDesignTokens.recessedCornerRadius,
            style: .recessed
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Button {
                        if reduceMotion {
                            isHiddenSectionExpanded.toggle()
                        } else {
                            withAnimation(.snappy(duration: 0.2)) {
                                isHiddenSectionExpanded.toggle()
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .rotationEffect(.degrees(isHiddenSectionExpanded ? 90 : 0))
                                .foregroundStyle(.secondary)
                            Image(systemName: "eye.slash")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text(l10n.text(zh: "已隐藏设备", en: "Hidden Devices"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            AppleMicroPill("\(hiddenDevices.count)")
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button(l10n.text(zh: "全部恢复", en: "Show All")) {
                        preferences.unhideAll()
                        isHiddenSectionExpanded = false
                        showToast(l10n.text(zh: "已恢复显示全部隐藏设备", en: "Restored all hidden devices"))
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                }

                if isHiddenSectionExpanded {
                    VStack(spacing: 6) {
                        ForEach(hiddenDevices) { dev in
                            HStack(spacing: 6) {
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
                                    language: lang
                                )
                            }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Translucent Action Footer

    private var footerBar: some View {
        HStack {
            SettingsLink {
                Label(l10n.text(zh: "偏好设置…", en: "Settings…"), systemImage: "gearshape")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .keyboardShortcut(",", modifiers: .command)
            .help(l10n.text(zh: "打开偏好设置 (⌘,)", en: "Open Settings (⌘,)"))

            Spacer()

            Text(
                isOptionPeekActive
                    ? l10n.text(zh: "⌥ 硬件遥测透视中", en: "⌥ Hardware Telemetry Active")
                    : l10n.text(zh: "点击卡片或按住 ⌥ 查看详情", en: "Click card or hold ⌥ for details")
            )
            .font(.system(size: 10, weight: isOptionPeekActive ? .medium : .regular))
            .foregroundStyle(isOptionPeekActive ? Color.accentColor : .secondary.opacity(0.75))
            .lineLimit(1)

            Spacer()

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Text(l10n.text(zh: "退出", en: "Quit"))
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .keyboardShortcut("q", modifiers: .command)
            .help(l10n.text(zh: "退出 OmniBattery (⌘Q)", en: "Quit OmniBattery (⌘Q)"))
        }
        .padding(.top, 2)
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
            withAnimation(.snappy(duration: 0.18)) {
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
            }
        )
        keyEventMonitor = monitor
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
                renamingDevice = device
            },
            onToggleHide: {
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
            Label(l10n.text(zh: "自定义设备别名…", en: "Rename Device…"), systemImage: "pencil")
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
        let shape = Capsule(style: .continuous)
        return HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(nsColor: .systemGreen))
            Text(message)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background {
            if reduceTransparency {
                shape.fill(Color(nsColor: .controlBackgroundColor))
            } else {
                shape.fill(.regularMaterial)
            }
        }
        .overlay {
            shape.strokeBorder(
                Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.12),
                lineWidth: AppleDesignTokens.hairlineWidth
            )
        }
        .shadow(color: Color.black.opacity(0.14), radius: 6, x: 0, y: 2)
    }

    private func syncPinnedStatusBar() {
        PinnedMenuBarStatusController.shared.sync(
            devices: store.snapshot.devices,
            preferences: preferences
        )
    }

    private func makeUnknownScanDriver() -> UnknownScanDriver {
        UnknownScanDriver(
            startScan: {
                Self.mapScanResponse(store.startUnknownScan(durationSec: 30))
            },
            pollScan: {
                Self.mapScanResponse(store.pollUnknownScan())
            },
            stopScan: {
                _ = store.stopUnknownScan()
            },
            bindRule: { candidate in
                guard let (vid, pid) = Self.parseVidPidHex(candidate.vidPidHex),
                      let usagePage = Self.parseHexUInt16(candidate.usagePageHex),
                      let reportId = Self.parseHexUInt8(candidate.reportIdHex)
                else {
                    return false
                }
                let usageVal = candidate.usageHex.flatMap(Self.parseHexUInt16)
                let kindRaw = (candidate.reportKind ?? "input").lowercased()
                let isInput = kindRaw != "feature"
                let readLen = candidate.readLength ?? max(candidate.frameBytes.count, candidate.byteOffset + 1)
                let profile = CustomHIDProfile(
                    usagePage: usagePage,
                    usage: (usageVal == 0) ? nil : usageVal,
                    reportKind: isInput ? "input" : "feature",
                    reportId: reportId,
                    readLength: readLen,
                    trigger: isInput ? Array(repeating: 0, count: 17) : nil,
                    byteOffset: candidate.byteOffset
                )
                let resp = store.bindCustomHIDRule(
                    vendorID: vid,
                    productID: pid,
                    deviceLabel: candidate.deviceLabel,
                    profile: profile
                )
                let ok = (resp != nil && resp?.status != .error)
                if ok {
                    await store.refreshNow(userInitiated: false)
                }
                return ok
            },
            removeRule: { boundRule in
                guard let (vid, pid) = Self.parseVidPidHex(boundRule.vidPidHex) else {
                    return false
                }
                let resp = store.removeCustomHIDRule(vendorID: vid, productID: pid)
                let ok = (resp != nil && resp?.status != .error)
                if ok {
                    await store.refreshNow(userInitiated: false)
                }
                return ok
            }
        )
    }

    private static func mapScanResponse(_ response: UnknownScanStepResponse?) -> UnknownScanPollResult {
        guard let response else {
            return UnknownScanPollResult(
                isActive: false,
                capturedFrameCount: 0,
                candidates: [],
                statusMessage: nil
            )
        }
        let mapped: [CandidateBatteryByte] = response.byteCandidates.map { item in
            let bytes = parseSampleHexBytes(item.sampleHex)
            let confidence = item.changedFromBaseline
                ? min(0.98, 0.88 + Double(min(item.observationCount, 5)) * 0.02)
                : min(0.84, 0.68 + Double(min(item.observationCount, 5)) * 0.03)
            return CandidateBatteryByte(
                id: item.id,
                deviceLabel: item.productName,
                vidPidHex: "\(item.vendorHex):\(item.productHex)",
                usagePageHex: String(format: "0x%04X", item.usagePage),
                usageHex: item.usage == 0 ? nil : String(format: "0x%04X", item.usage),
                reportIdHex: String(format: "0x%02X", item.reportId),
                reportKind: item.reportKind,
                readLength: item.readLength,
                byteOffset: item.byteOffset,
                interpretedPct: item.percent,
                voltageMv: nil,
                confidence: confidence,
                frameBytes: bytes.isEmpty ? [item.reportId, item.rawValue] : bytes,
                isLiveTelemetry: true,
                category: inferCategory(from: item.productName)
            )
        }
        return UnknownScanPollResult(
            isActive: response.status == .scanning,
            capturedFrameCount: Int(response.capturedFrames),
            candidates: mapped,
            statusMessage: response.error
        )
    }

    private static func parseSampleHexBytes(_ hex: String) -> [UInt8] {
        hex.split(whereSeparator: \.isWhitespace).compactMap { token in
            let cleaned = token.hasPrefix("0x") || token.hasPrefix("0X")
                ? String(token.dropFirst(2))
                : String(token)
            return UInt8(cleaned, radix: 16)
        }
    }

    private static func parseVidPidHex(_ raw: String) -> (UInt16, UInt16)? {
        let parts = raw.split(separator: ":")
        guard parts.count == 2,
              let vid = parseHexUInt16(String(parts[0])),
              let pid = parseHexUInt16(String(parts[1]))
        else {
            return nil
        }
        return (vid, pid)
    }

    private static func parseHexUInt16(_ raw: String) -> UInt16? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = (trimmed.hasPrefix("0x") || trimmed.hasPrefix("0X"))
            ? String(trimmed.dropFirst(2))
            : trimmed
        return UInt16(stripped, radix: 16)
    }

    private static func parseHexUInt8(_ raw: String) -> UInt8? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = (trimmed.hasPrefix("0x") || trimmed.hasPrefix("0X"))
            ? String(trimmed.dropFirst(2))
            : trimmed
        return UInt8(stripped, radix: 16)
    }

    private static func inferCategory(from productName: String) -> DeviceCategory {
        let lower = productName.lowercased()
        if lower.contains("keyboard") || lower.contains("kbd") || lower.contains("键盘") {
            return .keyboard
        }
        if lower.contains("headset") || lower.contains("headphone") || lower.contains("耳机") {
            return .headset
        }
        if lower.contains("controller") || lower.contains("gamepad") || lower.contains("手柄") {
            return .controller
        }
        if lower.contains("trackpad") || lower.contains("触控板") {
            return .trackpad
        }
        return .mouse
    }
}

/// Scoped `@MainActor` AppKit local keyboard monitor active solely while `MenuBarPopoverView` is open.
///
/// Tracks `⌥` (`Option`) modifier holds for zero-click telemetry peeking and handles `Esc` (`keyCode == 53`)
/// to collapse expanded drawers before allowing `MenuBarExtra` to dismiss the window.
@MainActor
private final class PopoverKeyboardMonitor {
    private var token: Any?

    func start(
        onOptionChanged: @escaping @MainActor (Bool) -> Void,
        onEscapePressed: @escaping @MainActor () -> Bool
    ) {
        stop()
        token = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { event in
            let eventType = event.type
            let optionDown = event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.option)
            let keyCode = event.keyCode
            let consumed: Bool = MainActor.assumeIsolated {
                if eventType == .flagsChanged {
                    onOptionChanged(optionDown)
                    return false
                }
                if eventType == .keyDown && keyCode == 53 {
                    return onEscapePressed()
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

/// Circular macOS Control Center header action button with subtle hover pill feedback.
private struct HeaderIconButton: View {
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
                .font(.system(size: 12, weight: .medium))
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
                                ? Color.accentColor.opacity(0.15)
                                : (isHovered ? Color.primary.opacity(0.08) : .clear)
                        )
                }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)

        if let shortcutKey {
            button.keyboardShortcut(shortcutKey, modifiers: .command)
        } else {
            button
        }
    }
}

/// Interactive category filter capsule displayed beneath the 4-ring summary strip.
private struct FilterCapsuleButton: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    let title: String
    let systemImage: String
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let shape = Capsule(style: .continuous)
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 9.5, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                Text("\(count)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .opacity(isSelected ? 0.9 : 0.65)
            }
            .foregroundStyle(isSelected ? Color.white : .primary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background {
                if isSelected {
                    shape.fill(Color.accentColor)
                } else if reduceTransparency {
                    shape.fill(Color(nsColor: .controlBackgroundColor))
                } else {
                    shape
                        .fill(.ultraThinMaterial)
                        .overlay {
                            shape.fill(
                                Color.primary.opacity(
                                    isHovered
                                        ? (colorScheme == .dark ? 0.12 : 0.08)
                                        : (colorScheme == .dark ? 0.05 : 0.03)
                                )
                            )
                        }
                }
            }
            .overlay {
                shape.strokeBorder(
                    isSelected
                        ? Color.white.opacity(0.22)
                        : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10),
                    lineWidth: AppleDesignTokens.hairlineWidth
                )
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// Native macOS sheet for configuring or resetting a custom display alias on a tracked device.
struct DeviceAliasEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    /// Target device snapshot being renamed.
    let device: UnifiedDeviceSnapshot
    /// Observable localization controller.
    @Bindable var l10n: OmniL10n
    /// Callback invoked with the new trimmed alias (or `nil` to restore hardware name).
    let onSave: @MainActor (String?) -> Void

    @State private var draftAlias: String

    /// Creates the custom alias editor sheet.
    ///
    /// - Parameters:
    ///   - device: Hardware device being customized.
    ///   - currentAlias: Existing custom alias string, or empty if unset.
    ///   - l10n: Observable localization controller (defaults to `.shared`).
    ///   - onSave: `@MainActor` save handler.
    init(
        device: UnifiedDeviceSnapshot,
        currentAlias: String,
        l10n: OmniL10n = .shared,
        onSave: @escaping @MainActor (String?) -> Void
    ) {
        self.device = device
        self.l10n = l10n
        self.onSave = onSave
        self._draftAlias = State(initialValue: currentAlias)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                AppleBatteryRingGauge(
                    device: device,
                    diameter: 40,
                    lineWidth: 3.8,
                    language: l10n.resolved
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.text(zh: "自定义设备别名", en: "Rename Device"))
                        .font(.system(size: 14.5, weight: .semibold))
                    Text(l10n.text(zh: "原始名称：\(device.displayName)", en: "Hardware Name: \(device.displayName)"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                TextField(
                    l10n.text(
                        zh: "输入自定义别名（留空则恢复默认名称）",
                        en: "Custom alias (leave empty to reset)"
                    ),
                    text: $draftAlias
                )
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        commitAndDismiss()
                    }
                Text(
                    l10n.text(
                        zh: "别名将同步显示于菜单栏弹窗、菜单栏固定读数与桌面 WidgetKit 小组件。",
                        en: "Aliases sync across the menu bar popover, pinned readouts, and desktop widgets."
                    )
                )
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button(l10n.text(zh: "恢复原名", en: "Reset")) {
                    onSave(nil)
                    dismiss()
                }
                .disabled(draftAlias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Spacer()

                Button(l10n.text(zh: "取消", en: "Cancel")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(l10n.text(zh: "保存", en: "Save")) {
                    commitAndDismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 340)
    }

    private func commitAndDismiss() {
        let trimmed = draftAlias.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave(trimmed.isEmpty ? nil : trimmed)
        dismiss()
    }
}

// MARK: - Xcode Canvas Previews

#Preview("MenuBar Popover — Showcase") {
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
