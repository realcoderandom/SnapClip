import CoreGraphics
import Testing
@testable import SnapClipCore

@Suite("Screenshot hover selection")
@MainActor
struct CaptureHoverSelectionTests {
    private let bounds = CGRect(x: 0, y: 0, width: 720, height: 360)
    private let window = CapturedWindowInfo(
        id: 1, frameInDisplay: CGRect(x: 0, y: 0, width: 640, height: 360), ownerName: "Preview"
    )
    private let first = CGRect(x: 40, y: 60, width: 240, height: 216)
    private let second = CGRect(x: 300, y: 60, width: 240, height: 216)
    private let photo = CGRect(x: 60, y: 80, width: 192, height: 120)
    private let caption = CGPoint(x: 160, y: 240)
    private let center = CGPoint(x: 156, y: 140)
    private let gap = CGPoint(x: 282, y: 240)

    private func makeState(front: [CapturedWindowInfo] = []) throws -> CaptureSelectionState {
        let ctx = try #require(CGContext(
            data: nil, width: Int(bounds.width), height: Int(bounds.height), bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        ))
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(gray: 0.75, alpha: 1)
        ctx.fill(bounds)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill([first, second])
        ctx.setFillColor(gray: 0.3, alpha: 1)
        ctx.fill(photo)
        let snapshot = DisplayCaptureSnapshot(
            image: try #require(ctx.makeImage()), displayFrame: bounds, windows: front + [window]
        )
        return CaptureSelectionState(snapshot: snapshot, viewSize: bounds.size)
    }

    private func waitFor(_ state: CaptureSelectionState, _ rect: CGRect) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while state.activeRect != rect, .now < deadline {
            try await Task.sleep(for: .milliseconds(3))
        }
        try #require(state.activeRect == rect)
    }

    @Test("The initial window is refined even when the cursor stops. A cached parent can reveal a smaller image.")
    func nestedTargets() async throws {
        let state = try makeState()
        defer { state.stopHover() }
        state.updateHover(at: caption)
        #expect(state.activeRect == window.frameInDisplay)
        try await waitFor(state, first)
        state.updateHover(at: center)
        try await waitFor(state, photo)
        #expect(state.isPreviewingRegion)
        state.setSnappingBypassed(true)
        #expect(state.activeRect == window.frameInDisplay)
        #expect(!state.isPreviewingRegion)
        state.setSnappingBypassed(false)
        #expect(state.activeRect == photo)
        state.lockHover(at: center)
        #expect(state.finalizedRect == photo)
        #expect(state.finalizedLabel == window.ownerName)
        #expect(state.requestAction(.copy) == photo)
        state.updateHover(at: caption)
        #expect(state.activeRect == photo)
        #expect(state.handleEscape())
        state.updateHover(at: center)
        #expect(state.activeRect == photo)
        #expect(state.undoLastAnnotation())
        #expect(state.finalizedRect == photo)
        #expect(state.handleEscape())
        state.updateHover(at: center)
        #expect(state.activeRect == photo)
        #expect(state.isPreviewingRegion)
    }

    @Test("Click freezes the preview on press, even if release crosses the edge or Option changes")
    func clickFreezesTarget() async throws {
        let state = try makeState()
        state.updateHover(at: caption)
        try await waitFor(state, first)
        let start = CGPoint(x: first.maxX - 1, y: caption.y)
        state.dragChanged(startLocation: start, location: start, in: bounds.size)
        state.setSnappingBypassed(true)
        state.updateHover(at: .zero)
        state.endDrag(location: gap, in: bounds.size)
        #expect(state.finalizedRect == first)
        state.beginReselection()
        state.updateHover(at: caption)
        #expect(state.activeRect == window.frameInDisplay)
        state.dragChanged(startLocation: caption, location: caption, in: bounds.size)
        state.setSnappingBypassed(false)
        state.endDrag(location: caption, in: bounds.size)
        #expect(state.finalizedRect == window.frameInDisplay)
    }

    @Test("A held frame in a gutter is never accepted by a click or Return", arguments: [true, false])
    func gapConfirmation(click: Bool) async throws {
        let state = try makeState()
        state.updateHover(at: caption)
        try await waitFor(state, first)
        state.updateHover(at: gap)
        #expect(state.activeRect == first)
        if click {
            state.dragChanged(startLocation: gap, location: gap, in: bounds.size)
            state.endDrag(location: gap, in: bounds.size)
        } else {
            state.lockHover(at: gap)
        }
        #expect(state.finalizedRect == window.frameInDisplay)
    }

    @Test("After the threshold a manual crop uses the raw anchor and cancels automatic selection")
    func dragTakesOver() async throws {
        let state = try makeState()
        state.updateHover(at: center)
        try await waitFor(state, photo)
        let start = CGPoint(x: 100, y: 105)
        let end = CGPoint(x: 196, y: 151)
        state.dragChanged(startLocation: start, location: CGPoint(x: 104, y: 109), in: bounds.size)
        #expect(state.dragMode == .pending)
        state.dragChanged(startLocation: start, location: CGPoint(x: 105, y: 109), in: bounds.size)
        #expect(state.isDraggingSelection)
        state.updateHover(at: caption)
        state.endDrag(location: end, in: bounds.size)
        #expect(state.finalizedRect == CGRect(x: 100, y: 105, width: 96, height: 46))
        #expect(state.finalizedLabel == nil)
    }

    @Test("Only the latest pointer wins. Front windows reject partially covered cards and no window clears hover.")
    func latestPosition() async throws {
        let front = CapturedWindowInfo(
            id: 2, frameInDisplay: CGRect(x: 250, y: 100, width: 44, height: 210), ownerName: "Other"
        )
        let state = try makeState(front: [front])
        let target = CGPoint(x: second.midX, y: second.midY)
        state.updateHover(at: center)
        state.updateHover(at: CGPoint(x: 264, y: 124))
        #expect(state.hoveredWindow == front)
        for x in 0..<100 { state.updateHover(at: CGPoint(x: 50 + x, y: 125)) }
        state.updateHover(at: target)
        try await waitFor(state, second)
        state.updateHover(at: caption)
        try await Task.sleep(for: .milliseconds(120))
        #expect(state.activeRect == window.frameInDisplay)
        state.updateHover(at: target)
        #expect(state.activeRect == second)
        state.updateHover(at: CGPoint(x: 700, y: 90))
        #expect(state.activeRect == nil)
        state.lockHover(at: CGPoint(x: 700, y: 90))
        #expect(state.finalizedRect == nil)
    }

    @Test("Scheduled probes cannot overwrite a press, a bypassed preview, or a closed overlay")
    func cancellation() async throws {
        let state = try makeState()
        state.updateHover(at: center)
        state.dragChanged(startLocation: center, location: center, in: bounds.size)
        try await Task.sleep(for: .milliseconds(100))
        #expect(state.activeRect == window.frameInDisplay)
        state.cancelDrag(waitForRelease: false)
        state.updateHover(at: center)
        state.setSnappingBypassed(true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(state.activeRect == window.frameInDisplay)
        state.setSnappingBypassed(false)
        state.stopHover()
        try await Task.sleep(for: .milliseconds(100))
        #expect(state.activeRect == nil)
    }

    @Test("A gutter hold expires once, without delaying a sibling or following the pointer across windows")
    func holdDeadline() {
        var cache = CaptureHoverCache()
        let now = ContinuousClock.now
        let card = CaptureHoverTarget(window: window, rect: first)
        let parent = CaptureHoverTarget(window: window, rect: window.frameInDisplay)
        let sibling = CaptureHoverTarget(window: window, rect: second)
        cache.show(card, at: caption, now: now)
        cache.show(parent, at: gap, now: now)
        cache.show(parent, at: gap, now: now + .milliseconds(60))
        #expect(cache.preview == card)
        cache.show(parent, at: gap, now: now + .milliseconds(67))
        #expect(cache.preview == parent)
        #expect(cache.holdUntil == nil)
        cache.show(card, at: caption, now: now)
        cache.show(parent, at: gap, now: now)
        cache.show(sibling, at: CGPoint(x: second.midX, y: second.midY), now: now)
        #expect(cache.preview == sibling)
        #expect(cache.holdUntil == nil)
    }

    @Test("Cache is limited per window and never crosses window IDs")
    func boundedCache() {
        var cache = CaptureHoverCache()
        let other = CapturedWindowInfo(id: 2, frameInDisplay: bounds, ownerName: "Other")
        cache.insert(photo, in: other)
        for i in 0..<25 {
            cache.insert(CGRect(x: 10 * i, y: 0, width: 80, height: 50), in: window)
        }
        #expect(cache.target(in: window, at: .zero, wholeWindow: false).rect == window.frameInDisplay)
        #expect(cache.target(in: window, at: center, wholeWindow: false).rect == window.frameInDisplay)
        #expect(cache.target(in: other, at: center, wholeWindow: false).rect == photo)
        #expect(cache.target(in: other, at: .zero, wholeWindow: false).rect == bounds)
    }
}
