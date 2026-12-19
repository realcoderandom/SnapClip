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
    case editing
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
    public let editor = CaptureAnnotationEditor()
    public var annotations: [CaptureAnnotation] { editor.items }
    public var committedPaths: [UUID: CaptureStrokeGeometry] { editor.paths }
    private var styleBook: CaptureStyleBook
    public var recentColors: [CaptureAnnotationColor] { styleBook.recent }
    public var styleTool: CaptureAnnotationTool? {
        if let input = editor.input { return input.isNumber ? .number : .text }
        if editor.hasSelection {
            let marks = editor.selection
            guard let tool = marks.first?.tool, marks.allSatisfy({ $0.tool == tool }) else { return nil }
            return tool
        }
        return activeTool
    }
    public var style: CaptureMarkupStyle {
        if let input = editor.input { return input.style }
        if editor.hasSelection, let mark = editor.selection.first { return mark.style }
        return styleBook[activeTool ?? .rectangle]
    }

    public var sharesOnlyColor: Bool {
        editor.hasSelection && styleTool == nil && editor.selection.allSatisfy { $0.redactMode == nil }
    }

    public func updateStyle(_ change: (inout CaptureMarkupStyle) -> Void) {
        guard !isExporting, dragMode == nil, let crop = finalizedRect, let tool = styleTool else { return }
        if editor.hasSelection || editor.input != nil { editor.updateStyle(in: crop, change) }
        change(&styleBook[tool])
    }

    public var selectedColor: CaptureAnnotationColor {
        get { style.color }
        set {
            if styleTool != nil {
                updateStyle { $0.color = newValue }
            } else if sharesOnlyColor, let crop = finalizedRect, !isExporting, dragMode == nil {
                editor.updateStyle(in: crop) { $0.color = newValue }
                for tool in Set(editor.selection.map(\.tool)) { styleBook[tool].color = newValue }
            } else if !editor.hasSelection {
                for tool in CaptureAnnotationTool.allCases where tool != .redact { styleBook[tool].color = newValue }
            }
        }
    }

    public var selectedStrokeSize: CaptureStrokeSize {
        get { CaptureStrokeSize.allCases.first { $0.strokeWidth == style.width } ?? .medium }
        set {
            if styleTool != nil { updateStyle { $0.width = newValue.strokeWidth } }
            else {
                for tool in [CaptureAnnotationTool.rectangle, .ellipse, .line, .arrow, .freehand] {
                    styleBook[tool].width = newValue.strokeWidth
                }
            }
        }
    }
    public var selectedBrushSize: CaptureStrokeSize {
        get { CaptureStrokeSize.allCases.first { $0.redactBrushWidth == style.width } ?? .medium }
        set { styleBook[.redact].width = newValue.redactBrushWidth }
    }
    public var selectedBlurMode: CaptureBlurMode {
        get { styleBook[.redact].effect ?? .pixelate }
        set { styleBook[.redact].effect = newValue }
    }
    public var toolbarHidden = false
    public var shiftHeld = false
    public var clickCount = 1
    public private(set) var pixelStep: CGFloat = 1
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

    /// A live stream cannot honor a mask painted on the frozen screenshot.
    public var gifSelection: CGRect? {
        guard !isExporting, dragMode == nil, editor.input == nil, editor.items.isEmpty else { return nil }
        return finalizedRect
    }

    private struct Selection {
        let rect: CGRect
        let label: String?
        let tool: CaptureAnnotationTool?
    }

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

    public init(snapImage: CGImage? = nil, defaults: UserDefaults? = nil) {
        styleBook = CaptureStyleBook(defaults: defaults)
        snapper = snapImage.map(CaptureEdgeSnapper.init)
    }

    public convenience init(snapshot: DisplayCaptureSnapshot, viewSize: CGSize) {
        self.init(snapImage: snapshot.image, defaults: .standard)
        pixelStep = viewSize.width / CGFloat(snapshot.image.width)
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
        case .moving, .resizing, .annotating, .editing, .creating: true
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
        if styleTool == .redact, let mode = style.effect, previews.failed(mode) { return mode }
        return CaptureBlurMode.allCases.first { mode in
            previews.failed(mode) && annotations.contains { $0.redactMode == mode }
        }
    }

    /// Undo can cancel an active gesture and tool changes can be queued during a stroke.
    /// The remaining editing shortcuts require a settled crop.
    @discardableResult
    public func handleEditingCommand(_ command: CaptureKeyCommand) -> Bool {
        guard !isExporting else { return false }
        switch command {
        case .undo: undoLastAnnotation()
        case .tool(let tool): toggleTool(tool)
        default:
            guard let crop = finalizedRect, dragMode == nil else { return false }
            switch command {
            case .select: selectTool()
            case .selectAll:
                selectTool()
                editor.selectAll()
            case .delete: editor.deleteSelected()
            case .duplicate: editor.duplicate(in: crop)
            case .redo: editor.redo()
            case .toggleToolbar: toolbarHidden.toggle()
            default: return false
            }
        }
        return true
    }

    public func toggleTool(_ tool: CaptureAnnotationTool) {
        guard !isExporting, finalizedRect != nil else { return }
        if dragMode != nil {
            if dragMode == .annotating { nextTool = tool }
            return
        }
        editor.finishInput(commit: true)
        editor.deselect()
        activeTool = activeTool == tool ? nil : tool
        toolbarHidden = false
        feedback = nil
    }

    public func selectTool() {
        guard !isExporting, dragMode == nil else { return }
        editor.finishInput(commit: true)
        activeTool = nil
        toolbarHidden = false
        feedback = nil
    }

    public func editLabel(_ item: CaptureAnnotation) {
        guard let crop = finalizedRect, dragMode == nil, !isExporting else { return }
        activeTool = nil
        editor.beginInput(for: item, crop: crop)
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
        editor.reset()
        toolbarHidden = false
        previousSelection = nil
        feedback = nil
    }

    private var selection: Selection? {
        finalizedRect.map { Selection(rect: $0, label: finalizedLabel, tool: activeTool) }
    }

    public func beginReselection() {
        guard !isExporting, dragMode == nil, let selection else { return }
        editor.finishInput(commit: true)
        editor.deselect()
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
        return editor.undo()
    }

    public func handleEscape() -> Bool {
        if dragMode != nil { cancelDrag() }
        else if editor.input != nil { editor.finishInput(commit: false) }
        else if toolbarHidden { toolbarHidden = false }
        else if editor.hasSelection { editor.deselect() }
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
        case .none:
            editor.finishInput(commit: true)
            return finalizedRect
        case .moving, .resizing, .annotating, .editing:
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
        editor.endTransform(cancel: true)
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
        if editor.input != nil {
            editor.finishInput(commit: true)
            dragMode = .ignoredUntilRelease
            return
        }
        if rect.contains(point), clickCount == 2 || activeTool == .number || activeTool == .text,
           let hit = editor.hit(at: point), hit.tool == .text || hit.tool == .number,
           activeTool == nil || activeTool == hit.tool {
            // A first click on an existing label must not stamp a second number underneath it.
            if clickCount == 2 {
                editLabel(hit)
                dragMode = .ignoredUntilRelease
                return
            }
            activeTool = nil
        }
        if activeTool == nil, rect.insetBy(dx: -6, dy: -6).contains(point),
           editor.beginTransform(at: point, extending: shiftHeld) {
            dragMode = .editing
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
            let box = CGRect(origin: start, size: .zero)
            let style = styleBook[tool]
            let shape: CaptureAnnotation.Geometry
            switch tool {
            case .rectangle: shape = .rectangle(box)
            case .ellipse: shape = .ellipse(box)
            case .arrow: shape = .arrow(start, start)
            case .line: shape = .line(start, start)
            case .freehand: shape = .freehand([start])
            case .redact: shape = style.box ? .redactBox(box) : .redact([start])
            case .highlight: shape = style.box ? .highlightBox(box) : .highlight([start])
            case .number: shape = .number(center: start, value: editor.nextNumber, tip: nil)
            case .text: shape = .text(box, "")
            }
            appendDraft(CaptureAnnotation(kind: .init(shape, style: style)))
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
        case .editing:
            guard let rect = finalizedRect else { return }
            editor.updateTransform(start: start, point: current, crop: rect, shift: shiftHeld)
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
        case .editing:
            editor.endTransform(cancel: false)
            validEdit = true
        case .annotating:
            if let first = previewDrafts.first, case .text(let box, _) = first.geometry, let crop = finalizedRect {
                activeTool = nil
                editor.beginInput(for: first, crop: crop, automaticWidth: box.width < 12)
            } else if let first = previewDrafts.first, first.hasVisibleGeometry {
                editor.add(drafts, paths: draftPaths)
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
        if let first = annotation.strokePoints?.first {
            let stroke = CaptureStrokeBuilder(start: first, width: annotation.style.width, isRedaction: annotation.tool == .redact)
            activeStroke = stroke
            draftPaths[annotation.id] = stroke.geometry
        }
    }

    private func updateDraft(at location: CGPoint, in rect: CGRect, final: Bool) {
        guard let last = previewDrafts.last else { return }
        var point = Self.clamp(location, to: rect)
        if shiftHeld {
            switch last.geometry {
            case .rectangle, .ellipse, .redactBox, .highlightBox:
                point = CaptureAnnotation.constrained(point, from: start, in: rect, square: true)
            case .arrow, .line, .highlight, .number:
                point = CaptureAnnotation.constrained(point, from: start, in: rect, square: false)
            default: break
            }
        }
        let box = CGRect(origin: start, size: CGSize(width: point.x - start.x, height: point.y - start.y)).standardized
        let i = previewDrafts.count - 1
        switch last.geometry {
        case .rectangle: previewDrafts[i].geometry = .rectangle(box)
        case .ellipse: previewDrafts[i].geometry = .ellipse(box)
        case .redactBox: previewDrafts[i].geometry = .redactBox(box)
        case .highlightBox: previewDrafts[i].geometry = .highlightBox(box)
        case .text: previewDrafts[i].geometry = .text(box, "")
        case .arrow: previewDrafts[i].geometry = .arrow(start, point)
        case .line: previewDrafts[i].geometry = .line(start, point)
        case .number(_, let n, _):
            let tip = hypot(point.x - start.x, point.y - start.y) > last.style.width * 0.65 ? point : nil
            previewDrafts[i].geometry = .number(center: start, value: n, tip: tip)
        case .freehand, .highlight, .redact:
            if shiftHeld && last.tool == .highlight {
                let stroke = CaptureStrokeBuilder(start: start, width: last.style.width, isRedaction: false)
                if point != start { stroke.append(point) }
                activeStroke = stroke
                lastRawPoint = point
                previewDrafts = [CaptureAnnotation(id: last.id, kind: last.strokeKind(points: stroke.points))]
                draftPaths = [last.id: stroke.geometry]
                draftRevision &+= 1
                return
            }
            point = Self.clamp(location, to: rect)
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
                    appendDraft(CaptureAnnotation(groupID: last.groupID, kind: last.strokeKind(points: [segment.entry])))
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
