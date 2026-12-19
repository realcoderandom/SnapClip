import AppKit
import SnapClipCore
import SwiftUI

/// The selectable preview and the temporary editor share one text view, so
/// switching modes doesn't move the user's selection or scroll position.
struct ClipboardRecognitionTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var selection: NSRange
    let query: String
    let editing: Bool
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        guard let editor = scroll.documentView as? NSTextView else { return scroll }
        editor.drawsBackground = false
        editor.isRichText = false
        editor.isEditable = false
        editor.isSelectable = true
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.font = ClipboardRowLayout.font(for: OCRCodeLayout.isCode(text) ? .code : .plain)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        editor.defaultParagraphStyle = style
        editor.textContainerInset = NSSize(width: 15, height: 9)
        editor.textContainer?.lineFragmentPadding = 0
        editor.string = text
        editor.setAccessibilityLabel(L10n.Clipboard.recognizedText)
        let matches = ClipboardSearchHighlighter.matchRanges(of: query, in: text)
        editor.setSelectedRange(NSRange(location: matches.first?.location ?? 0, length: 0))
        editor.delegate = context.coordinator
        for range in matches {
            editor.layoutManager?.addTemporaryAttribute(
                .backgroundColor, value: NSColor.systemYellow.withAlphaComponent(colorScheme == .dark ? 0.34 : 0.52),
                forCharacterRange: range
            )
        }
        Task { @MainActor [weak editor] in
            guard let editor, let window = editor.window else { return }
            window.makeFirstResponder(editor)
            if let first = matches.first { editor.scrollRangeToVisible(first) }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NSTextView, editor.isEditable != editing else { return }
        editor.isEditable = editing
        editor.setAccessibilityLabel(editing ? L10n.Vision.editableText : L10n.Clipboard.recognizedText)
        if editing { editor.window?.makeFirstResponder(editor) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text, selection: $selection) }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        @Binding var text: String
        @Binding var selection: NSRange
        private let undo = UndoManager()

        init(text: Binding<String>, selection: Binding<NSRange>) {
            _text = text
            _selection = selection
        }

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            text = editor.string
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            selection = editor.selectedRange()
        }
    }
}
