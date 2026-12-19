import Foundation

/// Semantic hints derived from clipboard text, used to pick a specialised preview and
/// quick actions (colour swatch, mail, call, reveal in Finder, monospaced code…).
public enum ClipboardTextTrait: Equatable, Sendable {
    case color(ClipboardColorValue)
    case email(String)
    case phone(String)
    case filePath(String)
    case code
    case plain
}

public struct ClipboardColorValue: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public var hexString: String {
        let r = Int((red * 255).rounded())
        let g = Int((green * 255).rounded())
        let b = Int((blue * 255).rounded())
        if alpha < 0.999 {
            let a = Int((alpha * 255).rounded())
            return String(format: "#%02X%02X%02X%02X", r, g, b, a)
        }
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    public var rgbString: String {
        let r = Int((red * 255).rounded())
        let g = Int((green * 255).rounded())
        let b = Int((blue * 255).rounded())
        if alpha < 0.999 {
            return "rgba(\(r), \(g), \(b), \(String(format: "%.2f", alpha)))"
        }
        return "rgb(\(r), \(g), \(b))"
    }
}

public enum ClipboardTextInspector {
    /// Classifies clipboard text purely in memory without touching the filesystem.
    /// File-path candidates are returned as `.plain` until verified asynchronously.
    public static func fastTrait(for text: String) -> ClipboardTextTrait {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .plain }
        return shortTextTrait(trimmed) ?? (looksLikeCode(text) ? .code : .plain)
    }

    /// Returns a normalized local path candidate if `text` looks like a single-line file path,
    /// without touching the filesystem.
    public static func candidateFilePath(for text: String) -> String? {
        pathCandidate(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Classifies a clipboard text. Cheap enough to run for every visible row.
    public static func trait(
        for text: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> ClipboardTextTrait {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .plain }

        if let trait = shortTextTrait(trimmed) { return trait }
        if let path = pathCandidate(trimmed), fileExists(path) {
            return .filePath(path)
        }
        return looksLikeCode(text) ? .code : .plain
    }

    private static func shortTextTrait(_ text: String) -> ClipboardTextTrait? {
        guard isSingleLine(text, maxLength: 64) else { return nil }
        if text.hasPrefix("#") || text.hasPrefix("r") || text.hasPrefix("R"),
           let color = parseColor(text) {
            return .color(color)
        }
        if text.utf8.contains(UInt8(ascii: "@")), isEmail(text) { return .email(text) }
        if isPhoneNumber(text) { return .phone(text) }
        return nil
    }

    private static func isSingleLine(_ text: String, maxLength: Int) -> Bool {
        var length = 0
        for character in text {
            guard length < maxLength, !character.isNewline else { return false }
            length += 1
        }
        return true
    }

    // MARK: - Colour

    public static func parseColor(_ string: String) -> ClipboardColorValue? {
        let s = string.trimmingCharacters(in: .whitespaces).lowercased()
        if s.hasPrefix("#") {
            return parseHex(String(s.dropFirst()))
        }
        if s.hasPrefix("rgb") {
            return parseRGBFunction(s)
        }
        return nil
    }

    private static func parseHex(_ hex: String) -> ClipboardColorValue? {
        guard [3, 4, 6, 8].contains(hex.count),
              hex.allSatisfy(\.isHexDigit) else { return nil }
        var digits = hex
        if hex.count <= 4 {
            digits = hex.map { "\($0)\($0)" }.joined()
        }
        guard let value = UInt64(digits, radix: 16) else { return nil }
        if digits.count == 8 {
            return ClipboardColorValue(
                red: Double((value >> 24) & 0xFF) / 255,
                green: Double((value >> 16) & 0xFF) / 255,
                blue: Double((value >> 8) & 0xFF) / 255,
                alpha: Double(value & 0xFF) / 255
            )
        }
        return ClipboardColorValue(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    private static func parseRGBFunction(_ s: String) -> ClipboardColorValue? {
        guard let open = s.firstIndex(of: "("), s.hasSuffix(")") else { return nil }
        let name = s[..<open].trimmingCharacters(in: .whitespaces)
        guard name == "rgb" || name == "rgba" else { return nil }
        let inner = s[s.index(after: open)..<s.index(before: s.endIndex)]
        let parts = inner
            .replacingOccurrences(of: "/", with: ",")
            .split(whereSeparator: { $0 == "," || $0 == " " })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard parts.count == 3 || parts.count == 4 else { return nil }

        func channel(_ raw: String) -> Double? {
            if raw.hasSuffix("%"), let pct = Double(raw.dropLast()) {
                return (0...100).contains(pct) ? pct / 100 : nil
            }
            guard let v = Double(raw), (0...255).contains(v) else { return nil }
            return v / 255
        }
        func alpha(_ raw: String) -> Double? {
            if raw.hasSuffix("%"), let pct = Double(raw.dropLast()) {
                return (0...100).contains(pct) ? pct / 100 : nil
            }
            guard let v = Double(raw), (0...1).contains(v) else { return nil }
            return v
        }

        guard let r = channel(parts[0]), let g = channel(parts[1]), let b = channel(parts[2]) else {
            return nil
        }
        let a = parts.count == 4 ? alpha(parts[3]) : 1
        guard let a else { return nil }
        return ClipboardColorValue(red: r, green: g, blue: b, alpha: a)
    }

    // MARK: - Contact-ish

    private static let emailRegex = try? NSRegularExpression(
        pattern: #"^[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}$"#,
        options: [.caseInsensitive]
    )

    private static func isEmail(_ s: String) -> Bool {
        let stripped = s.lowercased().hasPrefix("mailto:") ? String(s.dropFirst(7)) : s
        guard let emailRegex else { return false }
        let range = NSRange(stripped.startIndex..., in: stripped)
        return emailRegex.firstMatch(in: stripped, range: range) != nil
    }

    private static let phoneCharacters = CharacterSet(charactersIn: "+0123456789 -()")

    private static func isPhoneNumber(_ s: String) -> Bool {
        guard s.unicodeScalars.allSatisfy(phoneCharacters.contains) else { return false }
        let digits = s.filter(\.isNumber)
        guard (7...15).contains(digits.count) else { return false }
        // Avoid classifying plain numbers (amounts, IDs) as phone numbers: require either
        // a leading +, separators, or a typical mobile length.
        let hasSeparators = s.contains(where: { " -()".contains($0) })
        return s.hasPrefix("+") || hasSeparators || digits.count == 11
    }

    // MARK: - File paths

    private static func pathCandidate(_ trimmed: String) -> String? {
        guard trimmed.hasPrefix("/") || trimmed.hasPrefix("~/") || trimmed.hasPrefix("file://"),
              isSingleLine(trimmed, maxLength: 1024) else { return nil }
        return filePath(from: trimmed)
    }

    public static func filePath(from s: String) -> String? {
        if s.hasPrefix("file://"), let url = URL(string: s), url.isFileURL {
            return url.path
        }
        if s.hasPrefix("~/") {
            return (s as NSString).expandingTildeInPath
        }
        if s.hasPrefix("/") && s != "/" {
            return s
        }
        return nil
    }

    // MARK: - Code heuristics

    public static func looksLikeCode(_ text: String) -> Bool {
        let sample = text.prefix(16_384)
        // The scoring loop requires at least two nonempty lines separated by LF.
        guard sample.utf8.contains(UInt8(ascii: "\n")) else { return false }
        var lineCount = 0
        var score = 0
        var indentedLines = 0
        let keywords = [
            "func ", "let ", "var ", "const ", "return ", "import ", "class ", "struct ",
            "def ", "public ", "private ", "#include", "function ", "if (", "for (", "=>", "SELECT ",
        ]

        var idx = sample.startIndex
        while idx < sample.endIndex && lineCount < 80 {
            let lineEnd = sample[idx...].firstIndex(of: "\n") ?? sample.endIndex
            let line = sample[idx..<lineEnd]
            idx = lineEnd < sample.endIndex ? sample.index(after: lineEnd) : sample.endIndex
            if line.isEmpty { continue }

            lineCount += 1
            if line.hasPrefix("    ") || line.hasPrefix("\t") { indentedLines += 1 }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasSuffix("{") || trimmed.hasSuffix("}") || trimmed.hasSuffix(";") || trimmed.hasSuffix(":") {
                score += 1
            }
            if keywords.contains(where: { trimmed.hasPrefix($0) || trimmed.contains(" \($0)") }) {
                score += 1
            }
        }
        guard lineCount >= 2 else { return false }
        let ratio = Double(score + indentedLines / 2) / Double(lineCount)
        return ratio >= 0.5
    }
}

// MARK: - Search snippets

public struct ClipboardSearchSnippet: Equatable, Sendable {
    /// Display text, possibly with a leading or trailing ellipsis.
    public let text: String
    /// Ranges of `text` (as UTF-16 offsets) that match the query.
    public let matchRanges: [NSRange]

    public init(text: String, matchRanges: [NSRange]) {
        self.text = text
        self.matchRanges = matchRanges
    }

    /// Reduce a bounded, formatted excerpt to the line containing its first hit.
    /// A query spanning lines keeps the entire matching phrase.
    public var matchingLine: Self {
        guard let first = matchRanges.first, let hit = Range(first, in: text) else { return self }
        let start = text[..<hit.lowerBound].lastIndex(where: \.isNewline).map { text.index(after: $0) }
            ?? text.startIndex
        let end = text[hit.upperBound...].firstIndex(where: \.isNewline) ?? text.endIndex
        let line = ClipboardSearchHighlighter.collapseWhitespace(String(text[start..<end]))
        let term = ClipboardSearchHighlighter.collapseWhitespace(String(text[hit]))
        return Self(text: line, matchRanges: ClipboardSearchHighlighter.matchRanges(of: term, in: line))
    }
}

public enum ClipboardSearchHighlighter {
    private static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

    /// By default the result is a single line. Detail views may retain indentation and line breaks.
    /// Returns `nil` when the query does not occur in `source`.
    public static func snippet(
        in source: String,
        query: String,
        maxLength: Int = 120,
        leadingContext: Int = 18,
        preserveFormatting: Bool = false
    ) -> ClipboardSearchSnippet? {
        guard let request = SnippetRequest(
            query: query, maxLength: maxLength, leadingContext: leadingContext, preserveFormatting: preserveFormatting
        ) else { return nil }
        if let snippet = request.snippet(in: source) { return snippet }
        // Keep the original single-line title behaviour for phrases split over lines.
        guard !preserveFormatting, request.needle.contains(" ") else { return nil }
        return request.snippet(in: collapseWhitespace(source))
    }

    struct SnippetRequest: Sendable {
        let needle: String
        let maxLength: Int
        let leadingContext: Int
        let preserveFormatting: Bool

        init?(query: String, maxLength: Int, leadingContext: Int, preserveFormatting: Bool) {
            needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !needle.isEmpty, maxLength > 0 else { return nil }
            self.maxLength = maxLength
            self.leadingContext = max(0, min(leadingContext, maxLength - needle.count))
            self.preserveFormatting = preserveFormatting
        }

        // Search first, then normalize just the visible context. Normalizing the full
        // payload first used to lose matches past the 4,096-character title budget.
        func snippet(in source: String, beforeByte limit: Int? = nil) -> ClipboardSearchSnippet? {
            guard let match = source.range(of: needle, options: options) else { return nil }
            if let limit, source.utf8.distance(from: source.startIndex, to: match.lowerBound) >= limit {
                return nil // The following window has the complete trailing context.
            }
            let start = source.index(match.lowerBound, offsetBy: -leadingContext, limitedBy: source.startIndex)
                ?? source.startIndex
            let end = source.index(start, offsetBy: maxLength, limitedBy: source.endIndex) ?? source.endIndex
            let prefix = start == source.startIndex ? "" : "…"
            let suffix = end == source.endIndex ? "" : "…"
            let excerpt = source[start..<end]
            let visible = source[match.lowerBound..<min(match.upperBound, end)]
            let body = prefix + (preserveFormatting ? String(excerpt) : singleLine(excerpt)) + suffix
            let term = preserveFormatting ? String(visible) : singleLine(visible)
            return ClipboardSearchSnippet(text: body, matchRanges: matchRanges(of: term, in: body))
        }
    }

    /// The first 16 non-overlapping matches for list highlights, as UTF-16 ranges.
    public static func matchRanges(of query: String, in text: String) -> [NSRange] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        var ranges: [NSRange] = []
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let found = text.range(of: needle, options: options, range: searchStart..<text.endIndex),
              !found.isEmpty {
            ranges.append(NSRange(found, in: text))
            searchStart = found.upperBound
            if ranges.count >= 16 { break }
        }
        return ranges
    }

    /// Full-document search runs on the concurrent executor and inherits cancellation
    /// from the reader's query task. Never publish a partial result for a stale query.
    #if compiler(>=6.2)
    @concurrent
    #endif
    public static func readerMatches(of query: String, in text: String) async -> [NSRange] {
        guard !Task.isCancelled else { return [] }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }

        // Stay in TextKit's UTF-16 coordinates throughout. Converting each Swift
        // String.Index from the start of a long Unicode document can be quadratic.
        let source = text as NSString
        let end = source.length
        var start = 0
        var ranges: [NSRange] = []
        while start < end {
            guard !Task.isCancelled else { return [] }
            let remaining = NSRange(location: start, length: end - start)
            let match = source.range(of: needle, options: options, range: remaining)
            guard match.location != NSNotFound, match.length > 0 else { break }
            ranges.append(match)
            start = NSMaxRange(match)
        }
        return Task.isCancelled ? [] : ranges
    }

    public static func collapseWhitespace(_ s: String) -> String {
        singleLine(s.prefix(4096))
    }

    private static func singleLine(_ s: Substring) -> String {
        var result = ""
        result.reserveCapacity(s.utf8.count)
        var lastWasSpace = false
        for ch in s {
            if ch.isWhitespace || ch.isNewline {
                if !lastWasSpace && !result.isEmpty {
                    result.append(" ")
                }
                lastWasSpace = true
            } else {
                result.append(ch)
                lastWasSpace = false
            }
        }
        if result.hasSuffix(" ") { result.removeLast() }
        return result
    }
}
