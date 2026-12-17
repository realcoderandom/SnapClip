import AppKit
import Carbon
import SnapClipCore
import SwiftUI

struct CaptureLabelField: NSViewRepresentable {
    let draft: CaptureLabelDraft
    let editor: CaptureAnnotationEditor

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        let view = CaptureLabelTextView(frame: CGRect(origin: .zero, size: draft.frame.size))
        view.isRichText = false
        view.importsGraphics = false
        view.drawsBackground = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainerInset = CGSize(width: CaptureTextLayout.inset, height: CaptureTextLayout.inset)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        view.textContainer?.containerSize = CGSize(width: draft.frame.width, height: .greatestFiniteMagnitude)
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.string = draft.text
        view.apply(draft.style)
        view.editor = editor
        view.draftID = draft.id
        view.numberOnly = draft.isNumber
        view.setAccessibilityLabel(draft.isNumber ? L10n.Capture.number : L10n.Capture.labelInput)
        scroll.documentView = view
        DispatchQueue.main.async { [weak view] in
            guard let view, view.editor?.input?.id == view.draftID else { return }
            view.window?.makeFirstResponder(view)
            if view.numberOnly { view.selectAll(nil) }
            else { view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0)) }
        }
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        guard let text = view.documentView as? CaptureLabelTextView else { return }
        text.apply(draft.style)
    }
}

final class CaptureLabelTextView: NSTextView {
    private let typingUndoManager = UndoManager()
    override var undoManager: UndoManager? { typingUndoManager }

    weak var editor: CaptureAnnotationEditor?
    var draftID: UUID?
    var numberOnly = false
    private var style: CaptureMarkupStyle?

    func apply(_ style: CaptureMarkupStyle) {
        guard self.style != style, !hasMarkedText() else { return }
        self.style = style
        let attributes = CaptureTextLayout.attributes(style)
        textStorage?.setAttributes(attributes, range: NSRange(location: 0, length: string.utf16.count))
        typingAttributes = attributes
        insertionPointColor = NSColor(cgColor: style.color.cgColor) ?? .labelColor
    }

    override func didChangeText() {
        super.didChangeText()
        if editor?.input?.id == draftID { editor?.type(string) }
    }

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        if numberOnly, let replacementString {
            let next = (string as NSString).replacingCharacters(in: affectedCharRange, with: replacementString)
            guard next.isEmpty || style?.numberStyle.value(for: next) != nil else { return false }
        }
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() {
            if event.keyCode == kVK_Escape {
                editor?.finishInput(commit: false)
                return
            }
            if numberOnly && (event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter) {
                editor?.finishInput(commit: true)
                return
            }
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch Int(event.keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if hasMarkedText() { unmarkText() }
            editor?.finishInput(commit: true)
        case kVK_ANSI_A: selectAll(nil)
        case kVK_ANSI_C: copy(nil)
        case kVK_ANSI_X: cut(nil)
        case kVK_ANSI_V: pasteAsPlainText(nil)
        case kVK_ANSI_Z:
            if event.modifierFlags.contains(.shift) { undoManager?.redo() }
            else { undoManager?.undo() }
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}
