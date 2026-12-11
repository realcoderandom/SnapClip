import AppKit
import Carbon
import Foundation
import Testing
@testable import SnapClipCore

@Suite("AppSettings HotKeys & Storage")
@MainActor
struct AppSettingsHotKeyTests {
    @Test("Custom, disabled, and reset hotkey bindings persist across reloads")
    func hotKeyPersistenceAndReset() throws {
        let suiteName = "SnapClipTests.HotKeys.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(!settings.hasCustomHotKeyBindings)
        #expect(settings.binding(for: .toggleClipboard) == HotKeyAction.toggleClipboard.defaultBinding)

        let customCapture = try #require(
            HotKeyBinding.make(keyCode: UInt32(kVK_ANSI_X), cocoaModifiers: [.command, .shift])
        )
        #expect(customCapture.displayLabel == "⇧⌘X")
        #expect(customCapture.keycapTokens == ["⇧", "⌘", "X"])

        settings.setBinding(customCapture, for: .captureRegion)
        settings.setBinding(nil, for: .pinLatestClipboard)
        #expect(settings.hasCustomHotKeyBindings)
        #expect(settings.isCustomBinding(for: .captureRegion))
        #expect(settings.isCustomBinding(for: .pinLatestClipboard))
        #expect(!settings.isCustomBinding(for: .toggleClipboard))

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.binding(for: .captureRegion) == customCapture)
        #expect(reloaded.binding(for: .pinLatestClipboard) == nil)
        #expect(reloaded.binding(for: .toggleClipboard) == HotKeyAction.toggleClipboard.defaultBinding)

        // Setting back to the default combination clears the override.
        reloaded.setBinding(HotKeyAction.captureRegion.defaultBinding, for: .captureRegion)
        #expect(!reloaded.isCustomBinding(for: .captureRegion))

        reloaded.resetAllBindings()
        #expect(!reloaded.hasCustomHotKeyBindings)

        let reloadedAfterReset = AppSettings(defaults: defaults)
        #expect(reloadedAfterReset.binding(for: .pinLatestClipboard) == HotKeyAction.pinLatestClipboard.defaultBinding)
    }

    @Test("Detects conflicting hotkey across other actions")
    func hotKeyConflictDetection() throws {
        let suiteName = "SnapClipTests.HotKeyConflict.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        let clipboardDefault = HotKeyAction.toggleClipboard.defaultBinding

        #expect(settings.conflictingAction(for: clipboardDefault, excluding: .captureRegion) == .toggleClipboard)
        #expect(settings.conflictingAction(for: clipboardDefault, excluding: .toggleClipboard) == nil)

        settings.setBinding(nil, for: .toggleClipboard)
        #expect(settings.conflictingAction(for: clipboardDefault, excluding: .captureRegion) == nil)
    }

    @Test("Validates recorded hotkey combinations and canonical modifier order")
    func hotKeyValidationAndFormatting() {
        // Plain letter or Shift-only letter must be rejected
        #expect(HotKeyBinding.make(keyCode: UInt32(kVK_ANSI_A), cocoaModifiers: []) == nil)
        #expect(HotKeyBinding.make(keyCode: UInt32(kVK_ANSI_A), cocoaModifiers: [.shift]) == nil)
        // Escape and modifier-only keys must be rejected
        #expect(HotKeyBinding.make(keyCode: UInt32(kVK_Escape), cocoaModifiers: [.command]) == nil)
        #expect(HotKeyBinding.make(keyCode: UInt32(kVK_Command), cocoaModifiers: [.command]) == nil)

        // Bare function key is allowed
        let f6 = HotKeyBinding.make(keyCode: UInt32(kVK_F6), cocoaModifiers: [])
        #expect(f6?.displayLabel == "F6")
        #expect(f6?.keycapTokens == ["F6"])

        // Canonical macOS modifier order: ⌃ ⌥ ⇧ ⌘
        let allMods = HotKeyBinding.make(
            keyCode: UInt32(kVK_Space),
            cocoaModifiers: [.command, .shift, .option, .control]
        )
        #expect(allMods?.displayLabel == "⌃⌥⇧⌘Space")
        #expect(allMods?.keycapTokens == ["⌃", "⌥", "⇧", "⌘", "Space"])
    }

    @Test("ClipboardStore reports disk usage for database and images")
    func storeDiskUsageReportsBytes() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapClipDiskUsage-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ClipboardStore(storageDirectory: tempDir, maxItems: 50)
        #expect(store.storageDirectoryURL == tempDir)

        let baseline = store.diskUsageBytes()
        #expect(baseline > 0)

        let dummyImage = Data(repeating: 0xAB, count: 4096)
        store.addImage(pngData: dummyImage, width: 64, height: 64)
        let afterImage = store.diskUsageBytes()
        #expect(afterImage >= baseline + 4096)
    }

    @Test("Clamps custom maxHistoryCount within valid range and persists")
    func maxHistoryCountClamping() throws {
        let suiteName = "SnapClipTests.MaxHistory.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.maxHistoryCount = 3
        #expect(settings.maxHistoryCount == AppSettings.maxHistoryCountRange.lowerBound)

        settings.maxHistoryCount = 99_999
        #expect(settings.maxHistoryCount == AppSettings.maxHistoryCountRange.upperBound)

        settings.maxHistoryCount = 750
        #expect(settings.maxHistoryCount == 750)

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.maxHistoryCount == 750)
    }
}
