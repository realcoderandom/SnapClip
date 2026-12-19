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

public enum VisionRecognitionMode: Hashable, Sendable, Codable {
    case text, qrCode
}

/// Only the opt-in background index collects both types of searchable metadata.
enum VisionWork: Hashable, Sendable, Codable {
    case manual(VisionRecognitionMode)
    case clipboardIndex
}

/// A file is immutable, but different recognition modes must never share results.
actor VisionFileRequests {
    private struct Key: Hashable {
        let url: URL
        let maxDimension: Int
        let work: VisionWork
    }

    private var active: [Key: Task<VisionAnalysisResult, Error>] = [:]

    func request(
        url: URL, maxDimension: Int, work: VisionWork, priority: TaskPriority,
        operation: @escaping @Sendable () async throws -> VisionAnalysisResult
    ) -> Task<VisionAnalysisResult, Error> {
        let key = Key(url: url, maxDimension: maxDimension, work: work)
        if let existing = active[key] { return existing }
        let task = Task(priority: priority) {
            defer { active[key] = nil }
            return try await operation()
        }
        active[key] = task
        return task
    }
}

public struct VisionRecognitionService: Sendable {
    /// Caps the long edge of images fed to Vision to bound memory/ANE usage while keeping
    /// small UI text and QR codes sharp.
    public static let defaultMaxAnalysisDimension: Int = 2560

    private let fileRequests = VisionFileRequests()
    private let worker: Worker

    /// The desktop app can restart its own executable in headless recognition mode.
    /// Library users and tests can also run Vision in the current process.
    public init(workerExecutable: URL? = nil) {
        worker = Worker(executable: workerExecutable)
    }

    typealias Launch = @Sendable (URL) throws -> any VisionWorkerProcess

    init(workerExecutable: URL, launch: @escaping Launch) {
        worker = Worker(executable: workerExecutable, launch: launch)
    }

    private enum Input: Sendable {
        case file(URL)
        case data(Data)
        case image(CGImage)

        func decode(maxDimension: Int) throws -> CGImage {
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            let source: CGImageSource?
            switch self {
            case .file(let url): source = CGImageSourceCreateWithURL(url as CFURL, options)
            case .data(let data): source = CGImageSourceCreateWithData(data as CFData, options)
            case .image(let image): return image
            }
            guard let source, let image = VisionRecognitionService.decodeImage(from: source, maxDimension: maxDimension)
            else { throw VisionRecognitionError.invalidImageData }
            return image
        }
    }

