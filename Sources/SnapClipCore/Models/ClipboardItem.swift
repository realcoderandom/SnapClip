import Foundation

public enum ClipboardContentKind: String, Codable, Hashable, Sendable, CaseIterable {
    case text
    case link
    case image

    public var displayName: String { displayName(using: .current) }

    func displayName(using strings: L10n) -> String {
        switch self {
        case .text: return strings.string("kind.text", "文本")
        case .link: return strings.string("kind.link", "链接")
        case .image: return strings.string("kind.image", "图片")
        }
    }

    public var systemImage: String {
        switch self {
        case .text: return "doc.text"
        case .link: return "link"
        case .image: return "photo"
        }
    }
}

public struct ClipboardItem: Identifiable, Codable, Hashable, Sendable {
    /// Maximum number of characters retained inline in memory per item.
    /// Longer text/OCR payloads remain in SQLite and are loaded lazily on demand.
    public static let inlineTextPreviewLimit = 2048

    public let id: UUID
    public let kind: ClipboardContentKind
    public let createdAt: Date
    public var updatedAt: Date
    public var textContent: String?
    public var isTextContentTruncated: Bool
    public var fullTextCharacterCount: Int?
    public var imageFileName: String?
    public var imageWidth: Int?
    public var imageHeight: Int?
    public var sourceAppName: String?
    public var sourceAppBundleID: String?
    public let contentHash: String
    public var isPinned: Bool
    public var ocrText: String?
    public var isOCRTextTruncated: Bool
    public var detectedQRCodes: [String]

    public init(
        id: UUID = UUID(),
        kind: ClipboardContentKind,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        textContent: String? = nil,
        isTextContentTruncated: Bool = false,
        fullTextCharacterCount: Int? = nil,
        imageFileName: String? = nil,
        imageWidth: Int? = nil,
        imageHeight: Int? = nil,
        sourceAppName: String? = nil,
        sourceAppBundleID: String? = nil,
        contentHash: String,
        isPinned: Bool = false,
        ocrText: String? = nil,
        isOCRTextTruncated: Bool = false,
        detectedQRCodes: [String] = []
    ) {
        self.id = id
        self.kind = kind
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.textContent = textContent
        self.isTextContentTruncated = isTextContentTruncated
        self.fullTextCharacterCount = fullTextCharacterCount
        self.imageFileName = imageFileName
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.sourceAppName = sourceAppName
        self.sourceAppBundleID = sourceAppBundleID
        self.contentHash = contentHash
        self.isPinned = isPinned
        self.ocrText = ocrText
        self.isOCRTextTruncated = isOCRTextTruncated
        self.detectedQRCodes = detectedQRCodes
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, createdAt, updatedAt, textContent
        case isTextContentTruncated, fullTextCharacterCount
        case imageFileName, imageWidth, imageHeight
        case sourceAppName, sourceAppBundleID
        case contentHash, isPinned, ocrText, isOCRTextTruncated, detectedQRCodes
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.kind = try container.decode(ClipboardContentKind.self, forKey: .kind)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        self.textContent = try container.decodeIfPresent(String.self, forKey: .textContent)
        self.isTextContentTruncated = try container.decodeIfPresent(Bool.self, forKey: .isTextContentTruncated) ?? false
        self.fullTextCharacterCount = try container.decodeIfPresent(Int.self, forKey: .fullTextCharacterCount)
        self.imageFileName = try container.decodeIfPresent(String.self, forKey: .imageFileName)
        self.imageWidth = try container.decodeIfPresent(Int.self, forKey: .imageWidth)
        self.imageHeight = try container.decodeIfPresent(Int.self, forKey: .imageHeight)
        self.sourceAppName = try container.decodeIfPresent(String.self, forKey: .sourceAppName)
        self.sourceAppBundleID = try container.decodeIfPresent(String.self, forKey: .sourceAppBundleID)
        self.contentHash = try container.decode(String.self, forKey: .contentHash)
        self.isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        self.ocrText = try container.decodeIfPresent(String.self, forKey: .ocrText)
        self.isOCRTextTruncated = try container.decodeIfPresent(Bool.self, forKey: .isOCRTextTruncated) ?? false
        self.detectedQRCodes = try container.decodeIfPresent([String].self, forKey: .detectedQRCodes) ?? []
    }

