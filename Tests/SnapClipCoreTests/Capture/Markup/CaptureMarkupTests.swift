import Carbon
import CoreGraphics
import Foundation
import Testing
@testable import SnapClipCore

extension CaptureSelectionState {
    func pressEditingKey(_ key: Int, modifiers: Int = 0) throws {
        let command = try #require(CaptureKeyCommand.match(keyCode: key, modifiers: UInt32(modifiers)))
        try #require(handleEditingCommand(command))
    }
}

@Suite("Screenshot markup editing")
@MainActor
struct CaptureMarkupTests {
    private let screen = CGSize(width: 800, height: 600)
    private let crop = CGRect(x: 30, y: 50, width: 600, height: 400)
    private let a = CGPoint(x: 100, y: 100)
    private let b = CGPoint(x: 240, y: 170)

    private func selection(defaults: UserDefaults? = nil) -> CaptureSelectionState {
        let state = CaptureSelectionState(defaults: defaults)
        state.selectWindow(CapturedWindowInfo(id: 1, frameInDisplay: crop, ownerName: "Test"))
        return state
    }

    private func drag(_ state: CaptureSelectionState, _ from: CGPoint, to end: CGPoint? = nil,
                      shift: Bool = false, clicks: Int = 1) {
        state.clickCount = clicks
        state.shiftHeld = shift
        state.dragChanged(startLocation: from, location: end ?? from, in: screen)
        state.endDrag(location: end ?? from, in: screen)
        state.shiftHeld = false
        state.clickCount = 1
    }

    @Test("Draft text is temporary, accepts multiple lines, and commits before export",
          arguments: [CaptureAction.copy, .pin, .save, .ocr, .qrCode])
    func text(action: CaptureAction) throws {
        let state = selection()
        var editing: [Bool] = []
        state.editor.onEditingChanged = { editing.append($0) }
        try state.pressEditingKey(kVK_ANSI_T)
        drag(state, a)
        let initial = try #require(state.editor.input)
        state.editor.type("操作说明\n第二行 123 😊")
        state.updateStyle { $0.bold = true; $0.fontSize = 24 }
        let draft = try #require(state.editor.input)
        #expect(draft.frame.height > initial.frame.height)
        #expect(state.annotations.isEmpty)
        #expect(state.requestAction(action) == crop)
        #expect(state.editor.input == nil)
        #expect(editing == [true, false])
        let text = try #require(state.editor.selectedItem)
        #expect(text.style.bold && text.style.fontSize == 24)
        #expect(text.geometry == .text(draft.frame, draft.text))

        drag(state, a, clicks: 2)
        state.editor.type("取消")
        #expect(state.handleEscape())
        #expect(state.annotations == [text])
        drag(state, a, clicks: 2)
        state.editor.type("修订")
        state.editor.finishInput(commit: true)
        #expect(state.annotations.count == 1)
        #expect(state.annotations.first?.id == text.id)
        #expect(state.annotations != [text])
        #expect(state.undoLastAnnotation())
        #expect(state.annotations == [text])
        #expect(state.undoLastAnnotation())
        #expect(state.annotations.isEmpty)
    }

    @Test("A click near the crop edge fits the text inside and empty drafts leave no history")
    func textAtEdge() throws {
        let state = selection()
        state.toggleTool(.text)
        let edge = CGPoint(x: crop.maxX - 3, y: crop.maxY - 3)
        drag(state, edge)
        state.editor.type("   \n")
        state.editor.finishInput(commit: true)
        #expect(!state.editor.canUndo && state.annotations.isEmpty)
        state.toggleTool(.text)
        drag(state, edge)
        state.editor.type("1\n2")
        state.editor.finishInput(commit: true)
        let frame = try #require(state.editor.selectedItem?.bounds)
        #expect(crop.contains(frame))
        state.editor.nudge(dx: -1, dy: -10, in: crop)
        #expect(state.editor.selectedBounds == frame.offsetBy(dx: -1, dy: -10))
        state.updateStyle { $0.fontSize = 72 }
        #expect(crop.contains(state.editor.selectedBounds))
    }

