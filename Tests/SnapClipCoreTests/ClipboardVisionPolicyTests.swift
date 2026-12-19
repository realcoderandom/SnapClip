import Foundation
import Testing
@testable import SnapClipCore

@Suite("ClipboardVisionPolicy")
@MainActor
struct ClipboardVisionPolicyTests {
    @Test("Recognition counts ignore layout whitespace and preserve composed characters")
    func recognizedCharacterCount() {
        #expect(ClipboardItem.recognizedCharacterCount("  中\n文\t e\u{301}\r\n 👩🏽‍💻 ") == 4)
        #expect(ClipboardItem.recognizedCharacterCount(" \n\u{3000}") == 0)
    }

    @Test("Copying QR contents preserves ordering, line breaks and the original OCR")
    func qrPayload() {
        let codes = ["https://example.com/a", "  line 1\nline 2  "]
        var item = ClipboardItem(kind: .image, contentHash: "scan", ocrText: "OCR", detectedQRCodes: codes)
        #expect(item.qrCodePayload == "https://example.com/a\n  line 1\nline 2  ")
        item.detectedQRCodes.removeFirst()
        #expect(item.qrCodePayload == codes[1])
        #expect(item.ocrText == "OCR")
    }

    @Test("Defaults to manual on-demand OCR and persists user selection")
    func defaultOCRModeIsManual() throws {
        let suiteName = "SnapClipTests.OCRMode.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Even if the legacy key was previously true, the redesigned policy starts in manual mode.
        defaults.set(true, forKey: "snapclip.autoOCRClipboardImages")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.clipboardImageOCRMode == .manual)

        settings.clipboardImageOCRMode = .automaticBackground
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.clipboardImageOCRMode == .automaticBackground)
    }

    @Test("Image previewTitle stays clean after OCR metadata is cached")
    func imagePreviewTitleRemainsStable() {
        var item = ClipboardItem(
            kind: .image,
            imageFileName: "sample.png",
            imageWidth: 1440,
            imageHeight: 900,
            contentHash: "hash-img-1"
        )
        let originalTitle = item.previewTitle
        #expect(originalTitle == "\(item.kind.displayName) (1440 × 900)")
        #expect(!item.hasOCRText)
        #expect(!item.hasQRCodes)
        #expect(!item.hasVisionMetadata)

        item.ocrText = "   \n  "
        #expect(!item.hasOCRText)
        #expect(!item.hasVisionMetadata)

        item.ocrText = "Hello OCR Result"
        item.detectedQRCodes = ["https://example.com"]
        #expect(item.hasOCRText)
        #expect(item.hasQRCodes)
        #expect(item.hasVisionMetadata)
        #expect(item.previewTitle == originalTitle)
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
        for _ in 0..<40 where completedIDs.count < 2 {
            try await Task.sleep(for: .milliseconds(15))
        }

        #expect(completedIDs == [validA.id, validB.id])
        #expect(await tracker.maxObservedConcurrency == 1)
        #expect(indexer.pendingCount == 0)
    }

    @Test("Background indexer cancelAll prevents queued jobs from running")
    func backgroundIndexerCancelAll() async throws {
        var completedIDs: [UUID] = []

        let indexer = ClipboardVisionIndexer(
            analyzer: { _ in
                try await Task.sleep(for: .milliseconds(80))
                return VisionAnalysisResult(fullText: "Done", textBlocks: [], barcodes: [], processingTimeMs: 5)
            },
            onComplete: { id, _ in
                completedIDs.append(id)
            }
        )

        let item1 = ClipboardItem(kind: .image, imageWidth: 300, imageHeight: 200, contentHash: "c1")
        let item2 = ClipboardItem(kind: .image, imageWidth: 300, imageHeight: 200, contentHash: "c2")
        let payload = Data([0x89, 0x50, 0x4E, 0x47])

        #expect(indexer.enqueue(item: item1, imageData: payload) == true)
        #expect(indexer.enqueue(item: item2, imageData: payload) == true)

        indexer.cancelAll()
        #expect(indexer.pendingCount == 0)

        try await Task.sleep(for: .milliseconds(120))
        #expect(completedIDs.isEmpty)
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
        for _ in 0..<100 where started.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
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
        for _ in 0..<100 where indexer.pendingCount > 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(indexer.pendingCount == 0)
        #expect(completed == (cancelAll ? ["3"] : ["2", "3"]))
        #expect(await tracker.maxObservedConcurrency == 1)
    }

    @Test("Background indexer accepts URL-backed jobs without retaining raw image bytes")
    func backgroundIndexerURLBackedQueue() async throws {
        var analyzedURLs: [URL] = []
        var completedIDs: [UUID] = []

        let indexer = ClipboardVisionIndexer(
            fileAnalyzer: { url in
                await MainActor.run {
                    analyzedURLs.append(url)
                }
                return VisionAnalysisResult(
                    fullText: "URL-OCR",
                    textBlocks: [],
                    barcodes: [],
                    processingTimeMs: 4
                )
            },
            onComplete: { id, _ in
                completedIDs.append(id)
            }
        )

        let item = ClipboardItem(
            kind: .image,
            imageFileName: "disk.png",
            imageWidth: 400,
            imageHeight: 300,
            contentHash: "url-job-1"
        )
        let fakeURL = URL(fileURLWithPath: "/tmp/snapclip-disk.png")
        #expect(indexer.enqueue(item: item, imageURL: fakeURL) == true)
        #expect(indexer.enqueue(item: item, imageURL: fakeURL) == false) // deduplicated

        for _ in 0..<40 where completedIDs.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(completedIDs == [item.id])
        #expect(analyzedURLs == [fakeURL])
        #expect(indexer.pendingCount == 0)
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
