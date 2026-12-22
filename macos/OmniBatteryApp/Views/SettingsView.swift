import AppKit
import ServiceManagement
import SwiftUI

/// Sidebar navigation category displayed in the modern Liquid Glass `SettingsView`.
private enum SettingsSidebarPane: String, CaseIterable, Identifiable, Sendable {
    /// System integration, restart-free bilingual language switching, and Showcase Demo mode.
    case general
    /// Live menu bar status preview, pinned/hidden device management, and battery alert thresholds.
    case menuBar
    /// Background polling cadence, opt-in collectors, and inline 2.4GHz unknown receiver scanner.
    case collectors
    /// Zero-TCC / zero-telemetry guarantees, `MITNC-1.0` license disclosure, and offline updates.
    case privacy

    var id: String { rawValue }

    func title(for lang: ResolvedLanguage) -> String {
        switch self {
        case .general:
            return OmniL10n.text(zh: "通用与外观", en: "General", language: lang)
        case .menuBar:
            return OmniL10n.text(zh: "菜单栏与通知", en: "Menu Bar & Alerts", language: lang)
        case .collectors:
            return OmniL10n.text(zh: "采集与 2.4G", en: "Collectors & 2.4G", language: lang)
        case .privacy:
            return OmniL10n.text(zh: "隐私与合规", en: "Privacy & Legal", language: lang)
        }
    }

    func subtitle(for lang: ResolvedLanguage) -> String {
        switch self {
        case .general:
            return OmniL10n.text(
                zh: "免重启双语切换、开机自启与 Liquid Glass 视觉演示数据集",
                en: "Restart-free language switching, login item, and Liquid Glass showcase mode",
                language: lang
            )
        case .menuBar:
            return OmniL10n.text(
                zh: "实时预览状态栏显示模式、管理置顶与隐藏设备、配置低电与满电通知",
                en: "Live menu bar preview, pinned/hidden peripherals, and battery notifications",
                language: lang
            )
        case .collectors:
            return OmniL10n.text(
                zh: "调节后台轮询频率、按需增强通道与零权限 2.4GHz 接收器差分扫描",
                en: "Polling cadence, opt-in bridges, and zero-TCC 2.4GHz receiver scanning",
                language: lang
            )
        case .privacy:
            return OmniL10n.text(
                zh: "纯本地零遥测架构担保、开源许可证与浏览器离线版本检查",
                en: "100% offline zero-telemetry guarantees, open-source license, and releases",
                language: lang
            )
        }
    }

    var symbolName: String {
        switch self {
        case .general:
            return "gearshape.fill"
        case .menuBar:
            return "menubar.rectangle"
        case .collectors:
            return "antenna.radiowaves.left.and.right"
        case .privacy:
            return "checkmark.shield.fill"
        }
    }

    var badgeTint: Color {
        switch self {
        case .general:
            return Color(nsColor: .systemBlue)
        case .menuBar:
            return Color(nsColor: .systemIndigo)
        case .collectors:
            return Color(nsColor: .systemGreen)
        case .privacy:
            return Color(nsColor: .systemTeal)
        }
    }
}

/// Modern macOS System-Settings-style preferences window combining a translucent Liquid Glass
/// left navigation sidebar with grouped detail cards, a real-time menu bar readout preview strip,
/// and inline `ReceiverScannerSettingsSection` 2.4GHz receiver scanning.
///
/// Bound to `@MainActor` via SwiftUI `View` conformance. Synchronizes background polling cadence
/// directly to `BatteryDashboardStore`, drives restart-free bilingual switching via `OmniL10n`,
/// persists notification toggles (`enableLowBatteryAlert` / `enableChargeCompleteAlert`), and
/// performs offline-only update checks via `NSWorkspace.shared.open` with zero network symbols.
struct SettingsView: View {
    private static let githubReleasesURL = URL(string: "https://github.com/JingYao152/OmniBattery/releases")!

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Reactive dashboard store controlling showcase preview mode and polling cadence.
    @Bindable var store: BatteryDashboardStore
    /// Observable user presentation preferences (pinned menu bar peripherals, aliases, hidden devices).
    @Bindable var preferences: DevicePresentationPreferences
    /// Observable bilingual localization controller driving restart-free UI switching.
    @Bindable var l10n: OmniL10n

