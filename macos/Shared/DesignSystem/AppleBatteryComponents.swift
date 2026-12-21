import AppKit
import SwiftUI

/// Translucent Control Center module surface that automatically degrades to an opaque semantic
/// control surface when macOS `Reduce Transparency` accessibility is enabled.
public struct AppleGlassSurface<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private let cornerRadius: CGFloat
    private let isHighlighted: Bool
    private let content: Content

    /// Creates an Apple HIG translucent card container.
    ///
    /// - Parameters:
    ///   - cornerRadius: Continuous squircle radius (defaults to `14pt`).
    ///   - isHighlighted: Whether hover highlight elevation is active.
    ///   - content: Child view hierarchy.
    public init(
        cornerRadius: CGFloat = AppleDesignTokens.cardCornerRadius,
        isHighlighted: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.isHighlighted = isHighlighted
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                if reduceTransparency {
                    shape.fill(Color(nsColor: .controlBackgroundColor))
                } else {
                    shape
                        .fill(.ultraThinMaterial)
                        .overlay {
                            shape.fill(Color.primary.opacity(isHighlighted ? 0.07 : 0.03))
                        }
                }
            }
            .overlay {
                shape.strokeBorder(
                    Color.primary.opacity(isHighlighted ? 0.16 : 0.09),
                    lineWidth: AppleDesignTokens.hairlineWidth
                )
            }
    }
}

/// Iconic Apple Batteries-widget circular ring gauge with SF Symbols 6 center glyph and
/// bottom-right micro status badge (`bolt.fill` charging, `moon.zzz.fill` 2.4G light sleep).
public struct AppleBatteryRingGauge: View {
    public let device: UnifiedDeviceSnapshot
    public var diameter: CGFloat = 46
    public var lineWidth: CGFloat = 4.5

    public init(device: UnifiedDeviceSnapshot, diameter: CGFloat = 46, lineWidth: CGFloat = 4.5) {
        self.device = device
        self.diameter = diameter
        self.lineWidth = lineWidth
    }

    private var progress: CGFloat {
        CGFloat(min(max(Int(device.capacityPct), 0), 100)) / 100.0
    }

    private var tint: Color {
        AppleDesignTokens.batteryTint(
            percentage: device.capacityPct,
            chargingState: device.chargingState,
            presence: device.presence,
            isStale: device.isStale
        )
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.11), lineWidth: lineWidth)

                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(
                        tint,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))

                Image(systemName: AppleDesignTokens.symbolName(for: device.category))
                    .font(.system(size: diameter * 0.36, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(device.presence == .offline ? .secondary : .primary)
            }
            .frame(width: diameter, height: diameter)

            if let badge = statusBadgeSymbol {
                ZStack {
                    Circle()
                        .fill(Color(nsColor: .windowBackgroundColor))
                        .frame(width: diameter * 0.34, height: diameter * 0.34)
                    Image(systemName: badge.name)
                        .font(.system(size: diameter * 0.19, weight: .bold))
                        .foregroundStyle(badge.color)
                }
                .offset(x: 2, y: 2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(device.displayName)，电量 \(device.capacityPct)%")
    }

    private var statusBadgeSymbol: (name: String, color: Color)? {
        if device.chargingState == .charging || device.chargingState == .full {
            return ("bolt.fill", Color(nsColor: .systemGreen))
        }
        if device.presence == .asleep {
            return ("moon.zzz.fill", .secondary)
        }
        if device.isStale || device.presence == .offline {
            return ("exclamationmark.circle.fill", .secondary)
        }
        return nil
    }
}

/// Liquid-fill horizontal battery capsule bar paired with tabular monospaced percentage readout.
public struct AppleBatteryCapsuleBar: View {
    public let percentage: UInt8
    public let tint: Color

    public init(percentage: UInt8, tint: Color) {
        self.percentage = percentage
        self.tint = tint
    }

    public var body: some View {
        GeometryReader { proxy in
            let clamped = CGFloat(min(max(Int(percentage), 0), 100)) / 100.0
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.10))
                Capsule(style: .continuous)
                    .fill(tint)
                    .frame(width: max(6, proxy.size.width * clamped))
            }
        }
        .frame(height: 6)
    }
}

/// Compact micro-pill tag for transport medium (`2.4G`, `Wi-Fi`, `BLE`), voltage (`4045 mV`),
/// or AirPods Left / Right / Case breakdown.
public struct AppleMicroPill: View {
    public let text: String
    public var systemImage: String? = nil

    public init(_ text: String, systemImage: String? = nil) {
        self.text = text
        self.systemImage = systemImage
    }

    public var body: some View {
        HStack(spacing: 3) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 8.5, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .monospacedDigit()
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: AppleDesignTokens.pillCornerRadius, style: .continuous)
                .fill(Color.primary.opacity(0.07))
        )
    }
}

/// Interactive Control-Center-style device battery row supporting 2.4G millivolt telemetry,
/// light-sleep badges, and AirPods Left / Right / Case split pills.
public struct AppleGlassDeviceCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    public let device: UnifiedDeviceSnapshot

    public init(device: UnifiedDeviceSnapshot) {
        self.device = device
    }

    private var tint: Color {
        AppleDesignTokens.batteryTint(
            percentage: device.capacityPct,
            chargingState: device.chargingState,
            presence: device.presence,
            isStale: device.isStale
        )
    }

    public var body: some View {
        AppleGlassSurface(isHighlighted: isHovered) {
            HStack(spacing: 12) {
                AppleBatteryRingGauge(device: device, diameter: 38, lineWidth: 3.6)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(device.displayName)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)

                        AppleMicroPill(AppleDesignTokens.transportBadgeTitle(for: device.transport))

                        if device.presence == .asleep {
                            AppleMicroPill("浅休眠", systemImage: "moon.zzz.fill")
                        }

                        Spacer(minLength: 4)

                        Text("\(device.capacityPct)%")
                            .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(device.capacityPct <= 20 && device.chargingState != .charging ? tint : .primary)
                    }

                    AppleBatteryCapsuleBar(percentage: device.capacityPct, tint: tint)

                    if device.parts != nil || device.voltageMv != nil {
                        HStack(spacing: 6) {
                            if let parts = device.parts {
                                if let left = parts.left {
                                    AppleMicroPill("L \(left)%")
                                }
                                if let right = parts.right {
                                    AppleMicroPill("R \(right)%")
                                }
                                if let casePct = parts.case {
                                    AppleMicroPill("盒 \(casePct)%")
                                }
                            }
                            if let mv = device.voltageMv {
                                AppleMicroPill("\(mv) mV", systemImage: "bolt.horizontal")
                            }
                            Spacer()
                        }
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
        }
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.snappy(duration: 0.16)) {
                    isHovered = hovering
                }
            }
        }
    }
}
