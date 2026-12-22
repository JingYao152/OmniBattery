import AppKit
import SwiftUI

/// Immutable `Sendable` normalized 2D coordinate (`0...1` along both axes) used by
/// `AppleBatterySparkline` to plot historical battery percentage trajectories on a fixed, honest
/// `0...100%` vertical scale.
public struct SparklineNormalizedPoint: Equatable, Sendable {
    /// Horizontal normalized position (`0` = earliest retained sample, `1` = latest retained sample).
    public let x: Double
    /// Vertical normalized position (`0` = top `100%`, `1` = bottom `0%`).
    public let y: Double
    /// Clamped state-of-charge percentage (`0...100`) corresponding to this vertex.
    public let capacityPct: UInt8
    /// Unix timestamp (seconds) corresponding to this vertex.
    public let timestampUnix: UInt64

    /// Creates a normalized sparkline coordinate.
    public init(x: Double, y: Double, capacityPct: UInt8, timestampUnix: UInt64) {
        self.x = x
        self.y = y
        self.capacityPct = capacityPct
        self.timestampUnix = timestampUnix
    }
}

/// Pure, stateless coordinate projection helpers for `AppleBatterySparkline`.
///
/// Safe to invoke from any concurrency domain (`Sendable`).
public enum BatterySparklineGeometry: Sendable {
    /// Projects chronological battery history samples onto normalized `[0, 1] x [0, 1]` coordinates.
    ///
    /// Uses an honest fixed `0...100%` vertical axis so small 1–2% fluctuations never appear as
    /// exaggerated drops, and distributes vertices proportionally by `timestampUnix` (or evenly
    /// when all timestamps coincide).
    ///
    /// - Parameter samples: Historical battery samples for a device.
    /// - Returns: Chronologically ordered normalized vertices ready for SwiftUI `Path` drawing.
    public static func normalizedPoints(from samples: [BatteryHistorySample]) -> [SparklineNormalizedPoint] {
        guard !samples.isEmpty else { return [] }

        let ordered = samples.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.timestampUnix != rhs.element.timestampUnix {
                    return lhs.element.timestampUnix < rhs.element.timestampUnix
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)

        if ordered.count == 1 {
            let sample = ordered[0]
            let clamped = min(sample.capacityPct, 100)
            let y = 1.0 - (Double(clamped) / 100.0)
            return [SparklineNormalizedPoint(x: 1.0, y: y, capacityPct: clamped, timestampUnix: sample.timestampUnix)]
        }

        let minTs = ordered.first!.timestampUnix
        let maxTs = ordered.last!.timestampUnix
        let span = maxTs > minTs ? Double(maxTs - minTs) : 0.0
        let countMinusOne = Double(ordered.count - 1)

        return ordered.enumerated().map { index, sample in
            let x: Double
            if span > 0 {
                x = min(max(Double(sample.timestampUnix - minTs) / span, 0.0), 1.0)
            } else {
                x = Double(index) / countMinusOne
            }
            let clamped = min(sample.capacityPct, 100)
            let y = 1.0 - (Double(clamped) / 100.0)
            return SparklineNormalizedPoint(
                x: x,
                y: y,
                capacityPct: clamped,
                timestampUnix: sample.timestampUnix
            )
        }
    }
}

/// Pure bilingual (`OmniL10n`) formatting helpers for discharge slope rates, conservative
/// remaining-runtime text, and VoiceOver sparkline descriptions.
///
/// Safe to invoke from `@MainActor` SwiftUI views as well as non-isolated `WidgetKit` timeline
/// providers (`Sendable`).
public enum BatterySparklineFormatter: Sendable {
    /// Maximum representable remaining minutes (`999 days`) preventing `Double`-to-`Int` overflow
    /// when callers construct synthetic `DischargeEstimate` values directly.
    private static let maxFormattedRemainingMinutes: Double = 999.0 * 24.0 * 60.0

    /// Formats a conservative hourly discharge rate in the requested language.
    ///
    /// Non-finite or non-positive values are defensively clamped to `0.00` so formatting never
    /// emits `nan` or `inf` strings.
    ///
    /// - Parameters:
    ///   - estimate: Validated discharge estimate from `DischargeSlopeEstimator`.
    ///   - language: Resolved display language (defaults to `OmniL10nStore.currentResolvedLanguage()`).
    /// - Returns: Compact localized rate string (e.g. `"-2.4%/小时"` / `"-2.4%/h"`).
    public static func dischargeRateText(
        for estimate: DischargeEstimate,
        language: ResolvedLanguage = OmniL10nStore.currentResolvedLanguage()
    ) -> String {
        let rate: Double
        if estimate.drainPercentPerHour.isFinite && estimate.drainPercentPerHour > 0 {
            rate = min(estimate.drainPercentPerHour, 999.0)
        } else {
            rate = 0.0
        }
        let formatted: String
        if rate < 0.1 {
            formatted = String(format: "%.2f", rate)
        } else if rate < 10.0 {
            formatted = String(format: "%.1f", rate)
        } else {
            formatted = String(format: "%.0f", rate)
        }

        return OmniL10n.text(
            zh: "-\(formatted)%/小时",
            en: "-\(formatted)%/h",
            language: language
        )
    }

