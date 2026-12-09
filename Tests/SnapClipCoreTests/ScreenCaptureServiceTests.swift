import CoreGraphics
import Testing
@testable import SnapClipCore

@Suite("ScreenCaptureService")
struct ScreenCaptureServiceTests {
    @Test("Picks the frontmost window by Z-order at a given point")
    func picksFrontmostWindow() throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: 100,
            height: 100,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let image = context.makeImage() else {
            Issue.record("Failed to create test CGImage")
            return
        }

        let frontWindow = CapturedWindowInfo(
            id: 101,
            frameInDisplay: CGRect(x: 100, y: 100, width: 400, height: 300),
            ownerName: "Xcode",
            title: "SnapClip"
        )
        let backWindow = CapturedWindowInfo(
            id: 102,
            frameInDisplay: CGRect(x: 0, y: 0, width: 1200, height: 800),
            ownerName: "Safari",
            title: "Docs"
        )

        let snapshot = DisplayCaptureSnapshot(
            image: image,
            displayFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            windows: [frontWindow, backWindow]
        )

        #expect(snapshot.topWindow(at: CGPoint(x: 200, y: 200))?.id == 101)
        #expect(snapshot.topWindow(at: CGPoint(x: 50, y: 50))?.id == 102)
        #expect(snapshot.topWindow(at: CGPoint(x: 1350, y: 850)) == nil)
    }

    @Test("Hit tests corners, edges, move interior, and outside accurately")
    func hitTestsSelectionTargets() {
        let rect = CGRect(x: 200, y: 150, width: 300, height: 200)

        #expect(CaptureSelectionGeometry.hitTest(point: CGPoint(x: 200, y: 150), in: rect) == .resize(.topLeft))
        #expect(CaptureSelectionGeometry.hitTest(point: CGPoint(x: 500, y: 350), in: rect) == .resize(.bottomRight))
        #expect(CaptureSelectionGeometry.hitTest(point: CGPoint(x: 350, y: 150), in: rect) == .resize(.top))
        #expect(CaptureSelectionGeometry.hitTest(point: CGPoint(x: 200, y: 250), in: rect) == .resize(.left))
        #expect(CaptureSelectionGeometry.hitTest(point: CGPoint(x: 500, y: 250), in: rect) == .resize(.right))
        #expect(CaptureSelectionGeometry.hitTest(point: CGPoint(x: 350, y: 350), in: rect) == .resize(.bottom))
        #expect(CaptureSelectionGeometry.hitTest(point: CGPoint(x: 350, y: 250), in: rect) == .move)
        #expect(CaptureSelectionGeometry.hitTest(point: CGPoint(x: 50, y: 50), in: rect) == .outside)
    }

    @Test("Moves finalized selection while preserving size and clamping within display")
    func movesSelectionWithinBounds() {
        let bounds = CGSize(width: 1440, height: 900)
        let initial = CGRect(x: 200, y: 150, width: 300, height: 200)

        let moved = CaptureSelectionGeometry.movedRect(
            from: initial,
            translation: CGSize(width: 80, height: -50),
            within: bounds
        )
        #expect(moved == CGRect(x: 280, y: 100, width: 300, height: 200))

        let clampedBottomRight = CaptureSelectionGeometry.movedRect(
            from: initial,
            translation: CGSize(width: 2000, height: 2000),
            within: bounds
        )
        #expect(clampedBottomRight == CGRect(x: 1140, y: 700, width: 300, height: 200))

        let clampedTopLeft = CaptureSelectionGeometry.movedRect(
            from: initial,
            translation: CGSize(width: -500, height: -500),
            within: bounds
        )
        #expect(clampedTopLeft == CGRect(x: 0, y: 0, width: 300, height: 200))
    }

    @Test("Resizes selection from corners and edges with minimum side clamping")
    func resizesSelectionFromHandles() {
        let bounds = CGSize(width: 1440, height: 900)
        let initial = CGRect(x: 200, y: 150, width: 300, height: 200)

        let expanded = CaptureSelectionGeometry.resizedRect(
            from: initial,
            handle: .bottomRight,
            to: CGPoint(x: 620, y: 410),
            within: bounds
        )
        #expect(expanded == CGRect(x: 200, y: 150, width: 420, height: 260))

        let shrunkMin = CaptureSelectionGeometry.resizedRect(
            from: initial,
            handle: .topLeft,
            to: CGPoint(x: 700, y: 700),
            within: bounds,
            minSide: 10
        )
        #expect(shrunkMin == CGRect(x: 490, y: 340, width: 10, height: 10))
    }

    @Test("Anchors floating toolbar to bottom-right of selection with screen-edge fallbacks")
    func positionsToolbarAtBottomRight() {
        let screen = CGSize(width: 1440, height: 900)
        let toolbar = CGSize(width: 400, height: 38)

        // Normal case: flush with selection's right edge, 8pt below bottom edge.
        let middle = CGRect(x: 300, y: 200, width: 500, height: 300)
        let normalOrigin = CaptureSelectionGeometry.bottomRightToolbarOrigin(
            for: middle,
            toolbarSize: toolbar,
            in: screen
        )
        #expect(normalOrigin == CGPoint(x: 400, y: 508))
        #expect(normalOrigin.x + toolbar.width == middle.maxX)

        // Near bottom edge: flips above selection, still right-aligned.
        let nearBottom = CGRect(x: 500, y: 620, width: 500, height: 270)
        let aboveOrigin = CaptureSelectionGeometry.bottomRightToolbarOrigin(
            for: nearBottom,
            toolbarSize: toolbar,
            in: screen
        )
        #expect(aboveOrigin == CGPoint(x: 600, y: 574))

        // Near left edge with narrow selection: clamped to left screen margin.
        let narrowLeft = CGRect(x: 20, y: 200, width: 120, height: 100)
        let clampedLeftOrigin = CaptureSelectionGeometry.bottomRightToolbarOrigin(
            for: narrowLeft,
            toolbarSize: toolbar,
            in: screen
        )
        #expect(clampedLeftOrigin == CGPoint(x: 8, y: 308))

        // Full-screen selection: tucked inside bottom-right corner.
        let fullScreen = CGRect(origin: .zero, size: screen)
        let insideOrigin = CaptureSelectionGeometry.bottomRightToolbarOrigin(
            for: fullScreen,
            toolbarSize: toolbar,
            in: screen
        )
        #expect(insideOrigin == CGPoint(x: 1032, y: 854))
    }
}
