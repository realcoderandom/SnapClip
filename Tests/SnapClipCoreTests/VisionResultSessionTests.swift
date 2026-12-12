import Foundation
import Testing
@testable import SnapClipCore

@Suite("Foreground recognition sessions")
@MainActor
struct VisionResultSessionTests {
    private func result(_ text: String, codes: [String] = []) -> VisionAnalysisResult {
        VisionAnalysisResult(
            fullText: text, textBlocks: [],
            barcodes: codes.map { DetectedBarcode(payload: $0, symbology: "QR", boundingBox: .zero) },
            processingTimeMs: 0
        )
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        try #require(condition())
    }

    @Test("A late result or error cannot replace a newer edit or persist old metadata", arguments: [false, true])
    func superseded(fails: Bool) async throws {
        let session = VisionResultSession()
        var delayed: CheckedContinuation<Void, Never>?
        var finished = false
        var saved: [String] = []
        session.start {
            await withCheckedContinuation { delayed = $0 }
            finished = true
            if fails { throw VisionRecognitionError.invalidImageData }
            return result("old")
        } onResult: { saved.append($0.fullText) }
        try await waitFor { delayed != nil }
        session.start { result("new") } onResult: { saved.append($0.fullText) }
        try await waitFor { saved == ["new"] }
        session.editableText = "user edit"
        delayed?.resume()
        try await waitFor { finished }
        guard case .result(let visible) = session.state else {
            Issue.record("The current result disappeared")
            return
        }
        #expect(visible.fullText == "new")
        #expect(session.editableText == "user edit")
        #expect(saved == ["new"])
    }

    @Test("Closing during an analysis prevents a late completion from reviving the panel")
    func dismissed() async throws {
        let session = VisionResultSession()
        var delayed: CheckedContinuation<Void, Never>?
        var finished = false
        session.start {
            await withCheckedContinuation { delayed = $0 }
            finished = true
            return result("late")
        } onResult: { _ in Issue.record("Dismissed subscription persisted metadata") }
        try await waitFor { delayed != nil }
        session.close()
        delayed?.resume()
        try await waitFor { finished }
        #expect(session.requestID == nil)
        #expect(session.editableText.isEmpty)
        guard case .loading = session.state else {
            Issue.record("Dismissed result still retained")
            return
        }
    }

    @Test("Equal text from two requests starts a fresh editor")
    func sameText() async throws {
        let session = VisionResultSession()
        session.start { result("same") }
        try await waitFor { session.editableText == "same" }
        let previous = session.requestID
        session.editableText = "edited"
        session.start { result("same") }
        #expect(previous != session.requestID)
        try await waitFor { session.editableText == "same" }
    }

    @Test("Retry creates a new subscription and treats a code-only result as usable")
    func retry() async throws {
        let session = VisionResultSession()
        var attempts = 0
        var saved: [String] = []
        session.start {
            attempts += 1
            if attempts == 1 { throw VisionRecognitionError.invalidImageData }
            return result("", codes: ["only code"])
        } onResult: { saved = $0.barcodes.map(\.payload) }
        try await waitFor { if case .failure = session.state { true } else { false } }
        let previous = session.requestID
        session.retry()
        #expect(previous != session.requestID)
        try await waitFor { saved == ["only code"] }
        guard case .result(let visible) = session.state else {
            Issue.record("Expected a successful retry")
            return
        }
        #expect(!visible.isEmpty)
        #expect(session.editableText.isEmpty)
        session.close()
        session.retry()
        #expect(session.requestID == nil)
        #expect(attempts == 2)
    }
}
