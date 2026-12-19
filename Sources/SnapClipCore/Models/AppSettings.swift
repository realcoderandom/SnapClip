import AppKit
import Carbon
import Foundation
import Observation

public enum HotKeyAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case toggleClipboard
    case captureRegion

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .toggleClipboard: return L10n.text("actions.history", "剪贴板历史")
        case .captureRegion: return L10n.text("actions.capture", "截屏")
        }
    }

    public var symbolName: String {
        switch self {
        case .toggleClipboard: return "doc.on.clipboard"
        case .captureRegion: return "viewfinder"
        }
    }

    public var defaultBinding: HotKeyBinding {
        switch self {
        case .toggleClipboard:
            return HotKeyBinding(
                keyCode: UInt32(kVK_ANSI_V),
                modifiers: UInt32(optionKey | shiftKey),
                displayLabel: "⌥⇧V"
            )
        case .captureRegion:
            return HotKeyBinding(
                keyCode: UInt32(kVK_ANSI_1),
                modifiers: UInt32(controlKey),
                displayLabel: "⌃1"
            )
        }
    }
}

public struct HotKeyBinding: Codable, Hashable, Sendable {
    public let keyCode: UInt32
    public let modifiers: UInt32
    public let displayLabel: String

    public init(keyCode: UInt32, modifiers: UInt32, displayLabel: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.displayLabel = displayLabel
    }

    /// Compares actual key combination ignoring display label formatting differences.
    public func matchesKeyCombination(_ other: HotKeyBinding) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }

    /// Individual modifier & key tokens for keycap-style rendering (e.g. `["⌥", "⇧", "V"]`).
    public var keycapTokens: [String] {
        var tokens = Self.modifierTokens(forCarbonModifiers: modifiers)
        if let keyToken = Self.keySymbol(forKeyCode: keyCode) {
            tokens.append(keyToken)
        } else if !displayLabel.isEmpty {
            tokens.append(displayLabel)
        }
        return tokens
    }

    public static func make(
        keyCode: UInt32,
        cocoaModifiers: NSEvent.ModifierFlags
    ) -> HotKeyBinding? {
        guard !isModifierKeyCode(keyCode), keyCode != UInt32(kVK_Escape) else {
            return nil
        }

        let carbonModifiers = carbonModifiers(from: cocoaModifiers)
        let hasPrimaryModifier = (carbonModifiers & UInt32(cmdKey | optionKey | controlKey)) != 0
        guard hasPrimaryModifier || isFunctionKeyCode(keyCode) else {
            return nil
        }
        guard let keySymbol = keySymbol(forKeyCode: keyCode) else {
            return nil
        }

        let label = modifierTokens(forCarbonModifiers: carbonModifiers).joined() + keySymbol
        return HotKeyBinding(keyCode: keyCode, modifiers: carbonModifiers, displayLabel: label)
    }

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        let relevant = flags.intersection([.control, .option, .shift, .command])
        var result: UInt32 = 0
        if relevant.contains(.control) { result |= UInt32(controlKey) }
        if relevant.contains(.option) { result |= UInt32(optionKey) }
        if relevant.contains(.shift) { result |= UInt32(shiftKey) }
        if relevant.contains(.command) { result |= UInt32(cmdKey) }
        return result
    }

    public static func modifierTokens(forCarbonModifiers modifiers: UInt32) -> [String] {
        var tokens: [String] = []
        if (modifiers & UInt32(controlKey)) != 0 { tokens.append("⌃") }
        if (modifiers & UInt32(optionKey)) != 0 { tokens.append("⌥") }
        if (modifiers & UInt32(shiftKey)) != 0 { tokens.append("⇧") }
        if (modifiers & UInt32(cmdKey)) != 0 { tokens.append("⌘") }
        return tokens
    }

    public static func modifierTokens(forCocoaModifiers flags: NSEvent.ModifierFlags) -> [String] {
        modifierTokens(forCarbonModifiers: carbonModifiers(from: flags))
    }

    public static func isModifierKeyCode(_ keyCode: UInt32) -> Bool {
        switch Int(keyCode) {
        case kVK_Command, kVK_RightCommand,
             kVK_Shift, kVK_RightShift,
             kVK_Option, kVK_RightOption,
             kVK_Control, kVK_RightControl,
             kVK_CapsLock, kVK_Function:
            return true
        default:
            return false
        }
    }

    public static func isFunctionKeyCode(_ keyCode: UInt32) -> Bool {
        switch Int(keyCode) {
        case kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
             kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
             kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18,
             kVK_F19, kVK_F20:
            return true
        default:
            return false
        }
    }

    public static func keySymbol(forKeyCode keyCode: UInt32) -> String? {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Grave: return "`"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_F13: return "F13"
        case kVK_F14: return "F14"
        case kVK_F15: return "F15"
        case kVK_F16: return "F16"
        case kVK_F17: return "F17"
        case kVK_F18: return "F18"
        case kVK_F19: return "F19"
        case kVK_F20: return "F20"
        case kVK_ANSI_Keypad0: return "Num0"
        case kVK_ANSI_Keypad1: return "Num1"
        case kVK_ANSI_Keypad2: return "Num2"
        case kVK_ANSI_Keypad3: return "Num3"
        case kVK_ANSI_Keypad4: return "Num4"
        case kVK_ANSI_Keypad5: return "Num5"
        case kVK_ANSI_Keypad6: return "Num6"
        case kVK_ANSI_Keypad7: return "Num7"
        case kVK_ANSI_Keypad8: return "Num8"
        case kVK_ANSI_Keypad9: return "Num9"
        default: return nil
        }
    }
}

