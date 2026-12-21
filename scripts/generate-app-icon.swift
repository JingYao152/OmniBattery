#!/usr/bin/env swift
// OmniBattery Native macOS AppIcon Offline Generator
// Zero third-party dependencies, zero network calls, zero TCC permissions.
// Deterministically renders all 10 standard macOS AppIcon PNGs (16x16..512x512@2x)
// featuring a deep-space frosted squircle, Apple emerald glowing battery ring,
// and centered lightning + wireless radio-wave geometric emblem.

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Data Models

private struct IconSlot {
    let pointSize: Int
    let scale: Int

    var pixelSize: Int { pointSize * scale }
    var sizeString: String { "\(pointSize)x\(pointSize)" }
    var scaleString: String { "\(scale)x" }

    var filename: String {
        scale == 1
            ? "icon_\(pointSize)x\(pointSize).png"
            : "icon_\(pointSize)x\(pointSize)@\(scale)x.png"
    }
}

private enum OpticalTier {
    case micro      // 16pt
    case small      // 32pt
    case standard   // 128pt, 256pt, 512pt

    init(pointSize: Int) {
        if pointSize <= 16 {
            self = .micro
        } else if pointSize <= 32 {
            self = .small
        } else {
            self = .standard
        }
    }
}

private enum GeneratorError: Error, CustomStringConvertible {
    case invalidArguments(String)
    case missingSRGBColorSpace
    case contextCreationFailed(Int)
    case imageExtractionFailed(Int)
    case pngWriteFailed(String)
    case jsonEncodingFailed(String)

    var description: String {
        switch self {
        case .invalidArguments(let msg): return "Invalid arguments: \(msg)"
        case .missingSRGBColorSpace: return "Failed to create sRGB CGColorSpace."
        case .contextCreationFailed(let px): return "Failed to create \(px)x\(px) CGContext."
        case .imageExtractionFailed(let px): return "Failed to extract CGImage at \(px)x\(px)."
        case .pngWriteFailed(let path): return "Failed to write PNG to \(path)."
        case .jsonEncodingFailed(let path): return "Failed to write JSON to \(path)."
        }
    }
}

// MARK: - Design Tokens (Aligned with Apple HIG & AppleDesignTokens.swift)

private struct Palette {
    let colorSpace: CGColorSpace

    func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
        CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
    }

    func hex(_ value: UInt32, alpha: CGFloat = 1.0) -> CGColor {
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return rgba(r, g, b, alpha)
    }

    // Deep space frosted slate glass base
    var spaceTop: CGColor { hex(0x1C2532) }
    var spaceMid: CGColor { hex(0x111722) }
    var spaceBottom: CGColor { hex(0x080C12) }

    // Apple HIG Emerald / Mint / Cyan battery ring spectrum
    var appleGreenBright: CGColor { hex(0x4ADE80) }
    var appleGreenCore: CGColor { hex(0x30D158) }
    var appleEmeraldDeep: CGColor { hex(0x10B981) }
    var appleMintCyan: CGColor { hex(0x34D399) }
    var appleTealGlow: CGColor { hex(0x2DD4BF) }
    var pureFrost: CGColor { hex(0xF8FAFC) }
}

// MARK: - Geometry Helpers

/// Builds a smooth macOS continuous squircle path using a true superellipse (n = 4.8)
/// centered inside `rect`. Symmetric across all 8 octants with zero corner discontinuities.
private func makeSquirclePath(in rect: CGRect, exponent: CGFloat = 4.8, segments: Int = 720) -> CGPath {
    let path = CGMutablePath()
    let cx = rect.midX
    let cy = rect.midY
    let rx = rect.width * 0.5
    let ry = rect.height * 0.5
    let power = 2.0 / exponent

    for i in 0..<segments {
        let theta = (CGFloat(i) / CGFloat(segments)) * 2.0 * .pi
        let cosT = cos(theta)
        let sinT = sin(theta)
        let x = cx + rx * (cosT < 0 ? -1.0 : 1.0) * pow(abs(cosT), power)
        let y = cy + ry * (sinT < 0 ? -1.0 : 1.0) * pow(abs(sinT), power)
        if i == 0 {
            path.move(to: CGPoint(x: x, y: y))
        } else {
            path.addLine(to: CGPoint(x: x, y: y))
        }
    }
    path.closeSubpath()
    return path
}

