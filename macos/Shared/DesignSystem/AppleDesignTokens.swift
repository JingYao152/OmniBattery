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

/// Single-source-of-truth Apple Human Interface Guidelines (HIG) Liquid Glass design tokens shared
/// across `OmniBattery.app` (`MenuBarExtra` Control Center popover & sidebar settings) and
/// `OmniBatteryWidgetExtension`.
///
/// Combines macOS native dynamic semantic colors, translucent Liquid Glass refraction gradients,
/// prismatic specular inner rims, continuous squircle geometry, and SF Pro Rounded tabular digits.
/// All members are immutable or pure functions and therefore safe to invoke from any concurrency
/// domain (`Sendable`).
public enum AppleDesignTokens: Sendable {
    // MARK: - Layout & Compact Liquid Glass Geometry

    /// Standard Control Center menu bar popover width (`340pt`).
    public static let popoverWidth: CGFloat = 340
    /// Crisp outer padding calibrated for high-density Control Center modules (`12pt`).
    public static let modulePadding: CGFloat = 12
    /// Continuous squircle radius for primary Liquid Glass cards (`13pt`).
    public static let cardCornerRadius: CGFloat = 13
    /// Continuous squircle radius for nested recessed telemetry wells and filter rails (`10pt`).
    public static let recessedCornerRadius: CGFloat = 10
    /// Continuous corner radius for transport and earbud micro-pills (`6.5pt`).
    public static let pillCornerRadius: CGFloat = 6.5
    /// Prismatic inner hairline stroke width (`0.55pt`).
    public static let hairlineWidth: CGFloat = 0.55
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

    // MARK: - Liquid Glass Optical Refraction, Specular Rim & Liquid Fill Tokens

    /// Computes the base translucent tint wash layered atop `.ultraThinMaterial` / `.thinMaterial`.
    ///
    /// - Parameters:
    ///   - colorScheme: Current macOS Light or Dark appearance.
    ///   - isHighlighted: Whether hover or selection elevation is active.
    ///   - isRecessed: Whether the surface is a nested recessed tray inside a primary module.
    /// - Returns: Translucent base `Color` preserving Apple Control Center vibrancy.
    public static func glassOverlayTint(
        for colorScheme: ColorScheme,
        isHighlighted: Bool,
        isRecessed: Bool = false
    ) -> Color {
        switch colorScheme {
        case .dark:
            if isRecessed {
                return Color.black.opacity(isHighlighted ? 0.20 : 0.27)
            }
            return Color.white.opacity(isHighlighted ? 0.085 : 0.038)
        case .light:
            if isRecessed {
                return Color.black.opacity(isHighlighted ? 0.052 : 0.036)
            }
            return Color.white.opacity(isHighlighted ? 0.64 : 0.44)
        @unknown default:
            return Color.primary.opacity(isHighlighted ? 0.07 : 0.03)
        }
    }

