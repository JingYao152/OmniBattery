import AppKit
import SwiftUI

/// Visual elevation style for `AppleGlassSurface`.
public enum AppleGlassSurfaceStyle: Sendable {
    /// Primary macOS Control Center module card (`.ultraThinMaterial` + specular `0.5pt` inner rim).
    case card
    /// Nested recessed container (e.g. hidden-devices disclosure tray or code hex preview).
    case recessed
}

/// Translucent Control Center module surface that adapts seamlessly across Light Mode, Dark Mode,
/// `Increase Contrast`, and `Reduce Transparency` (falling back to opaque semantic surfaces).
public struct AppleGlassSurface<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private let cornerRadius: CGFloat
    private let isHighlighted: Bool
    private let style: AppleGlassSurfaceStyle
    private let content: Content

    /// Creates an Apple HIG translucent card container.
    ///
    /// - Parameters:
    ///   - cornerRadius: Continuous squircle radius (defaults to `14pt`).
    ///   - isHighlighted: Whether hover or selection elevation is active.
    ///   - style: Surface elevation tier (`.card` or `.recessed`).
    ///   - content: Child view hierarchy.
    public init(
        cornerRadius: CGFloat = AppleDesignTokens.cardCornerRadius,
        isHighlighted: Bool = false,
        style: AppleGlassSurfaceStyle = .card,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.isHighlighted = isHighlighted
        self.style = style
        self.content = content()
    }

    private var isHighContrast: Bool {
        colorSchemeContrast == .increased
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                if reduceTransparency {
                    shape
                        .fill(
                            Color(
                                nsColor: style == .recessed
                                    ? .windowBackgroundColor
                                    : .controlBackgroundColor
                            )
                        )
                        .overlay {
                            if isHighlighted {
                                shape.fill(Color(nsColor: .selectedContentBackgroundColor).opacity(0.12))
                            }
                        }
                } else {
                    shape
                        .fill(style == .card ? .ultraThinMaterial : .thinMaterial)
                        .overlay {
                            shape.fill(
                                AppleDesignTokens.glassOverlayTint(
                                    for: colorScheme,
                                    isHighlighted: isHighlighted,
                                    isRecessed: style == .recessed
                                )
                            )
                        }
                }
            }
            .overlay {
                if reduceTransparency {
                    shape.strokeBorder(
                        Color(nsColor: .separatorColor).opacity(isHighlighted ? 0.95 : 0.72),
                        lineWidth: isHighContrast ? 1.0 : AppleDesignTokens.hairlineWidth
                    )
                } else {
                    shape.strokeBorder(
                        AppleDesignTokens.glassBorderGradient(
                            for: colorScheme,
                            isHighlighted: isHighlighted,
                            isHighContrast: isHighContrast
                        ),
                        lineWidth: isHighContrast ? 1.0 : AppleDesignTokens.hairlineWidth
                    )
                }
            }
            .shadow(
                color: colorScheme == .light && !reduceTransparency && style == .card
                    ? Color.black.opacity(isHighlighted ? 0.08 : 0.04)
                    : .clear,
                radius: isHighlighted ? 4 : 2,
                x: 0,
                y: 1
            )
    }
}