/// Builds a sculpted geometric lightning bolt path centered optically around `(512, 512)`.
private func makeLightningBoltPath(center: CGPoint, scale: CGFloat) -> CGPath {
    let pts: [(CGFloat, CGFloat)] = [
        (20, -148),
        (-96, 16),
        (-12, 16),
        (-34, 148),
        (98, -20),
        (12, -20),
    ]
    let path = CGMutablePath()
    for (idx, (dx, dy)) in pts.enumerated() {
        let pt = CGPoint(x: center.x + dx * scale, y: center.y + dy * scale)
        if idx == 0 {
            path.move(to: pt)
        } else {
            path.addLine(to: pt)
        }
    }
    path.closeSubpath()
    return path
}

// MARK: - Gradient Helpers

private func drawLinearGradient(
    in ctx: CGContext,
    colors: [CGColor],
    locations: [CGFloat],
    start: CGPoint,
    end: CGPoint
) {
    guard let space = colors.first?.colorSpace,
          let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)
    else { return }
    ctx.drawLinearGradient(
        gradient,
        start: start,
        end: end,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
}

private func drawRadialGradient(
    in ctx: CGContext,
    colors: [CGColor],
    locations: [CGFloat],
    center: CGPoint,
    startRadius: CGFloat = 0,
    endRadius: CGFloat
) {
    guard let space = colors.first?.colorSpace,
          let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)
    else { return }
    ctx.drawRadialGradient(
        gradient,
        startCenter: center,
        startRadius: startRadius,
        endCenter: center,
        endRadius: endRadius,
        options: [.drawsAfterEndLocation]
    )
}

// MARK: - Icon Renderer

