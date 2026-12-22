import AppKit
import ServiceManagement
import SwiftUI

/// Native macOS grouped preferences window following Apple Human Interface Guidelines (`TabView`
/// with SF Symbols tabs and `.formStyle(.grouped)`).
///
/// Bound to `@MainActor` via SwiftUI `View` conformance. Synchronizes background polling cadence
/// directly to `BatteryDashboardStore`, embeds `ReceiverScannerSettingsSection` inside the
/// Collectors tab for inline unknown 2.4GHz receiver scanning and rule management, drives
/// restart-free language switching via `OmniL10n`, persists notification toggles
/// (`enableLowBatteryAlert` / `enableChargeCompleteAlert`), and performs offline-only update
/// checks via `NSWorkspace.shared.open` with zero network symbols.
struct SettingsView: View {
    private static let githubReleasesURL = URL(string: "https://github.com/JingYao152/OmniBattery/releases")!

    /// Reactive dashboard store controlling showcase preview mode and polling cadence.
    @Bindable var store: BatteryDashboardStore
    /// Observable user presentation preferences (pinned menu bar peripherals, aliases, hidden devices).
    @Bindable var preferences: DevicePresentationPreferences
    /// Observable bilingual localization controller driving restart-free UI switching.
    @Bindable var l10n: OmniL10n

    @AppStorage("enableL1ContinuityBLE") private var enableL1ContinuityBLE = false
    @AppStorage("enableExternalHeadsetCLI") private var enableExternalHeadsetCLI = false
    @AppStorage("pollIntervalSec") private var pollIntervalSec = 60
    @AppStorage("lowBatteryThresholdPct") private var lowBatteryThresholdPct = 20
    @AppStorage("enableLowBatteryAlert") private var enableLowBatteryAlert = true
    @AppStorage("enableChargeCompleteAlert") private var enableChargeCompleteAlert = false
    @State private var launchAtLogin = (SMAppService.mainApp.status == .enabled)

    /// Creates the grouped macOS settings view.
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

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label(l10n.text(zh: "通用", en: "General"), systemImage: "gearshape")
                }

            channelsTab
                .tabItem {
                    Label(
                        l10n.text(zh: "采集通道", en: "Collectors"),
                        systemImage: "antenna.radiowaves.left.and.right"
                    )
                }

            privacyTab
                .tabItem {
                    Label(l10n.text(zh: "隐私与合规", en: "Privacy & Legal"), systemImage: "checkmark.shield")
                }
        }
        .frame(width: 500, height: 510)
        .onChange(of: l10n.language) { _, _ in
            PinnedMenuBarStatusController.shared.refreshForLanguageChange()
            if store.useShowcasePreview {
                Task { await store.refreshNow(userInitiated: false) }
            }
        }
    }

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

                Toggle(
                    l10n.text(
                        zh: "启用 Apple HIG 视觉预览数据集（Showcase Demo）",
                        en: "Enable Apple HIG Showcase Preview Dataset"
                    ),
                    isOn: $store.useShowcasePreview
                )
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

            Section(l10n.text(zh: "菜单栏与设备显示管理", en: "Menu Bar & Visibility")) {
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
        }
        .formStyle(.grouped)
    }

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
    }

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
    }
}

// MARK: - Xcode Canvas Previews

#Preview("Settings Window") {
    SettingsView(
        store: BatteryDashboardStore(),
        preferences: DevicePresentationPreferences(shouldPersist: false),
        l10n: OmniL10n(initial: .zhHans, shouldPersist: false)
    )
}
