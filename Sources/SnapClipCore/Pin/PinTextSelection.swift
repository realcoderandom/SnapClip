public enum PinTextSelection {
    /// Map the selection by position, since identical words can occur on different lines.
    public static func copyText(
        selected: String, ranges: [Range<String.Index>], in source: String, formatted: String
    ) -> String {
        let range = ranges.first ?? source.startIndex..<source.endIndex
        guard ranges.count <= 1, !ranges.isEmpty || selected == source,
              range.upperBound <= source.endIndex,
              String.Index(range.lowerBound, within: source) != nil,
              String.Index(range.upperBound, within: source) != nil,
              var start = selected.firstIndex(where: { !$0.isWhitespace }),
              let end = selected.lastIndex(where: { !$0.isWhitespace }) else { return selected }

        // Only whitespace may change. Check the whole transcript, including text
        // before and after the selection, so a stale layout cannot shift the range.
        var positions = formatted.indices.lazy.filter { !formatted[$0].isWhitespace }.makeIterator()
        var characters = selected.lazy.filter { !$0.isWhitespace }.makeIterator()
        var first: String.Index?
        var last: String.Index?
        for index in source.indices where !source[index].isWhitespace {
            guard let position = positions.next(), formatted[position] == source[index] else { return selected }
            if range.contains(index) {
                guard characters.next() == source[index] else { return selected }
                if first == nil { first = position }
                last = position
            }
        }
        guard positions.next() == nil, characters.next() == nil, var first, let last else { return selected }
        if range == source.startIndex..<source.endIndex { return formatted }

        // Include indentation only when the first selected line is complete.
        func lineStart(in text: String, at index: String.Index) -> String.Index {
            text[..<index].lastIndex(where: \.isNewline).map { text.index(after: $0) } ?? text.startIndex
        }
        let indent = lineStart(in: formatted, at: first)
        let reachesEnd = formatted[first...last].contains(where: \.isNewline)
            || formatted[formatted.index(after: last)...].prefix(while: { !$0.isNewline }).allSatisfy(\.isWhitespace)
        if reachesEnd, formatted[indent..<first].allSatisfy(\.isWhitespace) {
            first = indent
            start = lineStart(in: selected, at: start)
        }
        var result = selected
        result.replaceSubrange(start...end, with: formatted[first...last])
        return result
    }
}