    /// Formats a conservative estimated remaining runtime string in the requested language.
    ///
    /// Scales naturally from minutes (`< 1h`) through hours+minutes (`< 24h`) to multi-day
    /// peripheral runtimes (`>= 24h`), while guarding non-finite or extreme durations against
    /// floating-point-to-integer conversion traps.
    ///
    /// - Parameters:
    ///   - estimate: Validated discharge estimate from `DischargeSlopeEstimator`.
    ///   - language: Resolved display language (defaults to `OmniL10nStore.currentResolvedLanguage()`).
    /// - Returns: Compact localized remaining-runtime text (e.g. `"约 18 小时 30 分"` / `"~18h 30m left"`).
    public static func remainingTimeText(
        for estimate: DischargeEstimate,
        language: ResolvedLanguage = OmniL10nStore.currentResolvedLanguage()
    ) -> String {
        let safeSeconds = estimate.estimatedRemainingSeconds.isFinite
            ? max(0.0, estimate.estimatedRemainingSeconds)
            : 0.0
        let clampedMinutes = min(maxFormattedRemainingMinutes, (safeSeconds / 60.0).rounded())
        let totalMinutes = Int(clampedMinutes)
        if totalMinutes <= 0 {
            return OmniL10n.text(zh: "不足 1 分钟", en: "<1m left", language: language)
        }
        if totalMinutes < 60 {
            return OmniL10n.text(
                zh: "约 \(totalMinutes) 分钟",
                en: "~\(totalMinutes)m left",
                language: language
            )
        }

        let totalHours = totalMinutes / 60
        let remainingMinutes = totalMinutes % 60
        if totalHours < 24 {
            if remainingMinutes == 0 {
                return OmniL10n.text(
                    zh: "约 \(totalHours) 小时",
                    en: "~\(totalHours)h left",
                    language: language
                )
            }
            return OmniL10n.text(
                zh: "约 \(totalHours) 小时 \(remainingMinutes) 分",
                en: "~\(totalHours)h \(remainingMinutes)m left",
                language: language
            )
        }

        let days = totalHours / 24
        let remainingHours = totalHours % 24
        if days >= 7 || remainingHours == 0 {
            return OmniL10n.text(
                zh: "约 \(days) 天",
                en: "~\(days)d left",
                language: language
            )
        }
        return OmniL10n.text(
            zh: "约 \(days) 天 \(remainingHours) 小时",
            en: "~\(days)d \(remainingHours)h left",
            language: language
        )
    }

    /// Combines remaining runtime and hourly discharge rate into a single compact caption.
    ///
    /// - Parameters:
    ///   - estimate: Optional discharge estimate (`nil` returns `nil` to avoid fabricated output).
    ///   - language: Resolved display language (defaults to `OmniL10nStore.currentResolvedLanguage()`).
    /// - Returns: Combined localized string (`"<remaining> · <rate>"`), or `nil` when `estimate` is `nil`.
    public static func compactSummaryText(
        for estimate: DischargeEstimate?,
        language: ResolvedLanguage = OmniL10nStore.currentResolvedLanguage()
    ) -> String? {
        guard let estimate else { return nil }
        let remaining = remainingTimeText(for: estimate, language: language)
        let rate = dischargeRateText(for: estimate, language: language)
        return "\(remaining) · \(rate)"
    }

    /// Returns honest localized placeholder copy for callers displaying a sparkline whose history
    /// buffer has not yet accumulated enough continuous discharge data.
    ///
    /// - Parameter language: Resolved display language (defaults to `OmniL10nStore.currentResolvedLanguage()`).
    /// - Returns: Localized warm-up caption.
    public static func insufficientDataText(
        language: ResolvedLanguage = OmniL10nStore.currentResolvedLanguage()
    ) -> String {
        OmniL10n.text(
            zh: "正在积累放电趋势",
            en: "Collecting discharge trend",
            language: language
        )
    }

