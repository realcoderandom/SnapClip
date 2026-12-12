import CoreGraphics
import Testing
@testable import SnapClipCore

@Suite("Screenshot pixel snapping during gestures")
@MainActor
struct CaptureEdgeInteractionTests {
    private let bounds = CGSize(width: 240, height: 180)
    private let window = CapturedWindowInfo(
        id: 1, frameInDisplay: CGRect(x: 20, y: 20, width: 160, height: 120), ownerName: "Preview"
    )

    // Two continuous edges at x = 120 pt and y = 80 pt on a Retina display.
    private func backdrop() throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: 480, height: 360, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 480, height: 360))
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 240, y: 0, width: 240, height: 360))
        context.fill(CGRect(x: 0, y: 0, width: 240, height: 200))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 240, y: 0, width: 240, height: 200))
        return try #require(context.makeImage())
    }

    @Test("A new crop keeps its anchor and exports the previewed pixel boundaries",
          arguments: [CGPoint(x: 20, y: 20), CGPoint(x: 220, y: 140)])
    func newCrop(start: CGPoint) throws {
        let image = try backdrop()
        let state = CaptureSelectionState(snapImage: image)
        let end = CGPoint(x: 117, y: 82)
        let expected = CGRect(x: start.x, y: start.y, width: 120 - start.x, height: 80 - start.y).standardized
        state.dragChanged(startLocation: start, location: end, in: bounds)
        #expect(state.activeRect == expected)
        #expect(state.snapGuides.x == 120 && state.snapGuides.y == 80)
        state.endDrag(location: end, in: bounds)
        #expect(state.snapGuides.x == nil && state.snapGuides.y == nil)
        let selection = try #require(state.requestAction(.copy))
        #expect(selection == expected)
        let pixels = ScreenCaptureService.pixelRect(displayImage: image, selectionRectInView: selection, viewSize: bounds)
        #expect(pixels == expected.applying(CGAffineTransform(scaleX: 2, y: 2)))
    }

    @Test("Option recalculates a stationary resize using the original grab offset and only the moving edge")
    func bypass() throws {
        let state = CaptureSelectionState(snapImage: try backdrop())
        state.selectWindow(window)
        let start = CGPoint(x: 173, y: 80) // Seven points inside the right edge.
        let point = CGPoint(x: 112, y: 81)
        state.dragChanged(startLocation: start, location: point, in: bounds)
        #expect(state.activeRect == CGRect(x: 20, y: 20, width: 100, height: 120))
        #expect(state.snapGuides.x == 120 && state.snapGuides.y == nil)
        state.setSnappingBypassed(true)
        #expect(state.activeRect?.maxX == 119)
        #expect(state.snapGuides.x == nil)
        state.setSnappingBypassed(false)
        #expect(state.activeRect?.maxX == 120)
        #expect(state.requestAction(.save) == nil)
        #expect(state.endDrag(location: CGPoint(x: 126, y: 81), in: bounds) == .save)
        #expect(state.requestAction(.save)?.maxX == 133)
    }

    @Test("An acquired edge tolerates jitter and releases before the next gesture")
    func edgeRelease() throws {
        let state = CaptureSelectionState(snapImage: try backdrop())
        let start = CGPoint(x: 25, y: 25)
        for (x, expected) in [(126, 126), (123, 120), (126, 120), (128, 128), (123, 120)] {
            state.dragChanged(startLocation: start, location: CGPoint(x: x, y: 115), in: bounds)
            #expect(state.activeRect?.maxX == CGFloat(expected))
        }
        #expect(state.handleEscape())
        #expect(state.snapGuides.x == nil)
        state.endDrag(location: CGPoint(x: 123, y: 115), in: bounds)
        #expect(state.finalizedRect == nil)
        state.dragChanged(startLocation: start, location: CGPoint(x: 126, y: 115), in: bounds)
        #expect(state.activeRect?.maxX == 126)
    }

    @Test("Snapping cannot turn click jitter into a drag or shrink a valid crop below six points")
    func minimumDistance() throws {
        let state = CaptureSelectionState(snapImage: try backdrop())
        let start = CGPoint(x: 116, y: 75)
        let click = CGPoint(x: 119, y: 79)
        state.dragChanged(startLocation: start, location: click, in: bounds)
        #expect(state.dragMode == .pending)
        state.endDrag(location: click, in: bounds, window: window)
        #expect(state.finalizedRect == window.frameInDisplay)
        state.beginReselection()
        let end = CGPoint(x: 123, y: 83)
        state.dragChanged(startLocation: start, location: end, in: bounds)
        state.endDrag(location: end, in: bounds)
        let crop = try #require(state.finalizedRect)
        #expect(crop.origin == start)
        #expect(crop.width >= 6 && crop.height >= 6)
    }

    @Test("Translation and redaction remain free of snapping")
    func unrelatedGestures() throws {
        let state = CaptureSelectionState(snapImage: try backdrop())
        state.selectWindow(window)
        let center = CGPoint(x: 100, y: 80)
        let moved = CGPoint(x: 118, y: 79)
        state.dragChanged(startLocation: center, location: moved, in: bounds)
        #expect(state.dragMode == .moving)
        #expect(state.snapGuides.x == nil && state.snapGuides.y == nil)
        state.endDrag(location: moved, in: bounds)
        #expect(state.finalizedRect == CGRect(x: 38, y: 19, width: 160, height: 120))
        state.toggleTool(.redact)
        let end = CGPoint(x: 122, y: 77)
        state.dragChanged(startLocation: center, location: end, in: bounds)
        #expect(state.snapGuides.x == nil && state.snapGuides.y == nil)
        state.endDrag(location: end, in: bounds)
        #expect(state.annotations.first?.strokePoints == [center, end])
    }
}
