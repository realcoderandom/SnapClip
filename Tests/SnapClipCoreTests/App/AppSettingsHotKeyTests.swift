import AppKit
import Carbon
import Foundation
import Testing
@testable import SnapClipCore

@MainActor
private final class TestHotKeyRegistry: HotKeyRegistry {
    var unavailable: [HotKeyBinding] = []
    private(set) var active: [UInt32: HotKeyBinding] = [:]

    func register(_ binding: HotKeyBinding, id: UInt32) -> Bool {
        guard !unavailable.contains(where: binding.matchesKeyCombination),
              !active.values.contains(where: binding.matchesKeyCombination) else { return false }
        active[id] = binding
        return true
    }

    func unregister(id: UInt32) {
        active.removeValue(forKey: id)
    }
}

@Suite("Hotkeys and preferences")
@MainActor
struct AppSettingsHotKeyTests {
    @Test("Menu capture uses the active shortcut and restores only its Carbon registration")
    func menuCapture() throws {
        let registry = TestHotKeyRegistry()
        let manager = HotKeyManager(registry: registry)
        let history = HotKeyAction.toggleClipboard.defaultBinding
        let standard = HotKeyAction.captureRegion.defaultBinding
        let custom = try #require(HotKeyBinding.make(keyCode: UInt32(kVK_ANSI_X), cocoaModifiers: [.command, .shift]))
        #expect(manager.register(action: .toggleClipboard, binding: history))
        #expect(!manager.beginMenuCapture())
        #expect(manager.register(action: .captureRegion, binding: custom))
        let original = registry.active

        #expect(manager.beginMenuCapture())
        #expect(!manager.beginMenuCapture())
        #expect(Array(registry.active.values) == [history])
        #expect(manager.activeBinding(for: .captureRegion) == custom)
        #expect(manager.matchesMenuCapture(keyCode: custom.keyCode, modifiers: custom.modifiers))
        #expect(!manager.matchesMenuCapture(keyCode: custom.keyCode, modifiers: 0))
        #expect(!manager.matchesMenuCapture(keyCode: standard.keyCode, modifiers: standard.modifiers))
        manager.endMenuCapture()
        manager.endMenuCapture()
        #expect(registry.active == original)
        #expect(!manager.matchesMenuCapture(keyCode: custom.keyCode, modifiers: custom.modifiers))
    }

    @Test("Closing a menu respects shortcut changes, failed re-registration and shutdown")
    func menuCaptureCleanup() throws {
        let registry = TestHotKeyRegistry()
        let manager = HotKeyManager(registry: registry)
        let standard = HotKeyAction.captureRegion.defaultBinding
        let replacement = try #require(HotKeyBinding.make(keyCode: UInt32(kVK_F6), cocoaModifiers: []))
        #expect(manager.register(action: .captureRegion, binding: standard))
        #expect(manager.beginMenuCapture())
        #expect(manager.register(action: .captureRegion, binding: replacement))
        manager.endMenuCapture()
        #expect(Array(registry.active.values) == [replacement])

        #expect(manager.beginMenuCapture())
        registry.unavailable = [replacement]
        manager.endMenuCapture()
        #expect(manager.activeBinding(for: .captureRegion) == nil)
        #expect(manager.failedActions == [.captureRegion])
        #expect(!manager.beginMenuCapture())

        #expect(manager.register(action: .captureRegion, binding: standard))
        #expect(manager.beginMenuCapture())
        manager.unregisterAll()
        manager.endMenuCapture()
        #expect(registry.active.isEmpty)
    }

    @Test("Custom, disabled, and reset hotkey bindings persist across reloads")
    func hotKeyPersistenceAndReset() throws {
        let suiteName = "SnapClipTests.HotKeys.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        let custom = try #require(HotKeyBinding.make(keyCode: UInt32(kVK_ANSI_X), cocoaModifiers: [.command, .shift]))
        settings.setBinding(custom, for: .captureRegion)
        settings.setBinding(nil, for: .toggleClipboard)

        let registry = TestHotKeyRegistry()
        let manager = HotKeyManager(registry: registry)
        let reloaded = AppSettings(defaults: defaults)
        #expect(manager.registerDefaults(from: reloaded).isEmpty)
        #expect(Array(registry.active.values) == [custom])
        #expect(manager.beginMenuCapture())
        #expect(manager.matchesMenuCapture(keyCode: custom.keyCode, modifiers: custom.modifiers))
        manager.endMenuCapture()

        #expect(manager.resetAll(in: reloaded) == nil)
        manager.unregisterAll()
        #expect(manager.registerDefaults(from: AppSettings(defaults: defaults)).isEmpty)
        #expect(manager.activeBinding(for: .captureRegion)?.displayLabel == "⌃1")
        #expect(manager.activeBinding(for: .toggleClipboard) != nil)
        #expect(!registry.active.values.contains(custom))
    }

