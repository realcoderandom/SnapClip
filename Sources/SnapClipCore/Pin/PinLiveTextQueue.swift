import Foundation

/// The toolbar and resize handles belong to the pin, but aren't selectable image content.
public enum PinHoverTarget: Equatable, Sendable {
    case outside
    case toolbar
    case resize(PinResizeHandle)
    case content

    public init(point: CGPoint, in bounds: CGRect, toolbar: CGRect?) {
        if !bounds.contains(point) {
            self = .outside
        } else if toolbar?.contains(point) == true {
            self = .toolbar
        } else if let handle = PinWindowGeometry.hitTestResizeHandle(point: point, in: bounds) {
            self = .resize(handle)
        } else {
            self = .content
        }
    }

    public var resizeHandle: PinResizeHandle? {
        if case .resize(let handle) = self { return handle }
        return nil
    }
}

public enum PinLiveTextPolicy {
    /// Use original pixel dimensions. Zooming the window must not trigger a large scan.
    public static func allowsHover(pixelSize: CGSize) -> Bool {
        pixelSize.width > 0 && pixelSize.height > 0 && pixelSize.width * pixelSize.height <= 4_000_000
    }
}

/// One analyzer is shared across pins. A cancelled VisionKit request may take
/// time to return, so the next request waits for it even after cancellation.
@MainActor
public final class PinLiveTextQueue {
    private let hoverDelay: Duration
    private var id: UUID?
    public private(set) var isManual = false
    private var started = false
    private var task: Task<Void, Never>?
    private var nextHover: (id: UUID, operation: @MainActor () async -> Void)?

    public init(hoverDelay: Duration = .milliseconds(300)) {
        self.hoverDelay = hoverDelay
    }

    public func request(id: UUID, manual: Bool, operation: @escaping @MainActor () async -> Void) {
        if self.id == id {
            guard manual && !isManual else { return }
            isManual = true
            if started { return }
        }
        // A stationary pointer won't generate another enter event when the
        // manual request finishes. Remember only the latest eligible pin.
        if isManual && !manual {
            nextHover = (id, operation)
            return
        }
        nextHover = nil
        let previous = task
        previous?.cancel()
        self.id = id
        isManual = manual
        started = false
        task = Task { [weak self, hoverDelay] in
            if !manual { try? await Task.sleep(for: hoverDelay) }
            await previous?.value
            guard !Task.isCancelled, let self else { return }
            self.started = true
            await operation()
            guard !Task.isCancelled else { return }
            self.id = nil
            self.isManual = false
            self.task = nil
            self.resumeHover()
        }
    }

    public func cancel(id: UUID, includingManual: Bool = true) {
        if nextHover?.id == id { nextHover = nil }
        guard self.id == id, includingManual || !isManual else { return }
        self.id = nil
        isManual = false
        task?.cancel()
        resumeHover()
    }

    public func cancelAll() {
        nextHover = nil
        id = nil
        isManual = false
        task?.cancel()
    }

    private func resumeHover() {
        guard let nextHover else { return }
        self.nextHover = nil
        request(id: nextHover.id, manual: false, operation: nextHover.operation)
    }
}
