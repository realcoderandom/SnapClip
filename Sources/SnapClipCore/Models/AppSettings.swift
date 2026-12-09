import Carbon
import Foundation
import Observation

public enum HotKeyAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case toggleClipboard
    case captureRegion
    case pinLatestClipboard

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .toggleClipboard: return "剪贴板历史"
        case .captureRegion: return "截屏（窗口 / 区域 / OCR）"
        case .pinLatestClipboard: return "贴图最新剪贴板"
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
                keyCode: UInt32(kVK_ANSI_A),
                modifiers: UInt32(optionKey | shiftKey),
                displayLabel: "⌥⇧A"
            )
        case .pinLatestClipboard:
            return HotKeyBinding(
                keyCode: UInt32(kVK_ANSI_P),
                modifiers: UInt32(optionKey | shiftKey),
                displayLabel: "⌥⇧P"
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
}

public enum ClipboardImageOCRMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case manual
    case automaticBackground

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .manual:
            return "按需识别（推荐）"
        case .automaticBackground:
            return "自动后台索引（低优先级）"
        }
    }

    public var summary: String {
        switch self {
        case .manual:
            return "仅在手动点击「提取文字 / 二维码」时执行本地识别，不占用后台 CPU 与电量；识别结果会自动缓存并支持搜索。"
        case .automaticBackground:
            return "新图片进入剪贴板后，在后台以低优先级串行建立本地 OCR 与二维码搜索索引（单次仅处理一张，跳过超大图片）。"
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
        case .paste: return "直接粘贴到前台应用"
        case .copy: return "仅复制到剪贴板"
        }
    }

    public var shortLabel: String {
        switch self {
        case .paste: return "粘贴"
        case .copy: return "复制"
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
        case .screenCenter: return "鼠标所在屏幕中央"
        case .nearMouse: return "鼠标指针附近"
        }
    }
}

@MainActor
@Observable
public final class AppSettings {
    private let defaults: UserDefaults

    public var maxHistoryCount: Int {
        didSet { defaults.set(maxHistoryCount, forKey: Keys.maxHistoryCount) }
    }

    public var clipboardImageOCRMode: ClipboardImageOCRMode {
        didSet { defaults.set(clipboardImageOCRMode.rawValue, forKey: Keys.clipboardImageOCRMode) }
    }

    public var ignoreConcealedPasteboard: Bool {
        didSet { defaults.set(ignoreConcealedPasteboard, forKey: Keys.ignoreConcealedPasteboard) }
    }

    public var pollingIntervalSeconds: Double {
        didSet { defaults.set(pollingIntervalSeconds, forKey: Keys.pollingIntervalSeconds) }
    }

    public var clipboardReturnAction: ClipboardReturnAction {
        didSet { defaults.set(clipboardReturnAction.rawValue, forKey: Keys.clipboardReturnAction) }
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

    private enum Keys {
        static let maxHistoryCount = "snapclip.maxHistoryCount"
        static let clipboardImageOCRMode = "snapclip.clipboardImageOCRMode"
        static let ignoreConcealedPasteboard = "snapclip.ignoreConcealedPasteboard"
        static let pollingIntervalSeconds = "snapclip.pollingIntervalSeconds"
        static let clipboardReturnAction = "snapclip.clipboardReturnAction"
        static let clipboardPanelPlacement = "snapclip.clipboardPanelPlacement"
        static let clipboardPanelSize = "snapclip.clipboardPanelSize"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedMax = defaults.integer(forKey: Keys.maxHistoryCount)
        self.maxHistoryCount = storedMax > 0 ? storedMax : 300

        if let rawMode = defaults.string(forKey: Keys.clipboardImageOCRMode),
           let parsedMode = ClipboardImageOCRMode(rawValue: rawMode) {
            self.clipboardImageOCRMode = parsedMode
        } else {
            self.clipboardImageOCRMode = .manual
        }

        if defaults.object(forKey: Keys.ignoreConcealedPasteboard) != nil {
            self.ignoreConcealedPasteboard = defaults.bool(forKey: Keys.ignoreConcealedPasteboard)
        } else {
            self.ignoreConcealedPasteboard = true
        }

        let storedInterval = defaults.double(forKey: Keys.pollingIntervalSeconds)
        self.pollingIntervalSeconds = storedInterval > 0 ? storedInterval : 0.35

        self.clipboardReturnAction = defaults.string(forKey: Keys.clipboardReturnAction)
            .flatMap(ClipboardReturnAction.init(rawValue:)) ?? .paste

        self.clipboardPanelPlacement = defaults.string(forKey: Keys.clipboardPanelPlacement)
            .flatMap(ClipboardPanelPlacement.init(rawValue:)) ?? .screenCenter

        if let stored = defaults.array(forKey: Keys.clipboardPanelSize) as? [Double],
           stored.count == 2, stored[0] > 0, stored[1] > 0 {
            self.clipboardPanelSize = CGSize(width: stored[0], height: stored[1])
        } else {
            self.clipboardPanelSize = nil
        }
    }

    public func binding(for action: HotKeyAction) -> HotKeyBinding {
        action.defaultBinding
    }
}
