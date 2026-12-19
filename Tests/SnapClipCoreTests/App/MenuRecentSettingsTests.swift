import Foundation
import Testing
@testable import SnapClipCore

@Suite("Recent clipboard menu preferences")
@MainActor
struct MenuRecentSettingsTests {
    @Test("Hiding recent copies leaves them searchable and restoring the menu shows the newest first")
    func recentCountPersistence() throws {
        let suite = "SnapClipTests.MenuRecent.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let settings = AppSettings(defaults: defaults)
        settings.maxHistoryCount = 750
        let store = ClipboardStore(storageDirectory: directory, maxItems: settings.maxHistoryCount)
        for i in 1...9 { _ = try #require(store.addText("copy \(i)")) }
        func visibleCopies() -> [String] {
            let saved = AppSettings(defaults: defaults)
            return store.recentItems(limit: saved.menuRecentCount).compactMap(\.textContent)
        }
        #expect(visibleCopies() == ["copy 9", "copy 8", "copy 7", "copy 6", "copy 5"])
        settings.menuRecentCount = 0
        #expect(visibleCopies().isEmpty)
        #expect(store.search(query: "copy 1").first?.textContent == "copy 1")

        settings.menuRecentCount = 3
        #expect(visibleCopies() == ["copy 9", "copy 8", "copy 7"])
        _ = try #require(store.addText("copy 1"))
        #expect(visibleCopies() == ["copy 1", "copy 9", "copy 8"])
        settings.menuRecentCount = 8
        #expect(visibleCopies().count == 8)
        #expect(AppSettings(defaults: defaults).maxHistoryCount == 750)
        #expect(ClipboardStore(storageDirectory: directory).items.count == 9)
    }
}
