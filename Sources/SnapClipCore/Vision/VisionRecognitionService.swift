import CoreGraphics
import Foundation
import ImageIO
import Vision

public enum VisionRecognitionError: Error, LocalizedError, Sendable {
    case invalidImageData

    public var errorDescription: String? {
        switch self {
        case .invalidImageData:
            return "无法解码图像数据"
        }
    }
}

public struct VisionRecognitionService: Sendable {
    public init() {}

    public func analyze(
        imageData: Data,
        priority: TaskPriority = .userInitiated
    ) async throws -> VisionAnalysisResult {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw VisionRecognitionError.invalidImageData
        }
        return try await analyze(cgImage: cgImage, priority: priority)
    }

    public func analyze(
        cgImage: CGImage,
        priority: TaskPriority = .userInitiated
    ) async throws -> VisionAnalysisResult {
        try await Task.detached(priority: priority) {
            let start = CFAbsoluteTimeGetCurrent()

            let textRequest = VNRecognizeTextRequest()
            textRequest.recognitionLevel = .accurate
            textRequest.usesLanguageCorrection = true
            textRequest.automaticallyDetectsLanguage = true
            textRequest.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP"]

            let barcodeRequest = VNDetectBarcodesRequest()

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([textRequest, barcodeRequest])

            let textObservations = textRequest.results ?? []
            let textBlocks: [RecognizedTextBlock] = textObservations.compactMap { observation in
                guard let candidate = observation.topCandidates(1).first else { return nil }
                return RecognizedTextBlock(
                    text: candidate.string,
                    confidence: candidate.confidence,
                    boundingBox: observation.boundingBox
                )
            }

            let fullText = textBlocks.map(\.text).joined(separator: "\n")

            let barcodeObservations = barcodeRequest.results ?? []
            let barcodes: [DetectedBarcode] = barcodeObservations.compactMap { observation in
                guard let payload = observation.payloadStringValue, !payload.isEmpty else { return nil }
                return DetectedBarcode(
                    payload: payload,
                    symbology: observation.symbology.rawValue,
                    boundingBox: observation.boundingBox
                )
            }

            let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            return VisionAnalysisResult(
                fullText: fullText,
                textBlocks: textBlocks,
                barcodes: barcodes,
                processingTimeMs: elapsedMs
            )
        }.value
    }
}
