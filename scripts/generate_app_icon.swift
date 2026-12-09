#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Renders SnapClip Option A ("Frosted Glass Viewfinder & Clip") natively with CoreGraphics
// into a 1024x1024 master PNG and a complete macOS AppIcon.iconset, then invokes `iconutil`
// to build Resources/AppIcon.icns.

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func cgColor(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(colorSpace: colorSpace, components: [r, g, b, alpha])!
}

func makeLinearGradient(_ stops: [(CGFloat, UInt32, CGFloat)]) -> CGGradient {
    let colors = stops.map { cgColor($0.1, alpha: $0.2) } as CFArray
    let locations = stops.map { $0.0 }
    return CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations)!
}

func roundedRectPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

/// Draws the 1024x1024 design using a top-left coordinate system (matching SVG coordinates).
func drawOptionA(in ctx: CGContext, pixelSize: Int) {
    let scale = CGFloat(pixelSize) / 1024.0
    ctx.saveGState()
    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // Flip to top-left origin (SVG coordinate space 0..1024)
    ctx.translateBy(x: 0, y: CGFloat(pixelSize))
    ctx.scaleBy(x: scale, y: -scale)

    let squircleRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squirclePath = roundedRectPath(squircleRect, radius: 185)

    // 1. Main Squircle Base + Apple HIG Soft Drop Shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -24 * scale),
        blur: 32 * scale,
        color: cgColor(0x040B1A, alpha: 0.36)
    )
    ctx.addPath(squirclePath)
    ctx.setFillColor(cgColor(0x172554))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip all interior layers to squircle
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // Base deep sapphire-to-midnight vertical diagonal gradient
    let bgGrad = makeLinearGradient([
        (0.0, 0x1E3A8A, 1.0),
        (0.48, 0x172554, 1.0),
        (1.0, 0x090E23, 1.0),
    ])
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: 150, y: 100),
        end: CGPoint(x: 880, y: 924),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // Ambient Cyan Radial Glow (upper-right)
    let glow1 = makeLinearGradient([
        (0.0, 0x38BDF8, 0.48),
        (0.50, 0x2563EB, 0.16),
        (1.0, 0x090E23, 0.0),
    ])
    ctx.drawRadialGradient(
        glow1,
        startCenter: CGPoint(x: 560, y: 360),
        startRadius: 0,
        endCenter: CGPoint(x: 560, y: 360),
        endRadius: 460,
        options: []
    )

    // Ambient Indigo/Violet Bounce (lower-left)
    let glow2 = makeLinearGradient([
        (0.0, 0x6366F1, 0.36),
        (1.0, 0x090E23, 0.0),
    ])
    ctx.drawRadialGradient(
        glow2,
        startCenter: CGPoint(x: 310, y: 760),
        startRadius: 0,
        endCenter: CGPoint(x: 310, y: 760),
        endRadius: 400,
        options: []
    )

    // Subtle Vision Technical Grid Dots
    ctx.setFillColor(cgColor(0xBAE6FD, alpha: 0.14))
    let dotCoords: [(CGFloat, CGFloat)] = [
        (260, 260), (386, 260), (512, 260), (638, 260), (764, 260),
        (260, 386), (764, 386),
        (260, 512), (764, 512),
        (260, 638), (764, 638),
        (260, 764), (386, 764), (512, 764), (638, 764), (764, 764),
    ]
    for (x, y) in dotCoords {
        ctx.fillEllipse(in: CGRect(x: x - 3.2, y: y - 3.2, width: 6.4, height: 6.4))
    }

    // 2. Viewfinder Corner Brackets with Gradient & Luminous Cyan Glow
    let bracketsPath = CGMutablePath()
    // Top-Left
    bracketsPath.move(to: CGPoint(x: 235, y: 335))
    bracketsPath.addLine(to: CGPoint(x: 235, y: 267))
    bracketsPath.addQuadCurve(to: CGPoint(x: 267, y: 235), control: CGPoint(x: 235, y: 235))
    bracketsPath.addLine(to: CGPoint(x: 335, y: 235))
    // Top-Right
    bracketsPath.move(to: CGPoint(x: 689, y: 235))
    bracketsPath.addLine(to: CGPoint(x: 757, y: 235))
    bracketsPath.addQuadCurve(to: CGPoint(x: 789, y: 267), control: CGPoint(x: 789, y: 235))
    bracketsPath.addLine(to: CGPoint(x: 789, y: 335))
    // Bottom-Left
    bracketsPath.move(to: CGPoint(x: 235, y: 689))
    bracketsPath.addLine(to: CGPoint(x: 235, y: 757))
    bracketsPath.addQuadCurve(to: CGPoint(x: 267, y: 789), control: CGPoint(x: 235, y: 789))
    bracketsPath.addLine(to: CGPoint(x: 335, y: 789))
    // Bottom-Right
    bracketsPath.move(to: CGPoint(x: 689, y: 789))
    bracketsPath.addLine(to: CGPoint(x: 757, y: 789))
    bracketsPath.addQuadCurve(to: CGPoint(x: 789, y: 757), control: CGPoint(x: 789, y: 789))
    bracketsPath.addLine(to: CGPoint(x: 789, y: 689))

    let strokedBrackets = bracketsPath.copy(
        strokingWithWidth: 28,
        lineCap: .round,
        lineJoin: .round,
        miterLimit: 10
    )

    // Soft outer glow pass for brackets
    ctx.saveGState()
    ctx.setShadow(
        offset: .zero,
        blur: 18 * scale,
        color: cgColor(0x38BDF8, alpha: 0.55)
    )
    ctx.addPath(strokedBrackets)
    ctx.setFillColor(cgColor(0x38BDF8, alpha: 0.85))
    ctx.fillPath()
    ctx.restoreGState()

    // Gradient fill over stroked brackets
    ctx.saveGState()
    ctx.addPath(strokedBrackets)
    ctx.clip()
    let bracketGrad = makeLinearGradient([
        (0.0, 0x67E8F9, 1.0),
        (0.50, 0x38BDF8, 1.0),
        (1.0, 0x818CF8, 1.0),
    ])
    ctx.drawLinearGradient(
        bracketGrad,
        start: CGPoint(x: 220, y: 220),
        end: CGPoint(x: 800, y: 800),
        options: []
    )
    ctx.restoreGState()

    // 3. Back Stacked Clipboard History Card (Translucent Glass, Rotated -7 deg)
    ctx.saveGState()
    ctx.translateBy(x: -34, y: -22)
    ctx.translateBy(x: 512, y: 520)
    ctx.rotate(by: -7.0 * .pi / 180.0)
    ctx.translateBy(x: -512, y: -520)

    let backCardRect = CGRect(x: 330, y: 316, width: 364, height: 428)
    let backCardPath = roundedRectPath(backCardRect, radius: 44)

    ctx.saveGState()
    ctx.addPath(backCardPath)
    ctx.clip()
    let backCardGrad = makeLinearGradient([
        (0.0, 0x7DD3FC, 0.36),
        (1.0, 0x3B82F6, 0.18),
    ])
    ctx.drawLinearGradient(
        backCardGrad,
        start: CGPoint(x: 300, y: 270),
        end: CGPoint(x: 660, y: 700),
        options: []
    )
    ctx.restoreGState()

    ctx.addPath(backCardPath)
    ctx.setStrokeColor(cgColor(0x93C5FD, alpha: 0.50))
    ctx.setLineWidth(4)
    ctx.strokePath()
    ctx.restoreGState()

    // 4. Front Frosted Glass Card + Shadow + Content Elements
    let frontCardRect = CGRect(x: 336, y: 318, width: 352, height: 424)
    let frontCardPath = roundedRectPath(frontCardRect, radius: 44)

    // Drop shadow for front card
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -20 * scale),
        blur: 28 * scale,
        color: cgColor(0x020617, alpha: 0.46)
    )
    ctx.addPath(frontCardPath)
    ctx.setFillColor(cgColor(0xE0F2FE, alpha: 0.92))
    ctx.fillPath()
    ctx.restoreGState()

    // Gradient fill for front frosted glass card
    ctx.saveGState()
    ctx.addPath(frontCardPath)
    ctx.clip()
    let frontCardGrad = makeLinearGradient([
        (0.0, 0xFFFFFF, 0.97),
        (0.55, 0xE0F2FE, 0.91),
        (1.0, 0xBAE6FD, 0.82),
    ])
    ctx.drawLinearGradient(
        frontCardGrad,
        start: CGPoint(x: 330, y: 280),
        end: CGPoint(x: 720, y: 750),
        options: []
    )

    // Image preview block inside card
    let imgBlockPath = roundedRectPath(CGRect(x: 384, y: 406, width: 256, height: 126), radius: 22)
    ctx.addPath(imgBlockPath)
    ctx.setFillColor(cgColor(0x0284C7, alpha: 0.14))
    ctx.fillPath()

    // Minimalist mountain silhouette inside preview block
    let mtn = CGMutablePath()
    mtn.move(to: CGPoint(x: 412, y: 508))
    mtn.addLine(to: CGPoint(x: 468, y: 450))
    mtn.addLine(to: CGPoint(x: 512, y: 492))
    mtn.addLine(to: CGPoint(x: 548, y: 458))
    mtn.addLine(to: CGPoint(x: 612, y: 508))
    mtn.closeSubpath()
    ctx.addPath(mtn)
    ctx.setFillColor(cgColor(0x0284C7, alpha: 0.34))
    ctx.fillPath()

    // Minimalist sun dot
    ctx.setFillColor(cgColor(0x0EA5E9, alpha: 0.58))
    ctx.fillEllipse(in: CGRect(x: 570, y: 428, width: 32, height: 32))

    // Clean text bars
    ctx.addPath(roundedRectPath(CGRect(x: 384, y: 566, width: 218, height: 24), radius: 12))
    ctx.setFillColor(cgColor(0x1E3A8A, alpha: 0.28))
    ctx.fillPath()

    ctx.addPath(roundedRectPath(CGRect(x: 384, y: 612, width: 154, height: 24), radius: 12))
    ctx.setFillColor(cgColor(0x1E3A8A, alpha: 0.17))
    ctx.fillPath()

    // Luminous 4-point Vision OCR Sparkle
    let spark = CGMutablePath()
    spark.move(to: CGPoint(x: 604, y: 592))
    spark.addLine(to: CGPoint(x: 614, y: 616))
    spark.addLine(to: CGPoint(x: 638, y: 626))
    spark.addLine(to: CGPoint(x: 614, y: 636))
    spark.addLine(to: CGPoint(x: 604, y: 660))
    spark.addLine(to: CGPoint(x: 594, y: 636))
    spark.addLine(to: CGPoint(x: 570, y: 626))
    spark.addLine(to: CGPoint(x: 594, y: 616))
    spark.closeSubpath()
    ctx.addPath(spark)
    ctx.setFillColor(cgColor(0x0EA5E9, alpha: 0.96))
    ctx.fillPath()
    ctx.restoreGState()

    // Front card crisp specular border
    ctx.addPath(frontCardPath)
    ctx.setStrokeColor(cgColor(0xFFFFFF, alpha: 0.92))
    ctx.setLineWidth(4)
    ctx.strokePath()

    // 5. Top Sleek Clipboard Clasp
    let claspRect = CGRect(x: 430, y: 280, width: 164, height: 72)
    let claspPath = roundedRectPath(claspRect, radius: 36)

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -14 * scale),
        blur: 18 * scale,
        color: cgColor(0x020617, alpha: 0.42)
    )
    ctx.addPath(claspPath)
    ctx.setFillColor(cgColor(0x2563EB))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(claspPath)
    ctx.clip()
    let claspGrad = makeLinearGradient([
        (0.0, 0x38BDF8, 1.0),
        (0.50, 0x2563EB, 1.0),
        (1.0, 0x1D4ED8, 1.0),
    ])
    ctx.drawLinearGradient(
        claspGrad,
        start: CGPoint(x: 430, y: 255),
        end: CGPoint(x: 594, y: 352),
        options: []
    )
    ctx.restoreGState()

    ctx.addPath(claspPath)
    ctx.setStrokeColor(cgColor(0xBAE6FD, alpha: 0.72))
    ctx.setLineWidth(3.5)
    ctx.strokePath()

    // Inner bright pill on clasp
    ctx.addPath(roundedRectPath(CGRect(x: 476, y: 308, width: 72, height: 16), radius: 8))
    ctx.setFillColor(cgColor(0xE0F2FE, alpha: 0.92))
    ctx.fillPath()

    // 6. Inner Specular Glass Rim on Squircle
    let rimPath = roundedRectPath(CGRect(x: 103, y: 103, width: 818, height: 818), radius: 182)
    let strokedRim = rimPath.copy(strokingWithWidth: 6, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
    ctx.saveGState()
    ctx.addPath(strokedRim)
    ctx.clip()
    let rimGrad = makeLinearGradient([
        (0.0, 0xFFFFFF, 0.40),
        (0.30, 0x93C5FD, 0.14),
        (1.0, 0xFFFFFF, 0.08),
    ])
    ctx.drawLinearGradient(
        rimGrad,
        start: CGPoint(x: 512, y: 100),
        end: CGPoint(x: 512, y: 924),
        options: []
    )
    ctx.restoreGState()

    ctx.restoreGState() // End squircle clip
    ctx.restoreGState() // End flipped coordinate space
}

