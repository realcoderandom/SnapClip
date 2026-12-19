import Foundation
import Testing
@testable import SnapClipCore

@Suite("ClipboardVisionPolicy")
@MainActor
struct ClipboardVisionPolicyTests {
    private func waitUntil(_ ready: () -> Bool, at location: SourceLocation = #_sourceLocation) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !ready() && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(ready(), "Timed out waiting for the indexer", sourceLocation: location)
    }

    @Test("Recognition counts ignore layout whitespace and preserve composed characters")
    func recognizedCharacterCount() {
        #expect(ClipboardItem.recognizedCharacterCount("  中\n文\t e\u{301}\r\n 👩🏽‍💻 ") == 4)
        #expect(ClipboardItem.recognizedCharacterCount(" \n\u{3000}") == 0)
    }

    @Test("Background indexer runs serially, deduplicates, and filters ineligible images")
    func backgroundIndexerSerialAndFiltered() async throws {
        let tracker = ConcurrencyTracker()
        var completedIDs: [UUID] = []

        let indexer = ClipboardVisionIndexer(
            limits: .init(minSidePixels: 24, maxPixelCount: 1_000_000, maxQueueDepth: 8),
            analyzer: { data in
                await tracker.enter()
                try? await Task.sleep(for: .milliseconds(25))
                await tracker.leave()
                return VisionAnalysisResult(
                    fullText: "Text-\(data.count)",
                    textBlocks: [],
                    barcodes: [],
                    processingTimeMs: 12
                )
            },
            onComplete: { id, _ in
                completedIDs.append(id)
            }
        )

        let tinyIcon = ClipboardItem(
            kind: .image,
            imageFileName: "tiny.png",
            imageWidth: 16,
            imageHeight: 16,
            contentHash: "tiny"
        )
        let hugeCanvas = ClipboardItem(
            kind: .image,
            imageFileName: "huge.png",
            imageWidth: 2000,
            imageHeight: 2000,
            contentHash: "huge"
        )
        let alreadyIndexed = ClipboardItem(
            kind: .image,
            imageFileName: "cached.png",
            imageWidth: 400,
            imageHeight: 300,
            contentHash: "cached",
            ocrText: "Existing OCR"
        )
        let validA = ClipboardItem(
            kind: .image,
            imageFileName: "a.png",
            imageWidth: 400,
            imageHeight: 300,
            contentHash: "a"
        )
        let validB = ClipboardItem(
            kind: .image,
            imageFileName: "b.png",
            imageWidth: 500,
            imageHeight: 300,
            contentHash: "b"
        )

        let payload = Data([0x89, 0x50, 0x4E, 0x47, 0x01])
        #expect(indexer.enqueue(item: tinyIcon, imageData: payload) == false)
        #expect(indexer.enqueue(item: hugeCanvas, imageData: payload) == false)
        #expect(indexer.enqueue(item: alreadyIndexed, imageData: payload) == false)

        #expect(indexer.enqueue(item: validA, imageData: payload) == true)
        #expect(indexer.enqueue(item: validA, imageData: payload) == false) // deduplicated
        #expect(indexer.enqueue(item: validB, imageData: payload) == true)

        // Wait for serial completion
        try await waitUntil { completedIDs.count == 2 }

        #expect(completedIDs == [validA.id, validB.id])
        #expect(await tracker.maxObservedConcurrency == 1)
        #expect(indexer.pendingCount == 0)
    }

