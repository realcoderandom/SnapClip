import CoreGraphics
import Testing
@testable import SnapClipCore

@Suite("Screenshot selection and annotation gestures")
@MainActor
struct CaptureInteractionTests {
    private let bounds = CGSize(width: 800, height: 600)
    private let window = CapturedWindowInfo(
        id: 1,
        frameInDisplay: CGRect(x: 100, y: 100, width: 300, height: 200),
        ownerName: "Preview"
    )
    private let center = CGPoint(x: 250, y: 200)

    private func selection(withMark: Bool = false) -> CaptureSelectionState {
        let state = CaptureSelectionState()
        state.selectWindow(window)
        if withMark {
            let mark = CGPoint(x: 150, y: 125)
            state.toggleTool(.freehand)
            state.dragChanged(startLocation: mark, location: mark, in: bounds)
            state.endDrag(location: mark, in: bounds)
            state.toggleTool(.freehand)
        }
        return state
    }

    @Test("An accidental narrow drag preserves the previous selection and its undo history",
          arguments: [false, true])
    func invalidReselection(explicit: Bool) {
        let state = selection(withMark: true)
        let marks = state.annotations
        if explicit { state.beginReselection() }
        let end = CGPoint(x: 10, y: 2)
        state.dragChanged(startLocation: .zero, location: end, in: bounds)
        #expect(state.activeRect == CGRect(x: 0, y: 0, width: 10, height: 2))
        #expect(state.annotations == marks)
        #expect(state.requestAction(.copy) == nil)
        #expect(state.endDrag(location: end, in: bounds, window: window) == nil)
        #expect(state.finalizedRect == window.frameInDisplay)
        #expect(state.finalizedLabel == window.ownerName)
        #expect(state.annotations == marks)
        #expect(state.undoLastAnnotation())
        #expect(state.annotations.isEmpty)
    }

    @Test("Undo restores the previous tool and marks until a valid replacement is released")
    func explicitReselection() {
        let state = selection(withMark: true)
        let marks = state.annotations
        state.toggleTool(.arrow)
        state.beginReselection()
        #expect(state.canRestoreSelection)
        #expect(state.requestAction(.pin) == nil)
        #expect(state.undoLastAnnotation())
        #expect(state.activeTool == .arrow)
        #expect(state.finalizedRect == window.frameInDisplay)
        #expect(state.annotations == marks)
        #expect(Set(state.committedPaths.keys) == Set(marks.map(\.id)))

        state.beginReselection()
        let start = CGPoint(x: 6, y: 6)
        state.dragChanged(startLocation: start, location: start, in: bounds)
        state.endDrag(location: .zero, in: bounds, window: window)
        #expect(state.finalizedRect == CGRect(x: 0, y: 0, width: 6, height: 6))
        #expect(!state.canRestoreSelection)
        #expect(state.annotations.isEmpty)
        #expect(state.committedPaths.isEmpty)
        #expect(!state.undoLastAnnotation())
    }

    @Test("Moving or resizing back to the grab point restores the exact frame and window label",
          arguments: [CGPoint(x: 250, y: 200), CGPoint(x: 107, y: 200)])
    func returnToOrigin(start: CGPoint) {
        let state = selection(withMark: true)
        let marks = state.annotations
        let shifted = CGPoint(x: start.x + 20, y: start.y + 40)
        state.dragChanged(startLocation: start, location: shifted, in: bounds)
        #expect(state.finalizedRect?.minX == 120)
        #expect(state.finalizedLabel == nil)
        #expect(state.requestAction(.save) == nil)
        #expect(state.endDrag(location: start, in: bounds) == .save)
        #expect(state.finalizedRect == window.frameInDisplay)
        #expect(state.finalizedLabel == window.ownerName)
        #expect(state.annotations == marks)
    }

    @Test("Escape leaves the tool, returns to selection, then lets the overlay close")
    func escapeThroughSelection() {
        let state = selection(withMark: true)
        let marks = state.annotations
        state.toggleTool(.arrow)
        #expect(state.handleEscape())
        #expect(state.activeTool == nil)
        #expect(state.finalizedRect == window.frameInDisplay)
        #expect(state.handleEscape())
        #expect(state.finalizedRect == nil)
        #expect(state.canRestoreSelection)
        #expect(state.undoLastAnnotation())
        #expect(state.finalizedRect == window.frameInDisplay)
        #expect(state.annotations == marks)
        #expect(state.handleEscape())
        #expect(!state.handleEscape())
    }

