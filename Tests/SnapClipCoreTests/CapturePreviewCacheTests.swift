import CoreGraphics
import Foundation
import Observation
import Testing
@testable import SnapClipCore

@Suite("Capture effect previews")
@MainActor
struct CapturePreviewCacheTests {
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [CaptureBlurMode] = []

        var modes: [CaptureBlurMode] { lock.withLock { recorded } }

        func record(_ mode: CaptureBlurMode) {
            lock.withLock { recorded.append(mode) }
        }
    }

    private func makeImage() throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try #require(context.makeImage())
    }

    private func makeCache(_ render: @escaping CapturePreviewCache.Renderer) throws -> CapturePreviewCache {
        CapturePreviewCache(
            source: try makeImage(), targetSize: CGSize(width: 4, height: 4), idleDelay: .milliseconds(5), renderer: render
        )
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        try #require(condition())
    }

    @Test("Both production renderers generate display-point previews and release them on close")
    func displaySize() async throws {
        let cache = CapturePreviewCache(source: try makeImage(), targetSize: CGSize(width: 4, height: 4))
        defer { cache.close() }
        for mode in CaptureBlurMode.allCases {
            cache.ensure(mode)
            try await waitFor { cache.image(for: mode) != nil || cache.failed(mode) }
            let image = try #require(cache.image(for: mode))
            #expect(image.width == 4)
            #expect(image.height == 4)
        }
        cache.close()
        #expect(CaptureBlurMode.allCases.allSatisfy { cache.image(for: $0) == nil })
    }

    @Test("Rapid switches queue only one request per mode and reuse both results")
    func serialRequests() async throws {
        let calls = Calls()
        let gate = DispatchSemaphore(value: 0)
        let cache = try makeCache { mode, source, _ in
            calls.record(mode)
            if mode == .pixelate { _ = gate.wait(timeout: .now() + 3) }
            return source
        }
        defer { gate.signal(); cache.close() }
        #expect(calls.modes.isEmpty)
        cache.ensure(.pixelate)
        try await waitFor { calls.modes == [.pixelate] }
        for _ in 0..<3 {
            cache.ensure(.gaussian)
            cache.ensure(.pixelate)
        }
        #expect(calls.modes == [.pixelate])
        gate.signal()
        try await waitFor { cache.image(for: .gaussian) != nil }
        #expect(cache.image(for: .pixelate) != nil)
        cache.ensure(.gaussian)
        cache.ensure(.pixelate)
        #expect(calls.modes == [.pixelate, .gaussian])
    }

    @Test("Idle prewarm observes drawing and memory pressure, without invalidating pixelate observers")
    func idlePrewarm() async throws {
        let calls = Calls()
        let invalidated = Calls()
        let cache = try makeCache { mode, source, _ in
            calls.record(mode)
            return source
        }
        defer { cache.close() }
        cache.setDrawing(true)
        cache.ensure(.pixelate)
        try await waitFor { cache.image(for: .pixelate) != nil }
        withObservationTracking {
            _ = cache.image(for: .pixelate)
            _ = cache.failed(.pixelate)
        } onChange: {
            invalidated.record(.pixelate)
        }
        try await Task.sleep(for: .milliseconds(20))
        #expect(calls.modes == [.pixelate])
        cache.setMemoryPressure(true)
        cache.setDrawing(false)
        try await Task.sleep(for: .milliseconds(20))
        #expect(calls.modes == [.pixelate])
        cache.setMemoryPressure(false)
        try await waitFor { cache.image(for: .gaussian) != nil }
        #expect(calls.modes == [.pixelate, .gaussian])
        cache.setMemoryPressure(true)
        #expect(cache.image(for: .gaussian) == nil)
        cache.ensure(.gaussian)
        try await waitFor { cache.image(for: .gaussian) != nil }
        cache.setMemoryPressure(true)
        #expect(cache.image(for: .gaussian) != nil)
        #expect(invalidated.modes.isEmpty)
    }

    @Test("A real request joins the active prewarm and can retry a failed render")
    func joinAndRetry() async throws {
        let calls = Calls()
        let gate = DispatchSemaphore(value: 0)
        let cache = try makeCache { mode, source, _ in
            calls.record(mode)
            if calls.modes == [.pixelate, .gaussian] {
                _ = gate.wait(timeout: .now() + 3)
                return nil
            }
            return source
        }
        defer { gate.signal(); cache.close() }
        cache.ensure(.pixelate)
        try await waitFor { calls.modes == [.pixelate, .gaussian] }
        cache.ensure(.gaussian)
        gate.signal()
        try await waitFor { cache.failed(.gaussian) }
        #expect(!cache.failed(.pixelate))
        cache.ensure(.gaussian)
        #expect(!cache.failed(.gaussian))
        try await waitFor { cache.image(for: .gaussian) != nil }
        #expect(calls.modes == [.pixelate, .gaussian, .gaussian])
    }

    @Test("A failed preview follows the active mode or an existing stroke, never an unused effect")
    func failureFeedback() async throws {
        let cache = try makeCache { mode, image, _ in mode == .pixelate ? nil : image }
        defer { cache.close() }
        let state = CaptureSelectionState()
        let screen = CGSize(width: 360, height: 430)
        state.selectWindow(CapturedWindowInfo(
            id: 1, frameInDisplay: CGRect(origin: .zero, size: screen), ownerName: "Test"
        ))
        state.toggleTool(.redact)
        cache.ensure(.pixelate)
        try await waitFor { cache.failed(.pixelate) }
        #expect(state.failedPreview(in: cache) == .pixelate)
        state.selectedBlurMode = .gaussian
        #expect(state.failedPreview(in: cache) == nil)
        state.selectedBlurMode = .pixelate
        let end = CGPoint(x: 150, y: 160)
        state.dragChanged(startLocation: CGPoint(x: 60, y: 50), location: end, in: screen)
        #expect(state.failedPreview(in: cache) == nil)
        state.endDrag(location: end, in: screen)
        state.selectedBlurMode = .gaussian
        #expect(state.failedPreview(in: cache) == .pixelate)
        state.exportingAction = .copy
        #expect(state.failedPreview(in: cache) == nil)
        state.exportingAction = nil
        state.beginReselection()
        #expect(state.failedPreview(in: cache) == nil)
        #expect(state.undoLastAnnotation())
        #expect(state.failedPreview(in: cache) == .pixelate)
        #expect(state.undoLastAnnotation())
        #expect(state.failedPreview(in: cache) == nil)
    }

    @Test("Closing cancels the renderer itself and discards its result and queued requests")
    func cancellation() async throws {
        let calls = Calls()
        let cancelled = Calls()
        let gate = DispatchSemaphore(value: 0)
        let cache = try makeCache { mode, source, _ in
            calls.record(mode)
            _ = gate.wait(timeout: .now() + 3)
            if Task.isCancelled { cancelled.record(mode) }
            return source
        }
        defer { gate.signal(); cache.close() }
        cache.ensure(.pixelate)
        cache.ensure(.gaussian)
        try await waitFor { calls.modes == [.pixelate] }
        cache.close()
        gate.signal()
        try await waitFor { cancelled.modes == [.pixelate] }
        cache.ensure(.gaussian)
        #expect(calls.modes == [.pixelate])
        #expect(cache.image(for: .pixelate) == nil)
        #expect(cache.image(for: .gaussian) == nil)
    }
}
