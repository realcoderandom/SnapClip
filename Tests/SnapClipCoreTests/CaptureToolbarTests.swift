import Carbon
import CoreGraphics
import Testing
@testable import SnapClipCore

@Suite("Screenshot toolbar and shortcuts")
struct CaptureToolbarTests {
    private let screen = CGSize(width: 1440, height: 900)
    private let mainSize = CGSize(width: 520, height: 38)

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

    @Test("Local and global capture commands agree on key codes and require exact modifiers")
    func commands() {
        for binding in CaptureKeyCommand.bindings {
            #expect(CaptureKeyCommand.match(keyCode: binding.keyCode, modifiers: binding.modifiers) == binding.command)
            for extra in [shiftKey, optionKey, controlKey, cmdKey] where UInt32(extra) != binding.modifiers {
                #expect(CaptureKeyCommand.match(keyCode: binding.keyCode, modifiers: binding.modifiers | UInt32(extra)) == nil)
            }
        }
        #expect(CaptureKeyCommand.match(keyCode: kVK_ANSI_Z, modifiers: 0) == nil)
        #expect(CaptureKeyCommand.match(keyCode: kVK_ANSI_Z, modifiers: UInt32(cmdKey)) == .undo)
        #expect(CaptureKeyCommand.match(keyCode: kVK_ANSI_KeypadEnter, modifiers: 0) == .confirm)
        #expect(CaptureKeyCommand.match(keyCode: kVK_ANSI_4, modifiers: 0) == .tool(.redact))
    }
}