/// Iconic Apple Batteries-widget circular ring gauge with SF Symbols 6 center glyph and
/// bottom-right micro status badge (`bolt.fill` charging, `moon.zzz.fill` 2.4G light sleep,
/// or `exclamationmark.circle.fill` stale/offline).
public struct AppleBatteryRingGauge: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Normalized device snapshot rendered by this gauge.
    public let device: UnifiedDeviceSnapshot
    /// Outer diameter of the circular track in points.
    public var diameter: CGFloat
    /// Stroke width of the circular track and battery arc in points.
    public var lineWidth: CGFloat
    /// Optional resolved custom alias used for VoiceOver accessibility announcements.
    public var displayNameOverride: String?
    /// Optional explicit resolved display language (defaults to `OmniL10n.shared.resolved`).
    public var language: ResolvedLanguage?

    /// Creates a circular Apple HIG battery ring gauge.
    ///
    /// - Parameters:
    ///   - device: Hardware battery snapshot.
    ///   - diameter: Outer ring diameter in points (defaults to `46pt`).
    ///   - lineWidth: Circular stroke thickness in points (defaults to `4.5pt`).
    ///   - displayNameOverride: Optional user alias for VoiceOver accessibility text.
    ///   - language: Optional resolved language override (useful for deterministic `WidgetKit` entries).
    public init(
        device: UnifiedDeviceSnapshot,
        diameter: CGFloat = 46,
        lineWidth: CGFloat = 4.5,
        displayNameOverride: String? = nil,
        language: ResolvedLanguage? = nil
    ) {
        self.device = device
        self.diameter = diameter
        self.lineWidth = lineWidth
        self.displayNameOverride = displayNameOverride
        self.language = language
    }

    private var effectiveLanguage: ResolvedLanguage {
        language ?? OmniL10n.shared.resolved
    }

    private var progress: CGFloat {
        guard device.hasKnownReading else { return 0 }
        return CGFloat(min(max(Int(device.capacityPct), 0), 100)) / 100.0
    }

    private var tint: Color {
        AppleDesignTokens.batteryTint(
            percentage: device.capacityPct,
            chargingState: device.chargingState,
            presence: device.presence,
            isStale: device.isStale,
            hasKnownReading: device.hasKnownReading
        )
    }

    private var isHighContrast: Bool {
        colorSchemeContrast == .increased
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                Circle()
                    .stroke(
                        device.hasKnownReading
                            ? Color.primary.opacity(
                                AppleDesignTokens.ringTrackOpacity(
                                    for: colorScheme,
                                    isHighContrast: isHighContrast
                                )
                            )
                            : Color.secondary.opacity(0.25),
                        lineWidth: lineWidth
                    )

                if progress > 0 {
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(
                            tint,
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: progress)
                }

                Image(systemName: AppleDesignTokens.symbolName(for: device.category))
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(displayNameOverride ?? device.displayName)
        .accessibilityValue({
            let lang = effectiveLanguage
            let status = AppleDesignTokens.statusDescription(for: device, language: lang)
            if device.hasKnownReading {
                return OmniL10n.text(
                    zh: "\(device.capacityPct)%，\(status)",
                    en: "\(device.capacityPct)%, \(status)",
                    language: lang
                )
            }
            return status
        }())
    }

    @ViewBuilder
    private func statusBadgeView(_ badge: (name: String, color: Color)) -> some View {
        let badgeDiameter = max(13, diameter * 0.35)
        ZStack {
            if reduceTransparency {
                Circle()
                    .fill(Color(nsColor: .windowBackgroundColor))
            } else {
                Circle()
                    .fill(.regularMaterial)
                    .overlay {
                        Circle()
                            .fill(Color(nsColor: .windowBackgroundColor).opacity(colorScheme == .dark ? 0.55 : 0.78))
                    }
            }

            Circle()
                .strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10),
                    lineWidth: AppleDesignTokens.hairlineWidth
                )

            Image(systemName: badge.name)
                .font(.system(size: badgeDiameter * 0.56, weight: .bold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(badge.color)
        }
        .frame(width: badgeDiameter, height: badgeDiameter)
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.10), radius: 1.5, x: 0, y: 0.5)
    }

    private var statusBadgeSymbol: (name: String, color: Color)? {
        if device.isStale || device.presence == .offline {
            return ("exclamationmark.circle.fill", .secondary)
        }
        if !device.hasKnownReading {
            return ("moon.zzz.fill", .secondary)
        }
        if device.chargingState == .charging || device.chargingState == .full {
            return ("bolt.fill", Color(nsColor: .systemGreen))
        }
        if device.presence == .asleep {
            return ("moon.zzz.fill", .secondary)
        }
        return nil
    }
}

/// Liquid-fill horizontal battery capsule bar with calibrated contrast and optional height customization.
public struct AppleBatteryCapsuleBar: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Battery percentage (`0...100`).
    public let percentage: UInt8
    /// Apple semantic fill color.
    public let tint: Color
    /// Capsule height in points (defaults to `6pt`).
    public var height: CGFloat
    /// `true` when `percentage` reflects a known reading; `false` renders a neutral zero-fill track.
    public var hasKnownReading: Bool

    /// Creates a horizontal battery progress capsule bar.
    ///
    /// - Parameters:
    ///   - percentage: Clamped state-of-charge (`0...100`).
    ///   - tint: Dynamic semantic color from `AppleDesignTokens.batteryTint`.
    ///   - height: Bar thickness in points (defaults to `6pt`).
    ///   - hasKnownReading: `true` for real/cached readings; `false` for cold-start asleep placeholders.
    public init(percentage: UInt8, tint: Color, height: CGFloat = 6, hasKnownReading: Bool = true) {
        self.percentage = percentage
        self.tint = tint
        self.height = height
        self.hasKnownReading = hasKnownReading
    }

    public var body: some View {
        GeometryReader { proxy in
            let clamped = CGFloat(min(max(Int(percentage), 0), 100)) / 100.0
            let fillWidth: CGFloat = (!hasKnownReading || percentage == 0)
                ? 0
                : max(height, proxy.size.width * clamped)
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(
                        hasKnownReading
                            ? Color.primary.opacity(
                                colorSchemeContrast == .increased
                                    ? 0.20
                                    : (colorScheme == .dark ? 0.13 : 0.09)
                            )
                            : Color.secondary.opacity(0.25)
                    )

                if fillWidth > 0 {
                    Capsule(style: .continuous)
                        .fill(tint)
                        .overlay(alignment: .top) {
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.24))
                                .frame(height: max(1, height * 0.34))
                                .padding(.horizontal, 1)
                        }
                        .frame(width: min(proxy.size.width, fillWidth))
                        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: fillWidth)
                }
            }
        }
        .frame(height: height)
    }
}

