import AppKit
import SwiftUI

/// Visual elevation tier for `AppleGlassSurface`.
public enum AppleGlassSurfaceStyle: Sendable {
    /// Primary Liquid Glass module card (`.ultraThinMaterial` + diagonal refraction sheen + prismatic rim).
    case card
    /// Nested recessed glass well (telemetry drawers, segmented filter rails, hex dumps, hidden tray).
    case recessed
    /// Floating elevated glass pill or banner (`.regularMaterial` + soft elevation shadow).
    case elevated
}

/// Multi-layer Liquid Glass container surface adapting seamlessly across macOS Light Mode, Dark Mode,
/// `Increase Contrast`, and `Reduce Transparency` (falling back to crisp opaque semantic surfaces).
public struct AppleGlassSurface<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private let cornerRadius: CGFloat
    private let isHighlighted: Bool
    private let style: AppleGlassSurfaceStyle
    private let accentTint: Color?
    private let content: Content

    /// Creates an Apple HIG Liquid Glass container.
    ///
    /// - Parameters:
    ///   - cornerRadius: Continuous squircle radius (defaults to `13pt`).
    ///   - isHighlighted: Whether hover, active focus, or drawer expansion elevation is active.
    ///   - style: Surface optical tier (`.card`, `.recessed`, or `.elevated`).
    ///   - accentTint: Optional semantic accent subtly refracted along the highlighted top-leading rim.
    ///   - content: Child view hierarchy.
    public init(
        cornerRadius: CGFloat = AppleDesignTokens.cardCornerRadius,
        isHighlighted: Bool = false,
        style: AppleGlassSurfaceStyle = .card,
        accentTint: Color? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.isHighlighted = isHighlighted
        self.style = style
        self.accentTint = accentTint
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
                                shape.fill(
                                    (accentTint ?? Color(nsColor: .selectedContentBackgroundColor))
                                        .opacity(0.10)
                                )
                            }
                        }
                } else {
                    shape
                        .fill(baseMaterial)
                        .overlay {
                            shape.fill(
                                AppleDesignTokens.glassOverlayTint(
                                    for: colorScheme,
                                    isHighlighted: isHighlighted,
                                    isRecessed: style == .recessed
                                )
                            )
                        }
                        .overlay {
                            shape.fill(
                                AppleDesignTokens.liquidGlassSheenGradient(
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
                        AppleDesignTokens.liquidGlassRimGradient(
                            for: colorScheme,
                            isHighlighted: isHighlighted,
                            isHighContrast: isHighContrast,
                            accentTint: accentTint
                        ),
                        lineWidth: isHighContrast ? 1.0 : AppleDesignTokens.hairlineWidth
                    )
                }
            }
            .shadow(
                color: shadowColor,
                radius: shadowRadius,
                x: 0,
                y: style == .recessed ? 0 : 1
            )
    }

    private var baseMaterial: Material {
        switch style {
        case .card:
            return .ultraThinMaterial
        case .recessed:
            return .thinMaterial
        case .elevated:
            return .regularMaterial
        }
    }

    private var shadowColor: Color {
        guard !reduceTransparency, style != .recessed else { return .clear }
        if style == .elevated {
            return Color.black.opacity(colorScheme == .dark ? 0.28 : 0.12)
        }
        if colorScheme == .dark {
            return Color.black.opacity(isHighlighted ? 0.22 : 0.12)
        }
        return Color.black.opacity(isHighlighted ? 0.08 : 0.035)
    }

    private var shadowRadius: CGFloat {
        switch style {
        case .recessed:
            return 0
        case .elevated:
            return 7
        case .card:
            return isHighlighted ? 4.5 : 2
        }
    }
}

