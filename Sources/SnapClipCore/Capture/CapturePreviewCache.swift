import CoreGraphics
import Foundation
import Observation

/// One frozen display per cache. Read only the effect(s) used by a particular canvas.
@MainActor
@Observable
public final class CapturePreviewCache {
    private enum Entry {
        case empty
        case ready(CGImage)
        case failed
    }

    // Keep distinct observation keys so a new blur never invalidates a pixelate-only canvas.
    private var pixelated: Entry = .empty
    private var blurred: Entry = .empty

    typealias Renderer = @Sendable (CaptureBlurMode, CGImage, CGSize) -> CGImage?
    private let renderer: Renderer
    private let targetSize: CGSize
    private let idleDelay: Duration
    @ObservationIgnored private var source: CGImage?
    @ObservationIgnored private var worker: (mode: CaptureBlurMode, task: Task<Void, Never>)?
    @ObservationIgnored private var nextRequest: CaptureBlurMode?
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    @ObservationIgnored private var drawing = false
    @ObservationIgnored private var speculativeBlur = false
    @ObservationIgnored private var underPressure = false
    @ObservationIgnored private var pressureSource: DispatchSourceMemoryPressure?

    public convenience init(source: CGImage, targetSize: CGSize) {
        self.init(source: source, targetSize: targetSize, idleDelay: .milliseconds(200)) { mode, image, size in
            switch mode {
            case .pixelate:
                CaptureAnnotationRenderer.makePixelatedImage(
                    from: image, blockSizePixels: Int(CaptureAnnotationRenderer.defaultBlockPoints.rounded()),
                    targetSize: size
                )
            case .gaussian:
                CaptureAnnotationRenderer.makeBlurredImage(
                    from: image, radiusPixels: CaptureAnnotationRenderer.defaultBlurRadiusPoints,
                    targetSize: size
                )
            }
        }
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let event = self.pressureSource?.data else { return }
                self.setMemoryPressure(!event.isDisjoint(with: [.warning, .critical]))
            }
        }
        pressureSource = pressure
        pressure.resume()
    }

    init(source: CGImage, targetSize: CGSize, idleDelay: Duration, renderer: @escaping Renderer) {
        self.source = source
        self.targetSize = targetSize
        self.idleDelay = idleDelay
        self.renderer = renderer
    }

    public func image(for mode: CaptureBlurMode) -> CGImage? {
        guard case .ready(let image) = (mode == .pixelate ? pixelated : blurred) else { return nil }
        return image
    }

    public func failed(_ mode: CaptureBlurMode) -> Bool {
        if case .failed = (mode == .pixelate ? pixelated : blurred) { return true }
        return false
    }

    public func ensure(_ mode: CaptureBlurMode) {
        guard source != nil else { return }
        if mode == .gaussian {
            cancelIdleTask()
            speculativeBlur = false
        }
        guard image(for: mode) == nil else { return }
        if failed(mode) { setEntry(.empty, for: mode) }
        if let worker {
            // Two effects need at most one queued request. An explicit request for an
            // in-flight prewarm reuses it unless pressure already cancelled the worker.
            if worker.mode != mode || worker.task.isCancelled { nextRequest = mode }
            return
        }
        start(mode)
    }

    public func setDrawing(_ drawing: Bool) {
        guard self.drawing != drawing else { return }
        self.drawing = drawing
        if drawing { cancelIdleTask() } else { schedulePrewarm() }
    }

    public func close() {
        cancelIdleTask()
        worker?.task.cancel()
        worker = nil
        nextRequest = nil
        pressureSource?.cancel()
        pressureSource = nil
        source = nil
        pixelated = .empty
        blurred = .empty
    }

    func setMemoryPressure(_ active: Bool) {
        underPressure = active
        guard active else { schedulePrewarm(); return }
        cancelIdleTask()
        if speculativeBlur {
            worker?.task.cancel()
            speculativeBlur = false
            blurred = .empty
        }
    }

    private func cancelIdleTask() {
        idleTask?.cancel()
        idleTask = nil
    }

    private func schedulePrewarm() {
        guard !drawing, !underPressure, worker == nil, idleTask == nil,
              case .ready = pixelated, case .empty = blurred else { return }
        idleTask = Task { [weak self, idleDelay] in
            try? await Task.sleep(for: idleDelay)
            guard !Task.isCancelled, let self else { return }
            self.idleTask = nil
            self.speculativeBlur = true
            self.start(.gaussian)
        }
    }

    private func start(_ mode: CaptureBlurMode) {
        guard let source else { return }
        let task = Task.detached(priority: speculativeBlur ? .utility : .userInitiated) {
            [weak self, renderer, targetSize] in
            let image = Task.isCancelled ? nil : autoreleasepool { renderer(mode, source, targetSize) }
            await self?.finish(mode, image: image)
        }
        worker = (mode, task)
    }

    private func finish(_ mode: CaptureBlurMode, image: CGImage?) {
        guard let completed = worker else { return }
        worker = nil
        if !completed.task.isCancelled {
            if let image {
                setEntry(.ready(image), for: mode)
            } else if speculativeBlur {
                speculativeBlur = false
            } else {
                setEntry(.failed, for: mode)
            }
        }
        if let nextRequest {
            self.nextRequest = nil
            start(nextRequest)
        } else if mode == .pixelate {
            schedulePrewarm()
        }
    }

    private func setEntry(_ entry: Entry, for mode: CaptureBlurMode) {
        if mode == .pixelate { pixelated = entry } else { blurred = entry }
    }
}
