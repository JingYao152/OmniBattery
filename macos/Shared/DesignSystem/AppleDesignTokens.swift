import AppKit
import SwiftUI

/// Cross-target value summary of `AppleSmartBattery` health, cycle count, pack capacity, and
/// AC adapter wattage surfaced inside `AppleGlassDeviceCard` progressive-disclosure drawers.
public struct AppleMacDiagnosticsSummary: Sendable, Equatable {
    /// True battery health percentage (`0.0...100.0`) computed from `NominalChargeCapacity / DesignCapacity`.
    public let healthPercent: Double?
    /// Total charge/discharge cycle count reported by `AppleSmartBattery`.
    public let cycleCount: Int?
    /// Current full-charge nominal capacity in milliamp-hours (`mAh`).
    public let nominalChargeCapacityMah: Int?
    /// Factory design capacity in milliamp-hours (`mAh`).
    public let designCapacityMah: Int?
    /// Negotiated AC power adapter wattage (`W`), when connected and reported.
    public let adapterWatts: Int?
    /// `true` when external AC/USB-C wall power is attached.
    public let isExternalConnected: Bool

    /// Creates a cross-target Mac internal battery diagnostics summary.
    public init(
        healthPercent: Double?,
        cycleCount: Int?,
        nominalChargeCapacityMah: Int?,
        designCapacityMah: Int?,
        adapterWatts: Int?,
        isExternalConnected: Bool
    ) {
        self.healthPercent = healthPercent
        self.cycleCount = cycleCount
        self.nominalChargeCapacityMah = nominalChargeCapacityMah
        self.designCapacityMah = designCapacityMah
        self.adapterWatts = adapterWatts
        self.isExternalConnected = isExternalConnected
    }

    /// Deterministic showcase sample used when previewing UI on desktop Macs (e.g. Mac mini M4).
    public static let showcaseSample = AppleMacDiagnosticsSummary(
        healthPercent: 96.4,
        cycleCount: 68,
        nominalChargeCapacityMah: 6018,
        designCapacityMah: 6240,
        adapterWatts: 70,
        isExternalConnected: true
    )
}

/// Single-source-of-truth Apple Human Interface Guidelines (HIG) design tokens shared across
/// `OmniBattery.app` (`MenuBarExtra` Control Center popover) and `OmniBatteryWidgetExtension`.
///
/// Uses 100% first-party macOS dynamic semantic colors, vibrancy materials, continuous squircle
/// geometry, and SF Pro Rounded tabular digits. All members are immutable or pure functions and
/// therefore safe to invoke from any concurrency domain (`Sendable`).
public enum AppleDesignTokens: Sendable {
    // MARK: - Layout & Geometry (Apple 4pt Spatial Grid)

    /// Standard Control Center menu bar popover width (`340pt`).
    public static let popoverWidth: CGFloat = 340
    /// Outer padding matching macOS Control Center modules (`14pt`).
    public static let modulePadding: CGFloat = 14
    /// Continuous corner radius for Control Center module cards (`14pt`).
    public static let cardCornerRadius: CGFloat = 14
    /// Continuous corner radius for nested recessed surfaces (`11pt`).
    public static let recessedCornerRadius: CGFloat = 11
    /// Continuous corner radius for transport and earbud micro-pills (`7pt`).
    public static let pillCornerRadius: CGFloat = 7
    /// Specular inner hairline stroke width (`0.5pt`).
    public static let hairlineWidth: CGFloat = 0.5
    /// Maximum number of peripherals that can be pinned beside the macOS menu bar icon.
    public static let maxPinnedMenuBarDevices: Int = 2
    /// Localized status label shown for connected 2.4GHz receivers awaiting first peripheral wake.
    public static var asleepPlaceholderStatusText: String {
        asleepPlaceholderStatusText(for: OmniL10nStore.currentResolvedLanguage())
    }

    /// Returns the localized status label shown for connected 2.4GHz receivers awaiting first wake.
    ///
    /// - Parameter language: Active resolved display language.
    /// - Returns: `"已连接接收器 · 浅休眠待唤醒"` in Chinese or `"Receiver Connected · Asleep"` in English.
    public static func asleepPlaceholderStatusText(for language: ResolvedLanguage) -> String {
        OmniL10n.text(
            zh: "已连接接收器 · 浅休眠待唤醒",
            en: "Receiver Connected · Asleep",
            language: language
        )
    }

