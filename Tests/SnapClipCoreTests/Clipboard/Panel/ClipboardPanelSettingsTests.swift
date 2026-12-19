import Foundation
import Testing
@testable import SnapClipCore

@Suite("Clipboard panel preferences")
@MainActor
struct ClipboardPanelSettingsTests {
    @Test("Resetting a custom panel size retains the user's placement and double-click choice after relaunch")
    func resetPanelSize() throws {
        let suiteName = "SnapClipSettingsTest-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.clipboardDoubleClickSubmits = false
        settings.clipboardPanelPlacement = .nearMouse
        settings.clipboardPanelSize = CGSize(width: 900, height: 640)

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.clipboardPanelSize == CGSize(width: 900, height: 640))
        reloaded.clipboardPanelSize = nil

        let restored = AppSettings(defaults: defaults)
        #expect(restored.clipboardPanelSize == nil)
        #expect(restored.clipboardPanelPlacement == .nearMouse)
        #expect(!restored.clipboardDoubleClickSubmits)
    }
}