private func renderIcon(slot: IconSlot, colorSpace: CGColorSpace) throws -> CGImage {
    let px = slot.pixelSize
    let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)

    guard let ctx = CGContext(
        data: nil,
        width: px,
        height: px,
        bitsPerComponent: 8,
        bytesPerRow: px * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo.rawValue
    ) else {
        throw GeneratorError.contextCreationFailed(px)
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: px, height: px))

    // Convert to Y-down 1024x1024 logical design coordinate space
    let scaleFactor = CGFloat(px) / 1024.0
    ctx.translateBy(x: 0, y: CGFloat(px))
    ctx.scaleBy(x: scaleFactor, y: -scaleFactor)

    let palette = Palette(colorSpace: colorSpace)
    let tier = OpticalTier(pointSize: slot.pointSize)
    let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircle = makeSquirclePath(in: tileRect)
    let center = CGPoint(x: 512, y: 512)

    // Layer 0: Grounded Ambient & Contact Drop Shadow beneath Squircle
    if tier != .micro {
        ctx.saveGState()
        let blur = (tier == .small ? 22.0 : 34.0) * scaleFactor
        let dy = -(tier == .small ? 14.0 : 22.0) * scaleFactor
        ctx.setShadow(offset: CGSize(width: 0, height: dy), blur: blur, color: palette.rgba(0, 0, 0, 0.48))
        ctx.addPath(squircle)
        ctx.setFillColor(palette.spaceBottom)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -6.0 * scaleFactor),
            blur: 10.0 * scaleFactor,
            color: palette.rgba(0, 0, 0, 0.32)
        )
        ctx.addPath(squircle)
        ctx.setFillColor(palette.spaceBottom)
        ctx.fillPath()
        ctx.restoreGState()
    } else {
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -10.0 * scaleFactor),
            blur: 18.0 * scaleFactor,
            color: palette.rgba(0, 0, 0, 0.42)
        )
        ctx.addPath(squircle)
        ctx.setFillColor(palette.spaceBottom)
        ctx.fillPath()
        ctx.restoreGState()
    }

    // Layer 1: Clipped Deep Space Frosted Glass Interior
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    // 1A. Diagonal midnight slate glass base
    drawLinearGradient(
        in: ctx,
        colors: [palette.spaceTop, palette.spaceMid, palette.spaceBottom],
        locations: [0.0, 0.52, 1.0],
        start: CGPoint(x: 150, y: 100),
        end: CGPoint(x: 880, y: 924)
    )

    // 1B. Central Apple Emerald ambient aura behind the battery ring
    let auraAlpha: CGFloat = (tier == .micro) ? 0.40 : (tier == .small ? 0.34 : 0.30)
    drawRadialGradient(
        in: ctx,
        colors: [
            palette.hex(0x30D158, alpha: auraAlpha),
            palette.hex(0x10B981, alpha: auraAlpha * 0.46),
            palette.hex(0x0D9488, alpha: 0.0)
        ],
        locations: [0.0, 0.48, 1.0],
        center: CGPoint(x: 512, y: 496),
        endRadius: 440
    )

    // 1C. Lower-right subtle cyan-teal depth wash
    drawRadialGradient(
        in: ctx,
        colors: [
            palette.hex(0x2DD4BF, alpha: 0.22),
            palette.hex(0x0EA5E9, alpha: 0.08),
            palette.hex(0x0EA5E9, alpha: 0.0)
        ],
        locations: [0.0, 0.55, 1.0],
        center: CGPoint(x: 700, y: 710),
        endRadius: 430
    )

    // 1D. Subtle Liquid Glass curved specular top sheen
    ctx.saveGState()
    let sheenRect = CGRect(x: 80, y: -145, width: 864, height: 465)
    ctx.addEllipse(in: sheenRect)
    ctx.clip()
    drawLinearGradient(
        in: ctx,
        colors: [
            palette.rgba(1.0, 1.0, 1.0, tier == .micro ? 0.14 : 0.12),
            palette.rgba(0.86, 1.0, 0.94, 0.04),
            palette.rgba(1.0, 1.0, 1.0, 0.0)
        ],
        locations: [0.0, 0.55, 1.0],
        start: CGPoint(x: 512, y: 100),
        end: CGPoint(x: 512, y: 340)
    )
    ctx.restoreGState()

    // 1E. Subtle recessed dark circular well inside the battery ring
    if tier == .standard {
        drawRadialGradient(
            in: ctx,
            colors: [
                palette.rgba(0.03, 0.05, 0.08, 0.42),
                palette.rgba(0.03, 0.05, 0.08, 0.12),
                palette.rgba(0.03, 0.05, 0.08, 0.0)
            ],
            locations: [0.0, 0.72, 1.0],
            center: center,
            endRadius: 270
        )
    }

    // 1F. Subtle bottom vignette for grounded depth
    drawLinearGradient(
        in: ctx,
        colors: [
            palette.rgba(0.02, 0.03, 0.05, 0.0),
            palette.rgba(0.02, 0.03, 0.05, 0.36)
        ],
        locations: [0.0, 1.0],
        start: CGPoint(x: 512, y: 740),
        end: CGPoint(x: 512, y: 924)
    )

    ctx.restoreGState() // End squircle interior clip

    // Layer 2: Frosted Glass Specular Rim / Bevel Border
    drawGlassBevelBorder(in: ctx, tileRect: tileRect, tier: tier, palette: palette)

    // Layer 3: Glowing Apple Emerald Battery Ring Gauge
    drawBatteryRing(in: ctx, center: center, tier: tier, scaleFactor: scaleFactor, palette: palette)

    // Layer 4: Centered Lightning Bolt & Symmetrical Wireless Radio-Wave Emblem
    drawWirelessWaves(in: ctx, center: center, tier: tier, palette: palette)
    drawLightningBolt(in: ctx, center: center, tier: tier, scaleFactor: scaleFactor, palette: palette)

    guard let image = ctx.makeImage() else {
        throw GeneratorError.imageExtractionFailed(px)
    }
    return image
}

// MARK: - Sub-Layer Drawing Functions

