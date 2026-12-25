import AppKit
import SwiftUI

/// Native macOS grouped Settings section (`Form(.grouped)`) displaying local paired Apple
/// ecosystem devices (iPhone, iPad, Apple Watch, AirPods, Beats, Magic peripherals, and Apple
/// Pencil), four-state telemetry readiness badges, and the persistent `autoEnableIosWifiSync`
/// toggle.
///
/// Bound to `@MainActor` via SwiftUI `View` conformance. Adapts automatically to `OmniL10n`
/// bilingual switching, `store.useShowcasePreview`, `accessibilityReduceTransparency`, and
/// `colorSchemeContrast == .increased`, with zero TCC prompts and zero outbound network calls.
struct AppleEcosystemSettingsSection: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.colorScheme) private var colorScheme

    /// Reactive battery dashboard store owning discovery state and `autoEnableIOSWiFiSync`.
    @Bindable var store: BatteryDashboardStore
    /// Observable bilingual localization controller driving restart-free copy switching.
    @Bindable var l10n: OmniL10n

    /// Creates the grouped Apple ecosystem onboarding section for `SettingsView.channelsTab`.
    ///
    /// - Parameters:
    ///   - store: Reactive battery dashboard store.
    ///   - l10n: Observable bilingual localization controller (defaults to `.shared`).
    init(
        store: BatteryDashboardStore,
        l10n: OmniL10n = .shared
    ) {
        self.store = store
        self.l10n = l10n
    }

    private var lang: ResolvedLanguage {
        l10n.resolved
    }

    private var isHighContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var secondaryForeground: Color {
        isHighContrast ? Color.primary.opacity(0.84) : Color.secondary
    }

    private var autoWiFiSyncBinding: Binding<Bool> {
        Binding(
            get: { store.autoEnableIOSWiFiSync },
            set: { store.setAutoEnableIOSWiFiSync($0) }
        )
    }

    private var displayedDevices: [DiscoveredAppleDevice] {
        if store.useShowcasePreview {
            return AppleEcosystemDiscovery.showcaseDevices(language: lang)
        }
        return store.discoveredAppleDevices
    }

    var body: some View {
        Section(l10n.text(zh: "Apple 生态设备接入与诊断", en: "Apple Ecosystem Onboarding")) {
            Toggle(
                l10n.text(
                    zh: "USB 插线时自动开启 iPhone / iPad Wi-Fi 无线同步",
                    en: "Auto-Enable iPhone / iPad Wi-Fi Sync on USB Connect"
                ),
                isOn: autoWiFiSyncBinding
            )

            LabeledContent(l10n.text(zh: "本机已配对 Apple 设备", en: "Paired Apple Devices")) {
                HStack(spacing: 8) {
                    if store.isDiscoveringAppleDevices && !store.useShowcasePreview {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(l10n.text(zh: "正在检测本机设备", en: "Scanning local devices"))
                    } else if !displayedDevices.isEmpty {
                        Text(
                            l10n.text(
                                zh: "\(displayedDevices.count) 台",
                                en: "\(displayedDevices.count)"
                            )
                        )
                        .font(.system(.caption, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(secondaryForeground)
                    }

                    Button(l10n.text(zh: "重新检测", en: "Re-scan")) {
                        Task { await store.refreshAppleEcosystemDiscovery() }
                    }
                    .controlSize(.small)
                    .disabled(store.isDiscoveringAppleDevices && !store.useShowcasePreview)
                }
            }
            .task {
                if !store.useShowcasePreview
                    && store.discoveredAppleDevices.isEmpty
                    && !store.isDiscoveringAppleDevices
                {
                    await store.refreshAppleEcosystemDiscovery()
                }
            }
            .onChange(of: store.useShowcasePreview) { _, isShowcase in
                if !isShowcase && store.discoveredAppleDevices.isEmpty && !store.isDiscoveringAppleDevices {
                    Task { await store.refreshAppleEcosystemDiscovery() }
                }
            }

            if displayedDevices.isEmpty && !store.isDiscoveringAppleDevices {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(secondaryForeground)
                        .padding(.top, 1)
                        .accessibilityHidden(true)

                    Text(
                        l10n.text(
                            zh: "暂未检测到本机已配对的 Apple 生态设备。将 iPhone / iPad 用 USB 连接并解锁信任，或在系统蓝牙中配对 AirPods / 妙控外设后点击「重新检测」。",
                            en: "No paired Apple ecosystem devices detected yet. Connect an iPhone or iPad via USB and tap Trust, or pair AirPods / Magic accessories in System Settings, then click Re-scan."
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(secondaryForeground)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
            } else {
                ForEach(displayedDevices) { device in
                    AppleEcosystemDeviceRow(
                        device: device,
                        lang: lang,
                        reduceTransparency: reduceTransparency,
                        isHighContrast: isHighContrast,
                        colorScheme: colorScheme
                    )
                }
            }
        }
    }
}

/// Single native-grouped device row presenting an SF Symbol, device name, optional model/OS
/// subtitle, concise one-line onboarding guidance, and semantic status pill.
private struct AppleEcosystemDeviceRow: View {
    let device: DiscoveredAppleDevice
    let lang: ResolvedLanguage
    let reduceTransparency: Bool
    let isHighContrast: Bool
    let colorScheme: ColorScheme

    private var secondaryForeground: Color {
        isHighContrast ? Color.primary.opacity(0.84) : Color.secondary
    }

    private var badgeTint: Color {
        switch device.onboardingState {
        case .activeLive:
            if let pct = device.capacityPct {
                return AppleDesignTokens.batteryTint(
                    percentage: pct,
                    chargingState: device.chargingState ?? .unknown,
                    presence: .online,
                    isStale: false
                )
            }
            return Color(nsColor: .systemGreen)
        case .sleepingCached:
            return Color(nsColor: .systemBlue)
        case .needsFirstUSBWiFiActivation:
            return Color(nsColor: .systemOrange)
        case .bluetoothStandby:
            return .secondary
        }
    }

    private var badgeLabel: String {
        switch device.onboardingState {
        case .activeLive:
            if let pct = device.capacityPct {
                return "\(pct)%"
            }
            return OmniL10n.text(zh: "在线", en: "Live", language: lang)
        case .sleepingCached:
            if let pct = device.capacityPct {
                return OmniL10n.text(zh: "休眠 \(pct)%", en: "Asleep \(pct)%", language: lang)
            }
            return OmniL10n.text(zh: "浅休眠缓存", en: "Asleep", language: lang)
        case .needsFirstUSBWiFiActivation:
            return OmniL10n.text(zh: "待 USB 激活", en: "USB Setup", language: lang)
        case .bluetoothStandby:
            return OmniL10n.text(zh: "蓝牙待机", en: "Standby", language: lang)
        }
    }

    private var badgeIcon: String? {
        switch device.onboardingState {
        case .activeLive:
            return (device.chargingState == .charging || device.chargingState == .full)
                ? "bolt.fill"
                : nil
        case .sleepingCached:
            return "moon.zzz.fill"
        case .needsFirstUSBWiFiActivation:
            return "cable.connector"
        case .bluetoothStandby:
            return "wave.3.right"
        }
    }

    private var guidanceText: String {
        switch device.onboardingState {
        case .activeLive:
            if let transport = device.transport {
                let badge = AppleDesignTokens.transportBadgeTitle(for: transport, language: lang)
                if device.chargingState == .charging {
                    return OmniL10n.text(
                        zh: "实时采集中 · \(badge) · 充电中",
                        en: "Live telemetry · \(badge) · Charging",
                        language: lang
                    )
                }
                return OmniL10n.text(
                    zh: "实时采集中 · \(badge)",
                    en: "Live telemetry · \(badge)",
                    language: lang
                )
            }
            return OmniL10n.text(zh: "已接入实时电量采集", en: "Live battery telemetry active", language: lang)
        case .sleepingCached:
            let isBluetoothTransport = device.transport == .bluetoothLe || device.transport == .bluetoothClassic
            if let updated = device.lastUpdatedUnix {
                let age = AppleDesignTokens.relativeUpdatedText(for: updated, language: lang)
                if isBluetoothTransport {
                    return OmniL10n.text(
                        zh: "蓝牙已断开 · 保留上次缓存 · 上次更新 \(age)",
                        en: "Bluetooth disconnected · Cached · Updated \(age)",
                        language: lang
                    )
                }
                return OmniL10n.text(
                    zh: "设备锁屏浅休眠 · 上次更新 \(age)",
                    en: "Cached while asleep · Updated \(age)",
                    language: lang
                )
            }
            if isBluetoothTransport {
                return OmniL10n.text(
                    zh: "蓝牙已断开 · 已保留上次缓存电量",
                    en: "Bluetooth disconnected · Retaining cached battery level",
                    language: lang
                )
            }
            return OmniL10n.text(zh: "设备锁屏浅休眠 · 已保留缓存电量", en: "Asleep · Retaining cached battery level", language: lang)
        case .needsFirstUSBWiFiActivation:
            if device.category == .watch {
                return OmniL10n.text(
                    zh: "请先将配对的 iPhone 插一次 USB 并解锁信任以开启 Wi-Fi 同步，Apple Watch 电量将通过 iPhone 自动同步",
                    en: "Plug your paired iPhone in once via USB and tap Trust to enable Wi-Fi sync; Apple Watch syncs through iPhone",
                    language: lang
                )
            }
            return OmniL10n.text(
                zh: "插一次 USB 数据线并解锁信任，即可自动开启局域网 Wi-Fi 与 Watch 免线同步",
                en: "Plug in once via USB and tap Trust to activate LAN Wi-Fi & Watch sync",
                language: lang
            )
        case .bluetoothStandby:
            if device.symbolName == "applepencil" {
                return OmniL10n.text(
                    zh: "吸附在 iPad 上时 iPadOS 不通过 Lockdown 暴露笔电量；仅直连本机蓝牙时自动显示电量",
                    en: "iPadOS does not expose paired Pencil battery over Lockdown; displays automatically only when connected to this Mac via Bluetooth",
                    language: lang
                )
            }
            if device.category == .earbuds || device.category == .headset {
                return OmniL10n.text(
                    zh: "连接蓝牙后自动零权限显示；也可开启下方 L1 查看开盖电量",
                    en: "Shown automatically via zero-TCC Bluetooth when connected; enable L1 below for open-lid readings",
                    language: lang
                )
            }
            return OmniL10n.text(
                zh: "已配对，连接蓝牙后将通过零权限通道自动显示电量",
                en: "Paired via Bluetooth; battery displays automatically once connected",
                language: lang
            )
        }
    }

    private var pillBackground: Color {
        if reduceTransparency {
            return Color(nsColor: .controlBackgroundColor)
        }
        let opacity: Double
        if isHighContrast {
            opacity = colorScheme == .dark ? 0.30 : 0.20
        } else {
            opacity = colorScheme == .dark ? 0.18 : 0.12
        }
        return badgeTint.opacity(opacity)
    }

    private var pillBorderColor: Color {
        if isHighContrast {
            return badgeTint.opacity(0.75)
        }
        if reduceTransparency {
            return Color.primary.opacity(0.22)
        }
        return badgeTint.opacity(colorScheme == .dark ? 0.35 : 0.22)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: device.symbolName)
                .font(.system(size: 15, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(isHighContrast ? Color.primary : badgeTint)
                .frame(width: 22, alignment: .center)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(device.displayName)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)

                    if let subtitle = device.modelSubtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(secondaryForeground)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                Text(guidanceText)
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                if let badgeIcon {
                    Image(systemName: badgeIcon)
                        .font(.system(size: 9.5, weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text(badgeLabel)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .foregroundStyle(isHighContrast ? Color.primary : badgeTint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Capsule()
                    .fill(pillBackground)
            )
            .overlay(
                Capsule()
                    .strokeBorder(pillBorderColor, lineWidth: isHighContrast ? 1.0 : 0.5)
            )
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(device.displayName), \(badgeLabel), \(guidanceText)")
    }
}

// MARK: - Xcode Canvas Previews

#Preview("Apple Ecosystem Onboarding — Showcase") {
    let store = BatteryDashboardStore(startBackgroundTasks: false)
    let l10n = OmniL10n(initial: .zhHans, shouldPersist: false)
    Form {
        AppleEcosystemSettingsSection(store: store, l10n: l10n)
    }
    .formStyle(.grouped)
    .frame(width: 500, height: 360)
    .onAppear {
        store.useShowcasePreview = true
    }
}
