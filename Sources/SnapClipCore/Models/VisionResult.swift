import CoreGraphics
import Foundation

public struct RecognizedTextBlock: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public let text: String
    public let confidence: Float
    public let boundingBox: CGRect

    public init(
        id: UUID = UUID(),
        text: String,
        confidence: Float,
        boundingBox: CGRect
    ) {
        self.id = id
        self.text = text
        self.confidence = confidence
        self.boundingBox = boundingBox
    }
}

public struct DetectedBarcode: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public let payload: String
    public let symbology: String
    public let boundingBox: CGRect

    public init(
        id: UUID = UUID(),
        payload: String,
        symbology: String,
        boundingBox: CGRect
    ) {
        self.id = id
        self.payload = payload
        self.symbology = symbology
        self.boundingBox = boundingBox
    }

    public var url: URL? {
        guard let candidate = URL(string: payload),
              let scheme = candidate.scheme?.lowercased(),
              ["http", "https", "mailto", "tel"].contains(scheme) else {
            return nil
        }
        return candidate
    }
}

public struct VisionAnalysisResult: Sendable, Codable {
    public let fullText: String
    public let textBlocks: [RecognizedTextBlock]
    public let barcodes: [DetectedBarcode]
    public let processingTimeMs: Double

    public init(
        fullText: String,
        textBlocks: [RecognizedTextBlock],
        barcodes: [DetectedBarcode],
        processingTimeMs: Double
    ) {
        self.fullText = fullText
        self.textBlocks = textBlocks
        self.barcodes = barcodes
        self.processingTimeMs = processingTimeMs
    }

    public var isEmpty: Bool {
        fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && barcodes.isEmpty
    }
}
