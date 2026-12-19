import CoreGraphics
import Testing
@testable import SnapClipCore

@Suite("PinWindowGeometry")
struct PinWindowGeometryTests {
    @Test("Computes initial image size while strictly preserving aspect ratio")
    func computesInitialImageSizePreservingAspectRatio() {
        let visible = CGSize(width: 1440, height: 900)

        // Wide thin strip (e.g. toolbar screenshot): must never distort height.
        let strip = PinWindowGeometry.initialImageSize(
            pixelSize: CGSize(width: 1200, height: 80),
            backingScale: 2.0,
            visibleScreenSize: visible
        )
        #expect(abs(strip.width - 600) < 0.01)
        #expect(abs(strip.height - 40) < 0.01)

        // Oversized 4K image: scaled down within 60% of visible screen, exact aspect ratio preserved.
        let oversized = PinWindowGeometry.initialImageSize(
            pixelSize: CGSize(width: 3840, height: 2160),
            backingScale: 2.0,
            visibleScreenSize: visible
        )
        #expect(oversized.width <= visible.width * 0.6 + 0.01)
        #expect(oversized.height <= visible.height * 0.6 + 0.01)
        #expect(abs((oversized.width / oversized.height) - (16.0 / 9.0)) < 0.001)

        // Tiny 32x16 icon at 2x (16x8pt): scaled up uniformly to usable longest side while preserving 2:1.
        let tiny = PinWindowGeometry.initialImageSize(
            pixelSize: CGSize(width: 32, height: 16),
            backingScale: 2.0,
            visibleScreenSize: visible
        )
        #expect(abs(tiny.width - 80) < 0.01)
        #expect(abs(tiny.height - 40) < 0.01)
    }

    @Test("Hit-tests all 8 resize zones and respects excluded toolbar rect")
    func hitTestsResizeHandlesAndExcludesToolbar() {
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 200)
        // Top-right toolbar in bottom-left coordinates: x in [200, 310], y in [164, 190]
        let toolbar = CGRect(x: 200, y: 164, width: 110, height: 26)

        // Corners
        #expect(PinWindowGeometry.hitTestResizeHandle(point: CGPoint(x: 4, y: 196), in: bounds, excludedRect: toolbar) == .topLeft)
        #expect(PinWindowGeometry.hitTestResizeHandle(point: CGPoint(x: 316, y: 196), in: bounds, excludedRect: toolbar) == .topRight)
        #expect(PinWindowGeometry.hitTestResizeHandle(point: CGPoint(x: 316, y: 4), in: bounds, excludedRect: toolbar) == .bottomRight)
        #expect(PinWindowGeometry.hitTestResizeHandle(point: CGPoint(x: 4, y: 4), in: bounds, excludedRect: toolbar) == .bottomLeft)

        // Edges
        #expect(PinWindowGeometry.hitTestResizeHandle(point: CGPoint(x: 160, y: 197), in: bounds, excludedRect: toolbar) == .top)
        #expect(PinWindowGeometry.hitTestResizeHandle(point: CGPoint(x: 160, y: 3), in: bounds, excludedRect: toolbar) == .bottom)
        #expect(PinWindowGeometry.hitTestResizeHandle(point: CGPoint(x: 3, y: 100), in: bounds, excludedRect: toolbar) == .left)
        #expect(PinWindowGeometry.hitTestResizeHandle(point: CGPoint(x: 317, y: 100), in: bounds, excludedRect: toolbar) == .right)

        // Toolbar button area near top-right must NOT trigger resize
        #expect(PinWindowGeometry.hitTestResizeHandle(point: CGPoint(x: 306, y: 186), in: bounds, excludedRect: toolbar) == nil)

