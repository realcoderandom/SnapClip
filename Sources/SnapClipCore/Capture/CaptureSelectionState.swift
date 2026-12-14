import CoreGraphics
import Foundation
import Observation

public enum CaptureAction: Sendable {
    case copy, pin, ocr, qrCode, save
}

public enum CaptureSelectionDragMode: Equatable {
    case pending
    case creating(CGRect)
    case moving
    case resizing(CaptureResizeHandle)
    case annotating
    case ignoredUntilRelease
}

/// Owns the full lifetime of a pointer gesture. Selection geometry and annotations
/// stay in display-local points, including while the crop is being adjusted.
@MainActor
@Observable
public final class CaptureSelectionState {
    @ObservationIgnored private var hover: CaptureHoverSession?
    private var hoverTarget: CaptureHoverTarget?
    public var hoveredWindow: CapturedWindowInfo? {
        get { hoverTarget?.window }
        set { hoverTarget = newValue.map { CaptureHoverTarget(window: $0, rect: $0.frameInDisplay) } }
    }
    public var isPreviewingRegion: Bool {
        isPreviewingWindow && hoverTarget?.rect != hoveredWindow?.frameInDisplay
    }
    public private(set) var dragMode: CaptureSelectionDragMode?
    public private(set) var snapGuides = CaptureSnapGuides()
    public private(set) var finalizedRect: CGRect?
    public private(set) var finalizedLabel: String?
    public private(set) var activeTool: CaptureAnnotationTool?
    public var selectedColor: CaptureAnnotationColor = .red
    public var selectedStrokeSize: CaptureStrokeSize = .medium
    public var selectedBrushSize: CaptureStrokeSize = .medium
    public var selectedBlurMode: CaptureBlurMode = .pixelate
    public private(set) var annotations: [CaptureAnnotation] = []
    public private(set) var committedPaths: [UUID: CaptureStrokeGeometry] = [:]
    public private(set) var draftPaths: [UUID: CaptureStrokeGeometry] = [:]
    /// An entire loop can arrive between two frames with identical endpoints.
    public private(set) var draftRevision: UInt = 0
    /// The active stroke gives the canvas only its endpoints and style. Its
    /// complete shape is in draftPaths, leaving the sample buffer uniquely owned.
    public private(set) var previewDrafts: [CaptureAnnotation] = []
    public var drafts: [CaptureAnnotation] {
        guard let activeStroke, let last = previewDrafts.last else { return previewDrafts }
        var result = previewDrafts
        result[result.count - 1].kind = last.strokeKind(points: activeStroke.points)
        return result
    }
    public var feedback: String?
    public var exportingAction: CaptureAction?
    public var isExporting: Bool { exportingAction != nil }

    private struct Selection {
        let rect: CGRect
        let label: String?
        let tool: CaptureAnnotationTool?
    }

    // Each pen-down is a single undo operation, even when it leaves and
    // re-enters the crop several times.
    @ObservationIgnored private var groupSizes: [Int] = []
    @ObservationIgnored private var previousSelection: Selection?
    @ObservationIgnored private var start = CGPoint.zero
    @ObservationIgnored private var original: Selection?
    @ObservationIgnored private var lastRawPoint = CGPoint.zero
    @ObservationIgnored private var activeStroke: CaptureStrokeBuilder?
    @ObservationIgnored private var pendingAction: CaptureAction?
    @ObservationIgnored private var nextTool: CaptureAnnotationTool?
    private let snapper: CaptureEdgeSnapper?
    @ObservationIgnored private var bypassSnapping = false
    @ObservationIgnored private var lastCropSample: (point: CGPoint, bounds: CGSize)?

    public init(snapImage: CGImage? = nil) {
        snapper = snapImage.map(CaptureEdgeSnapper.init)
    }

    public convenience init(snapshot: DisplayCaptureSnapshot, viewSize: CGSize) {
        self.init(snapImage: snapshot.image)
        hover = CaptureHoverSession(snapshot: snapshot, viewSize: viewSize) { [weak self] target in
            guard let self, self.canHover, self.hoverTarget != target else { return }
            self.hoverTarget = target
        }
    }