public enum ClipboardImageOCRMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case manual
    case automaticBackground

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .manual: return L10n.text("actions.manual", "按需")
        case .automaticBackground: return L10n.text("actions.background", "自动后台")
        }
    }
}

/// What the Return key does in the clipboard history panel.
public enum ClipboardReturnAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case paste
    case copy

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .paste: return L10n.text("actions.pasteDirectly", "直接粘贴")
        case .copy: return L10n.text("actions.copyOnly", "仅复制")
        }
    }

    public var shortLabel: String {
        switch self {
        case .paste: return L10n.text("actions.paste", "粘贴")
        case .copy: return L10n.text("common.copy", "复制")
        }
    }

    public var alternate: ClipboardReturnAction {
        self == .paste ? .copy : .paste
    }
}

/// Where the clipboard history panel appears.
public enum ClipboardPanelPlacement: String, Codable, CaseIterable, Identifiable, Sendable {
    case screenCenter
    case nearMouse

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .screenCenter: return L10n.text("actions.screenCenter", "屏幕中央")
        case .nearMouse: return L10n.text("actions.nearPointer", "鼠标附近")
        }
    }
}

private enum StoredHotKeyOverride: Codable, Equatable, Sendable {
    case custom(HotKeyBinding)
    case disabled
}

@MainActor
@Observable
public final class AppSettings {
    private let defaults: UserDefaults

    public static let maxHistoryCountOptions = [30, 50, 100, 200, 500]
    // Custom limits are independent of the menu presets.
    public static let maxHistoryCountRange: ClosedRange<Int> = 10...10_000
    public static let menuRecentCountOptions = [0, 3, 5, 8]

    public static func clampMaxHistoryCount(_ value: Int) -> Int {
        min(max(value, maxHistoryCountRange.lowerBound), maxHistoryCountRange.upperBound)
    }

    private static func validatedMenuRecentCount(_ value: Int?) -> Int {
        guard let value, menuRecentCountOptions.contains(value) else { return 5 }
        return value
    }

    private var storedMenuRecentCount: Int

    /// Zero hides the recent section without changing history retention.
    public var menuRecentCount: Int {
        get { storedMenuRecentCount }
        set {
            storedMenuRecentCount = Self.validatedMenuRecentCount(newValue)
            defaults.set(storedMenuRecentCount, forKey: Keys.menuRecentCount)
        }
    }

    public var maxHistoryCount: Int {
        didSet {
            let clamped = Self.clampMaxHistoryCount(maxHistoryCount)
            if clamped != maxHistoryCount {
                maxHistoryCount = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.maxHistoryCount)
        }
    }

    public var clipboardImageOCRMode: ClipboardImageOCRMode {
        didSet { defaults.set(clipboardImageOCRMode.rawValue, forKey: Keys.clipboardImageOCRMode) }
    }

    public var pinLiveTextEnabled: Bool {
        didSet { defaults.set(pinLiveTextEnabled, forKey: Keys.pinLiveTextEnabled) }
    }