    /// Returns a copy whose long `textContent` / `ocrText` fields are capped at `limit` characters
    /// for low-memory resident storage while preserving `fullTextCharacterCount`.
    public func compactedForMemory(limit: Int = ClipboardItem.inlineTextPreviewLimit) -> ClipboardItem {
        var copy = self
        if let text = copy.textContent, text.utf8.count > limit {
            let count = text.count
            if count > limit {
                copy.fullTextCharacterCount = copy.fullTextCharacterCount ?? count
                copy.textContent = String(text.prefix(limit))
                copy.isTextContentTruncated = true
            }
        }
        if let ocr = copy.ocrText, ocr.utf8.count > limit {
            let count = ocr.count
            if count > limit {
                copy.ocrText = String(ocr.prefix(limit))
                copy.isOCRTextTruncated = true
            }
        }
        return copy
    }

    public var hasOCRText: Bool {
        guard let ocrText else { return false }
        return !ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var canSubmitText: Bool { kind != .image || hasOCRText }

    public var hasQRCodes: Bool {
        !detectedQRCodes.isEmpty
    }

    /// Count visible graphemes without the layout whitespace inserted by OCR.
    public static func recognizedCharacterCount(_ text: String) -> Int {
        text.reduce(into: 0) { if !$1.isWhitespace { $0 += 1 } }
    }

    /// Match the foreground scanner's Copy All behavior, preserving scan order.
    public var qrCodePayload: String { detectedQRCodes.joined(separator: "\n") }

    public var hasVisionMetadata: Bool {
        hasOCRText || hasQRCodes
    }

    public var previewTitle: String { previewTitle(using: .current) }

    func previewTitle(using strings: L10n) -> String {
        switch kind {
        case .text, .link:
            let trimmedStart = (textContent ?? "").drop(while: { $0.isWhitespace || $0.isNewline })
            let snippet = String(trimmedStart.prefix(240))
            let singleLine = snippet
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return singleLine.isEmpty ? strings.string("model.emptyText", "空文本") : String(singleLine.prefix(120))
        case .image:
            if let w = imageWidth, let h = imageHeight {
                return strings.string("model.imageTitle", "图片 (\(String(w)) × \(String(h)))")
            }
            return kind.displayName(using: strings)
        }
    }

    public var searchableText: String {
        var parts: [String] = []
        if let textContent { parts.append(textContent) }
        if let ocrText { parts.append(ocrText) }
        if !detectedQRCodes.isEmpty { parts.append(detectedQRCodes.joined(separator: " ")) }
        if let sourceAppName { parts.append(sourceAppName) }
        return parts.joined(separator: "\n")
    }

    public func matchesSearchQuery(_ query: String) -> Bool {
        if let textContent, textContent.localizedCaseInsensitiveContains(query) {
            return true
        }
        if let ocrText, ocrText.localizedCaseInsensitiveContains(query) {
            return true
        }
        if detectedQRCodes.contains(where: { $0.localizedCaseInsensitiveContains(query) }) {
            return true
        }
        if let sourceAppName, sourceAppName.localizedCaseInsensitiveContains(query) {
            return true
        }
        return false
    }
}

extension ClipboardItem {
    public struct MenuPreview {
        public let summary: String
        public let symbolName: String
        public var color: ClipboardColorValue? = nil
        public var isCode = false
    }

    /// Built only from the resident history prefix. Copying uses the original item.
    public var menuPreview: MenuPreview { menuPreview(using: .current) }

