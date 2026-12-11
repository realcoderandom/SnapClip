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
        trait(for: text, fileExists: { _ in false })
    }

    /// Returns a normalized local path candidate if `text` looks like a single-line file path,
    /// without touching the filesystem.
    public static func candidateFilePath(for text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 1024, !trimmed.contains(where: \.isNewline) else {
            return nil
        }
        return filePath(from: trimmed)
    }

    /// Classifies a clipboard text. Cheap enough to run for every visible row.
    public static func trait(
        for text: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> ClipboardTextTrait {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .plain }

        let isSingleLine = !trimmed.contains(where: \.isNewline)
        if isSingleLine && trimmed.count <= 64 {
            if let color = parseColor(trimmed) {
                return .color(color)
            }
            if isEmail(trimmed) {
                return .email(trimmed)
            }
            if isPhoneNumber(trimmed) {
                return .phone(trimmed)
            }
        }
        if isSingleLine && trimmed.count <= 1024, let path = filePath(from: trimmed), fileExists(path) {
            return .filePath(path)
        }
        if looksLikeCode(text) {
            return .code
        }
        return .plain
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

    private static func isPhoneNumber(_ s: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "+0123456789 -()")
        guard s.unicodeScalars.allSatisfy(allowed.contains) else { return false }
        let digits = s.filter(\.isNumber)
        guard (7...15).contains(digits.count) else { return false }
        // Avoid classifying plain numbers (amounts, IDs) as phone numbers: require either
        // a leading +, separators, or a typical mobile length.
        let hasSeparators = s.contains(where: { " -()".contains($0) })
        return s.hasPrefix("+") || hasSeparators || digits.count == 11
    }

    // MARK: - File paths

    public static func filePath(from s: String) -> String? {
        if s.hasPrefix("file://"), let url = URL(string: s), url.isFileURL {
            return url.path
        }
        if s.hasPrefix("~/") {
            return (s as NSString).expandingTildeInPath
        }
        if s.hasPrefix("/") && s.count > 1 {
            return s
        }
        return nil
    }

    // MARK: - Code heuristics

    public static func looksLikeCode(_ text: String) -> Bool {
        let sample = text.prefix(16_384)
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
    /// Display text (single line, possibly with leading/trailing ellipsis).
    public let text: String
    /// Ranges of `text` (as UTF-16 offsets) that match the query.
    public let matchRanges: [NSRange]

    public init(text: String, matchRanges: [NSRange]) {
        self.text = text
        self.matchRanges = matchRanges
    }
}

public enum ClipboardSearchHighlighter {
    /// Builds a single-line snippet of `source` centred on the first match of `query`.
    /// Returns `nil` when the query does not occur in `source`.
    public static func snippet(
        in source: String,
        query: String,
        maxLength: Int = 120,
        leadingContext: Int = 18
    ) -> ClipboardSearchSnippet? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }

        let singleLine = collapseWhitespace(source)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        guard let firstMatch = singleLine.range(of: needle, options: options) else { return nil }

        let distanceToMatch = singleLine.distance(from: singleLine.startIndex, to: firstMatch.lowerBound)
        var start = singleLine.startIndex
        var prefix = ""
        if distanceToMatch > leadingContext {
            start = singleLine.index(firstMatch.lowerBound, offsetBy: -leadingContext)
            prefix = "…"
        }
        let end = singleLine.index(start, offsetBy: maxLength, limitedBy: singleLine.endIndex) ?? singleLine.endIndex
        let suffix = end < singleLine.endIndex ? "…" : ""
        let body = prefix + String(singleLine[start..<end]) + suffix

        return ClipboardSearchSnippet(text: body, matchRanges: matchRanges(of: needle, in: body))
    }

    /// All (non-overlapping) occurrences of `query` inside `text`, as UTF-16 ranges.
    public static func matchRanges(of query: String, in text: String) -> [NSRange] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        var ranges: [NSRange] = []
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let found = text.range(of: needle, options: options, range: searchStart..<text.endIndex) {
            ranges.append(NSRange(found, in: text))
            searchStart = found.upperBound
            if ranges.count >= 16 { break }
        }
        return ranges
    }

    public static func collapseWhitespace(_ s: String) -> String {
        var result = ""
        result.reserveCapacity(min(s.count, 4096))
        var lastWasSpace = false
        for ch in s.prefix(4096) {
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