/// Iconic Apple Batteries circular Liquid Glass ring gauge with refined SF Symbols 6 center glyph
/// and bottom-right micro status badge (`bolt.fill` charging, `moon.zzz.fill` 2.4G light sleep,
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

    /// Creates a circular Apple HIG Liquid Glass battery ring gauge.
    ///
    /// - Parameters:
    ///   - device: Hardware battery snapshot.
    ///   - diameter: Outer ring diameter in points (defaults to `42pt`).
    ///   - lineWidth: Circular stroke thickness in points (defaults to `4.0pt`).
    ///   - displayNameOverride: Optional user alias for VoiceOver accessibility text.
    ///   - language: Optional resolved language override (useful for deterministic `WidgetKit` entries).
    public init(
        device: UnifiedDeviceSnapshot,
        diameter: CGFloat = 42,
        lineWidth: CGFloat = 4.0,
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
                if !reduceTransparency && !isHighContrast {
                    Circle()
                        .fill(
                            Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.025)
                        )
                        .padding(lineWidth * 0.5)
                }

                Circle()
                    .stroke(
                        device.hasKnownReading
                            ? Color.primary.opacity(
                                AppleDesignTokens.ringTrackOpacity(
                                    for: colorScheme,
                                    isHighContrast: isHighContrast
                                )
                            )
                            : Color.secondary.opacity(0.24),
                        lineWidth: lineWidth
                    )

                if progress > 0 {
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(
                            reduceTransparency || isHighContrast
                                ? AnyShapeStyle(tint)
                                : AnyShapeStyle(
                                    LinearGradient(
                                        colors: [tint.opacity(0.86), tint],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                ),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .smooth(duration: 0.30), value: progress)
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
                    .offset(x: diameter * 0.045, y: diameter * 0.045)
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
        let badgeDiameter = max(12.5, diameter * 0.35)
        ZStack {
            if reduceTransparency {
                Circle()
                    .fill(Color(nsColor: .windowBackgroundColor))
            } else {
                Circle()
                    .fill(.regularMaterial)
                    .overlay {
                        Circle()
                            .fill(Color(nsColor: .windowBackgroundColor).opacity(colorScheme == .dark ? 0.52 : 0.78))
                    }
            }

            Circle()
                .strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.11),
                    lineWidth: AppleDesignTokens.hairlineWidth
                )

            Image(systemName: badge.name)
                .font(.system(size: badgeDiameter * 0.55, weight: .bold))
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

/// Liquid-fill horizontal battery capsule bar with prismatic top meniscus sheen, subtle recessed
/// glass track, and accessibility-safe high-contrast fallback.
public struct AppleBatteryCapsuleBar: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Battery percentage (`0...100`).
    public let percentage: UInt8
    /// Apple semantic fill color.
    public let tint: Color
    /// Capsule height in points (defaults to `5.5pt`).
    public var height: CGFloat
    /// `true` when `percentage` reflects a known reading; `false` renders a neutral zero-fill track.
    public var hasKnownReading: Bool

    /// Creates a horizontal Liquid Glass battery progress capsule bar.
    ///
    /// - Parameters:
    ///   - percentage: Clamped state-of-charge (`0...100`).
    ///   - tint: Dynamic semantic color from `AppleDesignTokens.batteryTint`.
    ///   - height: Bar thickness in points (defaults to `5.5pt`).
    ///   - hasKnownReading: `true` for real/cached readings; `false` for cold-start asleep placeholders.
    public init(percentage: UInt8, tint: Color, height: CGFloat = 5.5, hasKnownReading: Bool = true) {
        self.percentage = percentage
        self.tint = tint
        self.height = height
        self.hasKnownReading = hasKnownReading
    }

    public var body: some View {
        let isHighContrast = colorSchemeContrast == .increased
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
                                isHighContrast
                                    ? 0.22
                                    : (colorScheme == .dark ? 0.13 : 0.085)
                            )
                            : Color.secondary.opacity(0.24)
                    )
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                Color.primary.opacity(isHighContrast ? 0.26 : 0.07),
                                lineWidth: AppleDesignTokens.hairlineWidth
                            )
                    }

                if fillWidth > 0 {
                    Capsule(style: .continuous)
                        .fill(
                            reduceTransparency || isHighContrast
                                ? AnyShapeStyle(tint)
                                : AnyShapeStyle(
                                    AppleDesignTokens.liquidBatteryGradient(
                                        for: tint,
                                        colorScheme: colorScheme
                                    )
                                )
                        )
                        .overlay(alignment: .top) {
                            if !reduceTransparency {
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(colorScheme == .dark ? 0.22 : 0.34))
                                    .frame(height: max(1, height * 0.34))
                                    .padding(.horizontal, 1.5)
                            }
                        }
                        .frame(width: min(proxy.size.width, fillWidth))
                        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: fillWidth)
                }
            }
        }
        .frame(height: height)
    }
}

/// Compact Liquid Glass micro-pill tag for transport medium (`2.4G`, `Wi-Fi`, `BLE`), voltage
/// (`4201 mV`), or AirPods Left / Right / Case breakdown.
public struct AppleMicroPill: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// Monospaced-digit pill label text.
    public let text: String
    /// Optional leading SF Symbols glyph.
    public var systemImage: String?
    /// Foreground semantic tint (defaults to `.secondary`).
    public var tint: Color
    /// Whether to apply a soft semantic tinted background instead of neutral glass fill.
    public var isTintedBackground: Bool

    /// Creates an Apple HIG Liquid Glass micro-pill tag.
    ///
    /// - Parameters:
    ///   - text: Concise pill text rendered in SF Pro Rounded tabular digits.
    ///   - systemImage: Optional leading SF Symbol name.
    ///   - tint: Foreground color (defaults to `.secondary`).
    ///   - isTintedBackground: When `true`, tints the pill fill with `tint.opacity(...)`.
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
        let isHighContrast = colorSchemeContrast == .increased
        HStack(spacing: 3) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 8.5, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
            }
            Text(text)
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 5.5)
        .padding(.vertical, 2)
        .background {
            if reduceTransparency {
                shape.fill(
                    isTintedBackground
                        ? tint.opacity(0.20)
                        : Color(nsColor: .controlBackgroundColor)
                )
            } else {
                shape.fill(
                    isTintedBackground
                        ? tint.opacity(colorScheme == .dark ? 0.19 : 0.13)
                        : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055)
                )
            }
        }
        .overlay {
            shape.strokeBorder(
                isTintedBackground
                    ? tint.opacity(isHighContrast ? 0.45 : 0.22)
                    : Color.primary.opacity(isHighContrast ? 0.30 : (colorScheme == .dark ? 0.12 : 0.07)),
                lineWidth: AppleDesignTokens.hairlineWidth
            )
        }
        .fixedSize(horizontal: true, vertical: true)
    }
}

