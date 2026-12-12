import AppKit
import Foundation
import SQLite3
import Testing
@testable import SnapClipCore

@Suite("ClipboardStore")
@MainActor
struct ClipboardStoreTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapClipTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Recent items merge pinned and unpinned records by update time without changing history order")
    func recentItemsByUpdateTime() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ClipboardStore(storageDirectory: dir, usePagedSummaries: true)
        func item(_ name: String, updated: TimeInterval, pinned: Bool = false) -> ClipboardItem {
            ClipboardItem(
                kind: .text, createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: updated),
                textContent: name, contentHash: name, isPinned: pinned
            )
        }
        let oldPin = item("old pin", updated: 1, pinned: true)
        let ordinary = item("ordinary", updated: 2)
        let tiedPin = item("tied pin", updated: 2, pinned: true)
        let recentPin = item("recent pin", updated: 3, pinned: true)
        let latest = item("latest", updated: 4)
        store.restore([oldPin, ordinary, tiedPin, recentPin, latest])

        #expect(store.recentItems(limit: 0).isEmpty)
        #expect(store.recentItems(limit: -1).isEmpty)
        #expect(store.recentItems(limit: 1) == [latest])
        #expect(store.recentItems(limit: 3) == [latest, recentPin, tiedPin])
        #expect(store.recentItems(limit: .max) == [latest, recentPin, tiedPin, ordinary, oldPin])
        #expect(store.items == [recentPin, tiedPin, oldPin, latest, ordinary])

        store.clearUnpinned()
        #expect(store.recentItems(limit: 5) == [recentPin, tiedPin, oldPin])
    }

    @Test("Recent items stay empty while loading and include only available records")
    func recentItemsWhileLoading() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ClipboardStore(storageDirectory: dir, loadInBackground: true)
        #expect(store.recentItems(limit: 5).isEmpty)
        await store.waitForPendingChanges()
        #expect(store.recentItems(limit: 5).isEmpty)
        let only = try #require(store.addText("one"))
        #expect(store.recentItems(limit: 5) == [only])
    }

    @Test("Deduplicates identical text and detects URLs")
    func deduplicationAndLinkDetection() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ClipboardStore(storageDirectory: dir, maxItems: 20)
        #expect(store.revision == 0)
        let first = store.addText("Hello SnapClip", sourceAppName: "Notes")
        let link = store.addText("https://apple.com/macos", sourceAppName: "Safari")
        #expect(store.revision == 2)

        #expect(FileManager.default.fileExists(atPath: store.databaseFileURL.path))
        #expect(store.items.count == 2)
        #expect(link?.kind == .link)
        #expect(store.items.first?.id == link?.id)

        // Copying the first text again should bump it without duplicating
        let bumped = store.addText("Hello SnapClip", sourceAppName: "Notes")
        #expect(store.items.count == 2)
        #expect(store.revision == 3)
        #expect(bumped?.id == first?.id)
        #expect(store.items.first?.id == first?.id)

        let reloaded = ClipboardStore(storageDirectory: dir, maxItems: 20)
        #expect(reloaded.items.count == 2)
        #expect(reloaded.items.first?.id == first?.id)
    }

    @Test("Persists items, pins, text, and OCR metadata across reloads")
    func persistenceAndVisionSearch() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ClipboardStore(storageDirectory: dir, maxItems: 20)
        let samplePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let imgItem = try #require(store.addImage(pngData: samplePNG, width: 200, height: 100))
        let textItem = try #require(store.addText("report_100%_summary", sourceAppName: "Notes"))

        store.togglePin(id: imgItem.id)
        store.updateVisionMetadata(
            id: imgItem.id,
            ocrText: "极速剪贴板与屏幕贴图 AI",
            qrCodes: ["https://example.com/qr?tag=\"v1\""]
        )

        let reloaded = ClipboardStore(storageDirectory: dir, maxItems: 20)
        #expect(reloaded.items.count == 2)
        #expect(reloaded.items[0].id == imgItem.id)
        #expect(reloaded.items[0].isPinned == true)
        #expect(reloaded.items[1].id == textItem.id)
        #expect(reloaded.items[1].textContent == "report_100%_summary")

        // FTS5 trigram queries (>= 3 chars)
        #expect(reloaded.search(query: "屏幕贴图").map(\.id) == [imgItem.id])
        #expect(reloaded.search(query: "example.com/qr").map(\.id) == [imgItem.id])
        #expect(reloaded.search(query: "\"v1\"").map(\.id) == [imgItem.id])
        #expect(reloaded.search(query: "report_100%", kind: .text).map(\.id) == [textItem.id])
        #expect(reloaded.search(query: "report_100%", kind: .image).isEmpty)

        // Short queries (< 3 chars) using escaped LIKE fallback
        #expect(reloaded.search(query: "贴图").map(\.id) == [imgItem.id])
        #expect(reloaded.search(query: "ai").map(\.id) == [imgItem.id])
        #expect(reloaded.search(query: "0%").map(\.id) == [textItem.id])

        #expect(reloaded.imageData(for: reloaded.items[0]) == samplePNG)
    }

    @Test("Prunes oldest unpinned entries while keeping pinned items and cleans disk images")
    func retentionPruning() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ClipboardStore(storageDirectory: dir, maxItems: 10)
        let pinned = try #require(store.addText("keep-me"))
        store.togglePin(id: pinned.id)

        let oldestImageData = Data([0x89, 0x50, 0x4E, 0x47, 0x01, 0x02, 0x03, 0x04])
        let oldestImage = try #require(store.addImage(pngData: oldestImageData, width: 10, height: 10))
        let oldestImageURL = try #require(store.imageURL(for: oldestImage))
        #expect(FileManager.default.fileExists(atPath: oldestImageURL.path))

        for index in 0..<15 {
            store.addText("entry-\(index)")
        }

        // 1 pinned + 10 unpinned
        #expect(store.items.count == 11)
        #expect(store.items.contains(where: { $0.id == pinned.id }))
        #expect(!store.items.contains(where: { $0.id == oldestImage.id }))
        #expect(!FileManager.default.fileExists(atPath: oldestImageURL.path))

        let reloaded = ClipboardStore(storageDirectory: dir, maxItems: 10)
        #expect(reloaded.items.count == 11)
        #expect(reloaded.search(query: "entry-0").isEmpty)
        #expect(reloaded.search(query: "entry-14").count == 1)
    }

    @Test("Delete and clearUnpinned keep FTS index and image files in sync")
    func deleteAndClearUnpinnedSync() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ClipboardStore(storageDirectory: dir, maxItems: 20)
        let pinned = try #require(store.addText("Pinned Alpha Note"))
        store.togglePin(id: pinned.id)

        let tempText = try #require(store.addText("Temporary Beta Note"))
        let tempImage = try #require(store.addImage(pngData: Data([0x89, 0x50, 0x4E, 0x47, 0xAA]), width: 32, height: 32))
        let tempImageURL = try #require(store.imageURL(for: tempImage))

        store.delete(id: tempText.id)
        #expect(store.search(query: "Beta").isEmpty)

        store.clearUnpinned()
        #expect(store.items.map(\.id) == [pinned.id])
        #expect(!FileManager.default.fileExists(atPath: tempImageURL.path))

        let reloaded = ClipboardStore(storageDirectory: dir, maxItems: 20)
        #expect(reloaded.items.map(\.id) == [pinned.id])
        #expect(reloaded.search(query: "Alpha").map(\.id) == [pinned.id])
    }

    @Test("Automatically migrates legacy history.json into SQLite once")
    func legacyJSONMigration() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let legacyItem1 = ClipboardItem(
            kind: .text,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            textContent: "Legacy JSON Note 历史记录",
            sourceAppName: "Notes",
            contentHash: "legacy-hash-1",
            isPinned: true
        )
        let legacyItem2 = ClipboardItem(
            kind: .link,
            createdAt: Date(timeIntervalSince1970: 1_700_000_200),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_300),
            textContent: "https://sqlite.org/fts5.html",
            sourceAppName: "Safari",
            contentHash: "legacy-hash-2",
            isPinned: false
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let jsonData = try encoder.encode([legacyItem1, legacyItem2])
        let legacyJSONURL = dir.appendingPathComponent("history.json")
        try jsonData.write(to: legacyJSONURL, options: .atomic)

        let store = ClipboardStore(storageDirectory: dir, maxItems: 20)
        #expect(store.items.count == 2)
        #expect(store.items[0].id == legacyItem1.id)
        #expect(store.items[0].isPinned == true)
        #expect(store.items[1].id == legacyItem2.id)
        #expect(store.search(query: "历史记录").map(\.id) == [legacyItem1.id])
        #expect(store.search(query: "fts5.html").map(\.id) == [legacyItem2.id])

        // Legacy file should be archived so it is not re-imported later
        #expect(!FileManager.default.fileExists(atPath: legacyJSONURL.path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("history.json.migrated").path))

        // Clearing unpinned and reloading should remain cleared
        store.clearUnpinned()
        let reloaded = ClipboardStore(storageDirectory: dir, maxItems: 20)
        #expect(reloaded.items.map(\.id) == [legacyItem1.id])
    }

    @Test("Drops legacy file items during SQLite v2 migration and legacy JSON migration")
    func dropsLegacyFileItemsOnMigration() throws {
        // 1. Legacy history.json containing a file item alongside a text item
        let jsonDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: jsonDir) }

        let legacyJSON = """
        [
          {
            "id": "\(UUID().uuidString)",
            "kind": "file",
            "createdAt": "2024-01-01T00:00:00Z",
            "updatedAt": "2024-01-01T00:00:00Z",
            "filePaths": ["/Users/test/Documents/archive.zip"],
            "contentHash": "legacy-file-hash",
            "isPinned": false,
            "detectedQRCodes": []
          },
          {
            "id": "\(UUID().uuidString)",
            "kind": "text",
            "createdAt": "2024-01-01T00:01:00Z",
            "updatedAt": "2024-01-01T00:01:00Z",
            "textContent": "Kept text item",
            "contentHash": "legacy-text-hash",
            "isPinned": false,
            "detectedQRCodes": []
          }
        ]
        """
        try Data(legacyJSON.utf8).write(to: jsonDir.appendingPathComponent("history.json"), options: .atomic)

        let migratedFromJSON = ClipboardStore(storageDirectory: jsonDir, maxItems: 20)
        #expect(migratedFromJSON.items.count == 1)
        #expect(migratedFromJSON.items.first?.textContent == "Kept text item")

        // 2. Existing v1 SQLite database containing a legacy 'file' row
        let sqlDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: sqlDir) }

        let initialStore = ClipboardStore(storageDirectory: sqlDir, maxItems: 20)
        let keptText = try #require(initialStore.addText("Still here"))

        var handle: OpaquePointer?
        #expect(sqlite3_open(initialStore.databaseFileURL.path, &handle) == SQLITE_OK)
        defer { sqlite3_close(handle) }
        #expect(sqlite3_exec(handle, """
        INSERT INTO clipboard_items (
            id, kind, created_at, updated_at, file_paths_json, content_hash, is_pinned, detected_qr_codes_json
        ) VALUES (
            '\(UUID().uuidString)', 'file', 1700000000, 1700000500, '["/tmp/a.txt"]', 'file-hash-v1', 0, '[]'
        );
        PRAGMA user_version = 1;
        """, nil, nil, nil) == SQLITE_OK)

        let upgradedStore = ClipboardStore(storageDirectory: sqlDir, maxItems: 20)
        #expect(upgradedStore.items.map(\.id) == [keptText.id])
        #expect(upgradedStore.search(query: "a.txt").isEmpty)
    }

    @Test("ClipboardMonitor ignores file copies even when pasteboard also carries plain text")
    func monitorIgnoresFileCopies() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ClipboardStore(storageDirectory: dir, maxItems: 20)
        let settings = AppSettings()
        let monitor = ClipboardMonitor(store: store, settings: settings)

        // Simulate Finder copying a file (writes both file URL and filename string)
        monitor.processPasteboardContent(
            types: [.fileURL, .string],
            hasFileURLs: true,
            pngData: { nil },
            text: { "example.pdf" },
            sourceAppName: "Finder",
            sourceAppBundleID: "com.apple.finder"
        )
        await store.waitForPendingChanges()
        #expect(store.items.isEmpty)

        // Normal plain text copy should still be recorded
        monitor.processPasteboardContent(
            types: [.string],
            hasFileURLs: false,
            pngData: { nil },
            text: { "Hello plain text" },
            sourceAppName: "Notes",
            sourceAppBundleID: "com.apple.Notes"
        )
        await store.waitForPendingChanges()
        #expect(store.items.count == 1)
        #expect(store.items.first?.textContent == "Hello plain text")
    }

    @Test("Reads image dimensions via ImageIO headers and ingests images asynchronously with deduplication")
    func imageHeaderDimensionsAndAsyncIngestion() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: 120,
            height: 64,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let cgImage = try #require(ctx.makeImage())
        let pngData = try #require(ScreenCaptureService().pngData(from: cgImage))

        let size = try #require(ClipboardMonitor.readImagePixelSize(from: pngData))
        #expect(size.width == 120)
        #expect(size.height == 64)

        let store = ClipboardStore(storageDirectory: dir, maxItems: 20)
        let first = try #require(await store.addImageAsync(
            pngData: pngData,
            width: size.width,
            height: size.height,
            sourceAppName: "Preview"
        ))
        let duplicate = try #require(await store.addImageAsync(
            pngData: pngData,
            width: size.width,
            height: size.height,
            sourceAppName: "Preview"
        ))
        #expect(first.id == duplicate.id)
        #expect(store.items.count == 1)
        #expect(store.imageData(for: first) == pngData)
    }

    @Test("Compacts long text/OCR in memory while lazily loading full payloads and preserving them across undo/reload")
    func hotColdTextSeparationAndUndoRestore() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ClipboardStore(storageDirectory: dir, maxItems: 20)
        let longText = String(repeating: "SnapClipLongLine ", count: 400) + "TAIL_MARKER_999"
        #expect(longText.count > ClipboardItem.inlineTextPreviewLimit)

        _ = try #require(store.addText(longText, sourceAppName: "Xcode"))
        let resident = try #require(store.items.first)
        #expect(resident.isTextContentTruncated == true)
        #expect(resident.textContent?.count == ClipboardItem.inlineTextPreviewLimit)
        #expect(resident.fullTextCharacterCount == longText.count)
        #expect(store.fullTextContent(for: resident) == longText)

        // Evicting cache still lazily loads complete text from SQLite
        store.releaseFullTextCache()
        #expect(store.fullTextContent(for: resident) == longText)

        // FTS search still matches text beyond the in-memory prefix
        #expect(store.search(query: "TAIL_MARKER_999").map(\.id) == [resident.id])

        // Undoable removal + restore must preserve the full untruncated payload
        let removed = store.remove(ids: [resident.id])
        #expect(removed.first?.textContent == longText)
        #expect(store.items.isEmpty)

        store.restore(removed)
        let restoredResident = try #require(store.items.first)
        #expect(restoredResident.isTextContentTruncated == true)
        #expect(store.fullTextContent(for: restoredResident) == longText)

        // Fresh reload from SQLite keeps compact resident item and full lazy payload
        let reloaded = ClipboardStore(storageDirectory: dir, maxItems: 20)
        let reloadedItem = try #require(reloaded.items.first)
        #expect(reloadedItem.isTextContentTruncated == true)
        #expect(reloadedItem.fullTextCharacterCount == longText.count)
        #expect(reloaded.fullTextContent(for: reloadedItem) == longText)

        // Long OCR metadata follows the same hot/cold compaction rule
        let samplePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let img = try #require(store.addImage(pngData: samplePNG, width: 100, height: 100))
        let longOCR = String(repeating: "OCR行内容 ", count: 500) + "OCR_TAIL_888"
        store.updateVisionMetadata(id: img.id, ocrText: longOCR, qrCodes: [])
        let updatedImg = try #require(store.items.first(where: { $0.id == img.id }))
        #expect(updatedImg.isOCRTextTruncated == true)
        #expect(updatedImg.ocrText?.count == ClipboardItem.inlineTextPreviewLimit)
        store.releaseFullTextCache()
        #expect(store.fullOCRText(for: updatedImg) == longOCR)
    }

    @Test("Maintains pinned/unpinned ordering across inserts, bumps, and pin toggles")
    func orderedPartitionMaintenance() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ClipboardStore(storageDirectory: dir, maxItems: 20)
        let a = try #require(store.addText("item-a"))
        let b = try #require(store.addText("item-b"))
        let c = try #require(store.addText("item-c"))

        // Order: c, b, a
        #expect(store.items.map(\.id) == [c.id, b.id, a.id])

        // Pin 'a' -> moves to pinned partition ahead of unpinned
        store.togglePin(id: a.id)
        #expect(store.items.map(\.id) == [a.id, c.id, b.id])

        // Insert 'd' -> lands at top of unpinned partition (after 'a')
        let d = try #require(store.addText("item-d"))
        #expect(store.items.map(\.id) == [a.id, d.id, c.id, b.id])

        // Bump 'b' -> lands at top of unpinned partition (after 'a')
        _ = store.addText("item-b")
        #expect(store.items.map(\.id) == [a.id, b.id, d.id, c.id])

        // Unpin 'a' -> returns to chronological position among unpinned items
        store.togglePin(id: a.id)
        #expect(store.items.first?.id == b.id)
        #expect(store.items.last?.id == a.id)
    }

    @Test("Migrates v2 standalone FTS5 database to v3 external-content FTS5 and supports batch delete")
    func v3ExternalContentFTSMigrationAndBatchDelete() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("history.sqlite")
        var handle: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &handle) == SQLITE_OK)
        let v2SetupSQL = """
        CREATE TABLE clipboard_items (
            rowid INTEGER PRIMARY KEY AUTOINCREMENT,
            id TEXT NOT NULL UNIQUE,
            kind TEXT NOT NULL,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            text_content TEXT,
            image_file_name TEXT,
            image_width INTEGER,
            image_height INTEGER,
            file_paths_json TEXT,
            source_app_name TEXT,
            source_app_bundle_id TEXT,
            content_hash TEXT NOT NULL UNIQUE,
            is_pinned INTEGER NOT NULL DEFAULT 0,
            ocr_text TEXT,
            detected_qr_codes_json TEXT NOT NULL DEFAULT '[]'
        );
        CREATE VIRTUAL TABLE clipboard_items_fts USING fts5(
            text_content, ocr_text, qr_codes_text, file_paths_text, source_app_name,
            tokenize = 'trigram'
        );
        INSERT INTO clipboard_items (
            id, kind, created_at, updated_at, text_content, source_app_name, content_hash, is_pinned, ocr_text, detected_qr_codes_json
        ) VALUES (
            '\(UUID().uuidString)', 'image', 1700000000, 1700000100, NULL, 'Preview', 'v2-qr-hash', 0, '旧版识别内容', '["https://example.org/pay?k=\\"v2\\""]'
        );
        PRAGMA user_version = 2;
        """
        #expect(sqlite3_exec(handle, v2SetupSQL, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(handle)

        let store = ClipboardStore(storageDirectory: dir, maxItems: 20)
        #expect(store.items.count == 1)
        let migratedID = try #require(store.items.first?.id)
        #expect(store.search(query: "旧版识别").map(\.id) == [migratedID])
        #expect(store.search(query: "\"v2\"").map(\.id) == [migratedID])
        #expect(store.search(query: "v2").map(\.id) == [migratedID])

        // Batch remove multiple items in a single transaction
        let extra1 = try #require(store.addText("BatchItemAlpha"))
        let extra2 = try #require(store.addText("BatchItemBeta"))
        let extra3 = try #require(store.addText("BatchItemGamma"))
        let removed = store.remove(ids: [extra1.id, extra3.id])
        #expect(Set(removed.map(\.id)) == Set([extra1.id, extra3.id]))
        #expect(store.search(query: "BatchItemAlpha").isEmpty)
        #expect(store.search(query: "BatchItemGamma").isEmpty)
        #expect(store.search(query: "BatchItemBeta").map(\.id) == [extra2.id])

        store.performDatabaseMaintenance(truncateWAL: true)
        let reloaded = ClipboardStore(storageDirectory: dir, maxItems: 20)
        #expect(Set(reloaded.items.map(\.id)) == Set([migratedID, extra2.id]))
    }
}