    public var ignoreConcealedPasteboard: Bool {
        didSet { defaults.set(ignoreConcealedPasteboard, forKey: Keys.ignoreConcealedPasteboard) }
    }

    public private(set) var excludedClipboardApps: [ClipboardSourceApp] {
        didSet {
            defaults.set(excludedClipboardApps.map { ["bundleID": $0.bundleID, "name": $0.name] },
                         forKey: Keys.excludedClipboardApps)
        }
    }

    public func excludesClipboardApp(_ bundleID: String?) -> Bool {
        guard !excludedClipboardApps.isEmpty, let id = bundleID?.lowercased() else { return false }
        return excludedClipboardApps.contains { $0.id == id }
    }

    func excludeClipboardApps(_ apps: [ClipboardSourceApp]) {
        var ids = Set(excludedClipboardApps.map(\.id))
        let additions = apps.filter { ids.insert($0.id).inserted }
        if !additions.isEmpty { excludedClipboardApps.append(contentsOf: additions) }
    }

    func removeClipboardExclusion(_ app: ClipboardSourceApp) {
        excludedClipboardApps.removeAll { $0.id == app.id }
    }

    public var pollingIntervalSeconds: Double {
        didSet { defaults.set(pollingIntervalSeconds, forKey: Keys.pollingIntervalSeconds) }
    }

    public var clipboardReturnAction: ClipboardReturnAction {
        didSet { defaults.set(clipboardReturnAction.rawValue, forKey: Keys.clipboardReturnAction) }
    }

    public var clipboardDoubleClickSubmits: Bool {
        didSet { defaults.set(clipboardDoubleClickSubmits, forKey: Keys.clipboardDoubleClickSubmits) }
    }

    public var clipboardPanelPlacement: ClipboardPanelPlacement {
        didSet { defaults.set(clipboardPanelPlacement.rawValue, forKey: Keys.clipboardPanelPlacement) }
    }

    /// Last user-resized panel size (points). `nil` means "use adaptive default".
    public var clipboardPanelSize: CGSize? {
        didSet {
            if let size = clipboardPanelSize {
                defaults.set([Double(size.width), Double(size.height)], forKey: Keys.clipboardPanelSize)
            } else {
                defaults.removeObject(forKey: Keys.clipboardPanelSize)
            }
        }
    }

    private var hotKeyOverrides: [HotKeyAction: StoredHotKeyOverride] {
        didSet { persistHotKeyOverrides() }
    }

    private enum Keys {
        static let maxHistoryCount = "snapclip.maxHistoryCount"
        static let menuRecentCount = "snapclip.menuRecentCount"
        static let clipboardImageOCRMode = "snapclip.clipboardImageOCRMode"
        static let pinLiveTextEnabled = "snapclip.pinLiveTextEnabled"
        static let ignoreConcealedPasteboard = "snapclip.ignoreConcealedPasteboard"
        static let excludedClipboardApps = "snapclip.excludedClipboardApps"
        static let pollingIntervalSeconds = "snapclip.pollingIntervalSeconds"
        static let clipboardReturnAction = "snapclip.clipboardReturnAction"
        static let clipboardDoubleClickSubmits = "snapclip.clipboardDoubleClickSubmits"
        static let clipboardPanelPlacement = "snapclip.clipboardPanelPlacement"
        static let clipboardPanelSize = "snapclip.clipboardPanelSize"
        static let hotKeyBindings = "snapclip.hotKeyBindings"
    }

