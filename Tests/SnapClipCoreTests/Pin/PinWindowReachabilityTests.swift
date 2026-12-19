import CoreGraphics
import Testing
@testable import SnapClipCore

@Suite("Pin window reachability")
struct PinWindowReachabilityTests {
    @Test("Tiny and thin pins keep a movable center and all eight resize zones",
          arguments: [CGSize(width: 6, height: 6), CGSize(width: 300, height: 8), CGSize(width: 8, height: 300)])
    func tinyPins(size: CGSize) {
        let rect = CGRect(origin: .zero, size: size)
        func handle(_ x: CGFloat, _ y: CGFloat) -> PinResizeHandle? {
            PinWindowGeometry.hitTestResizeHandle(point: CGPoint(x: x, y: y), in: rect)
        }
        #expect(!PinWindowGeometry.fitsInlineControls(size))
        #expect(handle(rect.midX, rect.midY) == nil)
        #expect(handle(0, 0) == .bottomLeft)
        #expect(handle(rect.midX, 0) == .bottom)
        #expect(handle(rect.maxX - 1, 0) == .bottomRight)
        #expect(handle(rect.maxX - 1, rect.midY) == .right)
        #expect(handle(rect.maxX - 1, rect.maxY - 1) == .topRight)
        #expect(handle(rect.midX, rect.maxY - 1) == .top)
        #expect(handle(0, rect.maxY - 1) == .topLeft)
        #expect(handle(0, rect.midY) == .left)
    }

    @Test("Removing a display restores a grab area on the nearest remaining display")
    func removedScreen() {
        let primary = CGRect(x: 0, y: 20, width: 1440, height: 840)
        let left = CGRect(x: -1920, y: -250, width: 1920, height: 1080)
        let frame = CGRect(x: -3500, y: -700, width: 640, height: 360)
        let restored = PinWindowGeometry.reachableFrame(frame, visibleScreens: [primary, left])
        #expect(restored.size == frame.size)
        #expect(restored.intersection(left).width >= 96)
        #expect(restored.intersection(left).height >= 72)
        #expect(PinWindowGeometry.reachableFrame(restored, visibleScreens: [primary, left]) == restored)
        #expect(PinWindowGeometry.reachableFrame(frame, visibleScreens: []) == frame)

        let small = CGRect(x: 2400, y: 1800, width: 6, height: 6)
        let tiny = PinWindowGeometry.reachableFrame(small, visibleScreens: [primary])
        #expect(primary.contains(tiny))
        #expect(tiny.size == small.size)
    }

    @Test("Already reachable pins stay where the user put them, including on a display seam")
    func spanningScreens() {
        let screens = [
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: 1440, y: 0, width: 1440, height: 900)
        ]
        for frame in [
            CGRect(x: 1437, y: 100, width: 6, height: 6),
            CGRect(x: 1390, y: 200, width: 100, height: 90),
            CGRect(x: -400, y: 30, width: 500, height: 200),
            CGRect(x: 1980, y: 200, width: 400, height: 300)
        ] {
            #expect(PinWindowGeometry.reachableFrame(frame, visibleScreens: screens) == frame)
        }
    }
}