/// Compact micro-pill tag for transport medium (`2.4G`, `Wi-Fi`, `BLE`), voltage (`4045 mV`),
/// or AirPods Left / Right / Case breakdown.
public struct AppleMicroPill: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// Monospaced-digit pill label text.
    public let text: String
    /// Optional leading SF Symbols glyph.
    public var systemImage: String?
    /// Foreground semantic tint (defaults to `.secondary`).
    public var tint: Color
    /// Whether to apply a soft semantic tinted background instead of neutral glass fill.
    public var isTintedBackground: Bool

    /// Creates an Apple HIG micro-pill tag.
    ///
    /// - Parameters:
    ///   - text: Concise pill text rendered in SF Pro Rounded tabular digits.
    ///   - systemImage: Optional leading SF Symbol name.
    ///   - tint: Foreground color (defaults to `.secondary`).
    ///   - isTintedBackground: When `true`, tints the pill fill with `tint.opacity(0.14)`.
    public init(
        _ text: String,
        systemImage: String? = nil,
        tint: Color = .secondary,
        isTintedBackground: Bool = false
    ) {
        self.text = text
        self.systemImage = systemImage
        self.tint = tint
        self.isTintedBackground = isTintedBackground
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppleDesignTokens.pillCornerRadius, style: .continuous)
        HStack(spacing: 3) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 8.5, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
            }
            Text(text)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background {
            shape.fill(
                isTintedBackground
                    ? tint.opacity(colorScheme == .dark ? 0.18 : 0.13)
                    : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.065)
            )
        }
        .overlay {
            if colorSchemeContrast == .increased {
                shape.strokeBorder(tint.opacity(0.35), lineWidth: AppleDesignTokens.hairlineWidth)
            }
        }
        .fixedSize(horizontal: true, vertical: true)
    }
}

/// Action callbacks driving native `.contextMenu` operations on `AppleGlassDeviceCard`.
///
/// Bound to `@MainActor` because every handler mutates UI state or clipboard/preferences on the
/// main actor.
@MainActor
public struct AppleDeviceCardActions {
    /// Pins or unpins the device beside the macOS menu bar icon.
    public let onTogglePin: @MainActor () -> Void
    /// Presents the custom alias rename sheet for the device.
    public let onRename: @MainActor () -> Void
    /// Hides or restores visibility for the device.
    public let onToggleHide: @MainActor () -> Void
    /// Copies the structured single-device diagnostic block to the system clipboard.
    public let onCopyDiagnostics: @MainActor () -> Void

    /// Creates a complete set of native context-menu callbacks for a device card.
    public init(
        onTogglePin: @escaping @MainActor () -> Void,
        onRename: @escaping @MainActor () -> Void,
        onToggleHide: @escaping @MainActor () -> Void,
        onCopyDiagnostics: @escaping @MainActor () -> Void
    ) {
        self.onTogglePin = onTogglePin
        self.onRename = onRename
        self.onToggleHide = onToggleHide
        self.onCopyDiagnostics = onCopyDiagnostics
    }
}

