import Foundation
import Testing
@testable import SnapClipCore

@Suite("Clipboard permission fallback")
struct ClipboardPermissionTests {
    @Test("The saved Return preference swaps the actions only when the original app can receive a paste")
    @MainActor
    func effectiveActions() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let granted = PermissionStatus(screenRecording: false, accessibility: true)
        let denied = PermissionStatus(screenRecording: true, accessibility: false)
        let settings = AppSettings(defaults: defaults)
        #expect(granted.clipboardAction(settings.clipboardReturnAction) == .copy)
        #expect(granted.clipboardAction(settings.clipboardReturnAction, alternate: true) == .paste)
        #expect(denied.clipboardAction(settings.clipboardReturnAction, alternate: true) == .copy)
        #expect(granted.clipboardAction(settings.clipboardReturnAction, alternate: true, hasTarget: false) == .copy)

        settings.clipboardReturnAction = .paste
        let preference = AppSettings(defaults: defaults).clipboardReturnAction
        #expect(granted.clipboardAction(preference) == .paste)
        #expect(granted.clipboardAction(preference, alternate: true) == .copy)
        #expect(denied.clipboardAction(preference) == .copy)
        #expect(granted.clipboardAction(preference, hasTarget: false) == .copy)
    }
}