    @Test("Numbering supports custom starts, undo, reset, pointers and editing in place")
    func numbering() throws {
        let state = selection()
        let editor = state.editor
        state.toggleTool(.number)
        editor.setNumber(26)
        state.updateStyle { $0.numberStyle = .letters }
        drag(state, a, to: b)
        #expect(state.annotations.first?.geometry == .number(center: a, value: 26, tip: b))
        #expect(state.style.numberStyle.label(editor.nextNumber) == "AA")
        drag(state, CGPoint(x: 300, y: 200))
        #expect(editor.nextNumber == 28)
        #expect(editor.undo())
        #expect(editor.nextNumber == 27 && state.annotations.count == 1)
        editor.redo()
        #expect(editor.nextNumber == 28)
        editor.setNumber(1)
        #expect(editor.nextNumber == 1)
        drag(state, a)
        #expect(state.annotations.count == 2 && editor.hasSelection)
        drag(state, a, clicks: 2)
        #expect(editor.input?.isNumber == true)
        #expect(editor.input?.text == "Z")
        editor.type("ap")
        editor.finishInput(commit: true)
        #expect(editor.selectedItem?.geometry == .number(center: a, value: 42, tip: b))
        #expect(editor.nextNumber == 1)
        editor.clear()
        #expect(editor.items.isEmpty && editor.nextNumber == 1)
        #expect(editor.undo())
        #expect(editor.items.count == 2)
    }

    @Test("Re-editing a duplicate selects its group and leaves the original untouched",
          arguments: [CaptureAnnotationTool.number, .text])
    func duplicateLabel(tool: CaptureAnnotationTool) throws {
        let state = selection()
        let editor = state.editor
        state.toggleTool(tool)
        drag(state, a)
        if tool == .text {
            editor.type("Original")
            editor.finishInput(commit: true)
        }
        try state.pressEditingKey(kVK_ANSI_A, modifiers: cmdKey)
        let original = try #require(editor.selectedItem)
        try state.pressEditingKey(kVK_ANSI_D, modifiers: cmdKey)
        let duplicate = try #require(editor.selectedItem)
        state.editLabel(duplicate)
        editor.type("12")
        editor.finishInput(commit: true)
        #expect(editor.selectedItem?.id == duplicate.id)
        #expect(!editor.selectedBounds.isNull)
        try state.pressEditingKey(kVK_Delete)
        #expect(editor.items == [original])
    }

    @Test("Shift constrains shapes and snapping follows the fixed line endpoint")
    func constraints() throws {
        let state = selection()
        state.toggleTool(.ellipse)
        drag(state, a, to: b, shift: true)
        let ellipse = try #require(state.annotations.first)
        #expect(ellipse.bounds == CGRect(x: 100, y: 100, width: 140, height: 140))
        #expect(state.editor.hit(at: CGPoint(x: 170, y: 100)) == ellipse)
        #expect(state.editor.hit(at: a) == nil)
        state.toggleTool(.line)
        let end = CGPoint(x: 260, y: 100)
        drag(state, a, to: CGPoint(x: 260, y: 121), shift: true)
        #expect(state.annotations.last?.geometry == .line(a, end))
        state.selectTool()
        drag(state, CGPoint(x: 180, y: 100))
        #expect(state.editor.selectedItem?.tool == .line)
        drag(state, end, to: CGPoint(x: 230, y: 240), shift: true)
        #expect(state.annotations.last?.geometry == .line(a, CGPoint(x: 235, y: 235)))
        #expect(state.undoLastAnnotation())
        #expect(state.annotations.last?.geometry == .line(a, end))
        state.toggleTool(.highlight)
        drag(state, a, to: CGPoint(x: 260, y: 121), shift: true)
        #expect(state.annotations.last?.geometry == .highlight([a, end]))
    }

    @Test("Resize, move and cancel change only the object and each gesture has one undo")
    func transform() throws {
        let state = selection()
        state.toggleTool(.rectangle)
        drag(state, a, to: b)
        let saved = state.annotations
        state.selectTool()
        drag(state, a)
        let larger = CGRect(x: 100, y: 100, width: 200, height: 150)
        drag(state, b, to: CGPoint(x: larger.maxX, y: larger.maxY))
        #expect(state.editor.selectedBounds == larger)
        let middle = CGPoint(x: larger.midX, y: larger.midY)
        state.dragChanged(startLocation: middle, location: b, in: screen)
        #expect(state.dragMode == .editing)
        #expect(state.editor.selectedBounds != larger)
        #expect(state.handleEscape())
        state.endDrag(location: b, in: screen)
        #expect(state.editor.selectedBounds == larger)
        #expect(state.finalizedRect == crop)
        #expect(state.undoLastAnnotation())
        #expect(state.annotations == saved)
        state.editor.nudge(dx: -9999, dy: 1, in: crop)
        #expect(state.editor.selectedBounds.origin == CGPoint(x: crop.minX, y: a.y + 1))
        #expect(!state.editor.canRedo)
    }

