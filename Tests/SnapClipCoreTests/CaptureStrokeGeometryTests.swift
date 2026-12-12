import CoreGraphics
import Testing
@testable import SnapClipCore

@Suite("Incremental screenshot strokes")
@MainActor
struct CaptureStrokeGeometryTests {
    /// Mirrors the export renderer's single continuous quadratic path.
    private func referencePath(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        path.move(to: points[0])
        if points.count > 2 {
            for i in 1..<(points.count - 1) {
                let a = points[i], b = points[i + 1]
                path.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
            }
        }
        if points.count > 1 { path.addLine(to: points[points.count - 1]) }
        return path
    }

    @Test("A sharp reversal keeps the redaction tip while freehand retains its smooth curve",
          arguments: [CaptureAnnotationTool.freehand, .redact])
    func reversal(tool: CaptureAnnotationTool) throws {
        let state = CaptureSelectionState()
        let screen = CGSize(width: 400, height: 300)
        state.selectWindow(CapturedWindowInfo(
            id: 1, frameInDisplay: CGRect(origin: .zero, size: screen), ownerName: "Preview"
        ))
        state.toggleTool(tool)
        let start = CGPoint(x: 120, y: 120)
        let turn = CGPoint(x: 350, y: 120)
        state.dragChanged(startLocation: start, location: turn, in: screen)
        state.dragChanged(startLocation: start, location: start, in: screen)
        let id = try #require(state.previewDrafts.first?.id)
        let preview = try #require(state.draftPaths[id]?.path)
        if tool == .redact {
            #expect(preview.boundingBoxOfPath.maxX == turn.x)
        } else {
            #expect(preview == referencePath([start, turn, start]))
        }
        state.endDrag(location: start, in: screen)
        #expect(state.committedPaths[id]?.path == preview)
    }

    @Test("The active stroke reuses frozen pieces and commits all samples, including mouse-up",
          arguments: [CaptureAnnotationTool.freehand, .redact])
    func longStroke(tool: CaptureAnnotationTool) throws {
        let state = CaptureSelectionState()
        let screen = CGSize(width: 3840, height: 2160)
        state.selectWindow(CapturedWindowInfo(
            id: 1, frameInDisplay: CGRect(origin: .zero, size: screen), ownerName: "Preview"
        ))
        state.selectedStrokeSize = .small
        state.selectedBrushSize = .large
        state.toggleTool(tool)
        let start = CGPoint(x: 80, y: 100)
        state.dragChanged(startLocation: start, location: start, in: screen)
        let id = try #require(state.previewDrafts.first?.id)
        let dot = try #require(state.draftPaths[id])
        let width = tool == .freehand ? CaptureStrokeSize.small.strokeWidth : CaptureStrokeSize.large.redactBrushWidth
        let padding = width / 2 + 2
        #expect(dot.bounds == CGRect(origin: start, size: .zero).insetBy(dx: -padding, dy: -padding))

        var samples = [start]
        var firstPiece: CGPath?
        for i in 1...1024 {
            let location = CGPoint(x: 80 + i * 3, y: 100 + (i % 11) * 4)
            state.dragChanged(startLocation: start, location: location, in: screen)
            samples.append(location)
            guard [1, 2, 128, 129, 130, 257, 1024].contains(i) else { continue }
            let geometry = try #require(state.draftPaths[id])
            #expect(geometry.path == referencePath(samples))
            #expect(state.previewDrafts.first?.strokePoints == [start, location])
            #expect(state.drafts.first?.strokePoints == samples)
            var pieces = [CGPath]()
            geometry.forEachPath { pieces.append($0) }
            if let firstPiece {
                #expect(firstPiece === pieces.first)
            } else if pieces.count > 1 {
                firstPiece = pieces.first
            }
        }
        #expect(firstPiece != nil)
        let last = try #require(samples.last)
        let final = CGPoint(x: last.x + 0.25, y: last.y)
        samples.append(final)
        state.endDrag(location: final, in: screen)
        #expect(state.annotations.first?.strokePoints == samples)
        #expect(state.previewDrafts.isEmpty && state.draftPaths.isEmpty)
        let cached = try #require(state.committedPaths[id])
        let outer = CGRect(x: start.x, y: start.y, width: final.x - start.x, height: 40)
        #expect(cached.bounds == outer.insetBy(dx: -padding, dy: -padding))
        #expect(cached.path == referencePath(samples))
        #expect(cached.path === cached.path)
        var pieces = 0
        cached.forEachPath { _ in pieces += 1 }
        #expect(pieces == 1)
    }
}