    /// Decode, scale and recognize one input at a time, across all entry points.
    /// Queued clipboard files remain URLs until the previous request has released its buffers.
    private actor Worker {
        let executable: URL?
        let launch: Launch
        var process: (any VisionWorkerProcess)?
        var idleTask: Task<Void, Never>?

        init(executable: URL?, launch: @escaping Launch = { try VisionProcess(executable: $0) }) {
            self.executable = executable
            self.launch = launch
        }

        private func releaseIfIdle() {
            guard !Task.isCancelled else { return }
            process = nil
            idleTask = nil
        }

        private func analyzeInWorker(
            _ image: CGImage, executable: URL, work: VisionWork, maxDimension: Int
        ) throws -> VisionAnalysisResult {
            let bitmap = try VisionBitmap(image)
            idleTask?.cancel()
            let current = try process ?? launch(executable)
            process = current
            defer {
                idleTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(5))
                    await self?.releaseIfIdle()
                }
            }
            return try current.analyze(image, bitmap: bitmap, work: work, maxDimension: maxDimension)
        }

        func run(_ input: Input, work: VisionWork, maxDimension: Int) throws -> VisionAnalysisResult {
            try Task.checkCancellation()
            let result = try autoreleasepool {
                let image = try input.decode(maxDimension: maxDimension)
                try Task.checkCancellation()
                let scaled = downscaleIfNeeded(image, maxDimension: maxDimension)
                if let executable, maxDimension <= defaultMaxAnalysisDimension {
                    do {
                        return try analyzeInWorker(scaled, executable: executable, work: work, maxDimension: maxDimension)
                    } catch let error as VisionProcess.RecognitionFailure {
                        throw error
                    } catch let error as POSIXError where error.code == .ETIMEDOUT {
                        // A stuck Vision request cannot notice EOF while processing.
                        // Do not start a second copy of the same job in the menu bar app.
                        process?.terminate()
                        process = nil
                        throw URLError(.timedOut)
                    } catch {
                        // A launch or transport failure must not disable on-device recognition.
                        process = nil
                        try Task.checkCancellation()
                    }
                }
                return try performAnalysis(on: scaled, work: work, maxDimension: maxDimension)
            }
            try Task.checkCancellation()
            return result
        }
    }

    public func analyze(
        imageURL: URL, mode: VisionRecognitionMode,
        priority: TaskPriority = .userInitiated,
        maxDimension: Int = VisionRecognitionService.defaultMaxAnalysisDimension
    ) async throws -> VisionAnalysisResult {
        try await analyze(imageURL: imageURL, work: .manual(mode), priority: priority, maxDimension: maxDimension)
    }

    func analyze(
        imageURL: URL, work: VisionWork, priority: TaskPriority,
        maxDimension: Int = VisionRecognitionService.defaultMaxAnalysisDimension
    ) async throws -> VisionAnalysisResult {
        try Task.checkCancellation()
        let request = await fileRequests.request(
            url: imageURL, maxDimension: maxDimension, work: work, priority: priority
        ) {
            try await worker.run(.file(imageURL), work: work, maxDimension: maxDimension)
        }
        // Cancelling a subscriber must not invalidate another subscriber's work.
        let result = await request.result
        try Task.checkCancellation()
        return try result.get()
    }

    public func analyze(
        imageData: Data, mode: VisionRecognitionMode,
        priority: TaskPriority = .userInitiated,
        maxDimension: Int = VisionRecognitionService.defaultMaxAnalysisDimension
    ) async throws -> VisionAnalysisResult {
        try await analyze(imageData: imageData, work: .manual(mode), priority: priority, maxDimension: maxDimension)
    }

    func analyze(
        imageData: Data, work: VisionWork, priority: TaskPriority,
        maxDimension: Int = VisionRecognitionService.defaultMaxAnalysisDimension
    ) async throws -> VisionAnalysisResult {
        try await run(.data(imageData), work: work, priority: priority, maxDimension: maxDimension)
    }

    public func analyze(
        cgImage: CGImage, mode: VisionRecognitionMode,
        priority: TaskPriority = .userInitiated,
        maxDimension: Int = VisionRecognitionService.defaultMaxAnalysisDimension
    ) async throws -> VisionAnalysisResult {
        try await run(.image(cgImage), work: .manual(mode), priority: priority, maxDimension: maxDimension)
    }

    private func run(
        _ input: Input, work: VisionWork, priority: TaskPriority, maxDimension: Int
    ) async throws -> VisionAnalysisResult {
        try Task.checkCancellation()
        let request = Task(priority: priority) {
            try await worker.run(input, work: work, maxDimension: maxDimension)
        }
        return try await withTaskCancellationHandler {
            try await request.value
        } onCancel: {
            request.cancel()
        }
    }

    static func performAnalysis(
        on image: CGImage, work: VisionWork, maxDimension: Int
    ) throws -> VisionAnalysisResult {
        let start = CFAbsoluteTimeGetCurrent()
        let input: CGImage
        let textRequest: VNRecognizeTextRequest?
        let qrRequest: VNDetectBarcodesRequest?
        switch work {
        case .manual(.text):
            input = OCRPreprocessor.enhance(image, maxDimension: maxDimension) ?? image
            textRequest = makeTextRequest()
            qrRequest = nil
        case .manual(.qrCode):
            input = image
            textRequest = nil
            qrRequest = makeQRRequest()
        case .clipboardIndex:
            // Retain the single-pass, unenhanced background memory budget.
            input = image
            textRequest = makeTextRequest()
            qrRequest = makeQRRequest()
        }
        try Task.checkCancellation()
        let requests: [VNRequest?] = [textRequest, qrRequest]
        try VNImageRequestHandler(cgImage: input, options: [:]).perform(requests.compactMap { $0 })

        let textObservations = textRequest?.results ?? []
        let textBlocks: [RecognizedTextBlock] = textObservations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return RecognizedTextBlock(
                text: candidate.string,
                confidence: candidate.confidence,
                boundingBox: observation.boundingBox
            )
        }

        // Keep opt-in background indexing on its original single-image budget.
        let fullText = work == .manual(.text)
            ? OCRCodeLayout.recognizedText(textBlocks, image: input)
            : textBlocks.map(\.text).joined(separator: "\n")

        let barcodeObservations = qrRequest?.results ?? []
        let barcodes: [DetectedBarcode] = barcodeObservations.compactMap { observation in
            guard observation.symbology == .qr, let payload = observation.payloadStringValue,
                  !payload.isEmpty else { return nil }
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

    private static func makeTextRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP"]
        return request
    }

    private static func makeQRRequest() -> VNDetectBarcodesRequest {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        return request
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

    static func downscaleIfNeeded(_ image: CGImage, maxDimension: Int) -> CGImage {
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