/// Interactive Control-Center-style device battery row supporting 2.4G millivolt telemetry,
/// light-sleep badges, AirPods Left / Right / Case split pills, and a full native macOS
/// `.contextMenu` (pin to menu bar, custom alias, hide/unhide, copy diagnostics).
public struct AppleGlassDeviceCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    /// Underlying hardware battery snapshot.
    public let device: UnifiedDeviceSnapshot
    /// Optional user-defined custom alias replacing `device.displayName`.
    public var displayNameOverride: String?
    /// Indicates whether this device is pinned beside the macOS menu bar icon.
    public var isPinned: Bool
    /// Indicates whether this card is rendered inside the hidden-devices disclosure list.
    public var isHiddenDevice: Bool
    /// Optional native `.contextMenu` actions; when `nil`, the card is non-interactive (e.g. static preview).
    public var actions: AppleDeviceCardActions?
    /// Optional explicit resolved display language (defaults to `OmniL10n.shared.resolved`).
    public var language: ResolvedLanguage?

    /// Creates an Apple HIG device battery card.
    ///
    /// - Parameters:
    ///   - device: Hardware battery snapshot.
    ///   - displayNameOverride: Optional custom user alias.
    ///   - isPinned: Whether the device is pinned beside the macOS menu bar icon.
    ///   - isHiddenDevice: Whether the device is currently hidden from primary views.
    ///   - actions: Optional `@MainActor` context menu handlers.
    ///   - language: Optional resolved language override.
    public init(
        device: UnifiedDeviceSnapshot,
        displayNameOverride: String? = nil,
        isPinned: Bool = false,
        isHiddenDevice: Bool = false,
        actions: AppleDeviceCardActions? = nil,
        language: ResolvedLanguage? = nil
    ) {
        self.device = device
        self.displayNameOverride = displayNameOverride
        self.isPinned = isPinned
        self.isHiddenDevice = isHiddenDevice
        self.actions = actions
        self.language = language
    }

    private var effectiveLanguage: ResolvedLanguage {
        language ?? OmniL10n.shared.resolved
    }

    private var resolvedName: String {
        if let override = displayNameOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            return override
        }
        return device.displayName
    }

    private var tint: Color {
        AppleDesignTokens.batteryTint(
            percentage: device.capacityPct,
            chargingState: device.chargingState,
            presence: device.presence,
            isStale: device.isStale,
            hasKnownReading: device.hasKnownReading
        )
    }

    private var hasSecondaryMetadataRow: Bool {
        !device.hasKnownReading || device.parts != nil || device.voltageMv != nil || device.isStale || device.presence == .offline
    }

    public var body: some View {
        cardContent
            .opacity(isHiddenDevice ? 0.72 : 1.0)
            .onHover { hovering in
                if reduceMotion {
                    isHovered = hovering
                } else {
                    withAnimation(.snappy(duration: 0.16)) {
                        isHovered = hovering
                    }
                }
            }
            .contextMenu {
                if let actions {
                    let lang = effectiveLanguage
                    if !isHiddenDevice {
                        Button {
                            actions.onTogglePin()
                        } label: {
                            Label(
                                isPinned
                                    ? OmniL10n.text(zh: "取消固定菜单栏", en: "Unpin from Menu Bar", language: lang)
                                    : OmniL10n.text(zh: "固定到菜单栏", en: "Pin to Menu Bar", language: lang),
                                systemImage: isPinned ? "pin.slash" : "pin"
                            )
                        }
                    }

                    Button {
                        actions.onRename()
                    } label: {
                        Label(
                            OmniL10n.text(zh: "自定义设备别名…", en: "Rename Device…", language: lang),
                            systemImage: "pencil"
                        )
                    }

                    Button {
                        actions.onToggleHide()
                    } label: {
                        Label(
                            isHiddenDevice
                                ? OmniL10n.text(zh: "取消隐藏设备", en: "Show Device", language: lang)
                                : OmniL10n.text(zh: "隐藏此设备", en: "Hide Device", language: lang),
                            systemImage: isHiddenDevice ? "eye" : "eye.slash"
                        )
                    }

                    Divider()

                    Button {
                        actions.onCopyDiagnostics()
                    } label: {
                        Label(
                            OmniL10n.text(zh: "复制单设备诊断信息", en: "Copy Diagnostics", language: lang),
                            systemImage: "doc.on.doc"
                        )
                    }
                }
            }
            .accessibilityHint(
                actions == nil
                    ? ""
                    : OmniL10n.text(
                        zh: "右键可固定到菜单栏、修改别名、隐藏或复制诊断信息",
                        en: "Right-click to pin to the menu bar, rename, hide, or copy diagnostics",
                        language: effectiveLanguage
                    )
            )
    }

    private var cardContent: some View {
        let lang = effectiveLanguage
        return AppleGlassSurface(
            isHighlighted: isHovered,
            style: isHiddenDevice ? .recessed : .card
        ) {
            HStack(spacing: 11) {
                AppleBatteryRingGauge(
                    device: device,
                    diameter: 38,
                    lineWidth: 3.6,
                    displayNameOverride: resolvedName,
                    language: lang
                )

                VStack(alignment: .leading, spacing: 5) {
                    headerRow(language: lang)

                    AppleBatteryCapsuleBar(
                        percentage: device.hasKnownReading ? device.capacityPct : 0,
                        tint: tint,
                        hasKnownReading: device.hasKnownReading
                    )

                    if hasSecondaryMetadataRow {
                        metadataRow(language: lang)
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
        }
    }

    private func headerRow(language lang: ResolvedLanguage) -> some View {
        HStack(alignment: .center, spacing: 5) {
            if isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .help(OmniL10n.text(zh: "已固定到菜单栏状态项旁", en: "Pinned to Menu Bar", language: lang))
            }

            Text(resolvedName)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)

            AppleMicroPill(
                AppleDesignTokens.transportBadgeTitle(for: device.transport, language: lang),
                systemImage: device.transport == .usb24g ? "antenna.radiowaves.left.and.right" : nil
            )

            if device.hasKnownReading && device.presence == .asleep && !device.isStale {
                AppleMicroPill(
                    OmniL10n.text(zh: "浅休眠", en: "Asleep", language: lang),
                    systemImage: "moon.zzz.fill"
                )
            } else if device.hasKnownReading && device.presence != .offline && !device.isStale && device.chargingState == .charging {
                AppleMicroPill(
                    OmniL10n.text(zh: "充电", en: "Charging", language: lang),
                    systemImage: "bolt.fill",
                    tint: Color(nsColor: .systemGreen),
                    isTintedBackground: true
                )
            }

            Spacer(minLength: 4)

            Text(device.hasKnownReading ? "\(device.capacityPct)%" : "—")
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(
                    device.hasKnownReading && device.capacityPct <= 20 && device.chargingState != .charging && device.presence != .offline
                        ? tint
                        : (device.hasKnownReading ? .primary : .secondary)
                )
                .layoutPriority(2)
        }
    }

    private func metadataRow(language lang: ResolvedLanguage) -> some View {
        HStack(spacing: 5) {
            if !device.hasKnownReading {
                AppleMicroPill(
                    AppleDesignTokens.asleepPlaceholderStatusText(for: lang),
                    systemImage: "moon.zzz.fill"
                )
            }

            if let parts = device.parts {
                if let left = parts.left {
                    let leftTint = AppleDesignTokens.partPillTint(for: left)
                    AppleMicroPill(
                        "L \(left)%",
                        tint: leftTint,
                        isTintedBackground: left <= 20
                    )
                }
                if let right = parts.right {
                    let rightTint = AppleDesignTokens.partPillTint(for: right)
                    AppleMicroPill(
                        "R \(right)%",
                        tint: rightTint,
                        isTintedBackground: right <= 20
                    )
                }
                if let casePct = parts.case {
                    let caseTint = AppleDesignTokens.partPillTint(for: casePct)
                    AppleMicroPill(
                        OmniL10n.text(zh: "盒 \(casePct)%", en: "Case \(casePct)%", language: lang),
                        tint: caseTint,
                        isTintedBackground: casePct <= 20
                    )
                }
            }

            if let mv = device.voltageMv {
                AppleMicroPill("\(mv) mV", systemImage: "bolt.horizontal")
            }

            if device.presence == .offline {
                AppleMicroPill(
                    OmniL10n.text(zh: "离线缓存", en: "Offline", language: lang),
                    systemImage: "wifi.slash"
                )
            } else if device.isStale {
                AppleMicroPill(
                    OmniL10n.text(zh: "数据过期", en: "Stale", language: lang),
                    systemImage: "clock.badge.exclamationmark"
                )
            }

            Spacer(minLength: 4)

            Text(AppleDesignTokens.relativeUpdatedText(for: device.lastUpdatedUnix, language: lang))
                .font(.system(size: 9.5, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }
}

// MARK: - Xcode Canvas Previews

#Preview("Apple HIG Components — Light & Dark") {
    let devices = AppleDesignTokens.showcaseDevices()
    VStack(spacing: 10) {
        HStack(spacing: 14) {
            ForEach(Array(devices.prefix(4))) { dev in
                AppleBatteryRingGauge(device: dev, diameter: 48, lineWidth: 4.5)
            }
        }
        AppleGlassDeviceCard(
            device: devices[0],
            displayNameOverride: "主力游戏鼠标",
            isPinned: true
        )
        AppleGlassDeviceCard(device: devices[1])
        AppleGlassDeviceCard(device: devices[2])
        AppleGlassDeviceCard(device: devices[3])
    }
    .padding(16)
    .frame(width: AppleDesignTokens.popoverWidth)
    .background(.ultraThinMaterial)
}