    @Test("Multi-select style edits, duplication, layers, deletion and clear are reversible")
    func groups() throws {
        let state = selection()
        state.toggleTool(.rectangle)
        state.updateStyle { $0.filled = true }
        drag(state, a, to: b)
        let x = CGPoint(x: 200, y: 130)
        let y = CGPoint(x: 350, y: 190)
        drag(state, x, to: y)
        let editor = state.editor
        let ordered = editor.items
        try state.pressEditingKey(kVK_Tab)
        #expect(state.toolbarHidden)
        try state.pressEditingKey(kVK_ANSI_V)
        #expect(!state.toolbarHidden)
        drag(state, a)
        editor.reorder(front: true)
        #expect(editor.hit(at: x) == ordered.first)
        editor.reorder(front: false)
        #expect(editor.items == ordered)
        drag(state, y, shift: true)
        #expect(editor.selected.count == 2)
        state.updateStyle { $0.rounded = true; $0.color = .black }
        #expect(editor.items.allSatisfy { $0.style.rounded && $0.style.color == .black })
        #expect(editor.undo())
        #expect(editor.items == ordered)
        editor.duplicate(in: crop)
        #expect(editor.items.count == 4 && editor.selected.count == 2)
        #expect(Set(editor.items.map(\.id)).count == 4)
        #expect(editor.selection.first?.bounds == ordered.first?.bounds.offsetBy(dx: 12, dy: 12))
        editor.deleteSelected()
        #expect(editor.items == ordered && !editor.hasSelection)
        editor.selectAll()
        #expect(editor.selected.count == 2)
        editor.clear()
        #expect(editor.items.isEmpty && editor.paths.isEmpty)
        #expect(editor.undo())
        #expect(editor.items == ordered)
    }

    @Test("Clipped brush sections stay together during style edits, duplicate, delete and redo",
          arguments: [CaptureAnnotationTool.highlight, .freehand, .redact])
    func splitStroke(tool: CaptureAnnotationTool) {
        let state = selection()
        state.toggleTool(tool)
        state.dragChanged(startLocation: a, location: CGPoint(x: 690, y: 100), in: screen)
        state.dragChanged(startLocation: a, location: CGPoint(x: 690, y: 150), in: screen)
        state.endDrag(location: CGPoint(x: 200, y: 150), in: screen)
        state.selectTool()
        drag(state, CGPoint(x: 200, y: 100))
        let editor = state.editor
        #expect(editor.selected.count == 1 && editor.selection.count == 2)
        state.updateStyle { $0.width = 38 }
        #expect(editor.selection.allSatisfy { $0.style.width == 38 })
        editor.duplicate(in: crop)
        #expect(editor.paths.count == 4)
        editor.deleteSelected()
        #expect(editor.paths.count == 2 && editor.items.count == 2)
        #expect(editor.undo())
        #expect(editor.paths.count == 4)
        editor.redo()
        #expect(editor.paths.count == 2)
    }

    @Test("A mixed selection shares color without changing any object's width or effect")
    func mixedSelection() {
        let state = selection()
        state.toggleTool(.arrow)
        drag(state, a, to: b)
        state.toggleTool(.number)
        drag(state, CGPoint(x: 400, y: 330))
        let original = state.annotations
        state.selectTool()
        state.editor.selectAll()
        #expect(state.sharesOnlyColor)
        state.selectedColor = .green
        #expect(state.annotations.allSatisfy { $0.style.color == .green })
        #expect(state.annotations.map(\.style.width) == original.map(\.style.width))
        #expect(state.undoLastAnnotation())
        #expect(state.annotations == original)
        state.toggleTool(.redact)
        drag(state, b)
        state.selectTool()
        state.editor.selectAll()
        #expect(!state.sharesOnlyColor)
    }

    @Test("Only per-tool preferences and recent colors persist across sessions")
    func persistence() throws {
        let suite = "CaptureMarkupTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = selection(defaults: defaults)
        first.toggleTool(.arrow)
        first.updateStyle { $0.doubleArrow = true; $0.color = .custom(0xabcdef) }
        drag(first, a, to: b)
        first.selectedColor = .custom(0x123456)
        #expect(first.annotations.first?.style.color == .custom(0xabcdef))
        first.toggleTool(.redact)
        first.updateStyle { $0.box = true; $0.effect = nil }
        drag(first, a, to: b)
        #expect(first.annotations.last?.geometry == .redactBox(CGRect(x: 100, y: 100, width: 140, height: 70)))
        let second = selection(defaults: defaults)
        #expect(second.annotations.isEmpty && !second.editor.canUndo)
        second.toggleTool(.arrow)
        #expect(second.style.doubleArrow && second.style.color == .custom(0x123456))
        #expect(second.recentColors == [.custom(0x123456), .custom(0xabcdef)])
        second.toggleTool(.redact)
        #expect(second.style.box && second.style.effect == nil && second.style.color == .black)
        second.toggleTool(.highlight)
        #expect(second.style.opacity == 0.4 && second.style.color == .yellow)
    }
}