/// Action callbacks driving native `.contextMenu` and quick hover actions on `AppleGlassDeviceCard`.
///
/// Bound to `@MainActor` because every handler mutates UI state or clipboard/preferences on the
/// main actor.
@MainActor
public struct AppleDeviceCardActions {
    /// Pins or unpins the device beside the macOS menu bar icon.
    public let onTogglePin: @MainActor () -> Void
    /// Enters in-place inline custom alias editing for the device.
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

/// Compact Liquid Glass device battery card implementing two-tier progressive disclosure and
/// sheet-free in-place alias editing:
/// - **Collapsed row (`~44pt`)**: crisp `33pt` circular ring gauge, single-line title + ultra-quiet
///   transport micro-tag, honest single-line contextual status/parts subtitle, grouped hover
///   quick-action pill (`Pin` + `⋯`), and tabular rounded battery percentage.
/// - **Inline alias editor (`isRenaming == true`)**: in-place recessed glass text field with
///   automatic `@FocusState` focus acquisition, hardware-name placeholder, and compact Save /
///   Restore Original Name / Cancel buttons preserving the `340pt` Control Center width.
/// - **Expanded drawer (left-click or `⌥` Option key peek)**: recessed Liquid Glass telemetry well
///   revealing a full-width liquid capsule bar, Mac `AppleSmartBattery` health/cycles/capacity/watts,
///   split AirPods Left / Right / Case liquid bars, `24–72h` sparkline, pack millivolts (`mV`),
///   driver identifier, and quick action pills.
public struct AppleGlassDeviceCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var isHovered = false
    @State private var internalExpanded = false
    @State private var draftAlias = ""
    @State private var focusTask: Task<Void, Never>?
    @FocusState private var isRenameFieldFocused: Bool

    /// Underlying hardware battery snapshot.
    public let device: UnifiedDeviceSnapshot
    /// Optional user-defined custom alias replacing `device.displayName`.
    public var displayNameOverride: String?
    /// Indicates whether this device is pinned in the unified macOS menu bar status item.
    public var isPinned: Bool
    /// Indicates whether this card is rendered inside the hidden-devices disclosure list.
    public var isHiddenDevice: Bool
    /// Optional external expansion flag (true when clicked open or while holding `⌥` Option).
    public var isExpanded: Bool?
    /// Optional Mac internal battery health/cycle/wattage summary for `.mac` devices.
    public var macDiagnostics: AppleMacDiagnosticsSummary?
    /// Optional historical battery samples plotted inside the expanded telemetry drawer.
    public var historySamples: [BatteryHistorySample]
    /// Optional conservative discharge slope and remaining-runtime estimate.
    public var dischargeEstimate: DischargeEstimate?
    /// Optional callback invoked when the user left-clicks the card row to toggle detail expansion.
    public var onToggleExpand: (@MainActor () -> Void)?
    /// Optional `@MainActor` card actions (pin, rename, hide/unhide, copy diagnostics).
    public var actions: AppleDeviceCardActions?
    /// Indicates whether this card is currently displaying the in-place inline alias editor.
    public var isRenaming: Bool
    /// Existing custom user alias prefilled when entering inline rename mode (empty when unset).
    public var currentAlias: String
    /// Optional auto-recognized clean peripheral model name suggested and prefilled during inline renaming.
    public var recognizedName: String?
    /// Optional `@MainActor` callback invoked with the trimmed alias (or `nil` to restore hardware name).
    public var onCommitRename: (@MainActor (String?) -> Void)?
    /// Optional `@MainActor` callback invoked when the user cancels inline alias editing.
    public var onCancelRename: (@MainActor () -> Void)?
    /// Optional explicit resolved display language (defaults to `OmniL10n.shared.resolved`).
    public var language: ResolvedLanguage?

    /// Creates an Apple HIG Liquid Glass progressive-disclosure device battery card.
    public init(
        device: UnifiedDeviceSnapshot,
        displayNameOverride: String? = nil,
        isPinned: Bool = false,
        isHiddenDevice: Bool = false,
        isExpanded: Bool? = nil,
        macDiagnostics: AppleMacDiagnosticsSummary? = nil,
        historySamples: [BatteryHistorySample] = [],
        dischargeEstimate: DischargeEstimate? = nil,
        onToggleExpand: (@MainActor () -> Void)? = nil,
        actions: AppleDeviceCardActions? = nil,
        isRenaming: Bool = false,
        currentAlias: String = "",
        recognizedName: String? = nil,
        onCommitRename: (@MainActor (String?) -> Void)? = nil,
        onCancelRename: (@MainActor () -> Void)? = nil,
        language: ResolvedLanguage? = nil
    ) {
        self.device = device
        self.displayNameOverride = displayNameOverride
        self.isPinned = isPinned
        self.isHiddenDevice = isHiddenDevice
        self.isExpanded = isExpanded
        self.macDiagnostics = macDiagnostics
        self.historySamples = historySamples
        self.dischargeEstimate = dischargeEstimate
        self.onToggleExpand = onToggleExpand
        self.actions = actions
        self.isRenaming = isRenaming
        self.currentAlias = currentAlias
        self.recognizedName = recognizedName
        self.onCommitRename = onCommitRename
        self.onCancelRename = onCancelRename
        self.language = language
    }