private func drawGlassBevelBorder(
    in ctx: CGContext,
    tileRect: CGRect,
    tier: OpticalTier,
    palette: Palette
) {
    // Crisp dark outer hairline for Light Mode separation
    let outerSquircle = makeSquirclePath(in: tileRect)
    ctx.saveGState()
    ctx.addPath(outerSquircle)
    ctx.setStrokeColor(palette.rgba(0.02, 0.03, 0.05, tier == .micro ? 0.65 : 0.48))
    ctx.setLineWidth(tier == .micro ? 16.0 : (tier == .small ? 8.0 : 3.0))
    ctx.strokePath()
    ctx.restoreGState()

    // Luminous inner specular rim (Frost White -> Emerald Mist -> Teal)
    let inset: CGFloat = (tier == .micro) ? 14.0 : (tier == .small ? 9.0 : 5.0)
    let rimWidth: CGFloat = (tier == .micro) ? 24.0 : (tier == .small ? 14.0 : 7.5)
    let innerSquircle = makeSquirclePath(in: tileRect.insetBy(dx: inset, dy: inset))

    ctx.saveGState()
    ctx.addPath(innerSquircle)
    ctx.setLineWidth(rimWidth)
    ctx.replacePathWithStrokedPath()
    ctx.clip()

    let rimBoost: CGFloat = (tier == .micro) ? 1.25 : 1.0
    drawLinearGradient(
        in: ctx,
        colors: [
            palette.rgba(1.0, 1.0, 1.0, min(1.0, 0.56 * rimBoost)),
            palette.hex(0x86EFAC, alpha: min(1.0, 0.38 * rimBoost)),
            palette.hex(0x2DD4BF, alpha: min(1.0, 0.28 * rimBoost)),
            palette.rgba(1.0, 1.0, 1.0, min(1.0, 0.14 * rimBoost))
        ],
        locations: [0.0, 0.35, 0.72, 1.0],
        start: CGPoint(x: tileRect.minX + 60, y: tileRect.minY + 40),
        end: CGPoint(x: tileRect.maxX - 40, y: tileRect.maxY - 40)
    )
    ctx.restoreGState()
}