    @Test("A full queue evicts the oldest waiting job, and cancelled or evicted IDs can return")
    func waitingQueue() async throws {
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        var started: [UInt8] = []
        var completed: [String] = []
        let indexer = ClipboardVisionIndexer(
            limits: .init(maxQueueDepth: 2),
            analyzer: { data in
                let label = data[0]
                await MainActor.run { started.append(label) }
                if label == 1 { for await _ in gate.stream { break } }
                return VisionAnalysisResult(fullText: "\(label)", textBlocks: [], barcodes: [], processingTimeMs: 0)
            },
            onComplete: { _, result in completed.append(result.fullText) }
        )
        defer { indexer.cancelAll() }
        let items = (0...3).map { ClipboardItem(kind: .image, contentHash: "image-\($0)") }
        func enqueue(_ id: Int, _ label: UInt8) -> Bool {
            indexer.enqueue(item: items[id], imageData: Data([label]))
        }
        #expect(enqueue(0, 1))
        try await waitUntil { !started.isEmpty }
        try #require(started == [1])
        #expect(enqueue(1, 2))
        #expect(enqueue(2, 3))
        #expect(enqueue(3, 4))
        #expect(indexer.pendingCount == 3)
        #expect(!enqueue(2, 5))
        indexer.cancel(itemID: items[2].id)
        #expect(indexer.pendingCount == 2)
        #expect(enqueue(1, 6))
        gate.continuation.finish()
        try await waitUntil { indexer.pendingCount == 0 }
        #expect(completed == ["1", "4", "6"])
        #expect(enqueue(2, 7))
        try await waitUntil { indexer.pendingCount == 0 }
        #expect(started == [1, 4, 6, 7])
        #expect(completed.last == "7")
    }

    @Test("Cancelling before the worker starts discards the entire backlog")
    func backgroundIndexerCancelAll() async throws {
        var completed: [UUID] = []
        let indexer = ClipboardVisionIndexer(analyzer: { _ in
            VisionAnalysisResult(fullText: "Done", textBlocks: [], barcodes: [], processingTimeMs: 0)
        }, onComplete: { id, _ in completed.append(id) })
        for key in ["a", "b"] {
            #expect(indexer.enqueue(item: ClipboardItem(kind: .image, contentHash: key), imageData: Data([1])))
        }
        indexer.cancelAll()
        #expect(indexer.pendingCount == 0)
        let next = ClipboardItem(kind: .image, contentHash: "next")
        #expect(indexer.enqueue(item: next, imageData: Data([1])))
        try await waitUntil { indexer.pendingCount == 0 }
        #expect(completed == [next.id])
    }

    @Test("A cancelled analyzer must exit before another image can start", arguments: [false, true])
    func cancellationWaitsForAnalyzer(cancelAll: Bool) async throws {
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        // Model a synchronous Vision call that ignores cancellation until it returns.
        let held = Task.detached { for await _ in gate.stream { break } }
        let tracker = ConcurrencyTracker()
        var started: [UInt8] = []
        var completed: [String] = []
        let indexer = ClipboardVisionIndexer(
            analyzer: { data in
                let label = data[0]
                await tracker.enter()
                await MainActor.run { started.append(label) }
                if label == 1 { await held.value }
                await tracker.leave()
                return VisionAnalysisResult(fullText: "\(label)", textBlocks: [], barcodes: [], processingTimeMs: 1)
            },
            onComplete: { _, result in completed.append(result.fullText) }
        )
        defer { indexer.cancelAll() }
        let first = ClipboardItem(kind: .image, contentHash: "first")
        let second = ClipboardItem(kind: .image, contentHash: "second")
        #expect(indexer.enqueue(item: first, imageData: Data([1])))
        #expect(indexer.enqueue(item: second, imageData: Data([2])))
        try await waitUntil { !started.isEmpty }
        try #require(started == [1])
        if cancelAll {
            indexer.cancelAll()
            #expect(indexer.pendingCount == 0)
        } else {
            indexer.cancel(itemID: first.id)
            #expect(indexer.pendingCount == 1)
        }
        // Resubmitting the same ID while the old call drains must not revive its result.
        #expect(indexer.enqueue(item: first, imageData: Data([3])))
        #expect(!indexer.enqueue(item: first, imageData: Data([3])))
        try await Task.sleep(for: .milliseconds(30))
        #expect(started == [1])
        #expect(completed.isEmpty)
        #expect(indexer.pendingCount == (cancelAll ? 1 : 2))

        gate.continuation.finish()
        try await waitUntil { indexer.pendingCount == 0 }
        #expect(indexer.pendingCount == 0)
        #expect(completed == (cancelAll ? ["3"] : ["2", "3"]))
        #expect(await tracker.maxObservedConcurrency == 1)
    }
}

private actor ConcurrencyTracker {
    private var current = 0
    private(set) var maxObservedConcurrency = 0

    func enter() {
        current += 1
        if current > maxObservedConcurrency {
            maxObservedConcurrency = current
        }
    }

    func leave() {
        current -= 1
    }
}
