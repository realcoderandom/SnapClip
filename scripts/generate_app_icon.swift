#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// AppKit renders SVG geometry and gradients but ignores feDropShadow. Render
// the top-level groups independently so Core Graphics can apply their shadows.
struct IconLayer {
    let artwork: NSImage
    let compact: NSImage?
    let offset: CGFloat
    let blur: CGFloat
    let color: CGColor

    func draw(in context: CGContext, pixelSize: Int) {
        let image = pixelSize <= 32 ? compact ?? artwork : artwork
        let scale = CGFloat(pixelSize) / image.size.width
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -offset * scale), blur: blur * scale, color: color)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        image.draw(in: CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
        context.endTransparencyLayer()
        context.restoreGState()
    }
}

func readLayers(from url: URL) throws -> [IconLayer] {
    let document = try XMLDocument(contentsOf: url)
    guard let svg = document.rootElement(), let defs = svg.elements(forName: "defs").first else {
        throw CocoaError(.fileReadCorruptFile)
    }
    let groups = svg.elements(forName: "g")
    guard !groups.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    groups.forEach { $0.detach() }

    func image(for group: XMLElement) throws -> NSImage {
        let layer = group.copy() as! XMLElement
        layer.removeAttribute(forName: "filter")
        layer.removeAttribute(forName: "id")
        svg.addChild(layer)
        defer { layer.detach() }
        guard let image = NSImage(data: document.xmlData) else { throw CocoaError(.fileReadCorruptFile) }
        image.cacheMode = .never
        return image
    }

    return try groups.map { group in
        let filter = defs.elements(forName: "filter").first { element in
            guard let id = element.attribute(forName: "id")?.stringValue else { return false }
            return group.attribute(forName: "filter")?.stringValue == "url(#\(id))"
        }
        guard let shadow = filter?.elements(forName: "feDropShadow").first,
              let dy = shadow.attribute(forName: "dy")?.stringValue.flatMap(Double.init),
              let deviation = shadow.attribute(forName: "stdDeviation")?.stringValue.flatMap(Double.init),
              let opacity = shadow.attribute(forName: "flood-opacity")?.stringValue.flatMap(Double.init),
              let hex = shadow.attribute(forName: "flood-color")?.stringValue,
              let rgb = UInt32(hex.dropFirst(), radix: 16) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let color = CGColor(
            srgbRed: CGFloat(rgb >> 16) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255,
            alpha: opacity
        )
        var compact: NSImage?
        if let id = group.attribute(forName: "data-compact")?.stringValue {
            guard let alternate = defs.elements(forName: "g").first(where: {
                $0.attribute(forName: "id")?.stringValue == id
            }) else { throw CocoaError(.fileReadCorruptFile) }
            compact = try image(for: alternate)
        }
        return try IconLayer(artwork: image(for: group), compact: compact, offset: dy, blur: 2 * deviation, color: color)
    }
}

func renderPNGData(layers: [IconLayer], pixelSize: Int, pointSize: Int) throws -> Data {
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
    for layer in layers {
        layer.draw(in: nsCtx.cgContext, pixelSize: pixelSize)
    }
    NSGraphicsContext.restoreGraphicsState()
    rep.size = NSSize(width: pointSize, height: pointSize)

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "GenerateAppIcon", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    return pngData
}

// Use the system encoder so the 16- and 32-point non-Retina images are
// readable by both AppKit and iconutil when unpacking the ICNS.
func buildICNS(layers: [IconLayer]) throws -> (master: Data, icns: Data) {
    let fm = FileManager.default
    let work = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let iconset = work.appendingPathComponent("AppIcon.iconset", isDirectory: true)
    let output = work.appendingPathComponent("AppIcon.icns")
    try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: work) }

    let sizes = [16, 32, 128, 256, 512]
    for points in sizes {
        for scale in [1, 2] {
            let suffix = scale == 2 ? "@2x" : ""
            let filename = "icon_\(points)x\(points)\(suffix).png"
            let png = try renderPNGData(layers: layers, pixelSize: points * scale, pointSize: points)
            try png.write(to: iconset.appendingPathComponent(filename))
        }
    }

    let encoder = Process()
    encoder.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    encoder.arguments = ["-c", "icns", "-o", output.path, iconset.path]
    try encoder.run()
    encoder.waitUntilExit()

    guard encoder.terminationStatus == 0, let decoded = NSImage(contentsOf: output),
          decoded.representations.count == sizes.count * 2 else {
        throw NSError(domain: "GenerateAppIcon", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to encode or verify ICNS"])
    }
    let master = iconset.appendingPathComponent("icon_512x512@2x.png")
    return try (Data(contentsOf: master), Data(contentsOf: output))
}

// Resolve Resources directory relative to script location
let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let resourcesURL = rootURL.appendingPathComponent("Resources", isDirectory: true)
let layers = try readLayers(from: resourcesURL.appendingPathComponent("AppIcon.svg"))
let icnsURL = resourcesURL.appendingPathComponent("AppIcon.icns")
let masterPNGURL = resourcesURL.appendingPathComponent("AppIcon.png")

let icons = try buildICNS(layers: layers)
try icons.master.write(to: masterPNGURL, options: .atomic)
try icons.icns.write(to: icnsURL, options: .atomic)
print("Generated and verified:\n  - \(masterPNGURL.path)\n  - \(icnsURL.path)")