    private var canHover: Bool { finalizedRect == nil && dragMode == nil && !isExporting }

    public func updateHover(at point: CGPoint) {
        guard canHover else { return }
        hover?.move(to: point, wholeWindow: bypassSnapping)
    }

    public func stopHover() {
        hover?.stop()
        if dragMode == nil { hoverTarget = nil }
    }

    public func lockHover(at point: CGPoint) {
        guard canHover, let target = hover?.target(at: point, wholeWindow: bypassSnapping) else { return }
        replaceSelection(with: target.rect, label: target.window.ownerName)
    }

    public func setSnappingBypassed(_ bypass: Bool) {
        guard bypass != bypassSnapping else { return }
        bypassSnapping = bypass
        if canHover, let point = hover?.point {
            hover?.stop()
            updateHover(at: point)
        }
        if let sample = lastCropSample {
            updateDrag(location: sample.point, in: sample.bounds, final: false)
        }
    }

    public var isDraggingSelection: Bool {
        if case .creating = dragMode { return true }
        return false
    }

    public var isManipulatingSelection: Bool {
        switch dragMode {
        case .moving, .resizing, .annotating, .creating: true
        default: false
        }
    }

    public var toolbarAnchor: CGRect? {
        // Freeze the toolbar until the crop gesture has finished.
        if isManipulatingSelection, let original { return original.rect }
        return finalizedRect
    }

    public func canBeginAnnotation(at point: CGPoint) -> Bool {
        activeTool != nil && finalizedRect?.insetBy(dx: -4, dy: -4).contains(point) == true
    }

    public var activeRect: CGRect? {
        if case .creating(let candidate) = dragMode { return candidate }
        return finalizedRect ?? hoverTarget?.rect
    }

    public var isPreviewingWindow: Bool {
        finalizedRect == nil && !isDraggingSelection && hoveredWindow != nil
    }

    public var canRestoreSelection: Bool { previousSelection != nil }

    /// A failed effect matters while selected or while its strokes are visible,
    /// even if the user has since switched to another tool.
    public func failedPreview(in previews: CapturePreviewCache) -> CaptureBlurMode? {
        guard finalizedRect != nil, !isManipulatingSelection, !isExporting, feedback == nil else { return nil }
        if activeTool == .redact, previews.failed(selectedBlurMode) { return selectedBlurMode }
        return CaptureBlurMode.allCases.first { mode in
            previews.failed(mode) && annotations.contains { $0.redactMode == mode }
        }
    }

    public func toggleTool(_ tool: CaptureAnnotationTool) {
        guard !isExporting, finalizedRect != nil else { return }
        if dragMode != nil {
            if dragMode == .annotating { nextTool = tool }
            return
        }
        activeTool = activeTool == tool ? nil : tool
        feedback = nil
    }

    public func selectWindow(_ window: CapturedWindowInfo) {
        guard dragMode == nil, !isExporting else { return }
        hoveredWindow = window
        replaceSelection(with: window.frameInDisplay, label: window.ownerName)
    }

    private func replaceSelection(with rect: CGRect, label: String?) {
        hover?.stop()
        finalizedRect = rect
        finalizedLabel = label
        activeTool = nil
        annotations.removeAll()
        committedPaths.removeAll()
        groupSizes.removeAll()
        previousSelection = nil
        feedback = nil
    }

    private var selection: Selection? {
        finalizedRect.map { Selection(rect: $0, label: finalizedLabel, tool: activeTool) }
    }

    public func beginReselection() {
        guard !isExporting, dragMode == nil, let selection else { return }
        previousSelection = selection
        hoverTarget = nil
        finalizedRect = nil
        finalizedLabel = nil
        activeTool = nil
        feedback = nil
    }

