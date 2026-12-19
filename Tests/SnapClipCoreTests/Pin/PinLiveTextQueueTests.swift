import Foundation
import Testing
@testable import SnapClipCore

@Suite("Pin Live Text")
@MainActor
struct PinLiveTextQueueTests {
    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        try #require(condition())
    }

    @Test("Automatic analysis accepts positive pixel sizes up to four megapixels")
    func hoverEligibility() {
        func eligible(_ width: CGFloat, _ height: CGFloat) -> Bool {
            PinLiveTextPolicy.allowsHover(pixelSize: CGSize(width: width, height: height))
        }
        #expect(eligible(400, 300))
        #expect(eligible(4_000, 1_000))
        #expect(!eligible(1_000, 4_001))
        #expect(!eligible(3_840, 2_160))
        #expect(!eligible(0, 64))
        #expect(!eligible(64, -1))
        #expect(!eligible(-1, -1))
        #expect(!eligible(.nan, 64))
        #expect(!eligible(64, .infinity))
    }

    @Test("Hover eligibility follows toolbar layout, resizing edges and image content")
    func contentTarget() {
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 200)
        let toolbar = CGRect(x: 188, y: 156, width: 124, height: 36)
        let stationary = CGPoint(x: 250, y: 180)
        #expect(PinHoverTarget(point: stationary, in: bounds, toolbar: nil) == .content)
        #expect(PinHoverTarget(point: stationary, in: bounds, toolbar: toolbar) == .toolbar)
        #expect(PinHoverTarget(point: CGPoint(x: 308, y: 188), in: bounds, toolbar: toolbar) == .toolbar)
        #expect(PinHoverTarget(point: CGPoint(x: 318, y: 198), in: bounds, toolbar: toolbar) == .resize(.topRight))
        #expect(PinHoverTarget(point: CGPoint(x: 2, y: 100), in: bounds, toolbar: toolbar) == .resize(.left))
        #expect(PinHoverTarget(point: CGPoint(x: 321, y: 180), in: bounds, toolbar: toolbar) == .outside)
        #expect(PinHoverTarget(point: CGPoint(x: 160, y: 100), in: bounds, toolbar: toolbar) == .content)
        let tiny = CGRect(x: 0, y: 0, width: 80, height: 8)
        #expect(PinHoverTarget(point: CGPoint(x: 40, y: 4), in: tiny, toolbar: nil) == .content)
    }

    @Test("Re-entering content after crossing controls executes only the new hover")
    func cancelPendingAndReenter() async throws {
        let queue = PinLiveTextQueue(hoverDelay: .milliseconds(20))
        defer { queue.cancelAll() }
        let id = UUID()
        var calls: [String] = []
        queue.request(id: id, manual: false) { calls.append("before controls") }
        queue.cancel(id: id, includingManual: false)
        queue.request(id: id, manual: false) { calls.append("after controls") }
        queue.request(id: id, manual: false) { calls.append("continued motion") }
        try await waitFor { !calls.isEmpty }
        #expect(calls == ["after controls"])
    }

    @Test("Another pin's hover cannot preempt a queued or running manual selection")
    func explicitSelectionPriority() async throws {
        let queue = PinLiveTextQueue(hoverDelay: .zero)
        defer { queue.cancelAll() }
        let other = UUID()
        var started = false
        var finish = false
        var completed = false
        queue.request(id: UUID(), manual: true) {
            started = true
            try? await waitFor { finish }
            #expect(!Task.isCancelled)
            completed = true
        }
        queue.request(id: UUID(), manual: false) { Issue.record("Obsolete hover ran") }
        try await waitFor { started }
        var resumed = false
        queue.request(id: other, manual: false) {
            #expect(completed)
            #expect(!queue.isManual)
            resumed = true
        }
        finish = true
        try await waitFor { resumed }
    }

    @Test("A deferred hover is dropped when the pointer exits or the feature is disabled",
          arguments: [false, true])
    func discardDeferredHover(disable: Bool) async throws {
        let queue = PinLiveTextQueue(hoverDelay: .zero)
        defer { queue.cancelAll() }
        let other = UUID()
        var started = false
        var finish = false
        var done = false
        queue.request(id: UUID(), manual: true) {
            started = true
            try? await waitFor { finish }
            done = true
        }
        try await waitFor { started }
        queue.request(id: other, manual: false) { Issue.record("Stale hover ran") }
        if disable { queue.cancelAll() } else { queue.cancel(id: other, includingManual: false) }
        finish = true
        try await waitFor { done }
        await Task.yield()
    }

    @Test("Closing a different pin still services the current hover")
    func closeManualOwner() async throws {
        let queue = PinLiveTextQueue(hoverDelay: .zero)
        defer { queue.cancelAll() }
        let owner = UUID()
        var resumed = false
        queue.request(id: owner, manual: true) { Issue.record("Closed pin started") }
        queue.request(id: UUID(), manual: false) { resumed = true }
        queue.cancel(id: owner)
        try await waitFor { resumed }
    }

    @Test("An explicit request bypasses the pending hover delay and survives pointer exit")
    func promotePendingHover() async throws {
        let queue = PinLiveTextQueue(hoverDelay: .seconds(60))
        defer { queue.cancelAll() }
        let id = UUID()
        var calls: [String] = []
        queue.request(id: id, manual: false) { calls.append("hover") }
        queue.request(id: id, manual: true) { calls.append("manual") }
        queue.cancel(id: id, includingManual: false)
        try await waitFor { !calls.isEmpty }
        #expect(calls == ["manual"])
    }

    @Test("Explicit selection joins an active hover and keeps it alive after pointer exit")
    func joinActiveHover() async throws {
        let queue = PinLiveTextQueue(hoverDelay: .zero)
        defer { queue.cancelAll() }
        let id = UUID()
        var started = false
        var finish = false
        var completed = false
        queue.request(id: id, manual: false) {
            #expect(!queue.isManual)
            started = true
            try? await waitFor { finish }
            #expect(!Task.isCancelled)
            #expect(queue.isManual)
            completed = true
        }
        try await waitFor { started }
        for manual in [false, true, true, false] {
            queue.request(id: id, manual: manual) { Issue.record("Duplicate analysis") }
        }
        queue.cancel(id: id, includingManual: false)
        queue.cancel(id: UUID())
        finish = true
        try await waitFor { completed }
    }

    @Test("Pointer exit cancels automatic analysis and disabling cancels explicit analysis", arguments: [false, true])
    func cancellationAndRetry(manual: Bool) async throws {
        let queue = PinLiveTextQueue(hoverDelay: .zero)
        defer { queue.cancelAll() }
        let id = UUID()
        var started = false
        var cancelled = false
        queue.request(id: id, manual: manual) {
            started = true
            try? await Task.sleep(for: .seconds(10))
            cancelled = Task.isCancelled
        }
        try await waitFor { started }
        if manual { queue.cancelAll() } else { queue.cancel(id: id, includingManual: false) }
        try await waitFor { cancelled }
        var retried = false
        queue.request(id: id, manual: true) { retried = true }
        try await waitFor { retried }
    }

    @Test("Only the newest pin starts after the previous analyzer returns", arguments: [false, true])
    func serialReplacement(cancelAll: Bool) async throws {
        let queue = PinLiveTextQueue(hoverDelay: .zero)
        var events: [String] = []
        var draining = false
        var release = false
        defer {
            release = true
            queue.cancelAll()
        }
        queue.request(id: UUID(), manual: true) {
            events.append("started")
            try? await Task.sleep(for: .seconds(10))
            #expect(Task.isCancelled)
            // Model an analyzer that takes time to return even when its caller is cancelled.
            draining = true
            _ = await Task { @MainActor in try? await waitFor { release } }.value
            events.append("returned")
        }
        try await waitFor { !events.isEmpty }
        if cancelAll { queue.cancelAll() }
        queue.request(id: UUID(), manual: true) { events.append("superseded") }
        queue.request(id: UUID(), manual: true) { events.append("latest") }
        try await waitFor { draining }
        #expect(events == ["started"])
        release = true
        try await waitFor { events.contains("latest") }
        #expect(events == ["started", "returned", "latest"])
    }
}