    @Test("A saved shortcut takes priority over a conflicting default", arguments: HotKeyAction.allCases)
    func savedShortcutKeepsPriority(action: HotKeyAction) throws {
        let suiteName = "SnapClipTests.HotKeyPriority.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let other: HotKeyAction = action == .toggleClipboard ? .captureRegion : .toggleClipboard
        let borrowed = other.defaultBinding
        AppSettings(defaults: defaults).setBinding(borrowed, for: action)

        let settings = AppSettings(defaults: defaults)
        let manager = HotKeyManager(registry: TestHotKeyRegistry())
        #expect(manager.registerDefaults(from: settings) == [other])
        #expect(manager.activeBinding(for: action) == borrowed)
        #expect(manager.activeBinding(for: other) == nil)

        #expect(manager.update(nil, for: action, in: settings) == nil)
        #expect(manager.activeBinding(for: other) == borrowed)
        #expect(manager.failedActions.isEmpty)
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

    @Test("A failed recording restores suspended shortcuts without changing stored bindings")
    func failedRecording() throws {
        let suiteName = "SnapClipTests.HotKeyRecording.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let registry = TestHotKeyRegistry()
        let manager = HotKeyManager(registry: registry)
        let oldKey = try #require(HotKeyBinding.make(keyCode: UInt32(kVK_F7), cocoaModifiers: []))
        let newKey = try #require(HotKeyBinding.make(keyCode: UInt32(kVK_F8), cocoaModifiers: []))
        #expect(manager.update(oldKey, for: .captureRegion, in: settings) == nil)
        manager.unregisterAll()
        #expect(manager.activeBinding(for: .captureRegion) == nil)
        registry.unavailable = [newKey]
        #expect(manager.update(newKey, for: .captureRegion, in: settings) == .unavailable(.captureRegion))
        #expect(manager.activeBinding(for: .captureRegion) == oldKey)
        #expect(AppSettings(defaults: defaults).binding(for: .captureRegion) == oldKey)
        #expect(registry.active.count == HotKeyAction.allCases.count)
        #expect(manager.failedActions.isEmpty)

        // A different app can also take the original combination while recording.
        manager.unregisterAll()
        registry.unavailable = [newKey, oldKey]
        #expect(manager.update(newKey, for: .captureRegion, in: settings) == .unavailable(.captureRegion))
        #expect(manager.activeBinding(for: .captureRegion) == nil)
        #expect(manager.failedActions == [.captureRegion])
        #expect(settings.binding(for: .captureRegion) == oldKey)
        #expect(manager.update(nil, for: .toggleClipboard, in: settings) == nil)
        #expect(manager.activeBinding(for: .toggleClipboard) == nil)
        #expect(manager.failedActions == [.captureRegion])
    }

    @Test("Resetting a single shortcut preserves the old binding for both system and local conflicts")
    func failedSingleReset() throws {
        let suiteName = "SnapClipTests.HotKeySingleReset.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let registry = TestHotKeyRegistry()
        let manager = HotKeyManager(registry: registry)
        let oldKey = try #require(HotKeyBinding.make(keyCode: UInt32(kVK_F8), cocoaModifiers: []))
        let original = HotKeyAction.captureRegion.defaultBinding
        settings.setBinding(oldKey, for: .captureRegion)
        registry.unavailable = [original]
        manager.registerDefaults(from: settings)
        let previous = registry.active
        #expect(manager.update(original, for: .captureRegion, in: settings) == .unavailable(.captureRegion))
        #expect(registry.active == previous)
        #expect(settings.binding(for: .captureRegion) == oldKey)
        registry.unavailable = []
        #expect(manager.update(original, for: .toggleClipboard, in: settings) == nil)
        #expect(manager.update(original, for: .captureRegion, in: settings) == .conflict(.toggleClipboard))
        #expect(manager.activeBinding(for: .toggleClipboard) == original)
        #expect(manager.activeBinding(for: .captureRegion) == oldKey)
        #expect(AppSettings(defaults: defaults).binding(for: .captureRegion) == oldKey)
    }

    @Test("Reset all is atomic and can return a borrowed default to the original action")
    func atomicResetAll() throws {
        let suiteName = "SnapClipTests.HotKeyResetAll.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let registry = TestHotKeyRegistry()
        let manager = HotKeyManager(registry: registry)
        let custom = try #require(HotKeyBinding.make(keyCode: UInt32(kVK_F8), cocoaModifiers: []))
        settings.setBinding(custom, for: .toggleClipboard)
        settings.setBinding(nil, for: .captureRegion)
        manager.registerDefaults(from: settings)
        let previous = registry.active
        let captureDefault = HotKeyAction.captureRegion.defaultBinding
        registry.unavailable = [captureDefault]
        #expect(manager.resetAll(in: settings) == .unavailable(.captureRegion))
        #expect(registry.active == previous)
        #expect(manager.activeBinding(for: .toggleClipboard) == custom)
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.binding(for: .toggleClipboard) == custom)
        #expect(reloaded.binding(for: .captureRegion) == nil)

        registry.unavailable = []
        #expect(manager.update(captureDefault, for: .toggleClipboard, in: settings) == nil)
        #expect(manager.resetAll(in: settings) == nil)
        #expect(!AppSettings(defaults: defaults).hasCustomHotKeyBindings)
        for action in HotKeyAction.allCases {
            #expect(manager.activeBinding(for: action) == action.defaultBinding)
        }
    }
}