    /// Computes the diagonal top-leading to bottom-trailing Liquid Glass refraction sheen layered
    /// over translucent card surfaces.
    ///
    /// - Parameters:
    ///   - colorScheme: Current macOS Light or Dark appearance.
    ///   - isHighlighted: Whether hover or active expansion is present.
    ///   - isRecessed: Whether the surface is a recessed inner tray.
    /// - Returns: Subtle diagonal `LinearGradient` creating weightless optical depth.
    public static func liquidGlassSheenGradient(
        for colorScheme: ColorScheme,
        isHighlighted: Bool,
        isRecessed: Bool = false
    ) -> LinearGradient {
        if isRecessed {
            let top = colorScheme == .dark
                ? Color.black.opacity(0.14)
                : Color.black.opacity(0.025)
            let bottom = colorScheme == .dark
                ? Color.white.opacity(0.02)
                : Color.white.opacity(0.18)
            return LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
        }

        switch colorScheme {
        case .dark:
            let topLeading = Color.white.opacity(isHighlighted ? 0.115 : 0.065)
            let mid = Color.white.opacity(isHighlighted ? 0.03 : 0.012)
            let bottomTrailing = Color.black.opacity(isHighlighted ? 0.05 : 0.10)
            return LinearGradient(
                colors: [topLeading, mid, bottomTrailing],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .light:
            let topLeading = Color.white.opacity(isHighlighted ? 0.68 : 0.50)
            let mid = Color.white.opacity(isHighlighted ? 0.24 : 0.14)
            let bottomTrailing = Color.black.opacity(0.02)
            return LinearGradient(
                colors: [topLeading, mid, bottomTrailing],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        @unknown default:
            return LinearGradient(colors: [.clear, .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    /// Computes the prismatic top-leading specular inner rim gradient for Liquid Glass surfaces.
    ///
    /// - Parameters:
    ///   - colorScheme: Current macOS Light or Dark appearance.
    ///   - isHighlighted: Whether hover or active selection highlight is present.
    ///   - isHighContrast: Whether macOS `Increase Contrast` accessibility is enabled.
    ///   - accentTint: Optional semantic accent blended subtly into highlighted rims.
    /// - Returns: Diagonal `LinearGradient` suitable for `.strokeBorder(...)`.
    public static func liquidGlassRimGradient(
        for colorScheme: ColorScheme,
        isHighlighted: Bool,
        isHighContrast: Bool,
        accentTint: Color? = nil
    ) -> LinearGradient {
        if isHighContrast {
            let stroke = (accentTint ?? Color.primary).opacity(isHighlighted ? 0.52 : 0.34)
            return LinearGradient(colors: [stroke, stroke], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        switch colorScheme {
        case .dark:
            let topLead = isHighlighted
                ? (accentTint?.opacity(0.45) ?? Color.white.opacity(0.32))
                : Color.white.opacity(0.20)
            let mid = Color.white.opacity(isHighlighted ? 0.13 : 0.075)
            let bottomTrail = Color.white.opacity(isHighlighted ? 0.09 : 0.04)
            return LinearGradient(
                colors: [topLead, mid, bottomTrail],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .light:
            let topLead = isHighlighted
                ? (accentTint?.opacity(0.42) ?? Color.white.opacity(0.92))
                : Color.white.opacity(0.80)
            let mid = Color.primary.opacity(isHighlighted ? 0.10 : 0.06)
            let bottomTrail = Color.black.opacity(isHighlighted ? 0.13 : 0.07)
            return LinearGradient(
                colors: [topLead, mid, bottomTrail],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        @unknown default:
            let fallback = Color.primary.opacity(isHighlighted ? 0.16 : 0.09)
            return LinearGradient(colors: [fallback, fallback], startPoint: .top, endPoint: .bottom)
        }
    }

    /// Backward-compatible wrapper forwarding to `liquidGlassRimGradient`.
    ///
    /// - Parameters:
    ///   - colorScheme: Current macOS Light or Dark appearance.
    ///   - isHighlighted: Whether hover or active selection highlight is present.
    ///   - isHighContrast: Whether macOS `Increase Contrast` accessibility is enabled.
    /// - Returns: Specular rim `LinearGradient`.
    public static func glassBorderGradient(
        for colorScheme: ColorScheme,
        isHighlighted: Bool,
        isHighContrast: Bool
    ) -> LinearGradient {
        liquidGlassRimGradient(
            for: colorScheme,
            isHighlighted: isHighlighted,
            isHighContrast: isHighContrast
        )
    }

    /// Computes a luminous horizontal liquid-fill gradient for battery capsule bars.
    ///
    /// - Parameters:
    ///   - baseTint: Semantic battery color from `batteryTint(...)`.
    ///   - colorScheme: Active macOS Light or Dark appearance.
    /// - Returns: Horizontal `LinearGradient` with subtle leading depth and trailing glow.
    public static func liquidBatteryGradient(
        for baseTint: Color,
        colorScheme: ColorScheme
    ) -> LinearGradient {
        let leading = baseTint.opacity(colorScheme == .dark ? 0.84 : 0.88)
        let trailing = baseTint
        return LinearGradient(
            colors: [leading, trailing],
            startPoint: .leading,
            endPoint: .trailing
        )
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
            return 0.25
        }
        return colorScheme == .dark ? 0.14 : 0.095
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

    // MARK: - Apple Ecosystem Classification & SF Symbols 6 Mapping

    /// Evaluates whether `device` belongs to the first-party Apple hardware ecosystem (including
    /// Mac, iPhone, iPad, Apple Watch, AirPods, Beats, Magic Mouse/Keyboard/Trackpad, Apple Pencil,
    /// and HomePod).
    ///
    /// - Parameter device: Normalized device snapshot to inspect.
    /// - Returns: `true` for Apple first-party devices and Continuity/iDevice telemetry sources.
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

        let normalized = normalizedDeviceName(device.displayName)
        let appleTokens = [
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
        return appleTokens.contains { normalized.contains($0) }
    }

    /// Maps a specific `UnifiedDeviceSnapshot` to its most accurate SF Symbols 6 hierarchical glyph,
    /// refining generic `.mac` or `.other` categories for `Mac mini`, `Mac Studio`, `iMac`,
    /// `Mac Pro`, and `Apple Pencil` while falling back to `symbolName(for: device.category)`.
    ///
    /// - Parameter device: Normalized hardware snapshot.
    /// - Returns: SF Symbol identifier available on macOS 14.0+.
    public static func symbolName(for device: UnifiedDeviceSnapshot) -> String {
        let normalized = normalizedDeviceName(device.displayName)
        if normalized.contains("pencil") || normalized.contains("stylus") || normalized.contains("手写笔") {
            return "pencil.and.outline"
        }
        if device.category == .mac {
            if normalized.contains("mac mini") {
                return "macmini.fill"
            }
            if normalized.contains("mac studio") {
                return "macstudio.fill"
            }
            if normalized.contains("imac") {
                return "desktopcomputer"
            }
            if normalized.contains("mac pro") {
                return "macpro.gen3.fill"
            }
        }
        return symbolName(for: device.category)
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

    /// Builds a compact single-line label for narrow ring cells (`systemSmall` 2×2 / 4-ring docks)
    /// by trimming verbose receiver suffixes (`"2.4G Receiver"`, `"Wireless"`) before truncating.
    ///
    /// - Parameter rawName: Resolved user alias or hardware display name.
    /// - Returns: Concise human-readable device title.
    public static func compactRingLabel(for rawName: String) -> String {
        var cleaned = rawName
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let removableSuffixes = [
            " 2.4GHz Wireless Receiver",
            " 2.4G Wireless Receiver",
            " 2.4GHz Receiver",
            " 2.4G Receiver",
            " Wireless Receiver",
            " USB Receiver",
            " Receiver",
            " 无线接收器",
            " 接收器",
        ]
        for suffix in removableSuffixes {
            if cleaned.lowercased().hasSuffix(suffix.lowercased()),
               cleaned.count > suffix.count + 2
            {
                cleaned = String(cleaned.dropLast(suffix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        if cleaned.lowercased().hasPrefix("compx "), cleaned.count > 8 {
            cleaned = String(cleaned.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return cleaned.isEmpty ? rawName : cleaned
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

    /// Realistic 8-device showcase dataset modeling a full macOS desktop + Apple ecosystem setup
    /// (`Compx VGN 2.4G Mouse`, `AirPods Pro`, `iPhone`, `Apple Watch`, `MacBook Pro`,
    /// `2.4G Keyboard`, `Magic Trackpad`, and `DualSense Controller`).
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
