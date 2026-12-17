import Foundation

/// A row title can be used as a selection source only when it represents the
/// original string verbatim. A matching snippet or a compacted prefix cannot.
public struct ClipboardInlineText: Equatable, Sendable {
    public let id: UUID
    public let text: String

    public init?(item: ClipboardItem, title: String, trait: ClipboardTextTrait) {
        if case .color = trait { return nil }
        guard item.kind == .text, !item.isTextContentTruncated,
              let text = item.textContent, !text.isEmpty,
              text.utf8.elementsEqual(title.utf8),
              !text.contains(where: \.isNewline), !text.contains("\t") else { return nil }
        id = item.id
        self.text = text
    }

    public struct Selection: Equatable, Sendable {
        public let source: ClipboardInlineText
        public let range: NSRange

        /// Validate against the item again at transfer time. Never fall back
        /// to copying the whole record if the selected row has changed.
        public func value(for item: ClipboardItem) -> String? {
            guard item.id == source.id, item.kind == .text, !item.isTextContentTruncated,
                  let text = item.textContent, text.utf8.elementsEqual(source.text.utf8),
                  let span = Range(range, in: text) else { return nil }
            return String(text[span])
        }
    }

    public func selection(_ range: NSRange) -> Selection? {
        guard range.location >= 0, range.length > 0,
              range.location <= text.utf16.count, range.length <= text.utf16.count - range.location,
              let span = Range(range, in: text),
              String.Index(span.lowerBound, within: text) != nil,
              String.Index(span.upperBound, within: text) != nil else { return nil }
        return Selection(source: self, range: range)
    }

    public var entireSelection: Selection {
        Selection(source: self, range: NSRange(location: 0, length: text.utf16.count))
    }
}
