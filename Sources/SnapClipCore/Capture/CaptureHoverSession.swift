import CoreGraphics
import Foundation

struct CaptureHoverTarget: Equatable {
    let window: CapturedWindowInfo
    let rect: CGRect
}

/// Rectangles belong to one frozen display. A large cached pane must not
/// suppress later probes for an image or card inside it.
struct CaptureHoverCache {
    private var regions: [CGWindowID: [CGRect]] = [:]
    private(set) var preview: CaptureHoverTarget?
    private(set) var holdUntil: ContinuousClock.Instant?

    mutating func insert(_ rect: CGRect, in window: CapturedWindowInfo) {
        guard !rect.isEmpty, window.frameInDisplay.contains(rect) else { return }
        var entries = regions[window.id] ?? []
        if let index = entries.firstIndex(of: rect) {
            entries.remove(at: index)
        } else if entries.count >= 24 {
            entries.removeFirst()
        }
        entries.append(rect)
        regions[window.id] = entries
    }

    /// Click and Return use the live hit, never a frame held across a gutter.
    func target(in window: CapturedWindowInfo, at point: CGPoint, wholeWindow: Bool) -> CaptureHoverTarget {
        var rect = window.frameInDisplay
        if !wholeWindow, let entries = regions[window.id] {
            for candidate in entries where candidate.contains(point) {
                if candidate.width * candidate.height < rect.width * rect.height { rect = candidate }
            }
        }
        return CaptureHoverTarget(window: window, rect: rect)
    }

    mutating func show(_ target: CaptureHoverTarget, at point: CGPoint, now: ContinuousClock.Instant) {
        // Only delay a jump back to a parent. Siblings and other windows win immediately.
        if let old = preview, old.window.id == target.window.id, old.rect != target.rect,
           target.rect.contains(old.rect), !old.rect.contains(point),
           old.rect.insetBy(dx: -48, dy: -48).contains(point) {
            let end = holdUntil ?? now + .milliseconds(67)
            if now < end {
                holdUntil = end
                return
            }
        }
        holdUntil = nil
        preview = target
    }

    mutating func clearPreview() {
        preview = nil
        holdUntil = nil
    }
}

/// Serial isolation keeps Core Graphics work off the UI thread, even if the
/// previous query is still unwinding after a window or modifier change.
private actor CaptureHoverWorker {
    let detector: CaptureHoverRegionDetector
    let windows: [CapturedWindowInfo]

    init(snapshot: DisplayCaptureSnapshot, viewSize: CGSize) {
        detector = CaptureHoverRegionDetector(image: snapshot.image, viewSize: viewSize)
        windows = snapshot.windows
    }

    func probe(at point: CGPoint, in window: CapturedWindowInfo) -> CGRect? {
        guard !Task.isCancelled else { return nil }
        let front = windows.prefix { $0.id != window.id }.map(\.frameInDisplay)
        return detector.region(at: point, window: window.frameInDisplay, occludedBy: front)
    }
}

@MainActor
final class CaptureHoverSession {
    private typealias Instant = ContinuousClock.Instant
    private let snapshot: DisplayCaptureSnapshot
    private let worker: CaptureHoverWorker
    private let present: (CaptureHoverTarget?) -> Void
    private var cache = CaptureHoverCache()
    private var window: CapturedWindowInfo?
    private var lastMove: Instant?
    private var nextProbe: Instant?
    private var lastProbe: Instant?
    private var task: Task<Void, Never>?
    private(set) var point: CGPoint?

    init(snapshot: DisplayCaptureSnapshot, viewSize: CGSize, present: @escaping (CaptureHoverTarget?) -> Void) {
        self.snapshot = snapshot
        worker = CaptureHoverWorker(snapshot: snapshot, viewSize: viewSize)
        self.present = present
    }

    func target(at point: CGPoint, wholeWindow: Bool) -> CaptureHoverTarget? {
        snapshot.topWindow(at: point).map { cache.target(in: $0, at: point, wholeWindow: wholeWindow) }
    }

    func stop() {
        task?.cancel()
        task = nil
        window = nil
        point = nil
        lastMove = nil
        nextProbe = nil
        cache.clearPreview()
    }

    func move(to point: CGPoint, wholeWindow: Bool) {
        guard self.point != point else { return }
        let now = Instant.now
        let fast: Bool
        if let previous = self.point, let lastMove {
            let distance = hypot(point.x - previous.x, point.y - previous.y)
            fast = distance >= 4 && now - lastMove < .seconds(distance / 1_400)
        } else {
            fast = false
        }
        let matched = snapshot.topWindow(at: point)
        if window?.id != matched?.id { stop() }
        self.point = point
        lastMove = now
        window = matched
        guard let matched else { present(nil); return }
        if wholeWindow {
            present(cache.target(in: matched, at: point, wholeWindow: true))
            return
        }

        refresh(at: now)
        nextProbe = fast ? now + .milliseconds(60) : now
        // Mouse events overwrite one pending position. Keep one task through
        // a burst of input and let it exit after the final stationary probe.
        if task == nil {
            task = Task { [weak self] in await self?.run() }
        }
    }

    private func refresh(at now: Instant) {
        guard let window, let point else { return }
        let target = cache.target(in: window, at: point, wholeWindow: false)
        let previous = cache.preview
        cache.show(target, at: point, now: now)
        if cache.preview != previous { present(cache.preview) }
    }

    private func run() async {
        defer { if !Task.isCancelled { task = nil } }
        while !Task.isCancelled, let window, let point, let lastMove {
            let now = Instant.now
            refresh(at: now)
            let probeAt = nextProbe.map { requested in
                max(requested, lastProbe.map { $0 + .milliseconds(42) } ?? requested)
            }
            guard let deadline = [probeAt, cache.holdUntil].compactMap({ $0 }).min() else { return }
            if now < deadline {
                do { try await Task.sleep(until: deadline, clock: .continuous) }
                catch { return }
                continue
            }

            lastProbe = now
            let settled = lastMove + .milliseconds(60)
            nextProbe = now < settled ? settled : nil
            let result = await worker.probe(at: point, in: window)
            guard !Task.isCancelled else { return }
            // Re-evaluate the latest pointer on the next iteration. An earlier
            // hit is reusable only if the latest point is still inside it.
            if let result { cache.insert(result, in: window) }
        }
    }
}
