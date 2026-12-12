import CoreGraphics
import Testing
@testable import SnapClipCore

@Suite("Selection drag geometry")
struct CaptureSelectionGeometryTests {
    private let screen = CGSize(width: 1440, height: 900)

    @Test("Small selections retain a move area and eight distinct resize anchors", arguments: [
        CGSize(width: 6, height: 6), CGSize(width: 8, height: 8),
        CGSize(width: 300, height: 8), CGSize(width: 8, height: 300)
    ])
    func smallSelections(size: CGSize) {
        let rect = CGRect(origin: CGPoint(x: 100, y: 50), size: size)
        for offset: CGFloat in [-1, 0, 1] {
            let point = CGPoint(x: rect.midX + offset, y: rect.midY + offset)
            #expect(CaptureSelectionGeometry.hitTest(point: point, in: rect) == .move)
        }
        for handle in CaptureResizeHandle.allCases {
            let anchor = handle.anchorPoint(in: rect)
            #expect(CaptureSelectionGeometry.hitTest(point: anchor, in: rect) == .resize(handle))
        }
        #expect(CaptureSelectionGeometry.hitTest(point: CGPoint(x: 96, y: 46), in: rect) == .resize(.topLeft))
        #expect(CaptureSelectionGeometry.hitTest(point: CGPoint(x: 95, y: 45), in: rect) == .outside)
    }

    @Test("Pressing inside an edge hot zone preserves the offset throughout the drag")
    func edgeGrabOffset() {
        let rect = CGRect(x: 200, y: 150, width: 300, height: 200)
        let start = CGPoint(x: 207, y: 250)
        #expect(CaptureSelectionGeometry.hitTest(point: start, in: rect) == .resize(.left))
        func dragged(to point: CGPoint) -> CGRect {
            CaptureSelectionGeometry.resizedRect(
                from: rect, handle: .left, startPointer: start, currentPointer: point, within: screen
            )
        }

        #expect(dragged(to: start) == rect)
        #expect(dragged(to: CGPoint(x: 217, y: 310)) == CGRect(x: 210, y: 150, width: 290, height: 200))
        #expect(dragged(to: CGPoint(x: 0, y: 310)) == CGRect(x: 0, y: 150, width: 500, height: 200))
    }

    @Test("Corner drags preserve both grab offsets, the opposite anchor and the minimum size")
    func cornerGrabOffset() {
        let rect = CGRect(x: 200, y: 150, width: 300, height: 200)
        func dragged(to point: CGPoint) -> CGRect {
            CaptureSelectionGeometry.resizedRect(
                from: rect, handle: .bottomRight, startPointer: CGPoint(x: 505, y: 343),
                currentPointer: point, within: screen
            )
        }

        #expect(dragged(to: CGPoint(x: 520, y: 334)) == CGRect(x: 200, y: 150, width: 315, height: 191))
        #expect(dragged(to: .zero) == CGRect(x: 200, y: 150, width: 6, height: 6))
        #expect(dragged(to: CGPoint(x: 1550, y: 940)) == CGRect(x: 200, y: 150, width: 1240, height: 750))
    }

    @Test("Full-screen resize handles accept the maximum coordinate and clamp outward motion",
          arguments: CaptureResizeHandle.allCases)
    func fullScreenBounds(handle: CaptureResizeHandle) {
        let rect = CGRect(origin: .zero, size: screen)
        let anchor = handle.anchorPoint(in: rect)
        #expect(CaptureSelectionGeometry.hitTest(point: anchor, in: rect) == .resize(handle))
        let outward = CGPoint(x: anchor.x + (anchor.x - rect.midX), y: anchor.y + (anchor.y - rect.midY))
        let resized = CaptureSelectionGeometry.resizedRect(
            from: rect, handle: handle, startPointer: anchor, currentPointer: outward, within: screen
        )
        #expect(resized == rect)
    }
}
