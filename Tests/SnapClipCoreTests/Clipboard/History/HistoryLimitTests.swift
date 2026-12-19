import Foundation
import Testing
@testable import SnapClipCore

@Suite("History limit changes")
@MainActor
struct HistoryLimitTests {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("SnapClipHistoryLimit-\(UUID().uuidString)", isDirectory: true)

    @Test("After relaunch the chosen limit keeps the newest unpinned copies and leaves pins searchable",
          arguments: [nil, 30, 17] as [Int?])
    func historyLimitPreferences(chosenLimit: Int?) async throws {
        let suite = "SnapClipTests.HistoryLimit.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        if let chosenLimit { AppSettings(defaults: defaults).maxHistoryCount = chosenLimit }
        let settings = AppSettings(defaults: defaults)
        let limit = chosenLimit ?? 100
        do {
            let store = ClipboardStore(storageDirectory: directory, maxItems: settings.maxHistoryCount)
            let pin = try #require(store.addText("keep this pin"))
            store.togglePin(id: pin.id)
            store.enqueueText("discard this note")
            for index in 1...limit { store.enqueueText("note \(index)") }
            await store.finishPendingChanges()
        }
        let reopened = ClipboardStore(storageDirectory: directory)
        let expected = ["keep this pin"] + (1...limit).reversed().map { "note \($0)" }
        #expect(reopened.items.compactMap(\.textContent) == expected)
        #expect(try await reopened.searchIDs(query: "discard").isEmpty)
        let pin = try #require(reopened.items.first)
        #expect(pin.isPinned)
        #expect(try await reopened.searchIDs(query: "keep") == [pin.id])
    }

    @Test("Invalid values cannot trim or change retention, and increases apply immediately")
    func validateRange() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory, maxItems: 12)
        for index in 1...12 { store.enqueueText("item \(index)") }
        for invalid in [Int.min, 0, 9, 10_001, Int.max] {
            #expect(await store.applyHistoryLimit(invalid) == .invalid)
        }
        store.enqueueText("item 13")
        await store.waitForPendingChanges()
        #expect(store.items.count == 12)
        #expect(store.items.last?.textContent == "item 2")
        #expect(await store.applyHistoryLimit(10_000) == .applied)
        store.enqueueText("item 14")
        await store.waitForPendingChanges()
        #expect(store.items.count == 13)
    }

    @Test("Dismissing a confirmation repeatedly leaves both history and the old limit intact")
    func cancelledChanges() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory, maxItems: 20, loadInBackground: true)
        for index in 1...12 { store.enqueueText("item \(index)") }
        await store.waitForPendingChanges()
        let before = store.items.map(\.id)
        let revision = store.revision
        #expect(await store.applyHistoryLimit(10) == .needsConfirmation(2))
        #expect(await store.applyHistoryLimit(11) == .needsConfirmation(1))
        #expect(await store.applyHistoryLimit(10) == .needsConfirmation(2))
        #expect(store.revision == revision)
        #expect(store.items.map(\.id) == before)
        store.enqueueText("one more")
        await store.waitForPendingChanges()
        #expect(store.items.count == 13)
        #expect(ClipboardStore(storageDirectory: directory).items.map(\.id) == store.items.map(\.id))
    }

    @Test("A changed removal count requires fresh confirmation and only the oldest unpinned items are trimmed")
    func revalidateBeforePruning() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory, loadInBackground: true)
        for index in 1...12 { store.enqueueText("item \(index)") }
        #expect(await store.applyHistoryLimit(10) == .needsConfirmation(2))
        store.enqueueText("item 13")
        #expect(await store.applyHistoryLimit(10, confirmedRemovalCount: 2) == .needsConfirmation(3))
        let oldest = try #require(store.items.last)
        store.enqueueTogglePin(id: oldest.id)
        #expect(await store.applyHistoryLimit(10, confirmedRemovalCount: 3) == .needsConfirmation(2))
        #expect(store.items.count == 13)
        #expect(await store.applyHistoryLimit(10, confirmedRemovalCount: 2) == .applied)
        let expected = ["item 1"] + (4...13).reversed().map { "item \($0)" }
        #expect(store.items.compactMap(\.textContent) == expected)
        #expect(store.items.first?.isPinned == true)
        store.enqueueText("item 14")
        await store.waitForPendingChanges()
        #expect(store.items.count == 11)
        #expect(store.items.first?.id == oldest.id)
        #expect(store.items.last?.textContent == "item 5")
        #expect(ClipboardStore(storageDirectory: directory).items.map(\.id) == store.items.map(\.id))
    }
}
