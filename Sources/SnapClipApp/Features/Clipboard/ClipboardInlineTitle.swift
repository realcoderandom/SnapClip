import AppKit
import SnapClipCore
import SwiftUI

/// Keep the text column fixed when the timestamp and shortcut give way to buttons.
enum ClipboardRowLayout {
    static let inset: CGFloat = 8
    static let gap: CGFloat = 9
    static let icon: CGFloat = 26
    static let source: CGFloat = 82
    static let actions: CGFloat = 132
    static let titleInset = inset + icon + gap
    static let reserved = titleInset + source + actions + inset + 2 * gap

    static func font(for trait: ClipboardTextTrait) -> NSFont {
        trait == .code ? .monospacedSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 13.5)
    }

    static func requiredWidth(_ text: ClipboardInlineText?, trait: ClipboardTextTrait) -> CGFloat {
        guard let text else { return .infinity }
        return ceil((text.text as NSString).size(withAttributes: [.font: font(for: trait)]).width) + 1
    }
}

/// Only the active, fully visible title needs a native text view. Its range
/// remains owned by the history panel, including when the lazy row is recycled.
struct ClipboardInlineTitle: NSViewRepresentable {
    let source: ClipboardInlineText
    let trait: ClipboardTextTrait
    let highlights: [NSRange]
    let selection: NSRange?
    let onSelection: (NSRange) -> Void

    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView(frame: .zero)
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.drawsBackground = false
        view.selectedTextAttributes = [
            .backgroundColor: NSColor.selectedContentBackgroundColor,
            .foregroundColor: NSColor.alternateSelectedControlTextColor
        ]
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.maximumNumberOfLines = 1
        view.textContainer?.lineBreakMode = .byClipping
        view.textContainer?.widthTracksTextView = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.delegate = context.coordinator
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, let font = nsView.font, let layout = nsView.layoutManager else { return nil }
        return CGSize(width: width, height: ceil(layout.defaultLineHeight(for: font)))
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onSelection = nil
        defer { coordinator.onSelection = onSelection }
        let label = NSMutableAttributedString(string: source.text, attributes: [
            .font: ClipboardRowLayout.font(for: trait), .foregroundColor: NSColor.labelColor
        ])
        for range in highlights where Range(range, in: source.text) != nil {
            label.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(
                colorScheme == .dark ? 0.34 : 0.52
            ), range: range)
        }
        if view.attributedString() != label {
            view.textStorage?.setAttributedString(label)
        }
        if let selection {
            guard view.selectedRange() != selection else { return }
            view.setSelectedRange(selection)
            if let window = view.window, window.firstResponder !== view {
                window.makeFirstResponder(view)
            }
        } else if view.selectedRange().length > 0 {
            view.setSelectedRange(NSRange(location: 0, length: 0))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var onSelection: ((NSRange) -> Void)?

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            onSelection?(view.selectedRange())
        }
    }
}