    @discardableResult
    public func undoLastAnnotation() -> Bool {
        guard !isExporting else { return false }
        if dragMode != nil {
            cancelDrag()
            return true
        }
        if let previousSelection {
            restore(previousSelection)
            self.previousSelection = nil
            return true
        }
        guard let count = groupSizes.popLast() else { return false }
        for annotation in annotations.suffix(count) {
            committedPaths.removeValue(forKey: annotation.id)
        }
        annotations.removeLast(count)
        return true
    }

    public func handleEscape() -> Bool {
        if dragMode != nil { cancelDrag() }
        else if activeTool != nil { activeTool = nil }
        else if finalizedRect != nil { beginReselection() }
        else { return false }
        return true
    }

    /// Only a stable selection may be exported. A command during an edit is
    /// delivered once by endDrag, after the actual mouse-up sample is applied.
    public func requestAction(_ action: CaptureAction) -> CGRect? {
        guard !isExporting else { return nil }
        switch dragMode {
        case .none: return finalizedRect
        case .moving, .resizing, .annotating:
            if pendingAction == nil { pendingAction = action }
            return nil
        default: return nil
        }
    }

    private func restore(_ selection: Selection) {
        hover?.stop()
        finalizedRect = selection.rect
        finalizedLabel = selection.label
        activeTool = selection.tool
    }

    public func cancelDrag(waitForRelease: Bool = true) {
        guard dragMode != nil else { return }
        if let original {
            restore(original)
        } else if let previousSelection {
            restore(previousSelection)
            self.previousSelection = nil
        }
        resetDrag()
        if waitForRelease { dragMode = .ignoredUntilRelease }
    }

    private func resetDrag() {
        if lastCropSample != nil {
            lastCropSample = nil
            snapGuides = CaptureSnapGuides()
            snapper?.reset()
        }
        dragMode = nil
        original = nil
        activeStroke = nil
        previewDrafts.removeAll()
        draftPaths.removeAll()
        nextTool = nil
        pendingAction = nil
    }

    public func dragChanged(startLocation: CGPoint, location: CGPoint, in bounds: CGSize) {
        guard !isExporting else { return }
        if dragMode == nil {
            beginDrag(at: CaptureSelectionGeometry.clampPoint(startLocation, to: bounds))
        }
        updateDrag(location: location, in: bounds, final: false)
    }

    private func beginDrag(at point: CGPoint) {
        feedback = nil
        start = point
        original = selection
        guard let rect = finalizedRect else {
            // Resolve once at mouse-down, before the pointer can cross a
            // boundary or a late pixel result can change the click target.
            if let hover {
                hoverTarget = hover.target(at: point, wholeWindow: bypassSnapping)
                hover.stop()
            }
            dragMode = .pending
            return
        }
        if let tool = activeTool {
            guard canBeginAnnotation(at: point) else {
                dragMode = .ignoredUntilRelease
                return
            }
            start = Self.clamp(point, to: rect)
            lastRawPoint = start
            dragMode = .annotating
            let kind: CaptureAnnotation.Kind
            switch tool {
            case .rectangle:
                kind = .rectangle(rect: CGRect(origin: start, size: .zero), color: selectedColor, lineWidth: selectedStrokeSize.strokeWidth)
            case .arrow:
                kind = .arrow(start: start, end: start, color: selectedColor, lineWidth: selectedStrokeSize.strokeWidth)
            case .freehand:
                kind = .freehand(points: [start], color: selectedColor, lineWidth: selectedStrokeSize.strokeWidth)
            case .redact:
                kind = .redact(points: [start], mode: selectedBlurMode, brushWidth: selectedBrushSize.redactBrushWidth)
            }
            appendDraft(CaptureAnnotation(kind: kind))
            return
        }
        switch CaptureSelectionGeometry.hitTest(point: point, in: rect) {
        case .resize(let handle): dragMode = .resizing(handle)
        case .move: dragMode = .moving
        case .outside: dragMode = .pending
        }
    }