    func menuPreview(using strings: L10n) -> MenuPreview {
        if kind == .image {
            guard let width = imageWidth, let height = imageHeight, width > 0, height > 0 else {
                return MenuPreview(summary: kind.displayName(using: strings), symbolName: kind.systemImage)
            }
            let summary = strings.string("model.imageSummary", "图片 \(String(width)) × \(String(height))")
            return MenuPreview(summary: summary, symbolName: kind.systemImage)
        }

        let original = textContent ?? ""
        let prefix = original.prefix(512)
        let truncated = isTextContentTruncated || prefix.endIndex < original.endIndex
        let text = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .link {
            return MenuPreview(summary: Self.menuLink(text, truncated: truncated, using: strings), symbolName: kind.systemImage)
        }
        guard !text.isEmpty else {
            let summary = truncated
                ? strings.string("model.truncatedText", "文本…")
                : strings.string("model.emptyText", "空文本")
            return MenuPreview(summary: summary, symbolName: "text.alignleft")
        }

        // A prefix alone can't establish that an entire item is a contact, path or color.
        let trait: ClipboardTextTrait = truncated
            ? (ClipboardTextInspector.looksLikeCode(text) ? .code : .plain)
            : ClipboardTextInspector.fastTrait(for: text)
        switch trait {
        case .color(let value):
            return MenuPreview(summary: ClipboardSearchHighlighter.collapseWhitespace(text), symbolName: "paintpalette", color: value)
        case .email: return MenuPreview(summary: text, symbolName: "envelope")
        case .phone: return MenuPreview(summary: ClipboardSearchHighlighter.collapseWhitespace(text), symbolName: "phone")
        case .plain, .code, .filePath: break
        }

        if !truncated, trait == .plain, let path = ClipboardTextInspector.candidateFilePath(for: text) {
            let parts = path.split(separator: "/")
            let short = parts.count > 2 ? "…/" + parts.suffix(2).joined(separator: "/") : path
            return MenuPreview(summary: ClipboardSearchHighlighter.collapseWhitespace(short), symbolName: "folder")
        }

        // The shared code heuristic needs multiple lines. Also recognize a single declaration.
        let declaration = (text.hasPrefix("let ") || text.hasPrefix("var ") || text.hasPrefix("const "))
            && text.contains("=")
        let code = trait == .code || declaration
        let sample = code ? text.prefix(while: { !$0.isNewline }) : text[...]
        let line = ClipboardSearchHighlighter.collapseWhitespace(String(sample))
        let more = truncated || sample.endIndex < text.endIndex || line.count > 120
        let summary = String(line.prefix(120)) + (more ? "…" : "")
        return MenuPreview(summary: summary, symbolName: code ? "chevron.left.forwardslash.chevron.right" : "text.alignleft", isCode: code)
    }

    /// Preserve the layout of the expanded store preview. Never use OCR or a raw link as fallback.
    public func menuDetailText(_ preview: String, truncated: Bool) -> String {
        menuDetailText(preview, truncated: truncated, using: .current)
    }

    func menuDetailText(_ preview: String, truncated: Bool, using strings: L10n) -> String {
        guard kind != .image else { return "" }
        var detail = preview
        var incomplete = truncated
        if kind == .link {
            let text = preview.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let link = Self.previewLink(text, truncated: truncated),
                  let safeLink = link.url.string else { return kind.displayName(using: strings) }
            incomplete = link.incomplete
            detail = safeLink
        }
        let prefix = detail.prefix(1_000)
        return String(prefix) + (incomplete || prefix.endIndex < detail.endIndex ? "…" : "")
    }

    private static func previewLink(_ text: String, truncated: Bool) -> (url: URLComponents, incomplete: Bool)? {
        guard var url = URLComponents(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty,
              !host.contains(where: { $0.isWhitespace || "/@?#\\".contains($0) }) else { return nil }
        // Without an authority delimiter, a truncated username can look like a host.
        let incomplete = truncated && url.query == nil && url.fragment == nil
        guard !incomplete || !url.path.isEmpty else { return nil }
        url.user = nil
        url.password = nil
        url.query = nil
        url.fragment = nil
        return (url, incomplete)
    }

    private static func menuLink(_ text: String, truncated: Bool, using strings: L10n) -> String {
        guard let link = previewLink(text, truncated: truncated), let host = link.url.host else {
            return ClipboardContentKind.link.displayName(using: strings)
        }
        if link.incomplete { return host + "/…" }
        let parts = link.url.path.split(separator: "/")
        guard let last = parts.last else { return host }
        let path = parts.count > 1 ? "/…/" : "/"
        return ClipboardSearchHighlighter.collapseWhitespace(host + path + String(last))
    }
}
