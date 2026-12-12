#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Renders SnapClip Minimalist A1 ("Monolith Cut · Tactile Depth") natively with CoreGraphics
// into a 1024x1024 master PNG and a complete macOS AppIcon.icns bundle.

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

/// Draws the 1024x1024 Minimalist A1 design using a top-left coordinate system (matching SVG coordinates).
func drawMinimalistA1(in ctx: CGContext, pixelSize: Int) {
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
        offset: CGSize(width: 0, height: -22 * scale),
        blur: 28 * scale,
        color: cgColor(0x0F172A, alpha: 0.20)
    )
    ctx.addPath(squirclePath)
    ctx.setFillColor(cgColor(0xF4F6F9))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip all interior layers to squircle
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // Porcelain vertical gradient background
    let bgGrad = makeLinearGradient([
        (0.0, 0xFFFFFF, 1.0),
        (0.60, 0xF4F6F9, 1.0),
        (1.0, 0xE6E9F0, 1.0),
    ])
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: 512, y: 100),
        end: CGPoint(x: 512, y: 924),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // 2. Subtle Machined Inner Hairline Groove
    let groovePath = roundedRectPath(CGRect(x: 164, y: 164, width: 696, height: 696), radius: 134)
    ctx.addPath(groovePath)
    ctx.setStrokeColor(cgColor(0xCBD5E1, alpha: 0.45))
    ctx.setLineWidth(3.5)
    ctx.strokePath()

    // 3. Soft Pure-White Card Plane Inside the Frame
    let cardPlanePath = roundedRectPath(CGRect(x: 278, y: 278, width: 468, height: 468), radius: 74)
    ctx.addPath(cardPlanePath)
    ctx.setFillColor(cgColor(0xFFFFFF, alpha: 0.92))
    ctx.fillPath()

    // 4. Sculpted Charcoal Open-Corner Frame + Top-Right Snap L-Bracket
    let framePath = CGMutablePath()
    // Main open-corner rounded rectangle: M 526 278 H 356 Q 278 278 278 356 V 668 Q 278 746 356 746 H 668 Q 746 746 746 668 V 498
    framePath.move(to: CGPoint(x: 526, y: 278))
    framePath.addLine(to: CGPoint(x: 356, y: 278))
    framePath.addQuadCurve(to: CGPoint(x: 278, y: 356), control: CGPoint(x: 278, y: 278))
    framePath.addLine(to: CGPoint(x: 278, y: 668))
    framePath.addQuadCurve(to: CGPoint(x: 356, y: 746), control: CGPoint(x: 278, y: 746))
    framePath.addLine(to: CGPoint(x: 668, y: 746))
    framePath.addQuadCurve(to: CGPoint(x: 746, y: 668), control: CGPoint(x: 746, y: 746))
    framePath.addLine(to: CGPoint(x: 746, y: 498))

    // Top-right snap L-bracket: M 624 278 H 696 Q 746 278 746 328 V 400
    framePath.move(to: CGPoint(x: 624, y: 278))
    framePath.addLine(to: CGPoint(x: 696, y: 278))
    framePath.addQuadCurve(to: CGPoint(x: 746, y: 328), control: CGPoint(x: 746, y: 278))
    framePath.addLine(to: CGPoint(x: 746, y: 400))

    let strokedFrame = framePath.copy(
        strokingWithWidth: 58,
        lineCap: .round,
        lineJoin: .round,
        miterLimit: 10
    )

    // Soft tactile drop shadow under charcoal frame
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -14 * scale),
        blur: 18 * scale,
        color: cgColor(0x0F172A, alpha: 0.16)
    )
    ctx.addPath(strokedFrame)
    ctx.setFillColor(cgColor(0x18181B))
    ctx.fillPath()
    ctx.restoreGState()

    // Gradient fill over stroked frame
    let inkGrad = makeLinearGradient([
        (0.0, 0x27272A, 1.0),
        (1.0, 0x09090B, 1.0),
    ])
    ctx.saveGState()
    ctx.addPath(strokedFrame)
    ctx.clip()
    ctx.drawLinearGradient(
        inkGrad,
        start: CGPoint(x: 280, y: 260),
        end: CGPoint(x: 740, y: 760),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()

    // 5. Subtle Focus Dot Tucked Inside Top-Right Snap Corner
    ctx.setFillColor(cgColor(0x18181B, alpha: 0.22))
    ctx.fillEllipse(in: CGRect(x: 656 - 24, y: 368 - 24, width: 48, height: 48))

    // 6. Two-Line Balanced Snippet Bars
    let primaryBarPath = roundedRectPath(CGRect(x: 382, y: 458, width: 260, height: 54), radius: 27)
    ctx.saveGState()
    ctx.addPath(primaryBarPath)
    ctx.clip()
    ctx.drawLinearGradient(
        inkGrad,
        start: CGPoint(x: 280, y: 260),
        end: CGPoint(x: 740, y: 760),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()

    let secondaryBarPath = roundedRectPath(CGRect(x: 382, y: 548, width: 174, height: 46), radius: 23)
    ctx.addPath(secondaryBarPath)
    ctx.setFillColor(cgColor(0x71717A, alpha: 0.48))
    ctx.fillPath()

    // 7. Inner Specular Bevel Rim on Squircle
    let rimPath = roundedRectPath(CGRect(x: 103, y: 103, width: 818, height: 818), radius: 182)
    let strokedRim = rimPath.copy(strokingWithWidth: 6, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
    ctx.saveGState()
    ctx.addPath(strokedRim)
    ctx.clip()
    let rimGrad = makeLinearGradient([
        (0.0, 0xFFFFFF, 0.95),
        (0.50, 0xFFFFFF, 0.45),
        (1.0, 0xCBD5E1, 0.55),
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
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "GenerateAppIcon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create graphics context"])
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    drawMinimalistA1(in: nsCtx.cgContext, pixelSize: pixelSize)
    NSGraphicsContext.restoreGraphicsState()
    rep.size = NSSize(width: pointSize, height: pointSize)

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
