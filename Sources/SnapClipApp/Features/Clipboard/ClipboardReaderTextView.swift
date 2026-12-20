import AppKit
import SnapClipCore
import SwiftUI

/// A line anchor plus its offset keeps even a partially scrolled first line
/// stable across reopening. Never retain the document or the user's selection.
struct ClipboardReadingPosition {
    let location: Int
    let offset: CGFloat
    let atEnd: Bool
}

/// TextKit owns wrapping, selection, accessibility and scrolling. The original
/// string never changes when typography or search highlights change.
struct ClipboardReaderTextView: NSViewRepresentable {
    let state: ClipboardReaderState
    let text: String
    let fontSize: Int
    let relaxed: Bool
    let serif: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = ReaderScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let editor = ReaderTextView(frame: NSRect(origin: .zero, size: ClipboardHistoryView.defaultPanelSize))
        editor.reader = state
        editor.isEditable = false
        editor.isSelectable = true
        editor.isRichText = false
        editor.drawsBackground = false
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainerInset = NSSize(width: 38, height: 22)
        editor.layoutManager?.allowsNonContiguousLayout = true
        editor.setAccessibilityLabel(L10n.Clipboard.previewFullText)
        scroll.documentView = editor
        editor.string = text
        editor.delegate = editor
        state.editor = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? ReaderTextView else { return }
        editor.apply(.init(size: fontSize, relaxed: relaxed, serif: serif, code: state.isCode))
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: ()) {
        guard let editor = scroll.documentView as? ReaderTextView else { return }
        editor.delegate = nil
        editor.reader = nil
    }
}

private final class ReaderScrollView: NSScrollView {
    private let progress = CALayer()

    override func layout() {
        super.layout()
        guard let editor = documentView as? ReaderTextView, contentSize.width > 0 else { return }
        let inset = NSSize(width: max(38, (contentSize.width - 582) / 2), height: 22)
        if editor.textContainerInset != inset { editor.textContainerInset = inset }
        if progress.superlayer == nil {
            wantsLayer = true
            layer?.addSublayer(progress)
        }
        progress.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.55).cgColor
        updateProgress()
    }

    override func reflectScrolledClipView(_ cView: NSClipView) {
        super.reflectScrolledClipView(cView)
        updateProgress()
    }

    private func updateProgress() {
        guard let editor = documentView, progress.superlayer != nil else { return }
        let height = editor.bounds.height
        let fraction = height > contentSize.height ? min(1, editor.visibleRect.maxY / height) : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        progress.frame = CGRect(x: 0, y: isFlipped ? 0 : bounds.height - 1.5, width: bounds.width * fraction, height: 1.5)
        CATransaction.commit()
    }
}

final class ReaderTextView: NSTextView, NSTextViewDelegate {
    weak var reader: ClipboardReaderState?
    private var typography: Typography?

    struct Typography: Equatable {
        let size: Int
        let relaxed: Bool
        let serif: Bool
        let code: Bool

        func font(size: CGFloat, heading: Bool = false) -> NSFont {
            if code { return .monospacedSystemFont(ofSize: size, weight: .regular) }
            if serif, let song = NSFont(name: heading ? "STSongti-SC-Bold" : "STSongti-SC-Regular", size: size) {
                return song
            }
            return .systemFont(ofSize: size, weight: heading ? .semibold : .regular)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        Task { @MainActor [weak self] in
            guard let self, let window = self.window, let reader = self.reader else { return }
            if reader.findField?.currentEditor() == nil { window.makeFirstResponder(self) }
            if let first = reader.matches.first { self.reveal(first) }
            else if let start = reader.startLocation { self.restore(start) }
        }
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        let selected = selectedRange().length > 0
        if reader?.hasSelection != selected { reader?.hasSelection = selected }
    }

    var readingPosition: ClipboardReadingPosition? {
        guard visibleRect.minY > 1 else { return nil }
        let location = characterIndexForInsertion(at: NSPoint(x: textContainerOrigin.x + 1, y: visibleRect.minY + 5))
        guard let top = lineTop(at: location) else { return nil }
        return ClipboardReadingPosition(
            location: location, offset: top - visibleRect.minY, atEnd: bounds.maxY - visibleRect.maxY < 1
        )
    }

