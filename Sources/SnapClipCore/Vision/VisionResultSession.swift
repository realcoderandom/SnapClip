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
    public private(set) var state: State = .loading
    public var editableText = ""
    @ObservationIgnored private var subscription: Task<Void, Never>?
    @ObservationIgnored private var retryRequest: (Analysis, Completion)?

    public init() {}

    public func start(analyze: @escaping Analysis, onResult: @escaping Completion = { _ in }) {
        subscription?.cancel()
        retryRequest = nil
        let id = UUID()
        requestID = id
        editableText = ""
        state = .loading
        subscription = Task { [weak self] in
            guard !Task.isCancelled else { return }
            do {
                let result = try await analyze()
                guard !Task.isCancelled, let self, self.requestID == id else { return }
                self.subscription = nil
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
        start(analyze: analyze, onResult: onResult)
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