    private func updateDrag(location: CGPoint, in bounds: CGSize, final: Bool) {
        let current = CaptureSelectionGeometry.clampPoint(location, to: bounds)
        let delta = CGSize(width: current.x - start.x, height: current.y - start.y)
        switch dragMode {
        case .pending, .creating:
            if isDraggingSelection || max(abs(delta.width), abs(delta.height)) >= 5 {
                let corner: CaptureResizeHandle = delta.width < 0
                    ? (delta.height < 0 ? .topLeft : .bottomLeft)
                    : (delta.height < 0 ? .topRight : .bottomRight)
                let raw = CGRect(origin: start, size: delta).standardized
                dragMode = .creating(snap(raw, handle: corner, pointer: current, in: bounds))
            }
        case .moving, .resizing:
            guard let original else { return }
            if case .resizing(let handle) = dragMode {
                let raw = CaptureSelectionGeometry.resizedRect(
                    from: original.rect, handle: handle, startPointer: start, currentPointer: current, within: bounds
                )
                finalizedRect = snap(raw, handle: handle, pointer: current, in: bounds, original: original.rect)
            } else {
                finalizedRect = CaptureSelectionGeometry.movedRect(from: original.rect, translation: delta, within: bounds)
            }
            finalizedLabel = finalizedRect == original.rect ? original.label : nil
        case .annotating:
            guard let rect = finalizedRect else { return }
            updateDraft(at: location, in: rect, final: final)
        case .ignoredUntilRelease, .none: break
        }
    }

    private func snap(
        _ raw: CGRect, handle: CaptureResizeHandle, pointer: CGPoint, in bounds: CGSize, original: CGRect? = nil
    ) -> CGRect {
        guard let snapper else { return raw }
        lastCropSample = (pointer, bounds)
        var guides = snapGuides
        let result: CGRect
        if bypassSnapping {
            guides = CaptureSnapGuides()
            result = raw
        } else {
            result = snapper.snap(raw, handle: handle, pointer: pointer, original: original, in: bounds, guides: &guides)
        }
        if guides != snapGuides { snapGuides = guides }
        return result
    }

    @discardableResult
    public func endDrag(location: CGPoint, in bounds: CGSize, window: CapturedWindowInfo? = nil) -> CaptureAction? {
        guard dragMode != nil else { return nil }
        updateDrag(location: location, in: bounds, final: true)
        var validEdit = false
        switch dragMode {
        case .annotating:
            if let first = previewDrafts.first, first.hasVisibleGeometry {
                annotations.append(contentsOf: drafts)
                for (id, geometry) in draftPaths {
                    committedPaths[id] = geometry.committed
                }
                groupSizes.append(previewDrafts.count)
                validEdit = true
            }
        case .moving, .resizing:
            validEdit = true
        case .creating(let rect):
            let minimum = CaptureSelectionGeometry.minimumSelectionSide
            if rect.width >= minimum, rect.height >= minimum {
                replaceSelection(with: rect, label: nil)
            } else if let previousSelection {
                restore(previousSelection)
                self.previousSelection = nil
            }
        case .pending:
            if finalizedRect == nil {
                if hover == nil, let window { hoveredWindow = window }
                if let target = hoverTarget {
                    replaceSelection(with: target.rect, label: target.window.ownerName)
                }
            }
        case .ignoredUntilRelease, .none: break
        }
        let action = validEdit ? pendingAction : nil
        let tool = nextTool
        resetDrag()
        if let tool { toggleTool(tool) }
        return action
    }

    private func appendDraft(_ annotation: CaptureAnnotation) {
        // A stroke leaving and re-entering the crop produces independent paths
        // under a single undo group. Preserve the previous part's complete samples.
        if activeStroke != nil {
            previewDrafts = drafts
            activeStroke = nil
        }
        previewDrafts.append(annotation)
        switch annotation.kind {
        case .freehand(let points, _, let width), .redact(let points, _, let width):
            guard let first = points.first else { return }
            let stroke = CaptureStrokeBuilder(start: first, width: width, isRedaction: annotation.redactMode != nil)
            activeStroke = stroke
            draftPaths[annotation.id] = stroke.geometry
        case .rectangle, .arrow:
            break
        }
    }

