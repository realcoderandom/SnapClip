import Foundation
import Testing
@testable import SnapClipCore

@Suite("Recent clipboard menu preferences")
@MainActor
struct MenuRecentSettingsTests {
    @Test("The menu defaults to five entries and persists each choice independently of retention")
    func recentCountPersistence() throws {
        let suiteName = "SnapClipTests.MenuRecent.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.menuRecentCount == 5)
        settings.maxHistoryCount = 750
        for count in [0, 3, 5, 8] {
            settings.menuRecentCount = count
            let reloaded = AppSettings(defaults: defaults)
            #expect(reloaded.menuRecentCount == count)
            #expect(reloaded.maxHistoryCount == 750)
        }
    }

    @Test("Invalid saved and assigned counts fall back to five")
    func invalidRecentCount() throws {
        let suiteName = "SnapClipTests.MenuRecent.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("invalid", forKey: "snapclip.menuRecentCount")
        #expect(AppSettings(defaults: defaults).menuRecentCount == 5)
        for count in [-1, 4, 9] {
            defaults.set(count, forKey: "snapclip.menuRecentCount")
            let settings = AppSettings(defaults: defaults)
            #expect(settings.menuRecentCount == 5)
            settings.menuRecentCount = 0
            settings.menuRecentCount = count
            #expect(settings.menuRecentCount == 5)
            #expect(AppSettings(defaults: defaults).menuRecentCount == 5)
        }
    }
}