    private var effectiveLanguage: ResolvedLanguage {
        language ?? OmniL10n.shared.resolved
    }

    private var effectiveExpanded: Bool {
        isExpanded ?? internalExpanded
    }

    private var hasExistingAlias: Bool {
        !currentAlias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var effectiveRecognizedName: String {
        if let candidate = recognizedName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !candidate.isEmpty {
            return candidate
        }
        return DeviceNameRecognizer.resolvedDisplayName(for: device)
    }

    private var canAutoFillRecognizedName: Bool {
        draftAlias.trimmingCharacters(in: .whitespacesAndNewlines) != effectiveRecognizedName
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

    private var isDimmedReadout: Bool {
        !device.hasKnownReading || device.presence == .offline || device.isStale || device.presence == .asleep
    }

    private var rimAccentTint: Color? {
        if isRenaming {
            return Color.accentColor
        }
        if !isDimmedReadout && device.capacityPct <= 20 && device.chargingState != .charging {
            return tint
        }
        if effectiveExpanded {
            return tint
        }
        return nil
    }

    public var body: some View {
        cardContent
            .opacity(isHiddenDevice ? 0.78 : 1.0)
            .onHover { hovering in
                if reduceMotion {
                    isHovered = hovering
                } else {
                    withAnimation(.snappy(duration: 0.14)) {
                        isHovered = hovering
                    }
                }
            }
            .contextMenu {
                contextMenuItems
            }
            .onAppear {
                if isRenaming {
                    enterInlineRenameFocus()
                }
            }
            .onDisappear {
                focusTask?.cancel()
                focusTask = nil
                isRenameFieldFocused = false
            }
            .onChange(of: isRenaming) { _, nowRenaming in
                if nowRenaming {
                    enterInlineRenameFocus()
                } else {
                    focusTask?.cancel()
                    focusTask = nil
                    isRenameFieldFocused = false
                }
            }
            .accessibilityHint(
                OmniL10n.text(
                    zh: "左键点击展开硬件详情，悬停或右键可固定到菜单栏、改名、隐藏或复制诊断",
                    en: "Click to toggle hardware details; hover or right-click to pin, rename, hide, or copy diagnostics",
                    language: effectiveLanguage
                )
            )
    }

    @ViewBuilder
    private var contextMenuItems: some View {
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
                    OmniL10n.text(zh: "自定义设备别名", en: "Rename Device", language: lang),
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

    private var cardContent: some View {
        let lang = effectiveLanguage
        return AppleGlassSurface(
            isHighlighted: isHovered || effectiveExpanded || isRenaming,
            style: isHiddenDevice ? .recessed : .card,
            accentTint: rimAccentTint
        ) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 9) {
                    if isRenaming {
                        AppleBatteryRingGauge(
                            device: device,
                            diameter: 33,
                            lineWidth: 3.2,
                            displayNameOverride: resolvedName,
                            language: lang
                        )

                        inlineRenameEditor(language: lang)
                    } else {
                        HStack(spacing: 9) {
                            AppleBatteryRingGauge(
                                device: device,
                                diameter: 33,
                                lineWidth: 3.2,
                                displayNameOverride: resolvedName,
                                language: lang
                            )

                            VStack(alignment: .leading, spacing: 1.5) {
                                titleLine(language: lang)
                                subtitleLine(language: lang)
                            }

                            Spacer(minLength: 4)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            toggleExpansion()
                        }

                        trailingReadoutAndActions(language: lang)
                    }
                }
                .padding(.horizontal, 9.5)
                .padding(.vertical, 6.5)

                if effectiveExpanded {
                    expandedTelemetryDrawer(language: lang)
                        .padding(.horizontal, 6.5)
                        .padding(.bottom, 6.5)
                        .transition(.opacity.combined(with: .scale(scale: 0.99, anchor: .top)))
                }
            }
        }
    }

    private func enterInlineRenameFocus() {
        let existing = currentAlias.trimmingCharacters(in: .whitespacesAndNewlines)
        draftAlias = existing.isEmpty ? effectiveRecognizedName : currentAlias
        focusTask?.cancel()
        focusTask = Task { @MainActor in
            isRenameFieldFocused = true
            try? await Task.sleep(for: .milliseconds(75))
            guard !Task.isCancelled, isRenaming else { return }
            isRenameFieldFocused = true
        }
    }

    private func commitInlineRename() {
        focusTask?.cancel()
        focusTask = nil
        isRenameFieldFocused = false
        let trimmed = draftAlias.trimmingCharacters(in: .whitespacesAndNewlines)
        onCommitRename?(trimmed.isEmpty ? nil : trimmed)
    }

