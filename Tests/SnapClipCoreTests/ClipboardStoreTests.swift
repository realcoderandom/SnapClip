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
    func monitorIgnoresFileCopies() throws {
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
        #expect(store.items.count == 1)
        #expect(store.items.first?.textContent == "Hello plain text")
    }
}