    // MARK: - Control Center Material & Specular Border Tokens

    /// Computes the subtle color-scheme-calibrated glass tint layered atop `.ultraThinMaterial`.
    ///
    /// - Parameters:
    ///   - colorScheme: Current macOS Light or Dark appearance.
    ///   - isHighlighted: Whether hover or selection elevation is active.
    ///   - isRecessed: Whether the surface is a nested tray inside a primary module.
    /// - Returns: Translucent wash `Color` preserving Apple Control Center vibrancy.
    public static func glassOverlayTint(
        for colorScheme: ColorScheme,
        isHighlighted: Bool,
        isRecessed: Bool = false
    ) -> Color {
        switch colorScheme {
        case .dark:
            if isRecessed {
                return Color.black.opacity(isHighlighted ? 0.16 : 0.22)
            }
            return Color.white.opacity(isHighlighted ? 0.09 : 0.04)
        case .light:
            if isRecessed {
                return Color.black.opacity(isHighlighted ? 0.045 : 0.03)
            }
            return Color.white.opacity(isHighlighted ? 0.56 : 0.36)
        @unknown default:
            return Color.primary.opacity(isHighlighted ? 0.07 : 0.03)
        }
    }

    /// Computes the top-lit `0.5pt` specular inner rim gradient mimicking macOS Control Center cards.
    ///
    /// - Parameters:
    ///   - colorScheme: Current macOS Light or Dark appearance.
    ///   - isHighlighted: Whether hover or active selection highlight is present.
    ///   - isHighContrast: Whether macOS `Increase Contrast` accessibility is enabled.
    /// - Returns: Vertical `LinearGradient` suitable for `.strokeBorder(...)`.
    public static func glassBorderGradient(
        for colorScheme: ColorScheme,
        isHighlighted: Bool,
        isHighContrast: Bool
    ) -> LinearGradient {
        if isHighContrast {
            let stroke = Color.primary.opacity(isHighlighted ? 0.45 : 0.32)
            return LinearGradient(colors: [stroke, stroke], startPoint: .top, endPoint: .bottom)
        }
        switch colorScheme {
        case .dark:
            let top = Color.white.opacity(isHighlighted ? 0.28 : 0.19)
            let bottom = Color.white.opacity(isHighlighted ? 0.11 : 0.06)
            return LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom)
        case .light:
            let top = Color.white.opacity(isHighlighted ? 0.85 : 0.72)
            let bottom = Color.black.opacity(isHighlighted ? 0.14 : 0.08)
            return LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom)
        @unknown default:
            let fallback = Color.primary.opacity(isHighlighted ? 0.16 : 0.09)
            return LinearGradient(colors: [fallback, fallback], startPoint: .top, endPoint: .bottom)
        }
    }

    /// Computes circular ring background track opacity calibrated for Light, Dark, and High Contrast.
    ///
    /// - Parameters:
    ///   - colorScheme: Current macOS Light or Dark appearance.
    ///   - isHighContrast: Whether macOS `Increase Contrast` accessibility is enabled.
    /// - Returns: Track opacity scalar in `0...1`.
    public static func ringTrackOpacity(
        for colorScheme: ColorScheme,
        isHighContrast: Bool
    ) -> Double {
        if isHighContrast {
            return 0.24
        }
        return colorScheme == .dark ? 0.15 : 0.10
    }

    // MARK: - Semantic Battery Color Mapping

    /// Resolves the dynamic Apple system semantic color for a device's battery state.
    ///
    /// - Parameters:
    ///   - percentage: Clamped state-of-charge (`0...100`).
    ///   - chargingState: Current charging direction.
    ///   - presence: Live reachability or light-sleep status.
    ///   - isStale: Whether the reading has exceeded its freshness window.
    ///   - hasKnownReading: `true` for real/cached battery readings; `false` for cold-start asleep
    ///     placeholders (which always return neutral `.secondary` and never trigger `systemRed`).
    /// - Returns: Dynamic `Color` adapting automatically to Light Mode, Dark Mode, and High Contrast.
    public static func batteryTint(
        percentage: UInt8,
        chargingState: ChargingState,
        presence: PresenceState,
        isStale: Bool,
        hasKnownReading: Bool = true
    ) -> Color {
        if !hasKnownReading || presence == .offline || isStale {
            return .secondary
        }
        if chargingState == .charging || chargingState == .full {
            return Color(nsColor: .systemGreen)
        }
        switch percentage {
        case 0...10:
            return Color(nsColor: .systemRed)
        case 11...20:
            return Color(nsColor: .systemOrange)
        default:
            return Color(nsColor: .systemGreen)
        }
    }

    /// Resolves a semantic tint for an individual AirPods earbud or charging case percentage.
    ///
    /// - Parameter percentage: Individual component battery percentage (`0...100`).
    /// - Returns: Semantic warning tint when `<= 20%`, otherwise `.secondary` to avoid visual noise.
    public static func partPillTint(for percentage: UInt8) -> Color {
        switch percentage {
        case 0...10:
            return Color(nsColor: .systemRed)
        case 11...20:
            return Color(nsColor: .systemOrange)
        default:
            return .secondary
        }
    }

    // MARK: - SF Symbols 6 Glyph, Apple Ecosystem & Localized Label Mapping

    /// Evaluates whether `device` belongs to the Apple first-party ecosystem, covering primary
    /// devices (Mac, iPhone, iPad, Apple Watch), Continuity BLE / `idevice::` transports, and
    /// first-party accessories (AirPods, Beats, Magic Mouse/Keyboard/Trackpad, Apple Pencil, HomePod).
    ///
    /// - Parameter device: Normalized battery snapshot to inspect.
    /// - Returns: `true` if `device` is an Apple ecosystem host or first-party accessory.
    public static func isAppleEcosystemDevice(_ device: UnifiedDeviceSnapshot) -> Bool {
        switch device.category {
        case .mac, .phone, .tablet, .watch:
            return true
        default:
            break
        }

        if device.sourceDriver == "macos::ContinuityBLE"
            || device.sourceDriver.hasPrefix("idevice::")
        {
            return true
        }

        let normalizedName = normalizedDeviceName(device.displayName)
        let appleAccessoryKeywords = [
            "airpods",
            "beats",
            "powerbeats",
            "magic mouse",
            "magic keyboard",
            "magic trackpad",
            "妙控",
            "apple pencil",
            "homepod",
        ]
        return appleAccessoryKeywords.contains { normalizedName.contains($0) }
    }

    /// Maps a `DeviceCategory` to its canonical SF Symbols 6 hierarchical symbol name.
    ///
    /// - Parameter category: Normalized hardware category.
    /// - Returns: SF Symbol identifier available on macOS 14.0+.
    public static func symbolName(for category: DeviceCategory) -> String {
        switch category {
        case .mac:
            return "laptopcomputer"
        case .ups:
            return "bolt.batteryblock.fill"
        case .phone:
            return "iphone"
        case .tablet:
            return "ipad"
        case .watch:
            return "applewatch"
        case .earbuds:
            return "airpodspro"
        case .headset:
            return "headphones"
        case .mouse:
            return "computermouse.fill"
        case .keyboard:
            return "keyboard.fill"
        case .trackpad:
            return "rectangle.and.hand.point.up.left.fill"
        case .controller:
            return "gamecontroller.fill"
        case .other:
            return "dot.radiowaves.left.and.right"
        }
    }

    /// Maps a `UnifiedDeviceSnapshot` to a hardware-refined SF Symbols 6 glyph, specializing
    /// Apple Pencil / stylus accessories (`"pencil.and.outline"`) and desktop Macs (`"macmini.fill"`,
    /// `"macstudio.fill"`) while delegating all other devices to `symbolName(for: device.category)`.
    ///
    /// - Parameter device: Normalized device battery snapshot.
    /// - Returns: SF Symbol identifier available on macOS 14.0+.
    public static func symbolName(for device: UnifiedDeviceSnapshot) -> String {
        let normalizedName = normalizedDeviceName(device.displayName)
        if normalizedName.contains("pencil") || normalizedName.contains("stylus") {
            return "pencil.and.outline"
        }
        if device.category == .mac {
            if normalizedName.contains("mac mini") {
                return "macmini.fill"
            }
            if normalizedName.contains("mac studio") {
                return "macstudio.fill"
            }
        }
        return symbolName(for: device.category)
    }

    private static func normalizedDeviceName(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .lowercased()
    }

    /// Maps a `DeviceCategory` to a concise localized display label.
    ///
    /// - Parameters:
    ///   - category: Normalized hardware category.
    ///   - language: Resolved display language (defaults to `OmniL10nStore.currentResolvedLanguage()`).
    /// - Returns: Localized display title.
    public static func categoryDisplayName(
        for category: DeviceCategory,
        language: ResolvedLanguage = OmniL10nStore.currentResolvedLanguage()
    ) -> String {
        switch category {
        case .mac:
            return "Mac"
        case .ups:
            return "UPS"
        case .phone:
            return "iPhone"
        case .tablet:
            return "iPad"
        case .watch:
            return "Apple Watch"
        case .earbuds:
            return OmniL10n.text(zh: "分体耳机", en: "Earbuds", language: language)
        case .headset:
            return OmniL10n.text(zh: "头戴耳机", en: "Headset", language: language)
        case .mouse:
            return OmniL10n.text(zh: "鼠标", en: "Mouse", language: language)
        case .keyboard:
            return OmniL10n.text(zh: "键盘", en: "Keyboard", language: language)
        case .trackpad:
            return OmniL10n.text(zh: "触控板", en: "Trackpad", language: language)
        case .controller:
            return OmniL10n.text(zh: "手柄", en: "Controller", language: language)
        case .other:
            return OmniL10n.text(zh: "其他外设", en: "Other", language: language)
        }
    }

    /// Maps a `TransportKind` to a compact user-facing Apple badge label.
    ///
    /// - Parameters:
    ///   - transport: Underlying telemetry bus kind.
    ///   - language: Resolved display language (defaults to `OmniL10nStore.currentResolvedLanguage()`).
    /// - Returns: Short localized transport tag (`2.4G`, `Wi-Fi`, `BLE`, etc.).
    public static func transportBadgeTitle(
        for transport: TransportKind,
        language: ResolvedLanguage = OmniL10nStore.currentResolvedLanguage()
    ) -> String {
        switch transport {
        case .internal:
            return OmniL10n.text(zh: "内置", en: "Built-In", language: language)
        case .usb24g:
            return "2.4G"
        case .usbWired:
            return "USB-C"
        case .wifiLockdown, .wifiCompanion:
            return "Wi-Fi"
        case .bluetoothClassic:
            return "BT"
        case .bluetoothLe:
            return "BLE"
        case .remoteLan:
            return OmniL10n.text(zh: "跨机", en: "LAN", language: language)
        }
    }

    /// Maps a `TransportKind` to an SF Symbols glyph for micro-pills and diagnostics.
    ///
    /// - Parameter transport: Underlying telemetry bus kind.
    /// - Returns: Compact SF Symbol name.
    public static func transportSymbolName(for transport: TransportKind) -> String {
        switch transport {
        case .internal:
            return "laptopcomputer"
        case .usb24g:
            return "antenna.radiowaves.left.and.right"
        case .usbWired:
            return "cable.connector"
        case .wifiLockdown, .wifiCompanion:
            return "wifi"
        case .bluetoothClassic, .bluetoothLe:
            return "wave.3.right"
        case .remoteLan:
            return "network"
        }
    }

    /// Produces a concise localized state phrase for VoiceOver and diagnostic rows.
    ///
    /// - Parameters:
    ///   - device: Device battery snapshot.
    ///   - language: Resolved display language (defaults to `OmniL10nStore.currentResolvedLanguage()`).
    /// - Returns: Localized state description (e.g. `"充电中"` / `"Charging"`, `"浅休眠"` / `"Asleep"`).
    public static func statusDescription(
        for device: UnifiedDeviceSnapshot,
        language: ResolvedLanguage = OmniL10nStore.currentResolvedLanguage()
    ) -> String {
        if device.presence == .offline {
            return OmniL10n.text(zh: "离线", en: "Offline", language: language)
        }
        if !device.hasKnownReading {
            return asleepPlaceholderStatusText(for: language)
        }
        if device.isStale {
            return OmniL10n.text(zh: "缓存过期", en: "Stale", language: language)
        }
        if device.chargingState == .charging {
            return OmniL10n.text(zh: "充电中", en: "Charging", language: language)
        }
        if device.chargingState == .full {
            return OmniL10n.text(zh: "已充满", en: "Charged", language: language)
        }
        if device.presence == .asleep {
            return OmniL10n.text(zh: "浅休眠", en: "Asleep", language: language)
        }
        return OmniL10n.text(zh: "在线", en: "Connected", language: language)
    }

    /// Formats a compact relative freshness label for a Unix timestamp.
    ///
    /// - Parameters:
    ///   - unixTimestamp: Last successful hardware read timestamp in seconds.
    ///   - now: Reference current date.
    ///   - language: Resolved display language (defaults to `OmniL10nStore.currentResolvedLanguage()`).
    /// - Returns: Concise localized relative age string (e.g. `"刚刚"` / `"Just now"`, `"18秒前"` / `"18s ago"`).
    public static func relativeUpdatedText(
        for unixTimestamp: UInt64,
        now: Date = Date(),
        language: ResolvedLanguage = OmniL10nStore.currentResolvedLanguage()
    ) -> String {
        let nowUnix = UInt64(max(0, now.timeIntervalSince1970))
        guard nowUnix >= unixTimestamp else {
            return OmniL10n.text(zh: "刚刚", en: "Just now", language: language)
        }
        let delta = nowUnix - unixTimestamp
        if delta < 10 {
            return OmniL10n.text(zh: "刚刚", en: "Just now", language: language)
        }
        if delta < 60 {
            return OmniL10n.text(zh: "\(delta)秒前", en: "\(delta)s ago", language: language)
        }
        let minutes = delta / 60
        if minutes < 60 {
            return OmniL10n.text(zh: "\(minutes)分钟前", en: "\(minutes)m ago", language: language)
        }
        let hours = minutes / 60
        return OmniL10n.text(zh: "\(hours)小时前", en: "\(hours)h ago", language: language)
    }

    /// Builds a self-contained plain-text diagnostic summary for clipboard export.
    ///
    /// - Parameters:
    ///   - device: Target device snapshot.
    ///   - resolvedName: Optional user-configured alias if different from `device.displayName`.
    ///   - macDiagnostics: Optional `AppleSmartBattery` health/cycle summary for internal Mac cards.
    ///   - language: Resolved display language for human-readable parenthetical labels.
    /// - Returns: Multi-line diagnostic block suitable for pasting into bug reports or support threads.
    public static func diagnosticSummary(
        for device: UnifiedDeviceSnapshot,
        resolvedName: String? = nil,
        macDiagnostics: AppleMacDiagnosticsSummary? = nil,
        language: ResolvedLanguage = OmniL10nStore.currentResolvedLanguage()
    ) -> String {
        let formatter = ISO8601DateFormatter()
        let updatedISO = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(device.lastUpdatedUnix)))
        var lines: [String] = [
            "=== OmniBattery Device Diagnostics ===",
            "Name: \(resolvedName ?? device.displayName)",
        ]
        if let resolvedName, resolvedName != device.displayName {
            lines.append("Hardware Name: \(device.displayName)")
        }
        lines.append("ID: \(device.id)")
        lines.append("Category: \(device.category.rawValue) (\(categoryDisplayName(for: device.category, language: language)))")
        lines.append("Transport: \(device.transport.rawValue) (\(transportBadgeTitle(for: device.transport, language: language)))")
        lines.append("Source Driver: \(device.sourceDriver)")
        let batteryReadout = device.hasKnownReading ? "\(device.capacityPct)%" : "—"
        lines.append("Battery: \(batteryReadout) (\(statusDescription(for: device, language: language)))")
        lines.append("Known Reading: \(device.hasKnownReading ? "true" : "false")")
        if let mv = device.voltageMv {
            lines.append("Pack Voltage: \(mv) mV")
        }
        if device.category == .mac, let macDiagnostics {
            if let health = macDiagnostics.healthPercent {
                lines.append(String(format: "Battery Health: %.1f%%", health))
            }
            if let cycles = macDiagnostics.cycleCount {
                lines.append("Cycle Count: \(cycles)")
            }
            if let nom = macDiagnostics.nominalChargeCapacityMah,
               let des = macDiagnostics.designCapacityMah {
                lines.append("Capacity: \(nom) / \(des) mAh")
            }
            if let watts = macDiagnostics.adapterWatts {
                lines.append("Adapter Power: \(watts) W")
            }
        }
        if let parts = device.parts {
            let l = parts.left.map { "\($0)%" } ?? "—"
            let r = parts.right.map { "\($0)%" } ?? "—"
            let c = parts.case.map { "\($0)%" } ?? "—"
            lines.append("Earbud Parts: L \(l) · R \(r) · Case \(c)")
        }
        lines.append("Charging State: \(device.chargingState.rawValue)")
        lines.append("Presence: \(device.presence.rawValue) | Stale: \(device.isStale ? "true" : "false")")
        if let conflict = device.conflictProcess, !conflict.isEmpty {
            lines.append("HID Conflict Process: \(conflict)")
        }
        lines.append("Last Updated: \(updatedISO) (\(device.lastUpdatedUnix))")
        return lines.joined(separator: "\n")
    }

    /// Generates a deterministic 6-hour sample trajectory for showcase preview mode so expanded
    /// cards can demonstrate `AppleBatterySparkline` and `DischargeSlopeEstimator` without live history.
    ///
    /// - Parameters:
    ///   - device: Showcase device snapshot.
    ///   - nowUnix: Reference timestamp in seconds.
    /// - Returns: Chronological `[BatteryHistorySample]` leading up to `device.capacityPct`.
    public static func showcaseHistorySamples(
        for device: UnifiedDeviceSnapshot,
        nowUnix: UInt64 = UInt64(Date().timeIntervalSince1970)
    ) -> [BatteryHistorySample] {
        guard device.hasKnownReading else { return [] }
        let endPct = Int(device.capacityPct)
        let spanHours = 6
        let stepCount = 6
        let stepSec = UInt64((spanHours * 3600) / stepCount)
        let deltaPerStep = device.chargingState == .charging ? -2 : 2
        return (0...stepCount).map { idx in
            let stepsFromEnd = stepCount - idx
            let rawPct = min(100, max(1, endPct + stepsFromEnd * deltaPerStep))
            let ts = nowUnix > UInt64(stepsFromEnd) * stepSec
                ? nowUnix - UInt64(stepsFromEnd) * stepSec
                : nowUnix
            return BatteryHistorySample(
                timestampUnix: ts,
                capacityPct: UInt8(rawPct),
                chargingState: device.chargingState,
                presence: idx == stepCount ? device.presence : .online
            )
        }
    }

    // MARK: - Showcase Sample Dataset (Design Preview & Xcode Canvas)

    /// Realistic 7-device showcase dataset modeling a full macOS desktop + Apple ecosystem setup
    /// (`Compx VGN 2.4G Mouse`, `AirPods Pro`, `iPhone`, `Apple Watch`, `2.4G Keyboard`,
    /// `Magic Trackpad`, and `DualSense Controller`).
    ///
    /// - Parameters:
    ///   - nowUnix: Reference Unix timestamp in seconds.
    ///   - language: Resolved display language for showcase sample names.
    /// - Returns: Deterministic array of `UnifiedDeviceSnapshot` values for previews and showcase mode.
    public static func showcaseDevices(
        nowUnix: UInt64 = UInt64(Date().timeIntervalSince1970),
        language: ResolvedLanguage = OmniL10nStore.currentResolvedLanguage()
    ) -> [UnifiedDeviceSnapshot] {
        [
            UnifiedDeviceSnapshot(
                id: "hid:3554:f503:vgn-dragonfly",
                displayName: OmniL10n.text(zh: "VGN 蜻蜓无线鼠标", en: "VGN Dragonfly Wireless Mouse", language: language),
                category: .mouse,
                transport: .usb24g,
                sourceDriver: "hub_core::kysona",
                capacityPct: 85,
                voltageMv: 4045,
                parts: nil,
                chargingState: .discharging,
                chargingConfirmedAtUnix: nil,
                presence: .asleep,
                lastUpdatedUnix: nowUnix - 18,
                isStale: false
            ),
            UnifiedDeviceSnapshot(
                id: "bt:airpods-pro-2",
                displayName: "AirPods Pro",
                category: .earbuds,
                transport: .bluetoothLe,
                sourceDriver: "macos::SPBluetoothDataType",
                capacityPct: 89,
                voltageMv: nil,
                parts: EarbudParts(left: 92, right: 89, caseLevel: 76),
                chargingState: .discharging,
                chargingConfirmedAtUnix: nil,
                presence: .online,
                lastUpdatedUnix: nowUnix - 5,
                isStale: false
            ),
            UnifiedDeviceSnapshot(
                id: "idevice:iphone-wifi",
                displayName: "iPhone",
                category: .phone,
                transport: .wifiLockdown,
                sourceDriver: "idevice::diagnostics_relay",
                capacityPct: 94,
                voltageMv: 4290,
                parts: nil,
                chargingState: .charging,
                chargingConfirmedAtUnix: nowUnix,
                presence: .online,
                lastUpdatedUnix: nowUnix - 12,
                isStale: false
            ),
            UnifiedDeviceSnapshot(
                id: "idevice:apple-watch",
                displayName: "Apple Watch",
                category: .watch,
                transport: .wifiCompanion,
                sourceDriver: "idevice::companion_proxy",
                capacityPct: 18,
                voltageMv: nil,
                parts: nil,
                chargingState: .discharging,
                chargingConfirmedAtUnix: nil,
                presence: .online,
                lastUpdatedUnix: nowUnix - 25,
                isStale: false
            ),
            UnifiedDeviceSnapshot(
                id: "mac:internal",
                displayName: "MacBook Pro",
                category: .mac,
                transport: .internal,
                sourceDriver: "macos::AppleSmartBattery",
                capacityPct: 88,
                voltageMv: 12180,
                parts: nil,
                chargingState: .charging,
                chargingConfirmedAtUnix: nowUnix,
                presence: .online,
                lastUpdatedUnix: nowUnix - 4,
                isStale: false
            ),
            UnifiedDeviceSnapshot(
                id: "hid:1a2c:7fff:24g-kbd",
                displayName: OmniL10n.text(zh: "2.4G 无线机械键盘", en: "2.4G Wireless Keyboard", language: language),
                category: .keyboard,
                transport: .usb24g,
                sourceDriver: "hub_core::inspector",
                capacityPct: 64,
                voltageMv: 3910,
                parts: nil,
                chargingState: .discharging,
                chargingConfirmedAtUnix: nil,
                presence: .online,
                lastUpdatedUnix: nowUnix - 30,
                isStale: false
            ),
            UnifiedDeviceSnapshot(
                id: "bt:magic-trackpad",
                displayName: OmniL10n.text(zh: "妙控板", en: "Magic Trackpad", language: language),
                category: .trackpad,
                transport: .bluetoothClassic,
                sourceDriver: "macos::SPBluetoothDataType",
                capacityPct: 52,
                voltageMv: nil,
                parts: nil,
                chargingState: .discharging,
                chargingConfirmedAtUnix: nil,
                presence: .online,
                lastUpdatedUnix: nowUnix - 42,
                isStale: false
            ),
            UnifiedDeviceSnapshot(
                id: "bt:dualsense-edge",
                displayName: OmniL10n.text(zh: "DualSense 手柄", en: "DualSense Controller", language: language),
                category: .controller,
                transport: .bluetoothClassic,
                sourceDriver: "macos::SPBluetoothDataType",
                capacityPct: 9,
                voltageMv: nil,
                parts: nil,
                chargingState: .discharging,
                chargingConfirmedAtUnix: nil,
                presence: .online,
                lastUpdatedUnix: nowUnix - 55,
                isStale: false
            ),
        ]
    }
}
