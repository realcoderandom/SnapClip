import Foundation
import Testing
@testable import SnapClipCore

@Suite("Clipboard memory and deferred deletion")
@MainActor
struct ClipboardMemoryTests {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("SnapClipMemory-\(UUID().uuidString)", isDirectory: true)

    private func makeStore(maxItems: Int = 300) -> ClipboardStore {
        ClipboardStore(storageDirectory: directory, maxItems: maxItems, usePagedSummaries: true)
    }

    private func stage(_ store: ClipboardStore, ids: Set<UUID>? = nil, clear: Bool = true) async throws -> ClipboardDeletionBatch {
        let result: ClipboardDeletionBatch? = try await withCheckedThrowingContinuation { continuation in
            store.enqueueDeletion(ids: ids, unpinnedOnly: clear) { continuation.resume(with: $0) }
        }
        return try #require(result)
    }

    @discardableResult
    private func finish(_ store: ClipboardStore, _ batch: ClipboardDeletionBatch, undo: Bool) async throws -> [String] {
        try await withCheckedThrowingContinuation { continuation in
            if undo {
                store.enqueueUndo(batch) { continuation.resume(with: $0) }
            } else {
                store.enqueueFinalize(batch) { continuation.resume(with: $0) }
            }
        }
    }

    @Test("Clear only affects the confirmed rows still unpinned and an undo reuses the original payload")
    func clearAndUndo() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = makeStore()
        let text = String(repeating: "abc", count: 40_000) + "findDeepText"
        store.enqueueText(text)
        store.enqueueText("pin this")
        store.enqueueText("already pinned")
        await store.waitForPendingChanges()
        let pinned = try #require(store.items.first)
        store.togglePin(id: pinned.id)
        let pin = try #require(store.items.first { !$0.isPinned })
        let old = try #require(store.items.last)
        let confirmed = store.unpinnedIDsForClear()
        #expect(confirmed == [pin.id, old.id])
        store.enqueueTogglePin(id: pinned.id)
        store.enqueueText("copied while confirming")
        store.enqueueTogglePin(id: pin.id)
        let batch = try await stage(store, ids: confirmed)
        #expect(batch.count == 1)
        #expect(store.pinnedCount == 1)
        #expect(store.items.compactMap(\.textContent) == ["pin this", "copied while confirming", "already pinned"])
        #expect(try await store.searchIDs(query: "findDeepText").isEmpty)
        #expect(await store.loadPreview(for: old) == nil)
        #expect(await store.loadText(for: old) == nil)
        try await finish(store, batch, undo: true)
        let restored = try #require(store.items.last)
        #expect(restored.id == old.id)
        #expect(restored.textContent?.count == 128)
        #expect(await store.loadPreview(for: old)?.text == String(text.prefix(16_000)))
        #expect(await store.loadText(for: restored) == text)
        #expect(try await store.searchIDs(query: "findDeepText") == [old.id])
        let reopened = makeStore()
        #expect(reopened.items.map(\.id) == store.items.map(\.id))
        #expect(reopened.items.last?.textContent?.count == 128)
    }

    @Test("New copies win on undo, discarded image files are cleaned, and pending batches are independent")
    func reCopyAndFinalize() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = makeStore()
        let image = Data([1, 2, 3])
        let original = try #require(store.addImage(pngData: image, width: 2, height: 2))
        let ocr = String(repeating: "文", count: 4000)
        store.enqueueVisionMetadata(id: original.id, ocrText: ocr, qrCodes: ["old code"])
        let oldBatch = try await stage(store)
        #expect(await store.loadImageData(for: original) == image)
        let replacement = try #require(store.addImage(pngData: image, width: 2, height: 2))
        let second = try #require(store.addImage(pngData: Data([2]), width: 1, height: 1))
        store.enqueueTogglePin(id: second.id)
        let secondBatch = try await stage(store, ids: [second.id], clear: false)
        let discarded = try await finish(store, oldBatch, undo: true)
        #expect(discarded.first == original.imageFileName)
        #expect(await store.loadImageData(for: original) == nil)
        #expect(store.items.map(\.id) == [replacement.id])
        #expect(try await store.searchIDs(query: "old code").isEmpty)
        try await finish(store, secondBatch, undo: false)
        #expect(await store.loadImageData(for: second) == nil)
        #expect(await store.loadImageData(for: replacement) == image)
        #expect(makeStore().items.map(\.id) == [replacement.id])
    }

    @Test("Restart finishes pending image cleanup and restores no deleted rows")
    func interruptedDeletion() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let file: URL
        do {
            let store = makeStore()
            let image = try #require(store.addImage(pngData: Data([1]), width: 1, height: 1))
            file = try #require(store.imageURL(for: image))
            _ = try await stage(store)
            #expect(FileManager.default.fileExists(atPath: file.path))
            await store.finishPendingChanges()
        }
        let store = makeStore()
        #expect(store.items.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("Filtered pages with a common first ID load independently, evict old pages and ignore stale summaries")
    func pages() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = makeStore()
        let rows = (0..<260).map { i in
            ClipboardItem(kind: .text, updatedAt: Date(timeIntervalSince1970: Double(300-i)),
                          textContent: String(repeating: "长文本", count: 800) + "row-\(i)", contentHash: "\(i)")
        }
        store.enqueueRestore(rows)
        await store.waitForPendingChanges()
        #expect(store.items.allSatisfy { $0.textContent?.count == 128 && $0.isTextContentTruncated })
        let pages = ClipboardSummaryPages()
        let all = ClipboardHistoryIndex(items: store.items)
        let subset = ClipboardHistoryIndex(items: store.items, matches: [rows[0].id, rows[66].id])
        func load(_ index: ClipboardHistoryIndex, _ row: Int) async throws -> ClipboardItem {
            let id = rows[row].id
            for _ in 0..<3 { pages.request(containing: id, history: index, store: store) }
            for _ in 0..<200 {
                if let item = pages.summary(id: id, revision: store.revision) { return item }
                try await Task.sleep(for: .milliseconds(5))
            }
            throw ClipboardDatabaseError.executionFailed(message: "Summary page timed out")
        }
        let first = try await load(all, 0)
        #expect(first.textContent?.count == 2048)
        #expect(try await load(subset, 66).id == rows[66].id)
        _ = try await load(all, 130)
        _ = try await load(all, 200)
        #expect(pages.summary(id: rows[1].id, revision: store.revision) == nil)
        store.enqueueTogglePin(id: first.id)
        await store.waitForPendingChanges()
        #expect(pages.summary(id: first.id, revision: store.revision) == nil)
        pages.request(containing: first.id, history: all, store: store)
        pages.removeAll()
        _ = try await store.loadSummaries(ids: [first.id])
        #expect(pages.summary(id: first.id, revision: store.revision) == nil)
    }
}