    /// Builds a concise localized VoiceOver description for `AppleBatterySparkline`.
    ///
    /// - Parameters:
    ///   - samples: Historical battery samples rendered in the sparkline.
    ///   - estimate: Optional conservative discharge estimate.
    ///   - language: Resolved display language (defaults to `OmniL10nStore.currentResolvedLanguage()`).
    /// - Returns: Self-contained accessibility value text.
    public static func accessibilitySummary(
        samples: [BatteryHistorySample],
        estimate: DischargeEstimate?,
        language: ResolvedLanguage = OmniL10nStore.currentResolvedLanguage()
    ) -> String {
        let normalized = BatterySparklineGeometry.normalizedPoints(from: samples)
        guard normalized.count >= 2,
              let first = normalized.first,
              let last = normalized.last
        else {
            return insufficientDataText(language: language)
        }

        let base = OmniL10n.text(
            zh: "共 \(normalized.count) 个采样点，电量从 \(first.capacityPct)% 变化至 \(last.capacityPct)%",
            en: "\(normalized.count) samples, battery moved from \(first.capacityPct)% to \(last.capacityPct)%",
            language: language
        )
        if let summary = compactSummaryText(for: estimate, language: language) {
            return OmniL10n.text(
                zh: "\(base)，\(summary)",
                en: "\(base), \(summary)",
                language: language
            )
        }
        return base
    }
}

