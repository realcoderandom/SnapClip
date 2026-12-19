import CoreGraphics
import Testing
@testable import SnapClipCore

@Suite("Hover region detection")
struct CaptureHoverRegionDetectorTests {
    private let display = CGRect(x: 0, y: 0, width: 600, height: 410)
    private let window = CGRect(x: 30, y: 40, width: 520, height: 340)
    private let card = CGRect(x: 70, y: 62, width: 365, height: 248)

    /// Render a frozen Display P3 frame in top-left points.
    private func detector(scale: Int = 1, draw: (CGContext) -> Void) throws -> CaptureHoverRegionDetector {
        let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try #require(CGContext(
            data: nil, width: Int(display.width) * scale, height: Int(display.height) * scale,
            bitsPerComponent: 8, bytesPerRow: 0, space: p3,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ))
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        context.setFillColor(gray: 0.85, alpha: 1)
        context.fill(display)
        context.setFillColor(gray: 1, alpha: 1)
        draw(context)
        return CaptureHoverRegionDetector(image: try #require(context.makeImage()), viewSize: display.size)
    }

    @Test("Finds a nested photo and keeps text strokes inside their rounded card", arguments: [1, 2])
    func nestedRegions(scale: Int) throws {
        let photo = CGRect(x: 98, y: 78, width: 221, height: 131)
        let hover = try detector(scale: scale) { c in
            c.addPath(CGPath(roundedRect: card, cornerWidth: 12, cornerHeight: 12, transform: nil))
            c.fillPath()
            c.setFillColor(red: 0.1, green: 0.6, blue: 0.3, alpha: 1)
            c.fill(photo)
            c.setFillColor(gray: 0.1, alpha: 1)
            for y in [238, 256, 274] { c.fill(CGRect(x: 98, y: y, width: 260, height: 5)) }
        }
        #expect(hover.region(at: CGPoint(x: 200, y: 120), window: window) == photo)
        #expect(hover.region(at: CGPoint(x: 200, y: 240), window: window) == card)
        #expect(hover.region(at: CGPoint(x: 444, y: 130), window: window) == nil)
    }

    @Test("A full-height sidebar uses the visible part of its window and excludes other windows")
    func clippedSidebar() throws {
        let sidebar = CGRect(x: 30, y: 0, width: 142, height: 380)
        let hover = try detector { $0.fill(sidebar) }
        let clipped = CGRect(x: 30, y: -50, width: 520, height: 430)
        let point = CGPoint(x: 88, y: 1)
        #expect(hover.region(at: point, window: clipped) == sidebar)
        let overlap = CGRect(x: 161, y: 120, width: 160, height: 100)
        #expect(hover.region(at: point, window: clipped, occludedBy: [overlap]) == nil)
        #expect(hover.region(at: point, window: clipped, occludedBy: [overlap.offsetBy(dx: 11, dy: 0)]) == sidebar)
    }

    @Test("A non-integral horizontal scale maps back to exact export pixels")
    func independentScales() throws {
        let image = try detector { $0.fill(card) }.image
        let size = CGSize(width: 399, height: 205)
        let hover = CaptureHoverRegionDetector(image: image, viewSize: size)
        let selected = try #require(hover.region(at: CGPoint(x: 100, y: 95), window: CGRect(origin: .zero, size: size)))
        #expect(ScreenCaptureService.pixelRect(displayImage: image, selectionRectInView: selected, viewSize: size) == card)
    }

    @Test("No invented rectangles from incomplete outlines, tiny icons or low contrast")
    func weakBoundaries() throws {
        let hover = try detector { c in
            c.fill(CGRect(x: 90, y: 70, width: 300, height: 1))
            c.fill(CGRect(x: 90, y: 70, width: 1, height: 130))
            c.fill(CGRect(x: 390, y: 70, width: 1, height: 130))
            c.fill(CGRect(x: 110, y: 258, width: 24, height: 24))
            c.setFillColor(gray: 0.83, alpha: 1)
            c.fill(CGRect(x: 190, y: 240, width: 220, height: 90))
        }
        #expect(hover.region(at: CGPoint(x: 300, y: 140), window: window) == nil)
        #expect(hover.region(at: CGPoint(x: 120, y: 270), window: window) == nil)
        #expect(hover.region(at: CGPoint(x: 270, y: 270), window: window) == nil)
    }

    @Test("Dense grids and gaps between neighboring cards cannot combine into new regions")
    func gridsAndGaps() throws {
        let grid = try detector { c in
            for x in stride(from: 0, to: 600, by: 16) { c.fill(CGRect(x: x, y: 0, width: 1, height: 410)) }
            for y in stride(from: 0, to: 410, by: 16) { c.fill(CGRect(x: 0, y: y, width: 600, height: 1)) }
        }
        #expect(grid.region(at: CGPoint(x: 259, y: 185), window: window) == nil)
        let cards = try detector { c in
            c.fill(CGRect(x: 70, y: 90, width: 190, height: 230))
            c.fill(CGRect(x: 285, y: 90, width: 190, height: 230))
        }
        #expect(cards.region(at: CGPoint(x: 275, y: 210), window: window) == nil)
    }

    @Test("Invalid locations and cancelled requests produce no target")
    func invalidOrCancelled() async throws {
        let hover = try detector { $0.fill(card) }
        let parent = window
        #expect(hover.region(at: CGPoint(x: CGFloat.nan, y: 100), window: parent) == nil)
        #expect(hover.region(at: CGPoint(x: 100, y: 100), window: .zero) == nil)
        #expect(hover.region(at: CGPoint(x: 0, y: 0), window: parent) == nil)
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return hover.region(at: CGPoint(x: 100, y: 100), window: parent)
        }.value
        #expect(cancelled == nil)
    }
}
