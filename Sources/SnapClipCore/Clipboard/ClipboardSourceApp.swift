import Foundation

/// The name is a display fallback. Only the case-insensitive bundle ID identifies a rule.
public struct ClipboardSourceApp: Identifiable, Equatable, Sendable {
    private static let invalidCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-."
    ).inverted

    public let bundleID: String
    public let name: String
    public let id: String

    public init?(bundleID: String?, name: String?) {
        guard let bundleID, !bundleID.isEmpty,
              bundleID.rangeOfCharacter(from: Self.invalidCharacters) == nil,
              !bundleID.hasPrefix("."), !bundleID.hasSuffix("."), !bundleID.contains(".."),
              !Self.isSnapClip(bundleID),
              let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        self.bundleID = bundleID
        self.id = bundleID.lowercased()
        self.name = name
    }

    public static func isSnapClip(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return id == "com.snapclip.app" || id == Bundle.main.bundleIdentifier?.lowercased()
    }

    public init?(sourceOf item: ClipboardItem) {
        guard item.sourceAppName != "SnapClip" else { return nil }
        self.init(bundleID: item.sourceAppBundleID, name: item.sourceAppName)
    }
}