    private func restoreOriginalName() {
        focusTask?.cancel()
        focusTask = nil
        isRenameFieldFocused = false
        draftAlias = ""
        onCommitRename?(nil)
    }

    private func cancelInlineRename() {
        focusTask?.cancel()
        focusTask = nil
        isRenameFieldFocused = false
        onCancelRename?()
    }

    private func inlineRenameEditor(language lang: ResolvedLanguage) -> some View {
        let fieldShape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return VStack(alignment: .leading, spacing: 2.5) {
            HStack(spacing: 4.5) {
                TextField(device.displayName, text: $draftAlias)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .focused($isRenameFieldFocused)
                    .onSubmit {
                        commitInlineRename()
                    }
                    .onExitCommand {
                        cancelInlineRename()
                    }
                    .accessibilityLabel(
                        OmniL10n.text(
                            zh: "自定义设备别名",
                            en: "Custom Device Alias",
                            language: lang
                        )
                    )
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background {
                        if reduceTransparency {
                            fieldShape.fill(Color(nsColor: .textBackgroundColor))
                        } else {
                            fieldShape.fill(
                                Color(nsColor: .textBackgroundColor)
                                    .opacity(colorScheme == .dark ? 0.52 : 0.80)
                            )
                        }
                    }
                    .overlay {
                        fieldShape.strokeBorder(
                            isRenameFieldFocused
                                ? Color.accentColor.opacity(colorSchemeContrast == .increased ? 0.95 : 0.72)
                                : Color.primary.opacity(colorScheme == .dark ? 0.22 : 0.14),
                            lineWidth: isRenameFieldFocused ? 1.2 : AppleDesignTokens.hairlineWidth
                        )
                    }

                HStack(spacing: 3.5) {
                    if canAutoFillRecognizedName {
                        inlineRenameIconButton(
                            systemImage: "sparkles",
                            isAccented: false,
                            helpText: OmniL10n.text(
                                zh: "自动识别并填入「\(effectiveRecognizedName)」",
                                en: "Auto-Fill “\(effectiveRecognizedName)”",
                                language: lang
                            ),
                            accessibilityTitle: OmniL10n.text(
                                zh: "自动识别设备名",
                                en: "Auto-Fill Device Name",
                                language: lang
                            )
                        ) {
                            draftAlias = effectiveRecognizedName
                            isRenameFieldFocused = true
                        }
                    }

                    inlineRenameIconButton(
                        systemImage: "checkmark",
                        isAccented: true,
                        helpText: OmniL10n.text(zh: "保存别名 (回车)", en: "Save Alias (Return)", language: lang),
                        accessibilityTitle: OmniL10n.text(zh: "保存", en: "Save", language: lang)
                    ) {
                        commitInlineRename()
                    }

                    if hasExistingAlias {
                        inlineRenameIconButton(
                            systemImage: "arrow.uturn.backward",
                            isAccented: false,
                            helpText: OmniL10n.text(
                                zh: "恢复默认名称「\(effectiveRecognizedName)」",
                                en: "Restore Default “\(effectiveRecognizedName)”",
                                language: lang
                            ),
                            accessibilityTitle: OmniL10n.text(zh: "恢复原名", en: "Reset Name", language: lang)
                        ) {
                            restoreOriginalName()
                        }
                    }

                    inlineRenameIconButton(
                        systemImage: "xmark",
                        isAccented: false,
                        helpText: OmniL10n.text(zh: "取消重命名 (Esc)", en: "Cancel Rename (Esc)", language: lang),
                        accessibilityTitle: OmniL10n.text(zh: "取消", en: "Cancel", language: lang)
                    ) {
                        cancelInlineRename()
                    }
                }
            }

            Text(
                effectiveRecognizedName != device.displayName
                    ? OmniL10n.text(
                        zh: "已识别：\(effectiveRecognizedName)（原名：\(device.displayName)）· ⏎ 保存",
                        en: "Detected: \(effectiveRecognizedName) (Raw: \(device.displayName)) · ⏎ Save",
                        language: lang
                    )
                    : OmniL10n.text(
                        zh: "原名：\(device.displayName) · ⏎ 保存 · Esc 取消",
                        en: "Original: \(device.displayName) · ⏎ Save · Esc Cancel",
                        language: lang
                    )
            )
            .font(.system(size: 9.5, weight: .regular))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
    }

    private func inlineRenameIconButton(
        systemImage: String,
        isAccented: Bool,
        helpText: String,
        accessibilityTitle: String,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(isAccented ? Color.accentColor : .secondary)
                .frame(width: 21, height: 21)
                .background {
                    if reduceTransparency {
                        Circle().fill(
                            isAccented
                                ? Color.accentColor.opacity(0.22)
                                : Color(nsColor: .windowBackgroundColor)
                        )
                    } else {
                        Circle().fill(
                            isAccented
                                ? Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.16)
                                : Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.07)
                        )
                    }
                }
                .overlay {
                    if colorSchemeContrast == .increased || reduceTransparency {
                        Circle().strokeBorder(
                            isAccented ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.28),
                            lineWidth: AppleDesignTokens.hairlineWidth
                        )
                    }
                }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(helpText)
        .accessibilityLabel(accessibilityTitle)
    }

    private func toggleExpansion() {
        if let onToggleExpand {
            onToggleExpand()
        } else if reduceMotion {
            internalExpanded.toggle()
        } else {
            withAnimation(.snappy(duration: 0.18)) {
                internalExpanded.toggle()
            }
        }
    }

    private func titleLine(language lang: ResolvedLanguage) -> some View {
        let bus = AppleDesignTokens.transportBadgeTitle(for: device.transport, language: lang)
        return HStack(alignment: .center, spacing: 4.5) {
            if isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .help(OmniL10n.text(zh: "已固定到菜单栏状态项", en: "Pinned in Menu Bar", language: lang))
            }

            Text(resolvedName)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)

            Text(bus)
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4.5)
                .padding(.vertical, 1)
                .background {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.085 : 0.055))
                }
                .fixedSize()
        }
    }

    private func subtitleLine(language lang: ResolvedLanguage) -> some View {
        let age = AppleDesignTokens.relativeUpdatedText(for: device.lastUpdatedUnix, language: lang)

        let detailText: String
        let detailColor: Color

        if let conflict = device.conflictProcess,
           !conflict.isEmpty,
           (!device.hasKnownReading || device.presence == .offline || device.isStale)
        {
            detailText = OmniL10n.text(
                zh: "通道被 \(conflict) 占用",
                en: "HID busy (\(conflict))",
                language: lang
            )
            detailColor = Color(nsColor: .systemOrange)
        } else if !device.hasKnownReading {
            detailText = AppleDesignTokens.asleepPlaceholderStatusText(for: lang)
            detailColor = .secondary
        } else if let parts = device.parts {
            var segments: [String] = []
            if let left = parts.left {
                segments.append("L \(left)%")
            }
            if let right = parts.right {
                segments.append("R \(right)%")
            }
            if let casePct = parts.case {
                segments.append(OmniL10n.text(zh: "盒 \(casePct)%", en: "Case \(casePct)%", language: lang))
            }
            if device.presence == .offline {
                segments.append("\(OmniL10n.text(zh: "离线缓存", en: "Offline", language: lang)) · \(age)")
            } else if device.isStale {
                segments.append("\(OmniL10n.text(zh: "数据过期", en: "Stale", language: lang)) · \(age)")
            } else if device.presence == .asleep {
                segments.append("\(OmniL10n.text(zh: "浅休眠缓存", en: "Asleep", language: lang)) · \(age)")
            }
            detailText = segments.isEmpty
                ? AppleDesignTokens.statusDescription(for: device, language: lang)
                : segments.joined(separator: " · ")
            detailColor = .secondary
        } else if device.category == .mac, let diag = macDiagnostics {
            var segments: [String] = []
            if let health = diag.healthPercent {
                segments.append(
                    OmniL10n.text(
                        zh: String(format: "健康 %.1f%%", health),
                        en: String(format: "Health %.1f%%", health),
                        language: lang
                    )
                )
            }
            if let cycles = diag.cycleCount {
                segments.append(
                    OmniL10n.text(zh: "循环 \(cycles)", en: "\(cycles) cycles", language: lang)
                )
            }
            if let watts = diag.adapterWatts, diag.isExternalConnected {
                segments.append("\(watts)W")
            }
            if segments.isEmpty {
                segments.append(AppleDesignTokens.statusDescription(for: device, language: lang))
            }
            detailText = segments.joined(separator: " · ")
            detailColor = device.chargingState == .charging ? Color(nsColor: .systemGreen) : .secondary
        } else if device.presence == .offline {
            detailText = "\(OmniL10n.text(zh: "离线缓存", en: "Offline", language: lang)) · \(age)"
            detailColor = .secondary
        } else if device.isStale {
            detailText = "\(OmniL10n.text(zh: "数据过期", en: "Stale", language: lang)) · \(age)"
            detailColor = .secondary
        } else if device.presence == .asleep {
            detailText = "\(OmniL10n.text(zh: "浅休眠", en: "Asleep", language: lang)) · \(age)"
            detailColor = .secondary
        } else if device.chargingState == .charging {
            if let mv = device.voltageMv {
                detailText = "\(OmniL10n.text(zh: "充电中", en: "Charging", language: lang)) · \(mv) mV"
            } else {
                detailText = OmniL10n.text(zh: "充电中", en: "Charging", language: lang)
            }
            detailColor = Color(nsColor: .systemGreen)
        } else if device.chargingState == .full {
            detailText = OmniL10n.text(zh: "已充满", en: "Charged", language: lang)
            detailColor = .secondary
        } else if let est = dischargeEstimate,
                  let rem = BatterySparklineFormatter.compactSummaryText(for: est, language: lang)
        {
            detailText = rem
            detailColor = .secondary
        } else if let mv = device.voltageMv {
            detailText = "\(OmniL10n.text(zh: "在线", en: "Active", language: lang)) · \(mv) mV"
            detailColor = .secondary
        } else {
            detailText = "\(OmniL10n.text(zh: "在线", en: "Active", language: lang)) · \(age)"
            detailColor = .secondary
        }

        return Text(detailText)
            .font(.system(size: 10, weight: .regular, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(detailColor)
            .lineLimit(1)
            .truncationMode(.tail)
    }

    @ViewBuilder
    private func trailingReadoutAndActions(language lang: ResolvedLanguage) -> some View {
        HStack(spacing: 5) {
            if let actions, isHovered {
                HStack(spacing: 2) {
                    if !isHiddenDevice {
                        Button {
                            actions.onTogglePin()
                        } label: {
                            Image(systemName: isPinned ? "pin.slash.fill" : "pin")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(isPinned ? Color.accentColor : .secondary)
                                .frame(width: 21, height: 21)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .help(
                            isPinned
                                ? OmniL10n.text(zh: "取消固定菜单栏", en: "Unpin from Menu Bar", language: lang)
                                : OmniL10n.text(zh: "固定到菜单栏", en: "Pin to Menu Bar", language: lang)
                        )
                    }

                    Menu {
                        contextMenuItems
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 21, height: 21)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(OmniL10n.text(zh: "设备操作菜单", en: "Device Actions", language: lang))
                }
                .padding(.horizontal, 2)
                .background {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                }
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            Color.primary.opacity(colorScheme == .dark ? 0.13 : 0.08),
                            lineWidth: AppleDesignTokens.hairlineWidth
                        )
                }
            }

            HStack(spacing: 2.5) {
                Text(device.hasKnownReading ? "\(device.capacityPct)%" : "—")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(
                        !isDimmedReadout && device.capacityPct <= 20 && device.chargingState != .charging
                            ? tint
                            : (isDimmedReadout ? .secondary : .primary)
                    )

                Image(systemName: effectiveExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: isHovered || effectiveExpanded ? 9 : 0)
                    .opacity(isHovered || effectiveExpanded ? 1.0 : 0.0)
                    .clipped()
            }
            .contentShape(Rectangle())
            .onTapGesture {
                toggleExpansion()
            }
        }
    }

    @ViewBuilder
    private func expandedTelemetryDrawer(language lang: ResolvedLanguage) -> some View {
        AppleGlassSurface(
            cornerRadius: AppleDesignTokens.recessedCornerRadius,
            style: .recessed
        ) {
            VStack(alignment: .leading, spacing: 7) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(AppleDesignTokens.statusDescription(for: device, language: lang))
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(device.chargingState == .charging ? Color(nsColor: .systemGreen) : .secondary)

                        if let mv = device.voltageMv {
                            Text("· \(mv) mV")
                                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 4)

                        Text(AppleDesignTokens.relativeUpdatedText(for: device.lastUpdatedUnix, language: lang))
                            .font(.system(size: 9.5, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }

                    AppleBatteryCapsuleBar(
                        percentage: device.capacityPct,
                        tint: tint,
                        height: 5.5,
                        hasKnownReading: device.hasKnownReading
                    )
                }

                if device.category == .mac, let diag = macDiagnostics {
                    macDiagnosticsGrid(diag, language: lang)
                }

                if let conflict = device.conflictProcess, !conflict.isEmpty {
                    AppleMicroPill(
                        OmniL10n.text(
                            zh: "检测到 \(conflict) 可能争抢厂商 HID 通道",
                            en: "Vendor HID may be contended by \(conflict)",
                            language: lang
                        ),
                        systemImage: "exclamationmark.triangle.fill",
                        tint: Color(nsColor: .systemOrange),
                        isTintedBackground: true
                    )
                }

                if let parts = device.parts {
                    earbudPartsBreakdown(parts, language: lang)
                }

                if device.hasKnownReading && !historySamples.isEmpty {
                    VStack(alignment: .leading, spacing: 3.5) {
                        HStack(spacing: 4) {
                            Text(OmniL10n.text(zh: "放电曲线", en: "Battery Curve", language: lang))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 4)
                            Text(
                                BatterySparklineFormatter.compactSummaryText(
                                    for: dischargeEstimate,
                                    language: lang
                                ) ?? BatterySparklineFormatter.insufficientDataText(language: lang)
                            )
                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        }

                        if historySamples.count >= 2 {
                            AppleBatterySparkline(
                                samples: historySamples,
                                tint: tint,
                                height: 24,
                                estimate: dischargeEstimate,
                                language: lang
                            )
                        }
                    }
                }

                HStack(spacing: 5) {
                    if let actions {
                        if !isHiddenDevice {
                            drawerActionPill(
                                title: isPinned
                                    ? OmniL10n.text(zh: "取消置顶", en: "Unpin", language: lang)
                                    : OmniL10n.text(zh: "置顶", en: "Pin", language: lang),
                                systemImage: isPinned ? "pin.slash" : "pin",
                                isAccented: isPinned
                            ) {
                                actions.onTogglePin()
                            }
                        }

                        drawerActionPill(
                            title: isRenaming
                                ? OmniL10n.text(zh: "取消", en: "Cancel", language: lang)
                                : OmniL10n.text(zh: "改名", en: "Rename", language: lang),
                            systemImage: isRenaming ? "xmark" : "pencil",
                            isAccented: isRenaming
                        ) {
                            if isRenaming {
                                cancelInlineRename()
                            } else {
                                actions.onRename()
                            }
                        }

                        drawerActionPill(
                            title: isHiddenDevice
                                ? OmniL10n.text(zh: "恢复", en: "Show", language: lang)
                                : OmniL10n.text(zh: "隐藏", en: "Hide", language: lang),
                            systemImage: isHiddenDevice ? "eye" : "eye.slash"
                        ) {
                            actions.onToggleHide()
                        }

                        drawerActionPill(
                            title: OmniL10n.text(zh: "诊断", en: "Copy", language: lang),
                            systemImage: "doc.on.doc"
                        ) {
                            actions.onCopyDiagnostics()
                        }
                    }

                    Spacer(minLength: 2)

                    Text(device.sourceDriver)
                        .font(.system(size: 8.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7.5)
        }
    }

    @ViewBuilder
    private func macDiagnosticsGrid(
        _ diag: AppleMacDiagnosticsSummary,
        language lang: ResolvedLanguage
    ) -> some View {
        HStack(spacing: 5) {
            if let health = diag.healthPercent {
                AppleMicroPill(
                    OmniL10n.text(
                        zh: String(format: "健康 %.1f%%", health),
                        en: String(format: "Health %.1f%%", health),
                        language: lang
                    ),
                    systemImage: "heart.text.square",
                    tint: health < 80.0 ? Color(nsColor: .systemOrange) : Color(nsColor: .systemGreen),
                    isTintedBackground: true
                )
            }
            if let cycles = diag.cycleCount {
                AppleMicroPill(
                    OmniL10n.text(zh: "循环 \(cycles) 次", en: "\(cycles) Cycles", language: lang),
                    systemImage: "arrow.triangle.2.circlepath"
                )
            }
            if let nom = diag.nominalChargeCapacityMah, let des = diag.designCapacityMah {
                AppleMicroPill("\(nom)/\(des) mAh", systemImage: "battery.100percent")
            } else if let watts = diag.adapterWatts, diag.isExternalConnected {
                AppleMicroPill("\(watts)W AC", systemImage: "powerplug")
            }
        }
    }

    @ViewBuilder
    private func earbudPartsBreakdown(
        _ parts: EarbudParts,
        language lang: ResolvedLanguage
    ) -> some View {
        HStack(spacing: 7) {
            if let left = parts.left {
                earbudPartColumn(
                    label: OmniL10n.text(zh: "左耳", en: "Left", language: lang),
                    pct: left
                )
            }
            if let right = parts.right {
                earbudPartColumn(
                    label: OmniL10n.text(zh: "右耳", en: "Right", language: lang),
                    pct: right
                )
            }
            if let casePct = parts.case {
                earbudPartColumn(
                    label: OmniL10n.text(zh: "充电盒", en: "Case", language: lang),
                    pct: casePct
                )
            }
        }
    }

    private func earbudPartColumn(label: String, pct: UInt8) -> some View {
        let barTint = pct <= 10
            ? Color(nsColor: .systemRed)
            : (pct <= 20 ? Color(nsColor: .systemOrange) : Color(nsColor: .systemGreen))
        return VStack(alignment: .leading, spacing: 2.5) {
            HStack(spacing: 3) {
                Text(label)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text("\(pct)%")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            AppleBatteryCapsuleBar(percentage: pct, tint: barTint, height: 4.5)
        }
        .frame(maxWidth: .infinity)
    }

    private func drawerActionPill(
        title: String,
        systemImage: String,
        isAccented: Bool = false,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 2.5) {
                Image(systemName: systemImage)
                    .font(.system(size: 8.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 9.5, weight: .medium))
            }
            .foregroundStyle(isAccented ? Color.accentColor : .secondary)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 3)
            .background {
                Capsule(style: .continuous)
                    .fill(
                        isAccented
                            ? Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.13)
                            : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055)
                    )
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        isAccented
                            ? Color.accentColor.opacity(0.30)
                            : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.07),
                        lineWidth: AppleDesignTokens.hairlineWidth
                    )
            }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }
}

// MARK: - Xcode Canvas Previews

#Preview("Liquid Glass Components — Light & Dark") {
    let devices = AppleDesignTokens.showcaseDevices()
    VStack(spacing: 8) {
        HStack(spacing: 12) {
            ForEach(Array(devices.prefix(4))) { dev in
                AppleBatteryRingGauge(device: dev, diameter: 42, lineWidth: 3.8)
            }
        }
        AppleGlassDeviceCard(
            device: devices[0],
            displayNameOverride: "主力 VGN 鼠标",
            isPinned: true
        )
        AppleGlassDeviceCard(device: devices[1], isExpanded: true)
        AppleGlassDeviceCard(device: devices[2])
        AppleGlassDeviceCard(device: devices[3])
    }
    .padding(AppleDesignTokens.modulePadding)
    .frame(width: AppleDesignTokens.popoverWidth)
    .background(.ultraThinMaterial)
}
