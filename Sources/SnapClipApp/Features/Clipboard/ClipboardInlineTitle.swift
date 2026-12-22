import AppKit
import SnapClipCore
import SwiftUI

/// Keep the title width stable across hover, Command and native text selection.
enum ClipboardRowLayout {
    static let listInset: CGFloat = 9
    static let inset: CGFloat = 12
    static let gap: CGFloat = 11
    static let icon: CGFloat = 24
    static let height: CGFloat = 38
    static let thumbnail = CGSize(width: 84, height: height - 6)
    static let sourceMatch: CGFloat = 82
    static let slotWidth: CGFloat = 26
    static let slotGap: CGFloat = 16
    @MainActor static let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)

    @MainActor static func timeWidth(for value: String) -> CGFloat {
        // Reserve room for both selection icons, or the full localized date if wider.
        max(72, ceil((value as NSString).size(withAttributes: [.font: timeFont]).width) + 2)
    }

    // Only text eligible for inline selection or the reader uses this measurement.
    // Image thumbnails and color swatches occupy space only in their own rows.
    static func reserved(timeWidth: CGFloat, matchingSource: Bool) -> CGFloat {
        2 * inset + gap + timeWidth + slotGap + slotWidth + (matchingSource ? sourceMatch + gap : 0)
    }

    static func font(for trait: ClipboardTextTrait) -> NSFont {
        switch trait {
        case .code, .filePath: .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        default: .systemFont(ofSize: 13.5)
        }
    }

    static func requiredWidth(_ text: ClipboardInlineText?, trait: ClipboardTextTrait) -> CGFloat {
        guard let text else { return .infinity }
        return ceil((text.text as NSString).size(withAttributes: [.font: font(for: trait)]).width) + 1
    }
}

/// Measure only the resident prefix. The row cache owns this result, so a
/// selection or hover change doesn't trigger another TextKit layout.
final class ClipboardTextSummary: Equatable, Sendable {
    static let lineLimit = 4
    let characterCount: Int?
    private let text: String
    private let truncated: Bool
    private let trait: ClipboardTextTrait
    @MainActor private var measurement: (width: CGFloat, overflows: Bool)?

    init?(item: ClipboardItem, trait: ClipboardTextTrait) {
        guard item.kind == .text, trait == .plain || trait == .code,
              let text = item.textContent, !text.isEmpty else { return nil }
        self.text = text
        self.trait = trait
        truncated = item.isTextContentTruncated
        characterCount = item.fullTextCharacterCount ?? (item.isTextContentTruncated ? nil : text.count)
    }

    static func == (lhs: ClipboardTextSummary, rhs: ClipboardTextSummary) -> Bool {
        lhs === rhs || (lhs.trait == rhs.trait && lhs.truncated == rhs.truncated &&
            lhs.characterCount == rhs.characterCount && lhs.text == rhs.text)
    }

    @MainActor
    func overflows(width: CGFloat) -> Bool {
        guard width > 0 else { return false }
        if truncated { return true }
        if let measurement, measurement.width == width { return measurement.overflows }
        let string = NSAttributedString(string: text, attributes: [.font: ClipboardRowLayout.font(for: trait)])
        let overflows = Self.measure(string, width: width).end < string.length
        measurement = (width, overflows)
        return overflows
    }

    @MainActor
    static func measure(_ string: NSAttributedString, width: CGFloat) -> (end: Int, height: CGFloat) {
        let storage = NSTextStorage(attributedString: string)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = lineLimit
        container.lineBreakMode = .byWordWrapping
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let range = layout.characterRange(forGlyphRange: layout.glyphRange(for: container), actualGlyphRange: nil)
        return (NSMaxRange(range), ceil(layout.usedRect(for: container).height))
    }
}

/// Share native tracking between the active one-line title and the expanded
/// body. Only whole, untruncated one-line titles transfer a range on Return.
struct ClipboardRowText: NSViewRepresentable {
    enum Mode { case title, summary, detail }

    let text: String
    let trait: ClipboardTextTrait
    let highlights: [NSRange]
    var mode: Mode = .title
    var selection: NSRange?
    var onSelection: ((NSRange) -> Void)?
    let onClick: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    // NSTextView runs its own tracking loop. Finish native selection before
    // treating a press as a row click, so dragging never reflows the list.
    final class RowTextView: NSTextView {
        var onClick: (() -> Void)?

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            // The accessory app has no Edit menu to route Copy or Select All.
            if window?.firstResponder === self, ClipboardSearchField.handleEditingKey(event, editor: self) {
                return true
            }
            return super.performKeyEquivalent(with: event)
        }

        override func mouseDown(with event: NSEvent) {
            let wasSelecting = selectedRange().length > 0
            super.mouseDown(with: event)
            guard event.clickCount == 1, !wasSelecting, selectedRange().length == 0,
                  event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty else { return }
            onClick?()
        }
    }

    func makeNSView(context: Context) -> RowTextView {
        let view = RowTextView(frame: .zero)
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
        switch mode {
        case .title:
            view.textContainer?.maximumNumberOfLines = 1
            view.textContainer?.lineBreakMode = .byClipping
        case .summary:
            view.textContainer?.maximumNumberOfLines = ClipboardTextSummary.lineLimit
            view.textContainer?.lineBreakMode = .byTruncatingTail
        case .detail:
            view.textContainer?.lineBreakMode = .byWordWrapping
        }
        view.textContainer?.widthTracksTextView = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.delegate = context.coordinator
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RowTextView, context: Context) -> CGSize? {
        guard let font = nsView.font, let layout = nsView.layoutManager else { return nil }
        let lineHeight = ceil(layout.defaultLineHeight(for: font))
        if mode == .title {
            guard let width = proposal.width else { return nil }
            return CGSize(width: width, height: lineHeight)
        }
        if mode == .summary {
            guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
            let size = ClipboardTextSummary.measure(nsView.attributedString(), width: width)
            return CGSize(width: width, height: max(lineHeight, size.height + 1))
        }
        // Code scrolls horizontally. Other text wraps at the available column width.
        let width = trait == .code ? CGFloat.greatestFiniteMagnitude : max(1, proposal.width ?? 440)
        let bounds = nsView.attributedString().boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return CGSize(width: min(width, ceil(bounds.width) + 1), height: max(lineHeight, ceil(bounds.height) + 1))
    }

    func updateNSView(_ view: RowTextView, context: Context) {
        let coordinator = context.coordinator
        view.onClick = onClick
        coordinator.onSelection = nil
        defer { coordinator.onSelection = onSelection }
        let label = NSMutableAttributedString(string: text, attributes: [
            .font: ClipboardRowLayout.font(for: trait), .foregroundColor: NSColor.labelColor
        ])
        if mode != .title {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 3
            label.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: label.length))
        }
        for range in highlights where Range(range, in: text) != nil {
            label.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(
                colorScheme == .dark ? 0.34 : 0.52
            ), range: range)
        }
        if view.attributedString() != label {
            view.textStorage?.setAttributedString(label)
        }
        guard mode == .title else { return }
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

    static func dismantleNSView(_ view: RowTextView, coordinator: Coordinator) {
        view.onClick = nil
        coordinator.onSelection = nil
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
