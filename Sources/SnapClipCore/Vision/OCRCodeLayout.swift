import CoreGraphics
import Foundation

/// Recover whitespace only. The recognizer remains the source of every visible character.
public enum OCRCodeLayout {
    /// Run off the main actor while the pin's existing analysis request is still current.
    public static func liveText(_ transcript: String, image: CGImage) async -> String? {
        guard isCode(transcript), !Task.isCancelled, let grid = OCRCodeGrid(image) else { return nil }
        return grid.formatted(transcript)
    }

    static func recognizedText(_ blocks: [RecognizedTextBlock], image: CGImage) -> String {
        let raw = blocks.map(\.text).joined(separator: "\n")
        guard isCode(raw) else { return raw }
        let grid = OCRCodeGrid(image)
        let positioned = positionedText(blocks, pitch: grid?.pitch, size: CGSize(width: image.width, height: image.height))
        let text = positioned ?? raw
        return grid?.formatted(text) ?? text
    }

    public static func isCode(_ text: String) -> Bool {
        let sample = text.prefix(16_384)
        // Labels ending in colons alone are insufficient evidence for rearranging text.
        let hasSyntax = sample.contains(where: { "(){}[]=;".contains($0) })
        if hasSyntax && ClipboardTextInspector.looksLikeCode(text) { return true }
        // A gutter or a split comment can add many extra lines to the transcript.
        var matches = 0
        for line in sample.split(whereSeparator: \.isNewline) {
            if line.hasSuffix(":"), ["if ", "for ", "while "].contains(where: line.hasPrefix) {
                return true
            }
            guard hasSyntax else { continue }
            if ["def ", "func ", "function ", "let ", "const ", "var "].contains(where: line.hasPrefix) { return true }
            if line.contains(" = ") || line.hasSuffix("{") || line.hasSuffix("}") ||
                line.hasPrefix("return ") || line.hasSuffix(";") {
                matches += 1
                if matches == 2 { return true }
            }
        }
        return false
    }

    /// Vision can return the right-hand side of assignments and inline comments as
    /// separate blocks, sometimes after all the lines in the left column.
    static func positionedText(_ blocks: [RecognizedTextBlock], pitch: Double?, size: CGSize) -> String? {
        guard !blocks.isEmpty, blocks.allSatisfy({ !$0.boundingBox.isEmpty && !$0.boundingBox.isInfinite }) else {
            return nil
        }
        let fragments = blocks.map {
            (text: $0.text, rect: $0.boundingBox.applying(CGAffineTransform(scaleX: size.width, y: size.height)))
        }.sorted { $0.rect.midY > $1.rect.midY }
        func estimatedPitch() -> Double? {
            let widths = fragments.compactMap { fragment -> Double? in
                let length = fragment.text.utf8.count
                guard length >= 4, fragment.text.utf8.allSatisfy({ $0 < 128 }) else { return nil }
                return fragment.rect.width / Double(length)
            }.sorted()
            return widths.isEmpty ? nil : widths[widths.count / 2]
        }
        guard let step = pitch ?? estimatedPitch(), step.isFinite, step >= 2 else { return nil }

        var rows = [[(text: String, rect: CGRect)]]()
        for fragment in fragments {
            if let first = rows.last?.first,
               first.rect.midY - fragment.rect.midY <= min(first.rect.height, fragment.rect.height) * 0.5 {
                rows[rows.count - 1].append(fragment)
            } else {
                rows.append([fragment])
            }
        }
        guard let origin = fragments.map(\.rect.minX).min() else { return nil }
        let centers = rows.map { Double(size.height - $0[0].rect.midY) }
        var output = ""
        for (row, breaks) in zip(rows, lineBreaks(centers, pitch: step)) {
            output += String(repeating: "\n", count: breaks)
            var edge = origin
            for (i, part) in row.sorted(by: { $0.rect.minX < $1.rect.minX }).enumerated() {
                let gap = ((part.rect.minX - edge) / step).rounded()
                output += String(repeating: " ", count: Int(min(120, max(i == 0 ? 0 : 1, gap))))
                output += part.text
                edge = part.rect.maxX
            }
        }
        return output
    }

    fileprivate static func lineBreaks(_ centers: [Double], pitch: Double) -> [Int] {
        let distances = zip(centers.dropFirst(), centers).map(-)
        // A normal line in a code editor is about two to three character widths tall.
        // Exclude likely blank lines when measuring the editor's baseline spacing.
        let adjacent = distances.filter { (1.1...3.3).contains($0 / pitch) }.sorted()
        let spacing = adjacent.isEmpty ? pitch * 2.4 : adjacent[(adjacent.count - 1) / 2]
        return [0] + distances.map { Int(min(9, max(1, ($0 / spacing).rounded()))) }
    }
}

extension OCRCodeGrid {
    func formatted(_ text: String) -> String? {
        guard let origin = lines.compactMap({ $0.columns.first }).min(),
              let parts = alignedLines(text) else { return nil }
        let breaks = OCRCodeLayout.lineBreaks(lines.map(\.center), pitch: pitch)
        var matched = 0
        var output = ""
        for (index, line) in lines.enumerated() {
            output += String(repeating: "\n", count: breaks[index])
            output += String(repeating: " ", count: min(120, line.columns[0] - origin))
            if let spaced = line.spacedText(parts[index]) {
                matched += 1
                output += spaced
            } else {
                // Wide glyphs and ligatures may occupy a different number of cells.
                output += parts[index].drop(while: \.isWhitespace)
            }
        }
        return matched * 2 >= lines.count ? output : nil
    }

    /// VisionKit sometimes merges rows or splits a line into multiple strings.
    /// Repartition only at existing whitespace and only if every cell is accounted for.
    private func alignedLines(_ text: String) -> [Substring]? {
        let parts = text.split(whereSeparator: \.isNewline)
        if parts.count == lines.count { return parts }
        var cursor = text.startIndex
        var result = [Substring]()
        for line in lines {
            let start = cursor
            for _ in line.columns {
                while cursor < text.endIndex, text[cursor].isWhitespace { text.formIndex(after: &cursor) }
                guard cursor < text.endIndex else { return nil }
                text.formIndex(after: &cursor)
            }
            guard cursor == text.endIndex || text[cursor].isWhitespace else { return nil }
            result.append(text[start..<cursor])
        }
        guard text[cursor...].allSatisfy(\.isWhitespace) else { return nil }
        return result
    }
}

private extension OCRCodeGrid.Line {
    func spacedText(_ text: Substring) -> String? {
        var output = ""
        var index = 0
        var hadSpace = false
        var wasIdentifier = false
        for character in text {
            if character.isWhitespace {
                hadSpace = true
                continue
            }
            guard index < columns.count else { return nil }
            let isIdentifier = character.isLetter || character.isNumber || character == "_"
            if index > 0 {
                let gap = columns[index] - columns[index - 1] - 1
                // A stray pixel must not join two words or split an identifier.
                if wasIdentifier && isIdentifier && hadSpace != (gap > 0) { return nil }
                output += String(repeating: " ", count: min(120, gap))
            }
            output.append(character)
            wasIdentifier = isIdentifier
            hadSpace = false
            index += 1
        }
        return index == columns.count ? output : nil
    }
}
