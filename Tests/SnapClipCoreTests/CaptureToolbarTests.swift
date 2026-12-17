import Carbon
import CoreGraphics
import Testing
@testable import SnapClipCore

@Suite("Screenshot toolbar and shortcuts")
struct CaptureToolbarTests {
    private let screen = CGSize(width: 1440, height: 900)
    private let mainSize = CGSize(width: 520, height: 38)

    @Test("Only stack when the tools and margins do not fit",
          arguments: [266, 300, 320, 390, 561, 562, 563, 1440])
    func toolbarWidths(width: Int) {
        let screen = CGSize(width: width, height: 320)
        let bounds = CGRect(origin: .zero, size: screen)
        for inside in [false, true] {
            let selection = inside ? bounds : CGRect(x: 28, y: 20, width: 80, height: 50)
            let placement = CaptureSelectionGeometry.toolbarLayout(for: selection, in: screen)
            let singleWidth = 546
            let stacked = width < singleWidth + 16
            #expect(placement.inside == inside)
            #expect(placement.stacked == stacked)
            #expect(placement.mainSize == CGSize(width: stacked ? 250 : singleWidth, height: stacked ? 75 : 38))
            #expect(placement.frame.width == placement.mainSize.width)
            #expect(placement.frame.height >= placement.mainSize.height + 40)
            #expect(bounds.insetBy(dx: 8, dy: 8).contains(placement.frame))
        }
    }

    @Test("Shrinking a full-height crop can immediately move the single row outside")
    func narrowerAfterLeavingFullSelection() {
        let screen = CGSize(width: 562, height: 260)
        var selection = CGRect(origin: .zero, size: screen)
        let full = CaptureSelectionGeometry.toolbarLayout(for: selection, in: screen)
        #expect(full.inside && !full.stacked)
        selection.size.height = 164
        let below = CaptureSelectionGeometry.toolbarLayout(for: selection, in: screen, alternateCorner: true)
        #expect(!below.inside && !below.stacked && !below.optionsAbove)
        #expect(below.frame.minY == selection.maxY + 8)
        selection.origin.y = 96
        let above = CaptureSelectionGeometry.toolbarLayout(for: selection, in: screen)
        #expect(!above.inside && !above.stacked && above.optionsAbove)
        #expect(above.frame.maxY == selection.minY - 8)
    }

    @Test("A second row always fits on the chosen side without moving the main bar")
    func optionsNearBottom() {
        let selection = CGRect(x: 200, y: 180, width: 480, height: 650)
        let placement = CaptureSelectionGeometry.toolbarLayout(for: selection, mainSize: mainSize, in: screen)
        #expect(placement.optionsAbove && !placement.inside)
        #expect(placement.frame.maxY == selection.minY - 8)
        #expect(placement.frame.maxX == selection.maxX)
        #expect(placement.frame.height >= mainSize.height + 38)
        let higher = selection.offsetBy(dx: 0, dy: -100)
        let below = CaptureSelectionGeometry.toolbarLayout(
            for: higher, mainSize: mainSize, in: screen, alternateCorner: true
        )
        #expect(!below.optionsAbove && !below.inside)
        #expect(below.frame.minY == higher.maxY + 8)
    }

    @Test("Full-height selections have two accessible toolbar positions", arguments: [
        CGSize(width: 1440, height: 900), CGSize(width: 390, height: 260)
    ])
    func fullScreen(size: CGSize) {
        let selection = CGRect(origin: .zero, size: size)
        let original = CaptureSelectionGeometry.toolbarLayout(for: selection, mainSize: mainSize, in: size)
        let moved = CaptureSelectionGeometry.toolbarLayout(
            for: selection, mainSize: mainSize, in: size, alternateCorner: true
        )
        #expect(original.inside && original.optionsAbove)
        #expect(moved.inside && !moved.optionsAbove)
        #expect(!original.frame.intersects(moved.frame))
        for frame in [original.frame, moved.frame] {
            #expect(selection.insetBy(dx: 8, dy: 8).contains(frame))
        }
    }

