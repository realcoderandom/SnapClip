import Foundation
import Testing
@testable import SnapClipCore

@Suite("Foreground recognition sessions")
@MainActor
struct VisionResultSessionTests {
    private func result(_ text: String, codes: [String] = []) -> VisionAnalysisResult {
        VisionAnalysisResult(
            fullText: text,
            textBlocks: text.isEmpty ? [] : [RecognizedTextBlock(text: text, confidence: 1, boundingBox: .zero)],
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
        session.start(mode: .qrCode) {
            await withCheckedContinuation { delayed = $0 }
            finished = true
            if fails { throw VisionRecognitionError.invalidImageData }
            return result("", codes: ["old"])
        } onResult: { saved.append(contentsOf: $0.barcodes.map(\.payload)) }
        try await waitFor { delayed != nil }
        session.start(mode: .text) { result("new") } onResult: { saved.append($0.fullText) }
        try await waitFor { saved == ["new"] }
        session.editableText = "user edit"
        delayed?.resume()
        try await waitFor { finished }
        guard case .result(let visible) = session.state else {
            Issue.record("The current result disappeared")
            return
        }
        #expect(visible.fullText == "new")
        #expect(session.mode == .text)
        #expect(session.editableText == "user edit")
        #expect(saved == ["new"])
    }

    @Test("Closing during an analysis prevents a late completion from reviving the panel")
    func dismissed() async throws {
        let session = VisionResultSession()
        var delayed: CheckedContinuation<Void, Never>?
        var finished = false
        session.start(mode: .text) {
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

    @Test("The analysis input is released on success or when closing a failed request", arguments: [false, true])
    func releasesInput(fails: Bool) async throws {
        final class Input {}
        let session = VisionResultSession()
        weak var retained: Input?
        do {
            let input = Input()
            retained = input
            session.start(mode: .text) {
                defer { withExtendedLifetime(input) {} }
                if fails { throw VisionRecognitionError.invalidImageData }
                return result("recognized")
            }
        }
        if fails {
            try await waitFor { if case .failure = session.state { true } else { false } }
            #expect(retained != nil) // Retry still needs the original input.
            session.close()
        } else {
            try await waitFor { session.editableText == "recognized" }
        }
        try await waitFor { retained == nil }
        #expect(session.payload == (fails ? "" : "recognized"))
    }

    @Test("Equal text from two requests starts a fresh editor")
    func sameText() async throws {
        let session = VisionResultSession()
        session.start(mode: .text) { result("same") }
        try await waitFor { session.editableText == "same" }
        let previous = session.requestID
        session.editableText = "edited"
        session.start(mode: .text) { result("same") }
        #expect(previous != session.requestID)
        try await waitFor { session.editableText == "same" }
    }

    @Test("Each mode exposes only its own result and copy or pin payload, even from a mixed cache")
    func mixedCache() async throws {
        let session = VisionResultSession()
        let mixed = result("label", codes: ["A", "B"])
        session.start(mode: .text) { mixed }
        try await waitFor { session.editableText == "label" }
        guard case .result(let text) = session.state else {
            Issue.record("Missing text result")
            return
        }
        #expect(text.barcodes.isEmpty)
        #expect(text.textBlocks == mixed.textBlocks)
        session.editableText = "edited"
        #expect(session.payload == "edited")

        session.start(mode: .qrCode) { mixed }
        #expect(session.editableText.isEmpty)
        try await waitFor { if case .result = session.state { true } else { false } }
        guard case .result(let codes) = session.state else { return }
        #expect(codes.fullText.isEmpty)
        #expect(codes.textBlocks.isEmpty)
        #expect(session.editableText.isEmpty)
        #expect(session.payload == "A\nB")
    }

    @Test("An unrelated result stays empty without changing modes", arguments: [VisionRecognitionMode.text, .qrCode])
    func noFallback(mode: VisionRecognitionMode) async throws {
        let session = VisionResultSession()
        session.start(mode: mode) {
            mode == .text ? result("", codes: ["only code"]) : result("only text")
        } onResult: { saved in
            #expect(saved.isEmpty)
        }
        try await waitFor { if case .result = session.state { true } else { false } }
        guard case .result(let visible) = session.state else { return }
        #expect(visible.isEmpty)
        #expect(session.mode == mode)
        #expect(session.payload.isEmpty)
        #expect(session.editableText.isEmpty)
    }

    @Test("Retry creates a new subscription and preserves the QR code request")
    func retry() async throws {
        let session = VisionResultSession()
        var attempts = 0
        var saved: [String] = []
        session.start(mode: .qrCode) {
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
        #expect(session.mode == .qrCode)
        #expect(session.payload == "only code")
        session.close()
        session.retry()
        #expect(session.requestID == nil)
        #expect(attempts == 2)
    }
}