private func drawBatteryRing(
    in ctx: CGContext,
    center: CGPoint,
    tier: OpticalTier,
    scaleFactor: CGFloat,
    palette: Palette
) {
    let radius: CGFloat = (tier == .micro) ? 276.0 : (tier == .small ? 274.0 : 272.0)
    let lineWidth: CGFloat = (tier == .micro) ? 84.0 : (tier == .small ? 72.0 : 62.0)

    // 3A. Recessed dark frosted ring track
    ctx.saveGState()
    ctx.setStrokeColor(palette.rgba(1.0, 1.0, 1.0, tier == .micro ? 0.14 : 0.10))
    ctx.setLineWidth(lineWidth)
    ctx.strokeEllipse(in: CGRect(
        x: center.x - radius,
        y: center.y - radius,
        width: radius * 2.0,
        height: radius * 2.0
    ))
    ctx.restoreGState()

    // Arc sweep: starts at 12 o'clock (-pi/2 in Y-down space) and sweeps clockwise 84% (302 deg)
    let startAngle: CGFloat = -.pi / 2.0
    let sweepFraction: CGFloat = 0.84
    let endAngle: CGFloat = startAngle + (2.0 * .pi * sweepFraction)

    let arcPath = CGMutablePath()
    arcPath.addArc(
        center: center,
        radius: radius,
        startAngle: startAngle,
        endAngle: endAngle,
        clockwise: false
    )

    // 3B. Luminous emerald ambient bloom behind the battery ring arc
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineWidth(lineWidth)
    ctx.setShadow(
        offset: .zero,
        blur: (tier == .micro ? 26.0 : 42.0) * scaleFactor,
        color: palette.hex(0x30D158, alpha: tier == .micro ? 0.72 : 0.56)
    )
    ctx.addPath(arcPath)
    ctx.setStrokeColor(palette.appleGreenCore)
    ctx.strokePath()
    ctx.restoreGState()

    // 3C. Apple Emerald -> Mint -> Teal gradient stroke clipped to the rounded arc
    ctx.saveGState()
    ctx.addPath(arcPath)
    ctx.setLineCap(.round)
    ctx.setLineWidth(lineWidth)
    ctx.replacePathWithStrokedPath()
    ctx.clip()

    drawLinearGradient(
        in: ctx,
        colors: [
            palette.hex(0x6EE7B7),  // Luminous mint-emerald top highlight
            palette.hex(0x34D399),  // Vibrant emerald
            palette.hex(0x30D158),  // Apple systemGreen core
            palette.hex(0x10B981),  // Deep emerald base
            palette.hex(0x2DD4BF)   // Cool teal-emerald accent tail
        ],
        locations: [0.0, 0.25, 0.52, 0.80, 1.0],
        start: CGPoint(x: center.x - radius, y: center.y - radius),
        end: CGPoint(x: center.x + radius, y: center.y + radius)
    )
    ctx.restoreGState()

    // 3D. Specular glass highlight ridge along the upper-inner edge of the ring (standard/small)
    if tier != .micro {
        ctx.saveGState()
        ctx.addPath(arcPath)
        ctx.setLineCap(.round)
        ctx.setLineWidth(lineWidth * 0.24)
        ctx.setStrokeColor(palette.rgba(1.0, 1.0, 1.0, tier == .small ? 0.22 : 0.28))
        ctx.strokePath()
        ctx.restoreGState()
    }

    // 3E. Precision glowing cap dot at 12 o'clock origin (standard tier)
    if tier == .standard {
        let capCenter = CGPoint(x: center.x, y: center.y - radius)
        let dotR: CGFloat = 11.0
        ctx.saveGState()
        ctx.setFillColor(palette.rgba(1.0, 1.0, 1.0, 0.88))
        ctx.fillEllipse(in: CGRect(
            x: capCenter.x - dotR,
            y: capCenter.y - dotR,
            width: dotR * 2.0,
            height: dotR * 2.0
        ))
        ctx.restoreGState()
    }
}

private func drawWirelessWaves(
    in ctx: CGContext,
    center: CGPoint,
    tier: OpticalTier,
    palette: Palette
) {
    // At 16pt micro tier, keep the center clean with just the bold lightning bolt
    // so the ring + bolt silhouette remains unmistakable at tiny Dock/Finder sizes.
    guard tier != .micro else { return }

    let innerR: CGFloat = 128.0
    let outerR: CGFloat = 172.0
    let innerWidth: CGFloat = (tier == .small) ? 18.0 : 14.0
    let outerWidth: CGFloat = (tier == .small) ? 16.0 : 12.0
    let arcSpan: CGFloat = 0.56 // radians above and below horizontal

    ctx.saveGState()
    ctx.setLineCap(.round)

    // Left and right symmetrical radio-wave arcs
    let specs: [(CGFloat, CGFloat, CGFloat)] = [
        (innerR, innerWidth, 0.62),
        (outerR, outerWidth, 0.36)
    ]

    for (r, width, alpha) in specs {
        ctx.setLineWidth(width)
        ctx.setStrokeColor(palette.hex(0xA7F3D0, alpha: alpha))

        // Right-side arc
        ctx.addArc(
            center: center,
            radius: r,
            startAngle: -arcSpan,
            endAngle: arcSpan,
            clockwise: false
        )
        ctx.strokePath()

        // Left-side arc
        ctx.addArc(
            center: center,
            radius: r,
            startAngle: .pi - arcSpan,
            endAngle: .pi + arcSpan,
            clockwise: false
        )
        ctx.strokePath()
    }

    ctx.restoreGState()
}

