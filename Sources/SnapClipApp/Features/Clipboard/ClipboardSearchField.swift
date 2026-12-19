import AppKit
import SnapClipCore
import SwiftUI

/// Keep a real field editor so typing from the list can transfer the same key event,
/// including the beginning of an IME composition, without synthesizing text.
struct ClipboardSearchField: NSViewRepresentable {
    let state: ClipboardPanelState

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.state = state
        field.delegate = field
        let font = NSFont.systemFont(ofSize: ClipboardType.searchSize)
        field.font = font
        field.placeholderAttributedString = NSAttributedString(
            string: L10n.Clipboard.searchPlaceholder,
            attributes: [.font: font, .foregroundColor: NSColor.placeholderTextColor]
        )
        field.setAccessibilityLabel(L10n.Clipboard.searchLabel)
        field.isBordered = false
        field.focusRingType = .none
        field.drawsBackground = false
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        state.searchField = field
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        let query = state.searchQuery
        guard field.stringValue != query, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        field.stringValue = query
        if let editor = field.currentEditor() {
            if editor.string != query { editor.string = query }
            editor.selectedRange = NSRange(location: query.utf16.count, length: 0)
        }
    }

    // The accessory app has no Edit menu to forward these key equivalents.
    static func handleEditingKey(_ event: NSEvent, state: ClipboardPanelState) -> Bool {
        guard let editor = state.searchField?.currentEditor() as? NSTextView else { return false }
        let handled = handleEditingKey(event, editor: editor)
        // Undo can change the field editor without a controlTextDidChange notification.
        if handled && state.searchQuery != editor.string { state.searchQuery = editor.string }
        return handled
    }

    static func handleEditingKey(_ event: NSEvent, editor: NSTextView) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers == .command || modifiers == [.command, .shift],
              !editor.hasMarkedText(),
              let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        if key == "z" {
            guard editor.isEditable else { return false }
            if modifiers.contains(.shift) {
                editor.undoManager?.redo()
            } else {
                editor.undoManager?.undo()
            }
            return true
        }
        guard modifiers == .command else { return false }
        switch key {
        case "a": editor.selectAll(nil)
        case "x" where editor.isEditable: editor.cut(nil)
        case "c": editor.copy(nil)
        case "v" where editor.isEditable: editor.pasteAsPlainText(nil)
        default: return false
        }
        return true
    }

    final class Field: NSTextField, NSTextFieldDelegate {
        weak var state: ClipboardPanelState?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // On a cold presentation SwiftUI can mount the editor after the panel becomes key.
            guard window != nil, let state, state.isPresented else { return }
            window?.initialFirstResponder = self
            Task { @MainActor [weak self] in
                guard let self, let state = self.state, state.isPresented,
                      self.window != nil, state.searchField === self,
                      !state.isShowingQuickLook, !state.isShowingShortcutsHelp else { return }
                state.focusSearch()
            }
        }

        override func becomeFirstResponder() -> Bool {
            let focused = super.becomeFirstResponder()
            if focused { state?.isSearchFocused = true }
            return focused
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            state?.isSearchFocused = true
        }

        func controlTextDidChange(_ notification: Notification) {
            state?.searchQuery = stringValue
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            state?.isSearchFocused = false
        }
    }
}
