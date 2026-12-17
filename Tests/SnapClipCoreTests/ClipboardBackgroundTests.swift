import Dispatch
import Foundation
import Testing
@testable import SnapClipCore

@Suite("Background clipboard storage")
@MainActor
struct ClipboardBackgroundTests {
    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapClipBackground-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("Cold startup migrates legacy history before accepting the first clipboard events")
    func migrationBeforeWrites() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let oldText = "legacy note"
        let old = ClipboardItem(
            kind: .text, updatedAt: Date(timeIntervalSince1970: 100), textContent: oldText,
            contentHash: ClipboardStore.sha256Hex(Data(oldText.utf8))
        )
        let pinned = ClipboardItem(
            kind: .text, updatedAt: Date(timeIntervalSince1970: 50), textContent: "legacy pin",
            contentHash: "pinned", isPinned: true
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode([old, pinned]).write(to: directory.appendingPathComponent("history.json"))

        let store = ClipboardStore(storageDirectory: directory, loadInBackground: true)
        store.enqueueText("fresh note")
        store.enqueueText(oldText, sourceAppName: "Notes")
        await store.finishPendingChanges()
        #expect(store.items.compactMap(\.textContent) == ["legacy pin", oldText, "fresh note"])
        #expect(store.items.first?.id == pinned.id)
        #expect(store.items.first { $0.id == old.id }?.sourceAppName == "Notes")
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("history.json.migrated").path))

        let reopened = ClipboardStore(storageDirectory: directory, loadInBackground: true)
        // An immediate search also needs to wait for the initial snapshot.
        #expect(try await reopened.searchIDs(query: "legacy") == [pinned.id, old.id])
        #expect(reopened.items.map(\.id) == store.items.map(\.id))
    }

    @Test("Slow image preparation leaves the UI and committed search available and preserves FIFO order")
    func slowImageAndDeduplication() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory, loadInBackground: true)
        store.enqueueText("known before")
        await store.waitForPendingChanges()
        let before = try #require(store.items.first)
        let png = Data([0x89, 0x50, 0x4e, 0x47, 0x01])
        let started = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        var prepared: ClipboardItem?
        store.enqueueImage(sourceAppName: "Preview", sourceAppBundleID: nil, prepare: {
            started.signal()
            // A synchronous enqueue or a search waiting behind this writer must fail, never hang.
            guard !Thread.isMainThread, resume.wait(timeout: .now() + 5) == .success else { return nil }
            return (png, 400, 300)
        }, completion: { prepared = $0 })

        let didStart = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: started.wait(timeout: .now() + 5) == .success)
            }
        }
        #expect(didStart)
        store.enqueueText("known after")
        let matches = try? await store.searchIDs(query: "known")
        #expect(matches == [before.id])
        #expect(store.items.map(\.id) == [before.id])
        resume.signal()
        await store.waitForPendingChanges()
        let image = try #require(prepared)
        let after = try #require(store.items.first)
        #expect(after.textContent == "known after")
        #expect(store.items.map(\.id) == [after.id, image.id, before.id])
        #expect(await store.loadImageData(for: image) == png)

        var duplicate: ClipboardItem?
        store.enqueueImage(sourceAppName: nil, sourceAppBundleID: nil, prepare: {
            (png, 400, 300)
        }, completion: { duplicate = $0 })
        store.enqueueText("known before")
        await store.finishPendingChanges()
        #expect(duplicate?.id == image.id)
        #expect(store.items.map(\.id) == [before.id, image.id, after.id])
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("Images").path)
        #expect(files == [try #require(image.imageFileName)])
    }

    @Test("Text and OCR previews finish before a blocked image writer is released")
    func previewsWhileWriting() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory, usePagedSummaries: true)
        let text = String(repeating: "文", count: 16_001)
        let ocr = String(repeating: "识", count: 200)
        store.enqueueText(text)
        let created = await store.addImageAsync(pngData: Data([1]), width: 1, height: 1)
        let image = try #require(created)
        store.enqueueVisionMetadata(id: image.id, ocrText: ocr, qrCodes: [])
        await store.waitForPendingChanges()
        let note = try #require(store.items.first { $0.isTextContentTruncated })
        let scan = try #require(store.items.first { $0.isOCRTextTruncated })

        let release = DispatchSemaphore(value: 0)
        var imageSaved = false
        await withCheckedContinuation { (started: CheckedContinuation<Void, Never>) in
            store.enqueueImage(sourceAppName: nil, sourceAppBundleID: nil, prepare: {
                started.resume()
                // Bound a regression that puts either preview back in the write FIFO.
                guard release.wait(timeout: .now() + 5) == .success else { return nil }
                return (Data([2]), 2, 2)
            }, completion: { imageSaved = $0 != nil })
        }
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await store.loadPreview(for: note)
        }
        let cancelledPreview = await cancelled.value
        let textPreview = await store.loadPreview(for: note)
        let ocrPreview = await store.loadPreview(for: scan)
        release.signal()
        await store.waitForPendingChanges()

        #expect(imageSaved, "The writer timed out while waiting for previews")
        #expect(cancelledPreview == nil)
        #expect(textPreview?.text == String(text.prefix(16_000)) && textPreview?.truncated == true)
        #expect(ocrPreview?.text == ocr && ocrPreview?.truncated == false)
        #expect(await store.loadText(for: note) == text)
    }

    @Test("Reopened previews stay independent across selections and cancelled subscribers")
    func sharedPreviews() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let prefix = String(repeating: "文", count: 300)
        let items: [ClipboardItem]
        do {
            let initial = ClipboardStore(storageDirectory: directory, usePagedSummaries: true)
            initial.enqueueText(prefix + "A")
            initial.enqueueText(prefix + "B")
            await initial.finishPendingChanges()
            items = initial.items
        }
        try #require(items.count == 2 && items.allSatisfy(\.isTextContentTruncated))
        let store = ClipboardStore(storageDirectory: directory, loadInBackground: true, usePagedSummaries: true)
        let first = await store.loadPreview(for: items[0])
        #expect(first?.text == prefix + "B")
        let readers = (0..<12).map { i in
            Task { await store.loadPreview(for: items[i % 2]) }
        }
        await Task.yield()
        for i in readers.indices where i.isMultiple(of: 3) { readers[i].cancel() }
        for (i, task) in readers.enumerated() {
            let result = await task.value
            if !task.isCancelled {
                #expect(result?.text == prefix + (i.isMultiple(of: 2) ? "B" : "A"))
                #expect(result?.truncated == false)
            }
        }
        #expect(await store.loadPreview(for: items[1])?.text == prefix + "A")
    }

    @Test("Queued pins and OCR are searchable beyond the preview and survive removal, undo and reopen")
    func metadataAndUndo() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory, loadInBackground: true)
        let prefix = String(repeating: "x", count: ClipboardItem.inlineTextPreviewLimit)
        let text = prefix + "shared text tail"
        let ocr = prefix + "shared OCR 贴图"
        let png = Data([0x89, 0x50, 0x4e, 0x47, 0x02])
        let created = await store.addImageAsync(pngData: png, width: 320, height: 240)
        let image = try #require(created)
        store.enqueueText(text)
        store.enqueueTogglePin(id: image.id)
        store.enqueueVisionMetadata(id: image.id, ocrText: ocr, qrCodes: ["https://example.com/barcode"])
        store.releaseFullTextCache()
        await store.waitForPendingChanges()
        let pinned = try #require(store.items.first)
        let note = try #require(store.items.last)
        #expect(pinned.id == image.id && pinned.isPinned && pinned.isOCRTextTruncated)
        #expect(note.isTextContentTruncated)
        #expect(try await store.searchIDs(query: "shared") == [image.id, note.id])
        #expect(try await store.searchIDs(query: "贴图") == [image.id])
        #expect(try await store.searchIDs(query: "barcode") == [image.id])
        #expect(await store.loadText(for: note) == text)
        #expect(await store.loadOCRText(for: pinned) == ocr)

        var removed: [ClipboardItem] = []
        store.enqueueRemoval(ids: [image.id, note.id]) { removed = $0 }
        await store.waitForPendingChanges()
        #expect(store.items.isEmpty)
        #expect(try await store.searchIDs(query: "shared").isEmpty)
        #expect(removed.first?.ocrText == ocr)
        #expect(removed.last?.textContent == text)
        #expect(await store.loadImageData(for: image) == png)
        store.enqueueRestore(removed)
        await store.finishPendingChanges()

        let reopened = ClipboardStore(storageDirectory: directory, loadInBackground: true)
        await reopened.waitForPendingChanges()
        #expect(reopened.items.map(\.id) == [image.id, note.id])
        #expect(try await reopened.searchIDs(query: "shared") == [image.id, note.id])
        let restoredImage = try #require(reopened.items.first)
        let restoredNote = try #require(reopened.items.last)
        #expect(await reopened.loadOCRText(for: restoredImage) == ocr)
        #expect(await reopened.loadText(for: restoredNote) == text)
        #expect(await reopened.loadImageData(for: restoredImage) == png)
    }

    @Test("A late automatic index only fills missing fields after a manual scan")
    func manualScanTakesPriority() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory, usePagedSummaries: true)
        let first = try #require(store.addImage(pngData: Data([1]), width: 1, height: 1))
        let second = try #require(store.addImage(pngData: Data([2]), width: 1, height: 1))
        let enhanced = String(repeating: "Enhanced", count: 200)
        #expect(await store.replaceOCRText(id: first.id, text: enhanced))
        #expect(await store.replaceQRCodes(id: second.id, codes: ["Manual"]))
        for id in [first.id, second.id] {
            store.enqueueMissingVisionMetadata(id: id, ocrText: "Original", qrCodes: ["Background"])
        }
        await store.waitForPendingChanges()
        let a = try #require(store.items.first { $0.id == first.id })
        let b = try #require(store.items.first { $0.id == second.id })
        #expect(await store.loadOCRText(for: a) == enhanced)
        #expect(a.detectedQRCodes == ["Background"])
        #expect(b.ocrText == "Original")
        #expect(b.detectedQRCodes == ["Manual"])
    }

    @Test("Independent OCR and QR scans preserve full text, search results and history order",
          arguments: [true, false])
    func independentVisionUpdates(paged: Bool) async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory, usePagedSummaries: paged)
        let item = try #require(store.addImage(pngData: Data([1]), width: 1, height: 1))
        let order = store.orderRevision
        let longText = String(repeating: "文", count: 4_096) + "searchable tail"
        let codes = ["https://example.com/scan", "条码"]
        store.enqueueVisionMetadata(id: item.id, ocrText: longText, qrCodes: ["obsolete"])
        #expect(await store.replaceQRCodes(id: item.id, codes: codes))

        let resident = try #require(store.items.first)
        #expect(resident.isOCRTextTruncated)
        #expect(resident.ocrText?.count == (paged ? 128 : ClipboardItem.inlineTextPreviewLimit))
        #expect(resident.detectedQRCodes == codes)
        let summaries = try await store.loadSummaries(ids: [item.id])
        let page = try #require(summaries.first)
        #expect(page.ocrText?.count == ClipboardItem.inlineTextPreviewLimit)
        #expect(page.detectedQRCodes == codes)
        #expect(await store.loadOCRText(for: page) == longText)
        #expect(try await store.searchIDs(query: "searchable tail") == [item.id])
        #expect(try await store.searchIDs(query: "obsolete").isEmpty)

        // Replacing OCR also evicts the previous full text loaded above.
        #expect(await store.replaceOCRText(id: item.id, text: longText + " revised"))
        #expect(await store.loadPreview(for: resident)?.text == longText + " revised")
        #expect(await store.loadOCRText(for: resident) == longText + " revised")
        #expect(await store.replaceOCRText(id: item.id, text: nil))
        #expect(await store.loadPreview(for: resident) == nil)
        let cleared = try #require(store.items.first)
        #expect(cleared.ocrText == nil && !cleared.isOCRTextTruncated)
        #expect(cleared.detectedQRCodes == codes)
        #expect(await store.loadOCRText(for: resident) == nil)
        #expect(try await store.searchIDs(query: "searchable tail").isEmpty)
        #expect(try await store.searchIDs(query: "example.com/scan") == [item.id])
        #expect(try await store.searchIDs(query: "条码") == [item.id])

        #expect(await store.replaceOCRText(id: item.id, text: longText))
        #expect(await store.replaceQRCodes(id: item.id, codes: []))
        #expect(store.orderRevision == order && store.revision > order)
        #expect(store.items.first?.detectedQRCodes.isEmpty == true)
        let reopened = ClipboardStore(storageDirectory: directory, usePagedSummaries: paged)
        let saved = try #require(reopened.items.first)
        #expect(saved.detectedQRCodes.isEmpty)
        #expect(await reopened.loadOCRText(for: saved) == longText)
        #expect(try await reopened.searchIDs(query: "searchable tail") == [item.id])
        #expect(try await reopened.searchIDs(query: "example.com/scan").isEmpty)
        #expect(try await reopened.searchIDs(query: "条码").isEmpty)
    }

    @Test("Previews cap large text and OCR, preserve composed characters, and never replace full text")
    func previews() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory, loadInBackground: true)
        let exact = String(repeating: "文", count: 16_000)
        let long = String(repeating: "x", count: 15_999) + "👩‍💻" + String(repeating: "末", count: 100_000)
        store.enqueueText(exact)
        store.enqueueText(long)
        let created = await store.addImageAsync(pngData: Data([1, 2, 3]), width: 1, height: 1)
        let image = try #require(created)
        let order = store.orderRevision
        store.enqueueVisionMetadata(id: image.id, ocrText: exact + "更多", qrCodes: [])
        store.releaseFullTextCache()
        await store.waitForPendingChanges()
        #expect(store.orderRevision == order)
        #expect(store.revision > order)
        let exactPreview = await store.loadPreview(for: store.items[2])
        #expect(exactPreview?.text == exact && exactPreview?.truncated == false)
        let note = store.items[1]
        let preview = await store.loadPreview(for: note)
        #expect(preview?.text == String(long.prefix(15_999)) && preview?.truncated == true)
        let ocr = await store.loadPreview(for: store.items[0])
        #expect(ocr?.text == exact && ocr?.truncated == true)
        #expect(await store.loadText(for: note) == long)
        #expect(await store.loadOCRText(for: store.items[0]) == exact + "更多")
        store.enqueueRemoval(ids: [note.id]) { _ in }
        await store.waitForPendingChanges()
        #expect(await store.loadText(for: note) == nil)
        #expect(store.hydratedItem(note).isTextContentTruncated)
    }

    @Test("Changing the limit, clearing and restoring respect pins and drain pending writes before exit")
    func retentionAndShutdown() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory, maxItems: 20, loadInBackground: true)
        store.enqueueText("keep pinned")
        await store.waitForPendingChanges()
        let pin = try #require(store.items.first)
        store.enqueueTogglePin(id: pin.id)
        for index in 0..<12 { store.enqueueText("entry \(index)") }
        store.enqueueMaxItems(10)
        await store.waitForPendingChanges()
        let retained = (2...11).reversed().map { "entry \($0)" }
        #expect(store.items.compactMap(\.textContent) == ["keep pinned"] + retained)

        var removed: [ClipboardItem] = []
        store.enqueueRemoveUnpinned { removed = $0 }
        await store.waitForPendingChanges()
        #expect(store.items.map(\.id) == [pin.id])
        #expect(removed.compactMap(\.textContent) == retained)
        store.enqueueRestore(removed)
        store.enqueueText("last write")
        await store.finishPendingChanges()

        let reopened = ClipboardStore(storageDirectory: directory, maxItems: 10)
        let expected = ["keep pinned", "last write"] + retained.dropLast()
        #expect(reopened.items.compactMap(\.textContent) == expected)
        #expect(reopened.items.map(\.id) == store.items.map(\.id))
        #expect(try await reopened.searchIDs(query: "entry 2").isEmpty)
        #expect(try await reopened.searchIDs(query: "entry").count == 9)
    }
}
