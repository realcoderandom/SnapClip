import CoreGraphics
import Testing
@testable import SnapClipCore

@Suite("Local pixel edge detection")
struct CaptureEdgeSnapperTests {
    /// The drawing closure uses screenshot coordinates (top left, in pixels).
    private func image(
        _ width: Int, _ height: Int, draw: (CGContext) -> Void
    ) throws -> CGImage {
        let c = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ))
        c.setFillColor(gray: 0, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        c.translateBy(x: 0, y: CGFloat(height))
        c.scaleBy(x: 1, y: -1)
        c.setFillColor(gray: 1, alpha: 1)
        draw(c)
        return try #require(c.makeImage())
    }

    @Test("Clipped tiles at either end of a small display respect the nearest boundary")
    func narrowImage() throws {
        let frame = try image(110, 67) { c in
            c.fill(CGRect(x: 3, y: 0, width: 104, height: 67))
            c.setFillColor(gray: 0.1, alpha: 1)
            c.fill(CGRect(x: 53, y: 0, width: 6, height: 67))
        }
        let detector = CaptureEdgeSnapper(image: frame)
        let size = CGSize(width: 110, height: 67)
        for (x, hit) in [(1, 3), (55, 53), (57, 59), (109, 107), (110, 110)] {
            let rect = CGRect(x: 0, y: 0, width: x, height: 67)
            let handle: CaptureResizeHandle = x == 1 ? .left : .right
            let raw = x == 1 ? CGRect(x: 1, y: 0, width: 84, height: 67) : rect
            var guides = CaptureSnapGuides()
            let snapped = detector.snap(raw, handle: handle, pointer: CGPoint(x: x, y: 20),
                                        original: nil, in: size, guides: &guides)
            #expect(handle.anchorPoint(in: snapped).x == CGFloat(hit))
            #expect(guides.y == nil)
        }
    }

    @Test("Rejects smooth gradients, short strokes and inconsistent texture")
    func spuriousEdges() throws {
        let frame = try image(600, 240) { c in
            c.fill(CGRect(x: 80, y: 107, width: 28, height: 13))
            for x in 0..<100 {
                c.setFillColor(gray: CGFloat(x) / 100, alpha: 1)
                c.fill(CGRect(x: 220 + x, y: 0, width: 1, height: 240))
            }
            for y in 0..<240 {
                c.setFillColor(gray: 1, alpha: 1)
                c.fill(CGRect(x: y % 3 == 0 ? 420 : 480, y: y, width: 60, height: 1))
            }
        }
        let detector = CaptureEdgeSnapper(image: frame)
        for x in [82, 271, 478, 82] {
            let raw = CGRect(x: 0, y: 0, width: x, height: 240)
            var guides = CaptureSnapGuides()
            let result = detector.snap(raw, handle: .right, pointer: CGPoint(x: x, y: 120),
                                       original: nil, in: CGSize(width: 600, height: 240),
                                       guides: &guides)
            #expect(result == raw)
            #expect(guides.x == nil)
        }
    }

    @Test("A corner can hold both edges on the outside of a Retina card")
    func corner() throws {
        let detector = CaptureEdgeSnapper(image: try image(800, 600) {
            $0.fill(CGRect(x: 100, y: 90, width: 500, height: 310))
        })
        let size = CGSize(width: 400, height: 300)
        var guides = CaptureSnapGuides()
        for d in [3, 6] {
            let raw = CGRect(x: 50, y: 45, width: 250 + d, height: 155 + d)
            let result = detector.snap(raw, handle: .bottomRight, pointer: CGPoint(x: raw.maxX, y: raw.maxY),
                                       original: nil, in: size, guides: &guides)
            #expect(result == CGRect(x: 50, y: 45, width: 250, height: 155))
        }
    }

    @Test("The guide and the exported crop share the exact pixel across non-integer scales")
    func scaled() throws {
        let frame = try image(377, 280) {
            $0.fill(CGRect(x: 0, y: 0, width: 108, height: 171))
        }
        let bounds = CGSize(width: 251, height: 140)
        var guides = CaptureSnapGuides()
        let rect = CaptureEdgeSnapper(image: frame).snap(
            CGRect(x: 0, y: 0, width: 70, height: 84), handle: .bottomRight, pointer: CGPoint(x: 70, y: 84),
            original: nil, in: bounds, guides: &guides
        )
        #expect(guides.x == rect.maxX && guides.y == rect.maxY)
        let pixels = ScreenCaptureService.pixelRect(displayImage: frame, selectionRectInView: rect, viewSize: bounds)
        #expect(pixels == CGRect(x: 0, y: 0, width: 108, height: 171))
    }
}