/// Lightweight native SwiftUI `Path` mini sparkline visualizing a device's local 24–72h battery
/// discharge curve without external chart dependencies.
///
/// Adapts automatically across macOS Light Mode, Dark Mode, `Reduce Transparency` (replacing
/// translucent gradient washes with crisp opaque high-legibility strokes), and `Increase Contrast`
/// (thickening strokes and boosting baseline grid contrast).
///
/// Concurrency isolation: Standard SwiftUI `View` evaluated on `@MainActor`.
public struct AppleBatterySparkline: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// Chronological battery history samples to plot.
    public let samples: [BatteryHistorySample]
    /// Dynamic semantic stroke and accent tint (typically from `AppleDesignTokens.batteryTint`).
    public var tint: Color
    /// Preferred vertical height of the sparkline canvas in points.
    public var height: CGFloat
    /// Base polyline stroke width in points (automatically increased under `Increase Contrast`).
    public var lineWidth: CGFloat
    /// When `true` and `Reduce Transparency` is off, renders a subtle vertical gradient wash below the curve.
    public var showAreaFill: Bool
    /// When `true`, renders a terminal indicator dot on the most recent sample.
    public var showTerminalDot: Bool
    /// Optional validated discharge estimate surfaced in VoiceOver accessibility metadata.
    public var estimate: DischargeEstimate?
    /// Optional explicit resolved language override (defaults to `OmniL10n.shared.resolved`).
    public var language: ResolvedLanguage?

    /// Creates a native SwiftUI `Path` battery discharge sparkline.
    ///
    /// - Parameters:
    ///   - samples: Retained battery samples from `BatteryHistoryStore`.
    ///   - tint: Semantic foreground color (defaults to `Color(nsColor: .systemGreen)`).
    ///   - height: Vertical canvas height in points (defaults to `28pt`).
    ///   - lineWidth: Base curve stroke width in points (defaults to `1.75pt`).
    ///   - showAreaFill: Whether to draw a soft translucent area fill beneath the curve when
    ///     `Reduce Transparency` is disabled (defaults to `true`).
    ///   - showTerminalDot: Whether to highlight the latest vertex with a terminal dot (defaults to `true`).
    ///   - estimate: Optional `DischargeEstimate` included in VoiceOver descriptions.
    ///   - language: Optional resolved language override (useful in deterministic `WidgetKit` entries).
    public init(
        samples: [BatteryHistorySample],
        tint: Color = Color(nsColor: .systemGreen),
        height: CGFloat = 28,
        lineWidth: CGFloat = 1.75,
        showAreaFill: Bool = true,
        showTerminalDot: Bool = true,
        estimate: DischargeEstimate? = nil,
        language: ResolvedLanguage? = nil
    ) {
        self.samples = samples
        self.tint = tint
        self.height = height
        self.lineWidth = lineWidth
        self.showAreaFill = showAreaFill
        self.showTerminalDot = showTerminalDot
        self.estimate = estimate
        self.language = language
    }

    private var effectiveLanguage: ResolvedLanguage {
        language ?? OmniL10n.shared.resolved
    }

    private var isHighContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var effectiveLineWidth: CGFloat {
        if isHighContrast {
            return lineWidth + 0.65
        }
        return reduceTransparency ? lineWidth + 0.25 : lineWidth
    }

    private var guideLineColor: Color {
        if reduceTransparency {
            return Color(nsColor: .separatorColor).opacity(isHighContrast ? 0.95 : 0.65)
        }
        if isHighContrast {
            return Color.primary.opacity(colorScheme == .dark ? 0.30 : 0.26)
        }
        return Color.primary.opacity(colorScheme == .dark ? 0.13 : 0.09)
    }

    private var areaFillTopOpacity: Double {
        if isHighContrast {
            return colorScheme == .dark ? 0.30 : 0.24
        }
        return colorScheme == .dark ? 0.22 : 0.16
    }

    public var body: some View {
        let normalized = BatterySparklineGeometry.normalizedPoints(from: samples)
        GeometryReader { proxy in
            let inset = max(3.0, effectiveLineWidth + 1.5)
            let drawableWidth = max(1.0, proxy.size.width - (inset * 2))
            let drawableHeight = max(1.0, proxy.size.height - (inset * 2))

            let canvasPoints: [CGPoint] = normalized.map { pt in
                CGPoint(
                    x: inset + (CGFloat(pt.x) * drawableWidth),
                    y: inset + (CGFloat(pt.y) * drawableHeight)
                )
            }

            ZStack {
                if reduceTransparency {
                    RoundedRectangle(cornerRadius: AppleDesignTokens.pillCornerRadius, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .overlay {
                            RoundedRectangle(cornerRadius: AppleDesignTokens.pillCornerRadius, style: .continuous)
                                .strokeBorder(
                                    Color(nsColor: .separatorColor).opacity(isHighContrast ? 0.95 : 0.60),
                                    lineWidth: isHighContrast ? 1.0 : AppleDesignTokens.hairlineWidth
                                )
                        }
                }

                // Subtle 50% and 0% reference hairlines for honest vertical scale orientation.
                Path { path in
                    let midY = inset + (drawableHeight * 0.5)
                    let bottomY = inset + drawableHeight
                    path.move(to: CGPoint(x: inset, y: midY))
                    path.addLine(to: CGPoint(x: inset + drawableWidth, y: midY))
                    path.move(to: CGPoint(x: inset, y: bottomY))
                    path.addLine(to: CGPoint(x: inset + drawableWidth, y: bottomY))
                }
                .stroke(
                    guideLineColor,
                    style: StrokeStyle(
                        lineWidth: isHighContrast ? 0.75 : AppleDesignTokens.hairlineWidth,
                        dash: [2, 2]
                    )
                )

                if canvasPoints.count >= 2 {
                    if showAreaFill && !reduceTransparency {
                        areaPath(for: canvasPoints, baselineY: inset + drawableHeight)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        tint.opacity(areaFillTopOpacity),
                                        tint.opacity(0.01),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    }

                    linePath(for: canvasPoints)
                        .stroke(
                            tint,
                            style: StrokeStyle(
                                lineWidth: effectiveLineWidth,
                                lineCap: .round,
                                lineJoin: .round
                            )
                        )
                }

                if showTerminalDot, let lastPoint = canvasPoints.last {
                    let dotDiameter = max(4.5, effectiveLineWidth * 2.4)
                    if !reduceTransparency && !isHighContrast {
                        Circle()
                            .fill(tint.opacity(colorScheme == .dark ? 0.30 : 0.22))
                            .frame(width: dotDiameter + 5.0, height: dotDiameter + 5.0)
                            .position(lastPoint)
                    }
                    Circle()
                        .fill(Color(nsColor: .windowBackgroundColor))
                        .frame(width: dotDiameter + 2.0, height: dotDiameter + 2.0)
                        .position(lastPoint)
                    Circle()
                        .fill(tint)
                        .frame(width: dotDiameter, height: dotDiameter)
                        .position(lastPoint)
                }
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            OmniL10n.text(
                zh: "电量变化趋势图",
                en: "Battery discharge sparkline",
                language: effectiveLanguage
            )
        )
        .accessibilityValue(
            BatterySparklineFormatter.accessibilitySummary(
                samples: samples,
                estimate: estimate,
                language: effectiveLanguage
            )
        )
    }

    private func linePath(for points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        return path
    }

    private func areaPath(for points: [CGPoint], baselineY: CGFloat) -> Path {
        var path = linePath(for: points)
        guard let first = points.first, let last = points.last else { return path }
        path.addLine(to: CGPoint(x: last.x, y: baselineY))
        path.addLine(to: CGPoint(x: first.x, y: baselineY))
        path.closeSubpath()
        return path
    }
}