    public init(defaults: UserDefaults = .standard, hasExistingHistory: @autoclosure () -> Bool = false) {
        self.defaults = defaults
        let storedMax = defaults.integer(forKey: Keys.maxHistoryCount)
        if storedMax > 0 {
            self.maxHistoryCount = Self.clampMaxHistoryCount(storedMax)
        } else {
            // The old 300-item default was never written. Lowering it on upgrade
            // would silently prune history on the next copy.
            let initialLimit = hasExistingHistory() ? 300 : 100
            self.maxHistoryCount = initialLimit
            defaults.set(initialLimit, forKey: Keys.maxHistoryCount)
        }
        self.storedMenuRecentCount = Self.validatedMenuRecentCount(defaults.object(forKey: Keys.menuRecentCount) as? Int)

        if let rawMode = defaults.string(forKey: Keys.clipboardImageOCRMode),
           let parsedMode = ClipboardImageOCRMode(rawValue: rawMode) {
            self.clipboardImageOCRMode = parsedMode
        } else {
            self.clipboardImageOCRMode = .manual
        }

        self.pinLiveTextEnabled = defaults.object(forKey: Keys.pinLiveTextEnabled) as? Bool ?? true

        if defaults.object(forKey: Keys.ignoreConcealedPasteboard) != nil {
            self.ignoreConcealedPasteboard = defaults.bool(forKey: Keys.ignoreConcealedPasteboard)
        } else {
            self.ignoreConcealedPasteboard = true
        }

        var seenIDs = Set<String>()
        self.excludedClipboardApps = (defaults.array(forKey: Keys.excludedClipboardApps) ?? []).compactMap {
            guard let row = $0 as? [String: String],
                  let app = ClipboardSourceApp(bundleID: row["bundleID"], name: row["name"]),
                  seenIDs.insert(app.id).inserted else { return nil }
            return app
        }

        let storedInterval = defaults.double(forKey: Keys.pollingIntervalSeconds)
        self.pollingIntervalSeconds = storedInterval > 0 ? storedInterval : 0.35

        self.clipboardReturnAction = defaults.string(forKey: Keys.clipboardReturnAction)
            .flatMap(ClipboardReturnAction.init(rawValue:)) ?? .copy
        self.clipboardDoubleClickSubmits = defaults.object(forKey: Keys.clipboardDoubleClickSubmits) as? Bool ?? true

        self.clipboardPanelPlacement = defaults.string(forKey: Keys.clipboardPanelPlacement)
            .flatMap(ClipboardPanelPlacement.init(rawValue:)) ?? .screenCenter

        if let stored = defaults.array(forKey: Keys.clipboardPanelSize) as? [Double],
           stored.count == 2, stored[0] > 0, stored[1] > 0 {
            self.clipboardPanelSize = CGSize(width: stored[0], height: stored[1])
        } else {
            self.clipboardPanelSize = nil
        }

        if let data = defaults.data(forKey: Keys.hotKeyBindings),
           let decoded = try? JSONDecoder().decode([String: StoredHotKeyOverride].self, from: data) {
            var parsed: [HotKeyAction: StoredHotKeyOverride] = [:]
            for (rawKey, value) in decoded {
                if let action = HotKeyAction(rawValue: rawKey) {
                    parsed[action] = value
                }
            }
            self.hotKeyOverrides = parsed
        } else {
            self.hotKeyOverrides = [:]
        }
    }

    public func binding(for action: HotKeyAction) -> HotKeyBinding? {
        switch hotKeyOverrides[action] {
        case .none:
            return action.defaultBinding
        case .custom(let binding):
            return binding
        case .disabled:
            return nil
        }
    }

    public func setBinding(_ binding: HotKeyBinding?, for action: HotKeyAction) {
        if let binding {
            if binding.matchesKeyCombination(action.defaultBinding) {
                hotKeyOverrides.removeValue(forKey: action)
            } else {
                hotKeyOverrides[action] = .custom(binding)
            }
        } else {
            hotKeyOverrides[action] = .disabled
        }
    }

    public func resetBinding(for action: HotKeyAction) {
        hotKeyOverrides.removeValue(forKey: action)
    }

    public func resetAllBindings() {
        hotKeyOverrides.removeAll()
    }

    public func isCustomBinding(for action: HotKeyAction) -> Bool {
        hotKeyOverrides[action] != nil
    }

    public var hasCustomHotKeyBindings: Bool {
        !hotKeyOverrides.isEmpty
    }

    public func conflictingAction(
        for candidate: HotKeyBinding,
        excluding action: HotKeyAction
    ) -> HotKeyAction? {
        for other in HotKeyAction.allCases where other != action {
            if let existing = binding(for: other), existing.matchesKeyCombination(candidate) {
                return other
            }
        }
        return nil
    }

    private func persistHotKeyOverrides() {
        if hotKeyOverrides.isEmpty {
            defaults.removeObject(forKey: Keys.hotKeyBindings)
            return
        }
        let rawDict = Dictionary(uniqueKeysWithValues: hotKeyOverrides.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(rawDict) {
            defaults.set(data, forKey: Keys.hotKeyBindings)
        }
    }
}