    @State private var selectedPane: SettingsSidebarPane = .general
    @AppStorage("enableL1ContinuityBLE") private var enableL1ContinuityBLE = false
    @AppStorage("enableExternalHeadsetCLI") private var enableExternalHeadsetCLI = false
    @AppStorage("pollIntervalSec") private var pollIntervalSec = 60
    @AppStorage("lowBatteryThresholdPct") private var lowBatteryThresholdPct = 20
    @AppStorage("enableLowBatteryAlert") private var enableLowBatteryAlert = true
    @AppStorage("enableChargeCompleteAlert") private var enableChargeCompleteAlert = false
    @State private var launchAtLogin = (SMAppService.mainApp.status == .enabled)

    /// Creates the Liquid Glass sidebar macOS settings view.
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

    private var appVersionText: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.2"
        return "v\(ver)"
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebarNavigation
                .frame(width: 186)

            Rectangle()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08))
                .frame(width: AppleDesignTokens.hairlineWidth)

            VStack(alignment: .leading, spacing: 0) {
                detailPaneHeader
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 8)

                Group {
                    switch selectedPane {
                    case .general:
                        generalTab
                    case .menuBar:
                        menuBarAndAlertsTab
                    case .collectors:
                        channelsTab
                    case .privacy:
                        privacyTab
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if reduceTransparency {
                    Color(nsColor: .windowBackgroundColor)
                } else {
                    Color(nsColor: .windowBackgroundColor).opacity(colorScheme == .dark ? 0.62 : 0.72)
                }
            }
        }
        .frame(width: 630, height: 520)
        .onAppear {
            store.updatePollInterval(seconds: pollIntervalSec)
        }
        .onChange(of: l10n.language) { _, _ in
            PinnedMenuBarStatusController.shared.refreshForLanguageChange()
            if store.useShowcasePreview {
                Task { await store.refreshNow(userInitiated: false) }
            }
        }
    }

    // MARK: - Left Liquid Glass Translucent Sidebar

    private var sidebarNavigation: some View {
        VStack(alignment: .leading, spacing: 6) {
            brandHeaderCard
                .padding(.bottom, 6)

            ForEach(SettingsSidebarPane.allCases) { pane in
                SidebarNavRow(
                    pane: pane,
                    language: lang,
                    isSelected: selectedPane == pane
                ) {
                    if reduceMotion {
                        selectedPane = pane
                    } else {
                        withAnimation(.snappy(duration: 0.16)) {
                            selectedPane = pane
                        }
                    }
                }
            }

            Spacer(minLength: 8)

            sidebarStatusCard
        }
        .padding(12)
        .frame(maxHeight: .infinity)
        .background {
            if reduceTransparency {
                Color(nsColor: .controlBackgroundColor)
            } else {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay {
                        AppleDesignTokens.liquidGlassSheenGradient(
                            for: colorScheme,
                            isHighlighted: false
                        )
                    }
            }
        }
    }

    private var brandHeaderCard: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(nsColor: .systemGreen).opacity(0.24),
                                Color(nsColor: .systemTeal).opacity(0.16),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        Color(nsColor: .systemGreen).opacity(0.35),
                        lineWidth: AppleDesignTokens.hairlineWidth
                    )
                Image(systemName: "battery.100percent.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color(nsColor: .systemGreen))
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 1.5) {
                Text("OmniBattery")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text("\(appVersionText) · Universal")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }

    private var sidebarStatusCard: some View {
        let count = store.snapshot.devices.count
        return AppleGlassSurface(
            cornerRadius: AppleDesignTokens.recessedCornerRadius,
            style: .recessed
        ) {
            HStack(spacing: 6) {
                Circle()
                    .fill(store.useShowcasePreview ? Color.accentColor : Color(nsColor: .systemGreen))
                    .frame(width: 6.5, height: 6.5)

                Text(
                    store.useShowcasePreview
                        ? l10n.text(zh: "演示预览中", en: "Showcase Demo")
                        : l10n.text(
                            zh: "实时监控 \(count) 台设备",
                            en: "Monitoring \(count) \(count == 1 ? "Device" : "Devices")"
                        )
                )
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
        }
    }

    private var detailPaneHeader: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selectedPane.badgeTint.opacity(colorScheme == .dark ? 0.22 : 0.14))
                Image(systemName: selectedPane.symbolName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(selectedPane.badgeTint)
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(selectedPane.title(for: lang))
                    .font(.system(size: 15, weight: .semibold))
                Text(selectedPane.subtitle(for: lang))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()
        }
    }

    // MARK: - Pane 1: General & Appearance

    private var generalTab: some View {
        Form {
            Section(l10n.text(zh: "系统集成与语言", en: "System & Language")) {
                Picker(l10n.text(zh: "界面语言", en: "Language"), selection: $l10n.language) {
                    ForEach(AppLanguage.allCases) { option in
                        Text(option.displayName(in: lang)).tag(option)
                    }
                }

                Toggle(
                    l10n.text(zh: "登录 macOS 时自动启动 OmniBattery", en: "Launch OmniBattery at Login"),
                    isOn: $launchAtLogin
                )
                .onChange(of: launchAtLogin) { _, enabled in
                    if enabled {
                        try? SMAppService.mainApp.register()
                    } else {
                        try? SMAppService.mainApp.unregister()
                    }
                }
            }

            Section {
                Toggle(
                    l10n.text(
                        zh: "启用 Liquid Glass 视觉预览数据集（Showcase Demo）",
                        en: "Enable Liquid Glass Showcase Preview Dataset"
                    ),
                    isOn: $store.useShowcasePreview
                )
            } header: {
                Text(l10n.text(zh: "设计预览与截图演示", en: "Design Preview & Showcase"))
            } footer: {
                Text(
                    l10n.text(
                        zh: "开启后主面板可切换 8 台全生态演示数据（关闭后立即恢复本机真实外设电量，演示模式不触发系统低电通知）。",
                        en: "Displays an 8-device Apple + 2.4GHz showcase dataset without triggering system alerts. Turn off anytime to return to live hardware."
                    )
                )
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Pane 2: Menu Bar & Notifications (with Live Menu Bar Preview!)

    private var menuBarAndAlertsTab: some View {
        Form {
            Section(l10n.text(zh: "菜单栏状态项样式与实时预览", en: "Menu Bar Style & Live Preview")) {
                menuBarLivePreviewRow

                Picker(
                    l10n.text(zh: "菜单栏显示样式", en: "Menu Bar Display Style"),
                    selection: $preferences.menuBarStyle
                ) {
                    ForEach(MenuBarDisplayStyle.allCases) { style in
                        Text(style.title(for: lang)).tag(style)
                    }
                }

                Toggle(
                    l10n.text(
                        zh: "外设离线时自动隐藏菜单栏固定读数",
                        en: "Auto-Hide Offline Pinned Devices in Menu Bar"
                    ),
                    isOn: $preferences.hideOfflinePinnedInMenuBar
                )
                .disabled(
                    preferences.menuBarStyle == .iconOnly
                        || preferences.menuBarStyle == .lowestDevice
                )

                Toggle(
                    l10n.text(
                        zh: "自动识别并填写设备型号名称",
                        en: "Auto-Recognize & Fill Device Model Names"
                    ),
                    isOn: $preferences.autoRecognizeDeviceNames
                )

                LabeledContent(l10n.text(zh: "已固定到菜单栏外设", en: "Pinned Menu Bar Devices")) {
                    HStack(spacing: 8) {
                        Text("\(preferences.pinnedDeviceIDs.count) / \(AppleDesignTokens.maxPinnedMenuBarDevices)")
                            .font(.system(.body, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        if !preferences.pinnedDeviceIDs.isEmpty {
                            Button(l10n.text(zh: "取消全部固定", en: "Unpin All")) {
                                preferences.unpinAll()
                                PinnedMenuBarStatusController.shared.tearDownStatusItem()
                            }
                            .controlSize(.small)
                        }
                    }
                }

                LabeledContent(l10n.text(zh: "已隐藏设备", en: "Hidden Devices")) {
                    HStack(spacing: 8) {
                        Text(
                            l10n.text(
                                zh: "\(preferences.hiddenDeviceIDs.count) 台",
                                en: "\(preferences.hiddenDeviceIDs.count)"
                            )
                        )
                        .font(.system(.body, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        if !preferences.hiddenDeviceIDs.isEmpty {
                            Button(l10n.text(zh: "全部恢复显示", en: "Show All")) {
                                preferences.unhideAll()
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            Section(l10n.text(zh: "电量通知", en: "Battery Notifications")) {
                Toggle(
                    l10n.text(zh: "低电量系统通知", en: "Low Battery Notifications"),
                    isOn: $enableLowBatteryAlert
                )

                Picker(l10n.text(zh: "低电量预警阈值", en: "Low Battery Threshold"), selection: $lowBatteryThresholdPct) {
                    Text("10%").tag(10)
                    Text("15%").tag(15)
                    Text(l10n.text(zh: "20%（Apple 默认）", en: "20% (Apple Default)")).tag(20)
                    Text("30%").tag(30)
                }

                Toggle(
                    l10n.text(zh: "设备充满电提醒", en: "Charge Complete Notifications"),
                    isOn: $enableChargeCompleteAlert
                )
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private var menuBarLivePreviewRow: some View {
        let sampleSource = store.snapshot.devices.isEmpty
            ? AppleDesignTokens.showcaseDevices(language: lang)
            : store.snapshot.devices
        let resolvedLayout = MenuBarLayoutPlanner.resolve(
            devices: sampleSource,
            preferences: preferences.snapshotValue,
            lowBatteryThresholdPct: lowBatteryThresholdPct
        )

        return HStack(spacing: 10) {
            Text(l10n.text(zh: "状态栏效果预览", en: "Status Bar Preview"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            Spacer()

            HStack(spacing: 8) {
                Image(systemName: "wifi")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.tertiary)

                HStack(spacing: 5) {
                    if resolvedLayout.items.isEmpty {
                        Image(systemName: resolvedLayout.fallbackSystemIcon)
                            .font(.system(size: 12, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                    } else {
                        ForEach(resolvedLayout.items) { item in
                            HStack(spacing: 2.5) {
                                Image(systemName: item.symbolName)
                                    .font(.system(size: 11, weight: .medium))
                                    .symbolRenderingMode(.hierarchical)
                                Text(item.readoutText)
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(
                                        item.isDimmed
                                            ? Color.secondary
                                            : (item.isCriticalAlert
                                                ? Color(nsColor: .systemRed)
                                                : (item.isLowAlert ? Color(nsColor: .systemOrange) : Color.primary))
                                    )
                                if item.isCharging {
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(Color(nsColor: .systemGreen))
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background {
                    Capsule(style: .continuous)
                        .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.11))
                }
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.32), lineWidth: AppleDesignTokens.hairlineWidth)
                }

                Text("09:41")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045))
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Pane 3: Collectors & Inline 2.4GHz Receiver Scanner

    private var channelsTab: some View {
        Form {
            Section(l10n.text(zh: "2.4GHz 厂商 HID 与 iOS Wi-Fi 轮询", en: "2.4GHz Vendor HID & iOS Wi-Fi Polling")) {
                Picker(l10n.text(zh: "后台轮询周期", en: "Background Poll Interval"), selection: $pollIntervalSec) {
                    Text(l10n.text(zh: "30 秒", en: "30 Seconds")).tag(30)
                    Text(l10n.text(zh: "60 秒（推荐）", en: "60 Seconds (Recommended)")).tag(60)
                    Text(l10n.text(zh: "120 秒（极低功耗）", en: "120 Seconds (Low Power)")).tag(120)
                }
                .onAppear {
                    store.updatePollInterval(seconds: pollIntervalSec)
                }
                .onChange(of: pollIntervalSec) { _, newValue in
                    store.updatePollInterval(seconds: newValue)
                }
            }

            AppleEcosystemSettingsSection(
                store: store,
                l10n: l10n
            )

            Section(l10n.text(zh: "可选增强通道（按需授权）", en: "Optional Collectors (Opt-In)")) {
                Toggle(
                    l10n.text(
                        zh: "L1 蓝牙增强：AirPods 开盖未连接广播与 BLE 1% 实时订阅",
                        en: "L1 Bluetooth: AirPods Case Broadcasts & 1% BLE GATT"
                    ),
                    isOn: $enableL1ContinuityBLE
                )
                Toggle(
                    l10n.text(
                        zh: "外部耳机桥：调用本机 Homebrew headsetcontrol (-o json)",
                        en: "External Headset Bridge: Local Homebrew headsetcontrol (-o json)"
                    ),
                    isOn: $enableExternalHeadsetCLI
                )
            }

            ReceiverScannerSettingsSection(
                store: store,
                preferences: preferences,
                l10n: l10n
            )
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Pane 4: Privacy, Compliance & Offline Updates

    private var privacyTab: some View {
        Form {
            Section(l10n.text(zh: "零遥测与零输入监控担保", en: "Zero-Telemetry & Zero-TCC Guarantees")) {
                LabeledContent(
                    l10n.text(zh: "HID 过滤边界", en: "HID Enumeration Scope"),
                    value: l10n.text(
                        zh: "仅厂商自定义页 (0xFF00–0xFFFF)",
                        en: "Vendor-Defined Pages Only (0xFF00–0xFFFF)"
                    )
                )
                LabeledContent(
                    l10n.text(zh: "输入监控 TCC 权限", en: "Input Monitoring TCC"),
                    value: l10n.text(zh: "零申请", en: "Never Requested")
                )
                LabeledContent(
                    l10n.text(zh: "外网遥测符号", en: "Outbound Network Symbols"),
                    value: l10n.text(zh: "0 (纯本地离线运行)", en: "0 (100% Offline Local Runtime)")
                )
                LabeledContent(
                    l10n.text(zh: "开源许可证", en: "Open-Source License"),
                    value: "MIT + NO CLAUDE (MITNC-1.0)"
                )
            }

            Section(l10n.text(zh: "离线版本更新", en: "Offline Updates")) {
                LabeledContent(l10n.text(zh: "版本发布页", en: "Releases")) {
                    Button {
                        NSWorkspace.shared.open(Self.githubReleasesURL)
                    } label: {
                        Label(
                            l10n.text(zh: "检查 GitHub Releases 更新", en: "Check for Updates on GitHub"),
                            systemImage: "arrow.up.right.square"
                        )
                    }
                    .controlSize(.small)
                }

                Text(
                    l10n.text(
                        zh: "为坚持零外网请求承诺，OmniBattery 不内置后台自动联网更新；点击上方按钮将仅在默认浏览器中打开 GitHub Releases 页面。",
                        en: "To guarantee zero outbound network symbols, OmniBattery never checks for updates in the background. Clicking above opens GitHub Releases in your default browser."
                    )
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

/// Interactive Liquid Glass sidebar navigation row modeled after macOS System Settings.
private struct SidebarNavRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isHovered = false

    let pane: SettingsSidebarPane
    let language: ResolvedLanguage
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let rowShape = RoundedRectangle(cornerRadius: 8.5, style: .continuous)
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            isSelected
                                ? pane.badgeTint
                                : pane.badgeTint.opacity(colorScheme == .dark ? 0.22 : 0.14)
                        )
                    Image(systemName: pane.symbolName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.white : pane.badgeTint)
                }
                .frame(width: 22, height: 22)

                Text(pane.title(for: language))
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                if isSelected {
                    if reduceTransparency {
                        rowShape.fill(Color(nsColor: .selectedContentBackgroundColor).opacity(0.22))
                    } else {
                        rowShape.fill(Color.primary.opacity(colorScheme == .dark ? 0.13 : 0.085))
                    }
                } else if isHovered {
                    rowShape.fill(Color.primary.opacity(colorScheme == .dark ? 0.065 : 0.04))
                }
            }
            .overlay {
                if isSelected {
                    rowShape.strokeBorder(
                        Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.09),
                        lineWidth: AppleDesignTokens.hairlineWidth
                    )
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { isHovered = $0 }
    }
}

// MARK: - Xcode Canvas Previews

#Preview("Settings Window — Liquid Glass Sidebar") {
    SettingsView(
        store: BatteryDashboardStore(startBackgroundTasks: false),
        preferences: DevicePresentationPreferences(shouldPersist: false),
        l10n: OmniL10n(initial: .zhHans, shouldPersist: false)
    )
}
