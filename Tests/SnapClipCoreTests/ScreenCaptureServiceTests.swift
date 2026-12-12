import CoreGraphics
import Testing
@testable import SnapClipCore

@Suite("ScreenCaptureService")
struct ScreenCaptureServiceTests {
    private func makeImage(width: Int, height: Int) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try #require(context.makeImage())
    }

    @Test("HUD pixel dimensions match crops at fractional and clipped edges")
    func selectionPixelRectMatchesCrop() throws {
        let image = try makeImage(width: 300, height: 200)
        let view = CGSize(width: 200, height: 100)
        let cases = [
            (CGRect(x: 20.4, y: 10.5, width: 10.3, height: 12.9), CGRect(x: 30, y: 21, width: 17, height: 26)),
            (CGRect(x: -4.25, y: -2.25, width: 20.5, height: 20.375), CGRect(x: 0, y: 0, width: 25, height: 37)),
            (CGRect(x: 180.5, y: 92.25, width: 100, height: 40), CGRect(x: 270, y: 184, width: 30, height: 16))
        ]
        for (rect, expected) in cases {
            let pixels = ScreenCaptureService.pixelRect(displayImage: image, selectionRectInView: rect, viewSize: view)
            #expect(pixels == expected)
            let crop = try ScreenCaptureService().crop(displayImage: image, selectionRectInView: rect, viewSize: view)
            #expect(crop.width == Int(expected.width))
            #expect(crop.height == Int(expected.height))
        }
    }

    @Test("Empty intersections, invalid dimensions and non-finite selections cannot be exported")
    func invalidSelections() throws {
        let image = try makeImage(width: 200, height: 200)
        let view = CGSize(width: 100, height: 100)
        for rect in [
            CGRect(x: -10, y: 5, width: 10, height: 8),
            CGRect(x: 20, y: 101, width: 10, height: 8),
            CGRect(x: 10, y: 10, width: -5, height: 8),
            CGRect.infinite,
            CGRect(x: CGFloat.nan, y: 10, width: 5, height: 8)
        ] {
            #expect(ScreenCaptureService.pixelRect(displayImage: image, selectionRectInView: rect, viewSize: view) == nil)
            #expect(throws: ScreenCaptureError.invalidSelection) {
                try ScreenCaptureService().crop(displayImage: image, selectionRectInView: rect, viewSize: view)
            }
        }
        // For this scale, 102 * (105 / 102) rounds just below 105. There is still no overlap.
        let fractionalScaleImage = try makeImage(width: 105, height: 105)
        let outside = ScreenCaptureService.pixelRect(
            displayImage: fractionalScaleImage,
            selectionRectInView: CGRect(x: 102, y: 4, width: 12, height: 12),
            viewSize: CGSize(width: 102, height: 102)
        )
        #expect(outside == nil)
        let liveDrag = CGRect(x: 0, y: 0, width: 2, height: 4)
        #expect(ScreenCaptureService.pixelRect(displayImage: image, selectionRectInView: liveDrag, viewSize: .zero) == nil)
        #expect(ScreenCaptureService.pixelRect(displayImage: image, selectionRectInView: liveDrag, viewSize: view)?.width == 4)
        #expect(throws: ScreenCaptureError.invalidSelection) {
            try ScreenCaptureService().crop(displayImage: image, selectionRectInView: liveDrag, viewSize: view)
        }
    }

    @Test("Picks the frontmost window by Z-order at a given point")
    func picksFrontmostWindow() throws {
        let image = try makeImage(width: 100, height: 100)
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