        // Interior & outside
        #expect(PinWindowGeometry.hitTestResizeHandle(point: CGPoint(x: 160, y: 100), in: bounds, excludedRect: toolbar) == nil)
        #expect(PinWindowGeometry.hitTestResizeHandle(point: CGPoint(x: -5, y: 100), in: bounds, excludedRect: toolbar) == nil)
    }

    @Test("Aspect-locked corner drag keeps opposite corner anchored and tracks diagonal 1:1")
    func aspectLockedCornerResizeKeepsOppositeAnchor() {
        let baseSize = CGSize(width: 400, height: 200)
        let initial = CGRect(x: 100, y: 300, width: 400, height: 200)

        // Drag bottom-right diagonally outward by (+200, -100) in AppKit coords -> exact 1.5x (600x300)
        let expanded = PinWindowGeometry.resizedAspectLockedFrame(
            from: initial,
            baseSize: baseSize,
            handle: .bottomRight,
            startPointer: CGPoint(x: 500, y: 300),
            currentPointer: CGPoint(x: 700, y: 200)
        )
        #expect(abs(expanded.scale - 1.5) < 0.001)
        #expect(abs(expanded.frame.width - 600) < 0.01)
        #expect(abs(expanded.frame.height - 300) < 0.01)
        // Top-left anchor (minX = 100, maxY = 500) must stay fixed
        #expect(abs(expanded.frame.minX - initial.minX) < 0.01)
        #expect(abs(expanded.frame.maxY - initial.maxY) < 0.01)

        // Drag top-left diagonally inward by (+100, -50) -> exact 0.75x (300x150)
        let shrunk = PinWindowGeometry.resizedAspectLockedFrame(
            from: initial,
            baseSize: baseSize,
            handle: .topLeft,
            startPointer: CGPoint(x: 100, y: 500),
            currentPointer: CGPoint(x: 200, y: 450)
        )
        #expect(abs(shrunk.scale - 0.75) < 0.001)
        #expect(abs(shrunk.frame.width - 300) < 0.01)
        #expect(abs(shrunk.frame.height - 150) < 0.01)
        // Bottom-right anchor (maxX = 500, minY = 300) must stay fixed
        #expect(abs(shrunk.frame.maxX - initial.maxX) < 0.01)
        #expect(abs(shrunk.frame.minY - initial.minY) < 0.01)
    }

    @Test("Aspect-locked edge drag anchors opposite edge and centers perpendicular axis")
    func aspectLockedEdgeResizeAnchorsOppositeEdge() {
        let baseSize = CGSize(width: 400, height: 200)
        let initial = CGRect(x: 100, y: 300, width: 400, height: 200)

        // Drag right edge +100pt -> 500x250, minX anchored, midY preserved
        let rightDrag = PinWindowGeometry.resizedAspectLockedFrame(
            from: initial,
            baseSize: baseSize,
            handle: .right,
            startPointer: CGPoint(x: 500, y: 400),
            currentPointer: CGPoint(x: 600, y: 400)
        )
        #expect(abs(rightDrag.scale - 1.25) < 0.001)
        #expect(abs(rightDrag.frame.width - 500) < 0.01)
        #expect(abs(rightDrag.frame.height - 250) < 0.01)
        #expect(abs(rightDrag.frame.minX - initial.minX) < 0.01)
        #expect(abs(rightDrag.frame.midY - initial.midY) < 0.01)

        // Option-centered drag on right edge +50pt -> +100pt width (500x250), center fixed
        let centeredDrag = PinWindowGeometry.resizedAspectLockedFrame(
            from: initial,
            baseSize: baseSize,
            handle: .right,
            startPointer: CGPoint(x: 500, y: 400),
            currentPointer: CGPoint(x: 550, y: 400),
            centered: true
        )
        #expect(abs(centeredDrag.scale - 1.25) < 0.001)
        #expect(abs(centeredDrag.frame.midX - initial.midX) < 0.01)
        #expect(abs(centeredDrag.frame.midY - initial.midY) < 0.01)
    }

    @Test("Clamps aspect-locked resize within allowed scale range without distorting ratio")
    func clampsAspectLockedResize() {
        let baseSize = CGSize(width: 400, height: 200)
        let initial = CGRect(x: 100, y: 300, width: 400, height: 200)
        let range = PinWindowGeometry.allowedScaleRange(for: baseSize)
        #expect(range.contains(1.0))

        let tooSmall = PinWindowGeometry.resizedAspectLockedFrame(
            from: initial,
            baseSize: baseSize,
            handle: .bottomRight,
            startPointer: CGPoint(x: 500, y: 300),
            currentPointer: CGPoint(x: -500, y: 900)
        )
        #expect(abs(tooSmall.scale - range.lowerBound) < 0.001)
        #expect(abs((tooSmall.frame.width / tooSmall.frame.height) - 2.0) < 0.001)

        let tooLarge = PinWindowGeometry.resizedAspectLockedFrame(
            from: initial,
            baseSize: baseSize,
            handle: .bottomRight,
            startPointer: CGPoint(x: 500, y: 300),
            currentPointer: CGPoint(x: 9000, y: -9000)
        )
        #expect(abs(tooLarge.scale - range.upperBound) < 0.001)
        #expect(abs((tooLarge.frame.width / tooLarge.frame.height) - 2.0) < 0.001)
    }

    @Test("Resizes text pin freely with min/max clamping and anchor preservation")
    func resizesTextPinFreely() {
        let initial = CGRect(x: 200, y: 200, width: 340, height: 220)
        let resized = PinWindowGeometry.resizedFreeFrame(
            from: initial,
            handle: .topLeft,
            startPointer: CGPoint(x: 200, y: 420),
            currentPointer: CGPoint(x: 140, y: 500)
        )
        #expect(abs(resized.width - 400) < 0.01)
        #expect(abs(resized.height - 300) < 0.01)
        #expect(abs(resized.maxX - initial.maxX) < 0.01)
        #expect(abs(resized.minY - initial.minY) < 0.01)

        let clampedMin = PinWindowGeometry.resizedFreeFrame(
            from: initial,
            handle: .bottomRight,
            startPointer: CGPoint(x: 540, y: 200),
            currentPointer: CGPoint(x: 220, y: 400)
        )
        #expect(clampedMin.width == PinWindowGeometry.minimumTextSize.width)
        #expect(clampedMin.height == PinWindowGeometry.minimumTextSize.height)
    }

    @Test("Scales around cursor anchor point and computes smooth scroll zoom factors")
    func scalesAroundAnchorAndComputesScrollFactors() {
        let baseSize = CGSize(width: 400, height: 200)
        let frame = CGRect(x: 100, y: 100, width: 400, height: 200)
        // Anchor at 25% from left (x=200), 50% from bottom (y=200)
        let anchor = CGPoint(x: 200, y: 200)

        let zoomed = PinWindowGeometry.scaledFrame(
            from: frame,
            baseSize: baseSize,
            targetScale: 2.0,
            anchorPoint: anchor
        )
        #expect(abs(zoomed.frame.width - 800) < 0.01)
        #expect(abs(zoomed.frame.height - 400) < 0.01)
        // Same relative point (25% X, 50% Y) must remain at (200, 200)
        let newAnchorX = zoomed.frame.minX + zoomed.frame.width * 0.25
        let newAnchorY = zoomed.frame.minY + zoomed.frame.height * 0.5
        #expect(abs(newAnchorX - anchor.x) < 0.01)
        #expect(abs(newAnchorY - anchor.y) < 0.01)

        // Precise trackpad scroll vs discrete mouse wheel
        let preciseUp = PinWindowGeometry.scrollZoomFactor(deltaY: 10, hasPreciseDeltas: true)
        let preciseDown = PinWindowGeometry.scrollZoomFactor(deltaY: -10, hasPreciseDeltas: true)
        #expect(preciseUp > 1.0 && preciseUp < 1.15)
        #expect(abs(preciseUp * preciseDown - 1.0) < 0.001)

        let wheelUp = PinWindowGeometry.scrollZoomFactor(deltaY: 1, hasPreciseDeltas: false)
        let wheelDown = PinWindowGeometry.scrollZoomFactor(deltaY: -1, hasPreciseDeltas: false)
        #expect(wheelUp > 1.05 && wheelUp < 1.12)
        #expect(abs(wheelUp * wheelDown - 1.0) < 0.001)
    }
}
