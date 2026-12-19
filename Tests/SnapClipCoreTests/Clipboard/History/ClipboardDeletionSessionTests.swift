import Foundation
import SQLite3
import Testing
@testable import SnapClipCore

@Suite("Clipboard undo window")
@MainActor
struct ClipboardDeletionSessionTests {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("SnapClipDeletion-\(UUID().uuidString)", isDirectory: true)

    @Test("Consecutive deletions, including duplicate submissions, restore together")
    func combinedUndo() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory, usePagedSummaries: true)
        let session = ClipboardDeletionSession(store: store)
        let first = try #require(store.addText(String(repeating: "a", count: 4096)))
        let second = try #require(store.addText("two"))
        let third = try #require(store.addText("three"))
        store.togglePin(id: first.id)
        let order = store.items.map(\.id)
        session.remove(ids: [first.id], unpinnedOnly: false)
        session.remove(ids: [second.id], unpinnedOnly: false)
        session.remove(ids: [second.id], unpinnedOnly: false)
        #expect(session.pendingRemovalCount == 3)
        await store.waitForPendingChanges()
        let batch = try #require(session.pending)
        #expect(batch.count == 2)
        session.remove(ids: [third.id], unpinnedOnly: false)
        await store.waitForPendingChanges()
        #expect(session.pending?.count == 3)
        #expect(session.pending?.id == batch.id)
        #expect(store.items.isEmpty)
        session.undo()
        #expect(session.isUndoing)
        #expect(session.undoToken == 0)
        await store.waitForPendingChanges()
        #expect(!session.isUndoing)
        #expect(session.undoToken == 1)
        #expect(!session.canUndo)
        #expect(store.items.map(\.id) == order)
        #expect(store.pinnedCount == 1)
        #expect(store.items.first?.isTextContentTruncated == true)
        await session.finish()
    }

    @Test("A queued undo separates rapid deletes and shutdown drains all outstanding transactions")
    func undoDuringDeletion() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory)
        let session = ClipboardDeletionSession(store: store)
        let first = try #require(store.addText("one"))
        let second = try #require(store.addText("two"))
        let third = try #require(store.addImage(pngData: Data([1]), width: 1, height: 1))
        session.remove(ids: [first.id], unpinnedOnly: false)
        session.remove(ids: [second.id], unpinnedOnly: false)
        session.undo()
        session.undo()
        session.remove(ids: [third.id], unpinnedOnly: false)
        await session.finish()
        #expect(session.pendingRemovalCount == 0)
        #expect(session.undoToken == 1)
        #expect(!session.isUndoing && !session.canUndo)
        #expect(session.pending == nil)
        #expect(store.items.map(\.id) == [second.id, first.id])
        #expect(await store.loadImageData(for: third) == nil)
        #expect(ClipboardStore(storageDirectory: directory).items.map(\.id) == [second.id, first.id])
    }

    @Test("Clearing while filtered also removes hidden rows, preserving new copies and newly pinned rows")
    func clearWhileSearching() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory)
        let session = ClipboardDeletionSession(store: store)
        let hidden = try #require(store.addText("travel itinerary"))
        let visible = try #require(store.addText("work task"))
        let protected = try #require(store.addText("flight number"))
        let matches = try await store.searchIDs(query: "work")
        try #require(matches == [visible.id])
        let confirmed = store.unpinnedIDsForClear()
        store.enqueueTogglePin(id: protected.id)
        store.enqueueText("new arrival")
        session.remove(ids: confirmed, unpinnedOnly: true)
        await store.waitForPendingChanges()
        #expect(session.pending?.count == 2)
        #expect(store.items.compactMap(\.textContent) == ["flight number", "new arrival"])
        #expect(try await store.searchIDs(query: "travel").isEmpty)
        session.undo()
        await session.finish()

        let reopened = ClipboardStore(storageDirectory: directory)
        #expect(try await reopened.searchIDs(query: "travel") == [hidden.id])
        #expect(try await reopened.searchIDs(query: "work") == matches)
        #expect(reopened.items.first?.isPinned == true)
        #expect(reopened.items.compactMap(\.textContent) == [
            "flight number", "new arrival", "work task", "travel itinerary"
        ])
    }

    @Test("Settings clears neither extend nor are extended by a single deletion")
    func clearIsolation() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory)
        let session = ClipboardDeletionSession(store: store)
        let first = try #require(store.addText("one"))
        let second = try #require(store.addText("two"))
        let third = try #require(store.addText("three"))
        session.remove(ids: [first.id], unpinnedOnly: false)
        session.remove(ids: [second.id], unpinnedOnly: true)
        await store.waitForPendingChanges()
        #expect(session.pending?.count == 1)
        #expect(session.pending?.isClear == true)
        session.undo()
        await store.waitForPendingChanges()
        #expect(store.items.map(\.id) == [third.id, second.id])
        session.remove(ids: [second.id], unpinnedOnly: true)
        session.remove(ids: [third.id], unpinnedOnly: false)
        session.undo()
        await session.finish()
        #expect(store.items.map(\.id) == [third.id])
        #expect(session.undoToken == 2)
    }

    @Test("A failed append leaves the first group recoverable, and failed undo can be retried")
    func failedAppendAndUndo() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory)
        let session = ClipboardDeletionSession(store: store)
        var failures: [ClipboardDeletionSession.Failure] = []
        session.onFailure = { failures.append($0) }
        let first = try #require(store.addText("one"))
        let second = try #require(store.addText("two"))
        session.remove(ids: [first.id], unpinnedOnly: false)
        await store.waitForPendingChanges()
        let pending = try #require(session.pending)
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try #require(sqlite3_open(store.databaseFileURL.path, &handle) == SQLITE_OK)
        try #require(sqlite3_exec(handle, """
            CREATE TRIGGER fail_append BEFORE INSERT ON clipboard_pending_deletions
                BEGIN SELECT RAISE(ABORT, 'test append failure'); END;
            CREATE TRIGGER fail_undo BEFORE DELETE ON clipboard_pending_deletions
                BEGIN SELECT RAISE(ABORT, 'test undo failure'); END;
            """, nil, nil, nil) == SQLITE_OK)
        session.remove(ids: [second.id], unpinnedOnly: false)
        session.undo()
        await store.waitForPendingChanges()
        #expect(failures == [.deletion, .undo])
        #expect(store.items.map(\.id) == [second.id])
        #expect(session.pending == pending)
        #expect(session.canUndo)
        #expect(session.undoToken == 0)
        try #require(sqlite3_exec(handle, "DROP TRIGGER fail_undo;", nil, nil, nil) == SQLITE_OK)
        session.undo()
        await session.finish()
        #expect(session.undoToken == 1)
        #expect(store.items.map(\.id) == [second.id, first.id])
    }

    @Test("Expiry finalizes all rows in the group")
    func expiry() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory)
        let session = ClipboardDeletionSession(store: store, window: .zero)
        let first = try #require(store.addImage(pngData: Data([1]), width: 1, height: 1))
        let second = try #require(store.addImage(pngData: Data([2]), width: 1, height: 1))
        session.remove(ids: [first.id], unpinnedOnly: false)
        session.remove(ids: [second.id], unpinnedOnly: false)
        await store.waitForPendingChanges()
        for _ in 0..<100 where session.canUndo { try await Task.sleep(for: .milliseconds(5)) }
        #expect(session.pending == nil)
        // Expiry removes the undo affordance before its queued file cleanup finishes.
        await store.waitForPendingChanges()
        #expect(await store.loadImageData(for: first) == nil)
        #expect(await store.loadImageData(for: second) == nil)
        await session.finish()
    }
}