    @Test("Toolbar follows the crop only at release and the brush cursor matches the accepted area")
    @MainActor
    func frozenAnchor() {
        let state = CaptureSelectionState()
        let rect = CGRect(x: 100, y: 100, width: 300, height: 200)
        state.selectWindow(CapturedWindowInfo(id: 1, frameInDisplay: rect, ownerName: "Preview"))
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let target = CGPoint(x: 700, y: 400)
        state.dragChanged(startLocation: center, location: target, in: screen)
        #expect(state.toolbarAnchor == rect && state.activeRect != rect)
        state.endDrag(location: target, in: screen)
        #expect(state.toolbarAnchor == state.activeRect && state.toolbarAnchor != rect)
        #expect(!state.canBeginAnnotation(at: target))
        state.toggleTool(.redact)
        for point in [target, .zero] {
            let accepted = state.canBeginAnnotation(at: point)
            #expect(accepted == (point == target))
            state.dragChanged(startLocation: point, location: point, in: screen)
            #expect((state.dragMode == .annotating) == accepted)
            state.endDrag(location: point, in: screen)
        }
    }

    @Test("Dragging the toolbar keeps both rows inside the screen margins")
    func moveToolbar() {
        for width in [320, 800] {
            let size = CGSize(width: width, height: 600)
            let crop = CGRect(x: 20, y: 20, width: 200, height: 120)
            let layout = CaptureSelectionGeometry.toolbarLayout(for: crop, in: size)
            let upper = layout.moved(to: CGPoint(x: -100, y: -100), in: size, crop: crop)
            #expect(upper.frame.origin == CGPoint(x: 8, y: 8) && upper.inside)
            let lower = layout.moved(to: CGPoint(x: 800, y: 600), in: size, crop: crop)
            #expect(lower.frame.maxX == size.width - 8 && lower.frame.maxY == 592)
            #expect(lower.frame.size == layout.frame.size && !lower.inside)
        }
    }

    @Test("Local and global capture commands agree on key codes and require exact modifiers")
    func commands() {
        for binding in CaptureKeyCommand.bindings {
            #expect(CaptureKeyCommand.match(keyCode: binding.keyCode, modifiers: binding.modifiers) == binding.command)
            for extra in [shiftKey, optionKey, controlKey, cmdKey] {
                let modifiers = binding.modifiers | UInt32(extra)
                if modifiers == binding.modifiers { continue }
                let expected: CaptureKeyCommand? = binding.command == .undo && extra == shiftKey ? .redo : nil
                #expect(CaptureKeyCommand.match(keyCode: binding.keyCode, modifiers: modifiers) == expected)
            }
        }
        #expect(CaptureKeyCommand.match(keyCode: kVK_ANSI_Z, modifiers: 0) == nil)
        #expect(CaptureKeyCommand.match(keyCode: kVK_ANSI_Z, modifiers: UInt32(cmdKey)) == .undo)
        #expect(CaptureKeyCommand.match(keyCode: kVK_ANSI_KeypadEnter, modifiers: 0) == .confirm)
        #expect(CaptureKeyCommand.match(keyCode: kVK_ANSI_O, modifiers: 0) == .ocr)
        #expect(CaptureKeyCommand.match(keyCode: kVK_ANSI_Q, modifiers: 0) == .qrCode)
        #expect(CaptureKeyCommand.match(keyCode: kVK_ANSI_Q, modifiers: UInt32(cmdKey)) == nil)
        #expect(CaptureKeyCommand.match(keyCode: kVK_Escape, modifiers: 0) == .escape)
        #expect(CaptureKeyCommand.match(keyCode: kVK_ANSI_4, modifiers: 0) == .tool(.redact))
        #expect(CaptureKeyCommand.match(keyCode: kVK_ANSI_T, modifiers: 0) == .tool(.text))
        #expect(CaptureKeyCommand.match(keyCode: kVK_ANSI_Z, modifiers: UInt32(cmdKey | shiftKey)) == .redo)
        #expect(CaptureKeyCommand.match(keyCode: kVK_ANSI_D, modifiers: UInt32(cmdKey)) == .duplicate)
        #expect(CaptureKeyCommand.match(keyCode: kVK_Tab, modifiers: 0) == .toggleToolbar)
        #expect(CaptureKeyCommand.match(keyCode: kVK_ANSI_V, modifiers: 0) == .select)
    }
}