    private func updateDraft(at location: CGPoint, in rect: CGRect, final: Bool) {
        guard let last = previewDrafts.last else { return }
        let point = Self.clamp(location, to: rect)
        let i = previewDrafts.count - 1
        switch last.kind {
        case .rectangle(_, let color, let width):
            let size = CGSize(width: point.x - start.x, height: point.y - start.y)
            previewDrafts[i].kind = .rectangle(rect: CGRect(origin: start, size: size).standardized, color: color, lineWidth: width)
        case .arrow(_, _, let color, let width):
            previewDrafts[i].kind = .arrow(start: start, end: point, color: color, lineWidth: width)
        case .freehand, .redact:
            let previous = lastRawPoint
            lastRawPoint = location
            let wasInside = Self.clamp(previous, to: rect) == previous
            let inside = point == location
            let end: CGPoint
            if wasInside && inside {
                end = point
            } else {
                // A fast sweep can cross the entire crop between two outside samples.
                // Only the intersecting part belongs to the stroke, never an edge connecting two exits.
                guard let segment = Self.clipSegment(from: previous, to: location, in: rect) else { return }
                if !wasInside {
                    guard inside || segment.entry != segment.exit else { return }
                    appendDraft(CaptureAnnotation(kind: last.strokeKind(points: [segment.entry])))
                }
                end = segment.exit
            }
            let index = previewDrafts.count - 1
            let stroke = previewDrafts[index]
            guard let activeStroke, let tail = activeStroke.points.last, end != tail else { return }
            let minimum: CGFloat = stroke.redactMode == nil ? 1.5 : 2
            if final || !inside || hypot(end.x - tail.x, end.y - tail.y) >= minimum {
                activeStroke.append(end)
                draftRevision &+= 1
                previewDrafts[index].kind = stroke.strokeKind(points: [activeStroke.points[0], end])
                draftPaths[stroke.id] = activeStroke.geometry
            }
        }
    }

    private static func clamp(_ p: CGPoint, to r: CGRect) -> CGPoint {
        CGPoint(x: min(r.maxX, max(r.minX, p.x)), y: min(r.maxY, max(r.minY, p.y)))
    }

    private static func clipSegment(
        from p: CGPoint, to q: CGPoint, in r: CGRect
    ) -> (entry: CGPoint, exit: CGPoint)? {
        let dx = q.x - p.x, dy = q.y - p.y
        var enter: CGFloat = 0, leave: CGFloat = 1
        func clipAxis(_ start: CGFloat, _ delta: CGFloat, _ low: CGFloat, _ high: CGFloat) -> Bool {
            if delta == 0 { return start >= low && start <= high }
            let a = (low - start) / delta, b = (high - start) / delta
            enter = max(enter, min(a, b))
            leave = min(leave, max(a, b))
            return enter <= leave
        }
        guard clipAxis(p.x, dx, r.minX, r.maxX), clipAxis(p.y, dy, r.minY, r.maxY) else { return nil }
        func point(at t: CGFloat) -> CGPoint {
            if t == 0 { return p }
            if t == 1 { return q }
            return clamp(CGPoint(x: p.x + dx * t, y: p.y + dy * t), to: r)
        }
        return (point(at: enter), point(at: leave))
    }
}

extension CaptureAnnotation {
    public var hasVisibleGeometry: Bool {
        switch kind {
        case .rectangle(let rect, _, _): rect.width >= 3 && rect.height >= 3
        case .arrow(let start, let end, _, _): hypot(end.x - start.x, end.y - start.y) >= 4
        case .freehand(let points, _, _), .redact(let points, _, _): !points.isEmpty
        }
    }

    var strokePoints: [CGPoint]? {
        switch kind {
        case .freehand(let points, _, _), .redact(let points, _, _): points
        default: nil
        }
    }

    fileprivate func strokeKind(points: [CGPoint]) -> Kind {
        switch kind {
        case .freehand(_, let color, let width): .freehand(points: points, color: color, lineWidth: width)
        case .redact(_, let mode, let width): .redact(points: points, mode: mode, brushWidth: width)
        default: kind
        }
    }
}