func renderPNGData(pixelSize: Int, pointSize: Int) throws -> Data {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "GenerateAppIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
    }
    rep.size = NSSize(width: pointSize, height: pointSize)
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "GenerateAppIcon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create graphics context"])
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    drawOptionA(in: nsCtx.cgContext, pixelSize: pixelSize)
    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "GenerateAppIcon", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    return pngData
}

func appendUInt32BE(_ value: UInt32, to data: inout Data) {
    var big = value.bigEndian
    withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
}

func buildICNS(entries: [(String, Data)]) -> Data {
    var body = Data()
    for (tag, pngData) in entries {
        precondition(tag.utf8.count == 4, "ICNS chunk tag must be 4 ASCII bytes")
        body.append(contentsOf: tag.utf8)
        appendUInt32BE(UInt32(8 + pngData.count), to: &body)
        body.append(pngData)
    }

    var icns = Data()
    icns.append(contentsOf: "icns".utf8)
    appendUInt32BE(UInt32(8 + body.count), to: &icns)
    icns.append(body)
    return icns
}

// Resolve Resources directory relative to script location
let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let resourcesURL = rootURL.appendingPathComponent("Resources", isDirectory: true)
let iconsetURL = resourcesURL.appendingPathComponent("AppIcon.iconset", isDirectory: true)
let icnsURL = resourcesURL.appendingPathComponent("AppIcon.icns")
let masterPNGURL = resourcesURL.appendingPathComponent("AppIcon.png")

