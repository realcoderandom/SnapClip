import Foundation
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
    func recentItemsByUpdateTime() async throws {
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

        let order = [latest.id, recentPin.id, tiedPin.id, ordinary.id, oldPin.id]
        #expect(store.recentItems(limit: 3).map(\.id) == Array(order.prefix(3)))
        #expect(store.recentItems(limit: 5).map(\.id) == order)
        #expect(store.items.map(\.id) == [recentPin.id, tiedPin.id, oldPin.id, latest.id, ordinary.id])

        let session = ClipboardDeletionSession(store: store)
        session.remove(ids: store.unpinnedIDsForClear(), unpinnedOnly: true)
        await store.waitForPendingChanges()
        #expect(store.recentItems(limit: 5).map(\.id) == [recentPin.id, tiedPin.id, oldPin.id])
        session.undo()
        await session.finish()
        #expect(store.recentItems(limit: 5).map(\.id) == order)
        #expect(store.recentItems(limit: 1).first?.textContent == "latest")
    }

    @Test("Deduplicates identical text and detects URLs")
    func deduplicationAndLinkDetection() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ClipboardStore(storageDirectory: dir, maxItems: 20)
        let first = try #require(store.addText("Hello SnapClip", sourceAppName: "Notes"))
        let link = try #require(store.addText("https://apple.com/macos", sourceAppName: "Safari"))
        #expect(link.kind == .link)
        #expect(store.items.map(\.id) == [link.id, first.id])
        _ = try #require(store.addText("Hello SnapClip", sourceAppName: "Notes"))

        let reloaded = ClipboardStore(storageDirectory: dir, maxItems: 20)
        #expect(reloaded.items.map(\.id) == [first.id, link.id])
        #expect(reloaded.items.last?.kind == .link)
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

    @Test("Unavailable storage still keeps the complete text of a compacted note in memory")
    func textWithoutDatabase() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent("history.sqlite"), withIntermediateDirectories: false
        )
        let store = ClipboardStore(storageDirectory: dir)
        let text = String(repeating: "note", count: ClipboardItem.inlineTextPreviewLimit) + "tail"
        _ = try #require(store.addText(text))
        let resident = try #require(store.items.first)
        #expect(resident.isTextContentTruncated)
        #expect(store.fullTextContent(for: resident) == text)
    }

    @Test("Disk usage includes images throughout the undo window and drops on final deletion")
    func storeDiskUsageReportsBytes() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ClipboardStore(storageDirectory: dir)
        let session = ClipboardDeletionSession(store: store)
        let payload = Data(repeating: 0xAB, count: 1_048_576)
        let image = try #require(store.addImage(pngData: payload, width: 512, height: 512))
        session.remove(ids: [image.id], unpinnedOnly: false)
        await store.waitForPendingChanges()
        let pending = await store.diskUsageBytesAsync()
        #expect(pending >= payload.count)
        await session.finish()
        #expect(await store.loadImageData(for: image) == nil)
        let remaining = await store.diskUsageBytesAsync()
        #expect(remaining > 0 && remaining < pending)
    }
}
