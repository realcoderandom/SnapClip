import CoreGraphics
import Foundation
import ImageIO
import Vision

public enum VisionRecognitionError: Error, LocalizedError, Sendable {
    case invalidImageData

    public var errorDescription: String? {
        switch self {
        case .invalidImageData:
            return L10n.text("error.invalidImage", "无法解码图像数据")
        }
    }
}

/// Clipboard image files are immutable. Manual recognition can take over the exact
/// analysis already running for background indexing without keeping a second bitmap.
actor VisionFileRequests {
    private struct Key: Hashable {
        let url: URL
        let maxDimension: Int
    }

    // Keep queued file requests as URLs, not decoded images. Decoding and Vision
    // happen together on this actor so only one full-resolution input is live.
    private actor Worker {
        func run(_ operation: @Sendable () throws -> VisionAnalysisResult) throws -> VisionAnalysisResult {
            try operation()
        }
    }

    private let worker = Worker()
    private var active: [Key: Task<VisionAnalysisResult, Error>] = [:]

    func request(
        url: URL, maxDimension: Int, priority: TaskPriority,
        operation: @escaping @Sendable () throws -> VisionAnalysisResult
    ) -> Task<VisionAnalysisResult, Error> {
        let key = Key(url: url, maxDimension: maxDimension)
        if let existing = active[key] { return existing }
        let task = Task(priority: priority) {
            defer { active[key] = nil }
            return try await worker.run(operation)
        }
        active[key] = task
        return task
    }
}

public struct VisionRecognitionService: Sendable {
    /// Caps the long edge of images fed to Vision to bound memory/ANE usage while keeping
    /// small UI text and QR codes sharp.
    public static let defaultMaxAnalysisDimension: Int = 2560

    public static let defaultBarcodeSymbologies: [VNBarcodeSymbology] = [
        .qr,
        .ean13,
        .ean8,
        .upce,
        .code128,
        .code39,
        .aztec,
        .dataMatrix,
        .pdf417
    ]

    private let fileRequests = VisionFileRequests()

    public init() {}

    public func analyze(
        imageURL: URL,
        priority: TaskPriority = .userInitiated,
        maxDimension: Int = VisionRecognitionService.defaultMaxAnalysisDimension
    ) async throws -> VisionAnalysisResult {
        try Task.checkCancellation()
        let request = await fileRequests.request(url: imageURL, maxDimension: maxDimension, priority: priority) {
            try autoreleasepool {
                let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
                guard let source = CGImageSourceCreateWithURL(
                    imageURL as CFURL,
                    sourceOptions as CFDictionary
                ), let cgImage = Self.decodeImage(from: source, maxDimension: maxDimension) else {
                    throw VisionRecognitionError.invalidImageData
                }
                return try Self.performAnalysis(on: cgImage)
            }
        }
        // Cancelling a subscriber must not invalidate another subscriber's work.
        let result = await request.result
        try Task.checkCancellation()
        return try result.get()
    }

    public func analyze(
        imageData: Data,
        priority: TaskPriority = .userInitiated,
        maxDimension: Int = VisionRecognitionService.defaultMaxAnalysisDimension
    ) async throws -> VisionAnalysisResult {
        try await Task.detached(priority: priority) {
            try autoreleasepool {
                let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
                guard let source = CGImageSourceCreateWithData(
                    imageData as CFData,
                    sourceOptions as CFDictionary
                ), let cgImage = Self.decodeImage(from: source, maxDimension: maxDimension) else {
                    throw VisionRecognitionError.invalidImageData
                }
                return try Self.performAnalysis(on: cgImage)
            }
        }.value
    }

    public func analyze(
        cgImage: CGImage,
        priority: TaskPriority = .userInitiated,
        maxDimension: Int = VisionRecognitionService.defaultMaxAnalysisDimension
    ) async throws -> VisionAnalysisResult {
        try await Task.detached(priority: priority) {
            try autoreleasepool {
                let targetImage = Self.downscaleIfNeeded(cgImage, maxDimension: maxDimension)
                return try Self.performAnalysis(on: targetImage)
            }
        }.value
    }

    private static func performAnalysis(on cgImage: CGImage) throws -> VisionAnalysisResult {
        let start = CFAbsoluteTimeGetCurrent()

        let textRequest = VNRecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.usesLanguageCorrection = true
        textRequest.automaticallyDetectsLanguage = true
        textRequest.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP"]

        let barcodeRequest = VNDetectBarcodesRequest()
        barcodeRequest.symbologies = defaultBarcodeSymbologies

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
    }

    private static func decodeImage(from source: CGImageSource, maxDimension: Int) -> CGImage? {
        let noCacheOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        let maxSide = max(256, maxDimension)

        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, noCacheOptions as CFDictionary) as? [CFString: Any],
           let width = props[kCGImagePropertyPixelWidth] as? Int,
           let height = props[kCGImagePropertyPixelHeight] as? Int,
           max(width, height) > maxSide {
            let downsampleOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: false,
                kCGImageSourceThumbnailMaxPixelSize: maxSide
            ]
            if let downsampled = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                downsampleOptions as CFDictionary
            ) {
                return downsampled
            }
        }

        return CGImageSourceCreateImageAtIndex(source, 0, noCacheOptions as CFDictionary)
    }

    private static func downscaleIfNeeded(_ image: CGImage, maxDimension: Int) -> CGImage {
        let maxSide = max(256, maxDimension)
        let currentMax = max(image.width, image.height)
        guard currentMax > maxSide else { return image }

        let scale = CGFloat(maxSide) / CGFloat(currentMax)
        let targetWidth = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let targetHeight = max(1, Int((CGFloat(image.height) * scale).rounded()))
        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return context.makeImage() ?? image
    }
}