private func drawLightningBolt(
    in ctx: CGContext,
    center: CGPoint,
    tier: OpticalTier,
    scaleFactor: CGFloat,
    palette: Palette
) {
    let boltScale: CGFloat = (tier == .micro) ? 1.18 : (tier == .small ? 1.06 : 1.0)
    let boltPath = makeLightningBoltPath(center: center, scale: boltScale)

    // 4A. Emerald halo bloom under bolt
    ctx.saveGState()
    ctx.setShadow(
        offset: .zero,
        blur: (tier == .micro ? 24.0 : 38.0) * scaleFactor,
        color: palette.hex(0x34D399, alpha: 0.60)
    )
    ctx.addPath(boltPath)
    ctx.setFillColor(palette.pureFrost)
    ctx.fillPath()
    ctx.restoreGState()

    // 4B. Grounded elevation shadow for crisp 3D separation
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -14.0 * scaleFactor),
        blur: (tier == .micro ? 14.0 : 22.0) * scaleFactor,
        color: palette.rgba(0.01, 0.03, 0.04, 0.62)
    )
    ctx.addPath(boltPath)
    ctx.setFillColor(palette.pureFrost)
    ctx.fillPath()
    ctx.restoreGState()

    // 4C. Luminous Frost-White to Mint-Silver gradient fill
    ctx.saveGState()
    ctx.addPath(boltPath)
    ctx.clip()
    drawLinearGradient(
        in: ctx,
        colors: [
            palette.hex(0xFFFFFF),
            palette.hex(0xECFDF5),
            palette.hex(0xD1FAE5)
        ],
        locations: [0.0, 0.55, 1.0],
        start: CGPoint(x: center.x, y: center.y - 150 * boltScale),
        end: CGPoint(x: center.x, y: center.y + 150 * boltScale)
    )
    ctx.restoreGState()

    // 4D. Crisp luminous white rim outline
    ctx.saveGState()
    ctx.addPath(boltPath)
    ctx.setLineJoin(.round)
    ctx.setLineCap(.round)
    ctx.setStrokeColor(palette.rgba(1.0, 1.0, 1.0, 0.92))
    ctx.setLineWidth(tier == .micro ? 12.0 : (tier == .small ? 7.0 : 4.0))
    ctx.strokePath()
    ctx.restoreGState()
}

// MARK: - Deterministic File Writers

private func writePNG(image: CGImage, to url: URL) throws {
    let buffer = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
        buffer as CFMutableData,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {
        throw GeneratorError.pngWriteFailed(url.path)
    }

    let properties: [CFString: Any] = [
        kCGImagePropertyPNGDictionary: [
            kCGImagePropertyPNGInterlaceType: 0
        ]
    ]
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
        throw GeneratorError.pngWriteFailed(url.path)
    }
    try (buffer as Data).write(to: url, options: .atomic)
}

private func writeDeterministicJSON(_ object: Any, to url: URL) throws {
    guard JSONSerialization.isValidJSONObject(object) else {
        throw GeneratorError.jsonEncodingFailed(url.path)
    }
    var data = try JSONSerialization.data(
        withJSONObject: object,
        options: [.prettyPrinted, .sortedKeys]
    )
    if data.last != 0x0A {
        data.append(0x0A)
    }
    try data.write(to: url, options: .atomic)
}

// MARK: - CLI Entry Point

private func validateOutputValue(_ raw: String) throws -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !trimmed.hasPrefix("-") else {
        throw GeneratorError.invalidArguments("--output requires a non-empty directory path.")
    }
    return raw
}

private func parseOutputDirectory(arguments: [String], scriptPath: String) throws -> URL {
    var outputOverride: String?
    var idx = 1
    while idx < arguments.count {
        let arg = arguments[idx]
        if arg == "-h" || arg == "--help" {
            print("""
            Usage: swift scripts/generate-app-icon.swift [--output <Assets.xcassets path>]

            Deterministically generates all 10 standard macOS AppIcon assets (16x16..512x512@2x,
            up to 1024x1024) and Asset Catalog Contents.json manifests for OmniBattery.
            """)
            exit(0)
        } else if arg == "--output" {
            guard outputOverride == nil else {
                throw GeneratorError.invalidArguments("Duplicate --output argument.")
            }
            guard idx + 1 < arguments.count else {
                throw GeneratorError.invalidArguments("--output requires a non-empty directory path.")
            }
            outputOverride = try validateOutputValue(arguments[idx + 1])
            idx += 2
        } else if arg.hasPrefix("--output=") {
            guard outputOverride == nil else {
                throw GeneratorError.invalidArguments("Duplicate --output argument.")
            }
            let value = String(arg.dropFirst("--output=".count))
            outputOverride = try validateOutputValue(value)
            idx += 1
        } else {
            throw GeneratorError.invalidArguments("Unknown argument: \(arg)")
        }
    }

    if let custom = outputOverride {
        return URL(fileURLWithPath: custom, isDirectory: true).standardizedFileURL
    }

    let scriptURL = URL(fileURLWithPath: scriptPath)
        .resolvingSymlinksInPath()
        .standardizedFileURL
    let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
    return repoRoot
        .appendingPathComponent("macos", isDirectory: true)
        .appendingPathComponent("OmniBatteryApp", isDirectory: true)
        .appendingPathComponent("Assets.xcassets", isDirectory: true)
}