    @Test("Escape while explicitly reselecting restores the original tool and annotations")
    func cancelExplicitReselection() {
        let state = selection(withMark: true)
        let marks = state.annotations
        state.toggleTool(.redact)
        state.beginReselection()
        state.dragChanged(startLocation: .zero, location: center, in: bounds)
        #expect(state.handleEscape())
        state.endDrag(location: center, in: bounds)
        #expect(state.finalizedRect == window.frameInDisplay)
        #expect(state.activeTool == .redact)
        #expect(state.annotations == marks)
        #expect(!state.canRestoreSelection)
    }

    @Test("Cancelling a move, resize or replacement ignores all events until mouse-up",
          arguments: [CGPoint(x: 250, y: 200), CGPoint(x: 107, y: 200), .zero])
    func cancelSelectionChange(start: CGPoint) {
        let state = selection(withMark: true)
        let marks = state.annotations
        let far = CGPoint(x: 500, y: 400)
        state.dragChanged(startLocation: start, location: far, in: bounds)
        #expect(state.activeRect != window.frameInDisplay)
        #expect(state.requestAction(.ocr) == nil)
        #expect(state.handleEscape())
        state.dragChanged(startLocation: start, location: center, in: bounds)
        #expect(state.endDrag(location: center, in: bounds, window: window) == nil)
        #expect(state.dragMode == nil)
        #expect(state.finalizedRect == window.frameInDisplay)
        #expect(state.finalizedLabel == window.ownerName)
        #expect(state.annotations == marks)
    }

    @Test("Esc and undo discard just the draft, queued command and tool switch", arguments: [false, true])
    func cancelAnnotation(useUndo: Bool) {
        let state = selection(withMark: true)
        let marks = state.annotations
        state.toggleTool(.redact)
        let end = CGPoint(x: 320, y: 240)
        state.dragChanged(startLocation: center, location: end, in: bounds)
        state.toggleTool(.rectangle)
        #expect(state.requestAction(.copy) == nil)
        let cancelled = useUndo ? state.undoLastAnnotation() : state.handleEscape()
        #expect(cancelled)
        state.dragChanged(startLocation: center, location: .zero, in: bounds)
        #expect(state.endDrag(location: end, in: bounds) == nil)
        #expect(state.drafts.isEmpty)
        #expect(state.draftPaths.isEmpty)
        #expect(Set(state.committedPaths.keys) == Set(marks.map(\.id)))
        #expect(state.annotations == marks)
        #expect(state.finalizedRect == window.frameInDisplay)
        #expect(state.activeTool == .redact)
        state.dragChanged(startLocation: center, location: center, in: bounds)
        #expect(state.endDrag(location: end, in: bounds) == nil)
        #expect(state.annotations.count == marks.count + 1)
    }

    @Test("Every tool includes the final mouse-up sample even below the sampling threshold",
          arguments: CaptureAnnotationTool.allCases)
    func finalSample(tool: CaptureAnnotationTool) throws {
        let state = selection()
        state.selectedColor = .blue
        state.selectedStrokeSize = .small
        state.selectedBrushSize = .large
        state.selectedBlurMode = .gaussian
        state.toggleTool(tool)
        let intermediate = CGPoint(x: 200, y: 150)
        let end = CGPoint(x: 199, y: 149)
        state.dragChanged(startLocation: center, location: intermediate, in: bounds)
        state.endDrag(location: end, in: bounds)
        if tool == .text {
            state.editor.type("文字")
            state.editor.finishInput(commit: true)
        }
        #expect(state.annotations.count == 1)
        let stroke = try #require(state.annotations.first)
        let width = CaptureStrokeSize.small.strokeWidth
        let points = [center, intermediate, end]
        switch tool {
        case .rectangle:
            let rect = CGRect(x: 199, y: 149, width: 51, height: 51)
            #expect(stroke.kind == .rectangle(rect: rect, color: .blue, lineWidth: width))
        case .arrow:
            #expect(stroke.kind == .arrow(start: center, end: end, color: .blue, lineWidth: width))
        case .freehand:
            #expect(stroke.kind == .freehand(points: points, color: .blue, lineWidth: width))
        case .redact:
            let brush = CaptureStrokeSize.large.redactBrushWidth
            #expect(stroke.kind == .redact(points: points, mode: .gaussian, brushWidth: brush))
        case .ellipse:
            #expect(stroke.geometry == .ellipse(CGRect(x: 199, y: 149, width: 51, height: 51)))
        case .line:
            #expect(stroke.geometry == .line(center, end))
        case .text:
            guard case .text(let box, let value) = stroke.geometry else {
                Issue.record("Expected a text box")
                return
            }
            #expect(box.origin == end && box.width == 51)
            #expect(value == "文字")
        case .number:
            #expect(stroke.geometry == .number(center: center, value: 1, tip: end))
        case .highlight:
            #expect(stroke.geometry == .highlight(points))
        }
    }

