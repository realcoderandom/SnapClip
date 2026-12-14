import Foundation
import Observation

/// Owns the foreground panel's subscription. File recognition may also have an
/// independent subscriber in the background indexer.
@MainActor
@Observable
public final class VisionResultSession {
    public enum State: Sendable {
        case loading
        case result(VisionAnalysisResult)
        case failure(String)
    }

    public typealias Analysis = @MainActor () async throws -> VisionAnalysisResult
    public typealias Completion = @MainActor (VisionAnalysisResult) -> Void

    public private(set) var requestID: UUID?
    public private(set) var mode: VisionRecognitionMode = .text
    public private(set) var state: State = .loading
    public var editableText = ""

    public var payload: String {
        guard case .result(let result) = state else { return "" }
        switch mode {
        case .text: return editableText
        case .qrCode: return result.barcodes.map(\.payload).joined(separator: "\n")
        }
    }

    @ObservationIgnored private var subscription: Task<Void, Never>?
    @ObservationIgnored private var retryRequest: (Analysis, Completion)?

    public init() {}

    public func start(
        mode: VisionRecognitionMode, analyze: @escaping Analysis, onResult: @escaping Completion = { _ in }
    ) {
        subscription?.cancel()
        retryRequest = nil
        let id = UUID()
        requestID = id
        self.mode = mode
        editableText = ""
        state = .loading
        subscription = Task { [weak self] in
            guard !Task.isCancelled else { return }
            do {
                let analysis = try await analyze()
                guard !Task.isCancelled, let self, self.requestID == id else { return }
                self.subscription = nil
                // Older cached results can contain both text and codes.
                let result = VisionAnalysisResult(
                    fullText: mode == .text ? analysis.fullText : "",
                    textBlocks: mode == .text ? analysis.textBlocks : [],
                    barcodes: mode == .qrCode ? analysis.barcodes : [],
                    processingTimeMs: analysis.processingTimeMs
                )
                self.editableText = result.fullText
                self.state = .result(result)
                onResult(result)
            } catch {
                guard !Task.isCancelled, let self, self.requestID == id else { return }
                self.subscription = nil
                self.retryRequest = (analyze, onResult)
                self.state = .failure(error.localizedDescription)
            }
        }
    }

    public func retry() {
        guard let (analyze, onResult) = retryRequest else { return }
        start(mode: mode, analyze: analyze, onResult: onResult)
    }

    public func close() {
        subscription?.cancel()
        subscription = nil
        retryRequest = nil
        requestID = nil
        editableText = ""
        state = .loading
    }
}