private func ensureDirectoryOrThrow(_ url: URL, fm: FileManager) throws {
    var isDir: ObjCBool = false
    if fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue {
        throw GeneratorError.invalidArguments("Output path exists and is not a directory: \(url.path)")
    }
    try fm.createDirectory(at: url, withIntermediateDirectories: true)
}

private func main() throws {
    let assetsRoot = try parseOutputDirectory(
        arguments: CommandLine.arguments,
        scriptPath: #filePath
    )
    let appIconSetDir = assetsRoot.appendingPathComponent("AppIcon.appiconset", isDirectory: true)

    let fm = FileManager.default
    try ensureDirectoryOrThrow(assetsRoot, fm: fm)
    try ensureDirectoryOrThrow(appIconSetDir, fm: fm)

    guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else {
        throw GeneratorError.missingSRGBColorSpace
    }

    let slots: [IconSlot] = [
        IconSlot(pointSize: 16, scale: 1),
        IconSlot(pointSize: 16, scale: 2),
        IconSlot(pointSize: 32, scale: 1),
        IconSlot(pointSize: 32, scale: 2),
        IconSlot(pointSize: 128, scale: 1),
        IconSlot(pointSize: 128, scale: 2),
        IconSlot(pointSize: 256, scale: 1),
        IconSlot(pointSize: 256, scale: 2),
        IconSlot(pointSize: 512, scale: 1),
        IconSlot(pointSize: 512, scale: 2)
    ]

    var imageEntries: [[String: String]] = []
    for slot in slots {
        let image = try renderIcon(slot: slot, colorSpace: sRGB)
        guard image.width == slot.pixelSize, image.height == slot.pixelSize else {
            throw GeneratorError.imageExtractionFailed(slot.pixelSize)
        }
        let pngURL = appIconSetDir.appendingPathComponent(slot.filename)
        try writePNG(image: image, to: pngURL)

        imageEntries.append([
            "filename": slot.filename,
            "idiom": "mac",
            "scale": slot.scaleString,
            "size": slot.sizeString
        ])
    }

    let rootContents: [String: Any] = [
        "info": [
            "author": "xcode",
            "version": 1
        ]
    ]
    try writeDeterministicJSON(
        rootContents,
        to: assetsRoot.appendingPathComponent("Contents.json")
    )

    let appIconContents: [String: Any] = [
        "images": imageEntries,
        "info": [
            "author": "xcode",
            "version": 1
        ]
    ]
    try writeDeterministicJSON(
        appIconContents,
        to: appIconSetDir.appendingPathComponent("Contents.json")
    )

    let expectedFilenames = Set(slots.map(\.filename)).union(["Contents.json"])
    let existingItems = try fm.contentsOfDirectory(at: appIconSetDir, includingPropertiesForKeys: nil)
    for itemURL in existingItems where !expectedFilenames.contains(itemURL.lastPathComponent) {
        try fm.removeItem(at: itemURL)
    }

    print("Generated \(slots.count) macOS AppIcon assets in \(appIconSetDir.path)")
}

do {
    try main()
} catch {
    fputs("Error: \(error)\n", stderr)
    exit(1)
}
