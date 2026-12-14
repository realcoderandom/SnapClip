import Foundation
import Testing
@testable import SnapClipCore

@Suite("History limit changes")
@MainActor
struct HistoryLimitTests {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("SnapClipHistoryLimit-\(UUID().uuidString)", isDirectory: true)

    @Test("New installs keep the 100-item default across launches and support presets and custom limits")
    func historyLimitPreferences() throws {
        let suite = "SnapClipTests.HistoryLimit.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(AppSettings.maxHistoryCountOptions == [30, 50, 100, 200, 500])
        let settings = AppSettings(defaults: defaults, hasExistingHistory: false)
        #expect(settings.maxHistoryCount == 100)
        #expect(AppSettings(defaults: defaults, hasExistingHistory: true).maxHistoryCount == 100)
        for limit in AppSettings.maxHistoryCountOptions + [10, 75, 300, 750, 10_000] {
            settings.maxHistoryCount = limit
            #expect(AppSettings(defaults: defaults, hasExistingHistory: true).maxHistoryCount == limit)
        }
    }

    @Test("An upgrade preserves the old implicit limit until the user confirms a smaller preset")
    func upgradeAndReduceLimit() async throws {
        let suite = "SnapClipTests.HistoryUpgrade.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        #expect(!ClipboardStore.hasStoredHistory(in: directory))
        do {
            let oldStore = ClipboardStore(storageDirectory: directory, maxItems: 300)
            for index in 1...101 { oldStore.enqueueText("item \(index)") }
            await oldStore.finishPendingChanges()
        }
        let settings = AppSettings(
            defaults: defaults, hasExistingHistory: ClipboardStore.hasStoredHistory(in: directory)
        )
        #expect(settings.maxHistoryCount == 300)
        let store = ClipboardStore(storageDirectory: directory, maxItems: settings.maxHistoryCount)
        store.enqueueText("new copy")
        await store.waitForPendingChanges()
        #expect(store.items.count == 102)
        let oldest = try #require(store.items.last)
        store.enqueueTogglePin(id: oldest.id)
        #expect(await store.applyHistoryLimit(30) == .needsConfirmation(71))
        #expect(store.items.count == 102)
        #expect(await store.applyHistoryLimit(30, confirmedRemovalCount: 71) == .applied)
        #expect(store.items.count == 31)
        #expect(store.items.first?.id == oldest.id)
        #expect(store.items.first?.isPinned == true)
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

    @Test("Clearing the confirmed selection preserves newly pinned and newly copied items")
    func clearConfirmedItems() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory)
        let pin = try #require(store.addText("pin after the dialog opens"))
        let old = try #require(store.addText("clear this"))
        let confirmed = Set(store.items.map(\.id))
        store.enqueueText("new copy")
        store.enqueueTogglePin(id: pin.id)
        var removed: [ClipboardItem] = []
        store.enqueueRemoveUnpinned(among: confirmed) { removed = $0 }
        await store.waitForPendingChanges()
        #expect(removed.map(\.id) == [old.id])
        #expect(store.pinnedCount == 1)
        #expect(store.items.compactMap(\.textContent) == ["pin after the dialog opens", "new copy"])
        #expect(store.items.first?.isPinned == true)
        #expect(ClipboardStore(storageDirectory: directory).items.map(\.id) == store.items.map(\.id))
        store.enqueueRestore(removed)
        await store.waitForPendingChanges()
        #expect(store.items.count == 3)
        #expect(store.pinnedCount == 1)
    }
}
