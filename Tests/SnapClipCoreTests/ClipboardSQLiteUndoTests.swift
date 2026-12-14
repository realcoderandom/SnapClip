import Foundation
import SQLite3
import Testing
@testable import SnapClipCore

@Suite("SQLite clipboard undo")
struct ClipboardSQLiteUndoTests {
    private func makeURL() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapClipUndo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.sqlite")
    }

    private func rowCount(_ url: URL) throws -> Int {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try #require(sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        try #require(sqlite3_prepare_v2(handle, "SELECT count(*) FROM clipboard_items", -1, &stmt, nil) == SQLITE_OK)
        try #require(sqlite3_step(stmt) == SQLITE_ROW)
        return Int(sqlite3_column_int64(stmt, 0))
    }

    @Test("Pending records remain on disk but disappear from every reader until undo")
    func visibilityAndCompactRestore() async throws {
        let url = try makeURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let db = try ClipboardSQLiteDatabase(fileURL: url)
        let reader = ClipboardSearchReader(fileURL: url)
        let payload = String(repeating: "x", count: 8_192) + "search marker"
        let note = ClipboardItem(kind: .text, textContent: payload, contentHash: "note", isPinned: true)
        let image = ClipboardItem(
            kind: .image, imageFileName: "screenshot.png", contentHash: "image",
            ocrText: payload, detectedQRCodes: ["qr-result"]
        )
        let other = ClipboardItem(kind: .text, textContent: "unchanged", contentHash: "other")
        try db.importItems([note, image, other])
        #expect(try await reader.searchIDs(query: "marker") == [note.id, image.id])
        let batch = UUID()
        try db.stageDeletion(ids: [note.id, image.id], batchID: batch)
        #expect(try rowCount(url) == 3)
        #expect(try db.itemCount() == 1)
        #expect(try db.fetchAllItems().map(\.id) == [other.id])
        #expect(try db.fetchTextContent(id: note.id) == nil)
        #expect(try db.fetchOCRText(id: image.id) == nil)
        #expect(try db.fetchPreview(id: image.id, ocr: true, limit: 12) == nil)
        #expect(try db.fetchItem(contentHash: note.contentHash) == nil)
        #expect(try db.search(query: "marker", kind: .text).isEmpty)
        #expect(try await reader.searchIDs(query: "ma").isEmpty)
        #expect(try await reader.searchIDs(query: "qr-result").isEmpty)
        let newReader = ClipboardSearchReader(fileURL: url)
        let page = try await newReader.fetchSummaries(ids: [other.id, image.id, note.id, UUID()])
        #expect(page.map(\.id) == [other.id])

        // Late UI and OCR actions cannot change the archived payload.
        try db.setPinned(id: note.id, isPinned: false)
        try db.updateVisionMetadata(id: image.id, ocrText: "late", qrCodes: [])
        #expect(try !db.updateOCRText(id: image.id, text: nil))
        #expect(try !db.updateQRCodes(id: image.id, codes: ["late scan"]))
        #expect(try db.delete(ids: [note.id, image.id]).isEmpty)
        let undo = try db.undoDeletion(batchID: batch, inlineTextLimit: 12)
        #expect(undo.discardedImages.isEmpty)
        #expect(undo.restored.map(\.id) == [note.id, image.id])
        #expect(undo.restored.first?.isPinned == true)
        #expect(undo.restored.first?.textContent?.count == 12)
        #expect(undo.restored.last?.ocrText?.count == 12)
        #expect(undo.restored.last?.isOCRTextTruncated == true)
        #expect(undo.restored.last?.detectedQRCodes == ["qr-result"])
        #expect(try db.fetchTextContent(id: note.id) == payload)
        #expect(try db.fetchOCRText(id: image.id) == payload)
        #expect(try await reader.searchIDs(query: "marker") == [note.id, image.id])
        let summaries = try await reader.fetchSummaries(ids: [note.id, image.id])
        #expect(summaries.first { $0.id == note.id }?.textContent?.count == ClipboardItem.inlineTextPreviewLimit)
        #expect(summaries.first { $0.id == image.id }?.ocrText?.count == ClipboardItem.inlineTextPreviewLimit)
        #expect(try db.finalizeDeletion(batchID: batch).isEmpty)
        #expect(try db.itemCount() == 3)
    }

    @Test("A new copy wins and the replaced file belongs only to the original deletion batch")
    func replacementAndOverlappingBatches() throws {
        let url = try makeURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let db = try ClipboardSQLiteDatabase(fileURL: url)
        let old = ClipboardItem(kind: .image, imageFileName: "old.png", contentHash: "same", ocrText: "stale OCR")
        let keep = ClipboardItem(kind: .text, textContent: "restore me", contentHash: "keep")
        let first = UUID()
        let second = UUID()
        try db.importItems([old, keep])
        try db.stageDeletion(ids: [old.id, keep.id], batchID: first)
        let next = ClipboardItem(kind: .image, imageFileName: "next.png", contentHash: "same")
        try db.insert(next)
        #expect(try db.fetchItem(contentHash: "same")?.id == next.id)
        try db.stageDeletion(ids: [next.id], batchID: second)
        let newest = ClipboardItem(kind: .image, imageFileName: "newest.png", contentHash: "same")
        try db.insert(newest)

        let undo = try db.undoDeletion(batchID: first)
        #expect(undo.restored.map(\.id) == [keep.id])
        #expect(undo.discardedImages == ["old.png"])
        #expect(try db.undoDeletion(batchID: first).discardedImages.isEmpty)
        #expect(try db.finalizeDeletion(batchID: second) == ["next.png"])
        #expect(try db.finalizeDeletion(batchID: second).isEmpty)
        #expect(try db.fetchItem(contentHash: "same")?.id == newest.id)
        #expect(try db.search(query: "stale", kind: nil).isEmpty)
        #expect(try rowCount(url) == 2)
    }

    @Test("Pruning and clearing exclude staged rows, and reopening a writer finishes interrupted deletions")
    func maintenanceAndReopen() throws {
        let url = try makeURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let pending = UUID()
        let survivor = ClipboardItem(kind: .text, textContent: "survives", contentHash: "pin", isPinned: true)
        do {
            let db = try ClipboardSQLiteDatabase(fileURL: url)
            let one = ClipboardItem(kind: .image, imageFileName: "one.png", contentHash: "1")
            let two = ClipboardItem(kind: .image, imageFileName: "two.png", contentHash: "2")
            let three = ClipboardItem(kind: .image, imageFileName: "three.png", contentHash: "3")
            try db.importItems([one, two, three, survivor])
            let finalized = UUID()
            try db.stageDeletion(ids: [one.id], batchID: finalized)
            try db.stageDeletion(ids: [two.id], batchID: pending)
            #expect(try db.pruneUnpinned(maxUnpinnedCount: 1).removedIDs.isEmpty)
            #expect(try db.clearUnpinned() == ["three.png"])
            #expect(try db.finalizeDeletion(batchID: finalized) == ["one.png"])
            #expect(try rowCount(url) == 2)
        }
        let reopened = try ClipboardSQLiteDatabase(fileURL: url)
        #expect(try rowCount(url) == 1)
        #expect(try reopened.fetchAllItems().map(\.id) == [survivor.id])
        #expect(try reopened.undoDeletion(batchID: pending).restored.isEmpty)
    }

    @Test("An existing v3 library upgrades without changing indexed content and failed staging is atomic")
    func migrationAndRollback() throws {
        let url = try makeURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let item = ClipboardItem(kind: .text, textContent: "legacy record", contentHash: "legacy")
        do {
            let original = try ClipboardSQLiteDatabase(fileURL: url)
            try original.insert(item)
        }
        do {
            var handle: OpaquePointer?
            defer { sqlite3_close(handle) }
            try #require(sqlite3_open(url.path, &handle) == SQLITE_OK)
            try #require(sqlite3_exec(handle, """
                DROP TRIGGER trg_clipboard_replace_pending;
                DROP TABLE clipboard_pending_deletions;
                PRAGMA user_version = 3;
                """, nil, nil, nil) == SQLITE_OK)
        }
        let db = try ClipboardSQLiteDatabase(fileURL: url)
        let batch = UUID()
        #expect(throws: ClipboardDatabaseError.self) {
            try db.stageDeletion(ids: [item.id, UUID()], batchID: batch)
        }
        #expect(try db.search(query: "legacy", kind: nil).map(\.id) == [item.id])
        try db.stageDeletion(ids: [item.id], batchID: batch)
        #expect(try db.fetchAllItems().isEmpty)
        #expect(try db.undoDeletion(batchID: batch).restored.map(\.id) == [item.id])
    }
}