    private func lineTop(at location: Int) -> CGFloat? {
        guard let layoutManager, let textContainer, let textStorage,
              location >= 0, location < textStorage.length else { return nil }
        let range = NSRange(location: location, length: 1)
        layoutManager.ensureLayout(forCharacterRange: range)
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        return rect.minY + textContainerOrigin.y
    }

    private func restore(_ anchor: ClipboardReadingPosition) {
        // TextKit estimates offscreen heights when non-contiguous layout is enabled.
        // Lay out the target viewport before applying the saved line offset.
        guard let length = textStorage?.length, anchor.location < length else { return }
        if anchor.atEnd {
            scrollRangeToVisible(NSRange(location: length, length: 0))
            return
        }
        scrollRangeToVisible(NSRange(location: anchor.location, length: 1))
        guard let top = lineTop(at: anchor.location) else { return }
        scroll(NSPoint(x: 0, y: max(0, top - anchor.offset)))
    }

    func apply(_ style: Typography) {
        guard style != typography, let storage = textStorage else { return }
        let anchor = typography == nil ? nil : readingPosition
        typography = style
        let size = CGFloat(min(21, max(13, style.size))) - (style.code ? 1.5 : 0)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = size * (style.relaxed ? 0.50 : 0.25)
        paragraph.lineBreakMode = .byWordWrapping
        let all = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.setAttributes([
            .font: style.font(size: size), .paragraphStyle: paragraph, .foregroundColor: NSColor.labelColor
        ], range: all)
        // A short, standalone first paragraph can act as a heading. Do not
        // synthesize a title, strip blank lines, or introduce extra characters.
        if !style.code, let heading = Self.headingRange(in: storage.string) {
            storage.addAttribute(.font, value: style.font(size: size * 1.28, heading: true), range: heading)
        }
        storage.endEditing()
        if let anchor { restore(anchor) }
    }

    private static func headingRange(in text: String) -> NSRange? {
        let prefix = text.prefix(64)
        guard let end = prefix.firstIndex(where: \.isNewline), end > prefix.startIndex,
              prefix[prefix.index(after: end)...].first?.isNewline == true
        else { return nil }
        return NSRange(text.startIndex..<end, in: text)
    }

    func reveal(_ range: NSRange) {
        scrollRangeToVisible(range)
        needsDisplay = true
    }

    /// Paint just the visible matches. Adding one text-storage attribute per hit
    /// stalls typing on long logs and risks changing the user's selected range.
    override func draw(_ dirtyRect: NSRect) {
        if let reader, !reader.matches.isEmpty, let layoutManager, let textContainer {
            let origin = textContainerOrigin
            let rect = dirtyRect.intersection(visibleRect).offsetBy(dx: -origin.x, dy: -origin.y)
            guard !rect.isEmpty else { return super.draw(dirtyRect) }
            let glyphs = layoutManager.glyphRange(forBoundingRect: rect, in: textContainer)
            let visible = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            let matches = reader.matches
            var first = 0
            var end = matches.count
            while first < end {
                let mid = (first + end) / 2
                if NSMaxRange(matches[mid]) <= visible.location { first = mid + 1 }
                else { end = mid }
            }
            for index in first..<matches.count {
                guard matches[index].location < NSMaxRange(visible) else { break }
                let highlight = index == reader.matchIndex ? NSColor.systemOrange : NSColor.systemYellow
                highlight.withAlphaComponent(index == reader.matchIndex ? 0.65 : 0.38).setFill()
                let range = layoutManager.glyphRange(forCharacterRange: matches[index], actualCharacterRange: nil)
                layoutManager.enumerateEnclosingRects(
                    forGlyphRange: range, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                    in: textContainer
                ) { bounds, _ in
                    NSBezierPath(roundedRect: bounds.offsetBy(dx: origin.x, dy: origin.y), xRadius: 3, yRadius: 3).fill()
                }
            }
        }
        super.draw(dirtyRect)
    }
}