    @Test("The first finish command runs once after committing the original tool",
          arguments: [CaptureAction.copy, .save, .pin, .ocr, .qrCode])
    func finishWhileDrawing(action: CaptureAction) {
        let state = selection()
        state.toggleTool(.redact)
        state.dragChanged(startLocation: center, location: center, in: bounds)
        #expect(state.requestAction(action) == nil)
        #expect(state.requestAction(.ocr) == nil)
        state.toggleTool(.arrow)
        #expect(state.activeTool == .redact)
        #expect(state.annotations.isEmpty)
        let end = CGPoint(x: 270, y: 220)
        #expect(state.endDrag(location: end, in: bounds) == action)
        #expect(state.annotations.last?.redactMode == .pixelate)
        #expect(state.annotations.last?.strokePoints == [center, end])
        #expect(state.activeTool == .arrow)
        #expect(state.endDrag(location: end, in: bounds) == nil)
        #expect(state.annotations.count == 1)
    }

    @Test("A degenerate shape cannot trigger a queued export",
          arguments: [CaptureAnnotationTool.arrow, .rectangle])
    func shortShape(tool: CaptureAnnotationTool) {
        let state = selection(withMark: true)
        let marks = state.annotations
        state.toggleTool(tool)
        state.dragChanged(startLocation: center, location: CGPoint(x: 280, y: 230), in: bounds)
        #expect(state.requestAction(.copy) == nil)
        let end = CGPoint(x: tool == .arrow ? 253 : 280, y: 202)
        #expect(state.endDrag(location: end, in: bounds) == nil)
        #expect(state.annotations == marks)
        #expect(state.drafts.isEmpty)
    }

    @Test("Leaving and re-entering the crop creates separate clipped paths with one undo",
          arguments: [CaptureAnnotationTool.freehand, .redact])
    func splitStroke(tool: CaptureAnnotationTool) {
        let state = selection(withMark: true)
        let marks = state.annotations
        state.toggleTool(tool)
        for point in [CGPoint(x: 450, y: 200), CGPoint(x: 450, y: 260)] {
            state.dragChanged(startLocation: center, location: point, in: bounds)
        }
        let end = CGPoint(x: 350, y: 260)
        state.endDrag(location: end, in: bounds)
        let paths = state.annotations.dropFirst(marks.count).compactMap(\.strokePoints)
        #expect(paths == [[center, CGPoint(x: 400, y: 200)], [CGPoint(x: 400, y: 260), end]])
        #expect(Set(state.committedPaths.keys) == Set(state.annotations.map(\.id)))
        #expect(state.undoLastAnnotation())
        #expect(state.annotations == marks)
        #expect(Set(state.committedPaths.keys) == Set(marks.map(\.id)))
        #expect(state.undoLastAnnotation())
        #expect(state.annotations.isEmpty)
        #expect(state.committedPaths.isEmpty)
    }

    @Test("A fast outside-to-outside sweep paints only its clipped segments, including mouse-up",
          arguments: [CaptureAnnotationTool.freehand, .redact])
    func crossingBetweenSamples(tool: CaptureAnnotationTool) {
        let state = selection()
        state.toggleTool(tool)
        for point in [
            CGPoint(x: 80, y: 200), CGPoint(x: 80, y: 270),
            CGPoint(x: 430, y: 270), CGPoint(x: 430, y: 180)
        ] {
            state.dragChanged(startLocation: center, location: point, in: bounds)
        }
        let initial = [center, CGPoint(x: 100, y: 200)]
        let forward = [CGPoint(x: 100, y: 270), CGPoint(x: 400, y: 270)]
        #expect(state.drafts.compactMap(\.strokePoints) == [initial, forward])
        #expect(state.requestAction(.copy) == nil)
        #expect(state.endDrag(location: CGPoint(x: 80, y: 180), in: bounds) == .copy)
        let reverse = [CGPoint(x: 400, y: 180), CGPoint(x: 100, y: 180)]
        #expect(state.annotations.compactMap(\.strokePoints) == [initial, forward, reverse])
        #expect(state.committedPaths.count == 3)
        #expect(state.undoLastAnnotation())
        #expect(state.annotations.isEmpty && state.committedPaths.isEmpty)
    }

    @Test("An outside segment touching only a corner creates no spurious redaction")
    func tangentOutside() {
        let state = selection()
        state.toggleTool(.redact)
        state.dragChanged(startLocation: center, location: CGPoint(x: 80, y: 120), in: bounds)
        let initial = state.drafts
        state.endDrag(location: CGPoint(x: 120, y: 80), in: bounds)
        #expect(state.annotations == initial)
    }
}
