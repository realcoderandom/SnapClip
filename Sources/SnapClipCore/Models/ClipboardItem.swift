import Foundation

public enum ClipboardContentKind: String, Codable, Hashable, Sendable, CaseIterable {
    case text
    case link
    case image

    public var displayName: String {
        switch self {
        case .text: return "文本"
        case .link: return "链接"
        case .image: return "图片"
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

    public var hasVisionMetadata: Bool {
        hasOCRText || hasQRCodes
    }

    public var previewTitle: String {
        switch kind {
        case .text, .link:
            guard let textContent, !textContent.isEmpty else { return "空文本" }
            let trimmedStart = textContent.drop(while: { $0.isWhitespace || $0.isNewline })
            guard !trimmedStart.isEmpty else { return "空文本" }
            let snippet = String(trimmedStart.prefix(240))
            let singleLine = snippet
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return singleLine.isEmpty ? "空文本" : String(singleLine.prefix(120))
        case .image:
            if let w = imageWidth, let h = imageHeight {
                return "图片 (\(w) × \(h))"
            }
            return "图片"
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