let fm = FileManager.default
try? fm.removeItem(at: iconsetURL)

// Standard Apple macOS .icns PNG chunk table (1x + 2x Retina across all sizes)
let specs: [(tag: String, pixelSize: Int, pointSize: Int)] = [
    ("icp4", 16, 16),
    ("ic11", 32, 16),
    ("icp5", 32, 32),
    ("ic12", 64, 32),
    ("ic07", 128, 128),
    ("ic13", 256, 128),
    ("ic08", 256, 256),
    ("ic14", 512, 256),
    ("ic09", 512, 512),
    ("ic10", 1024, 512),
]

var renderedByKey: [String: Data] = [:]
var icnsEntries: [(String, Data)] = []

for spec in specs {
    let key = "\(spec.pixelSize)x\(spec.pointSize)"
    let pngData: Data
    if let cached = renderedByKey[key] {
        pngData = cached
    } else {
        pngData = try renderPNGData(pixelSize: spec.pixelSize, pointSize: spec.pointSize)
        renderedByKey[key] = pngData
    }
    icnsEntries.append((spec.tag, pngData))
    if spec.tag == "ic10" {
        try pngData.write(to: masterPNGURL)
    }
}

let icnsData = buildICNS(entries: icnsEntries)
try icnsData.write(to: icnsURL)

// Verify AppKit can decode all representations from the generated .icns
guard let decoded = NSImage(contentsOf: icnsURL), decoded.representations.count == specs.count else {
    fputs("Verification failed for \(icnsURL.path)\n", stderr)
    exit(1)
}

print("Generated and verified (\(decoded.representations.count) representations):\n  - \(masterPNGURL.path)\n  - \(icnsURL.path)")
