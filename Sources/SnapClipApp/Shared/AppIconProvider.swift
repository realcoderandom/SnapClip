import AppKit

/// Resolves and caches application icons by bundle identifier for list rows.
@MainActor
final class AppIconProvider {
    static let shared = AppIconProvider()

    private let cache = NSCache<NSString, NSImage>()
    private var misses = Set<String>()

    private init() {
        cache.countLimit = 64
    }

    func icon(forBundleID bundleID: String?) -> NSImage? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        if let cached = cache.object(forKey: bundleID as NSString) {
            return cached
        }
        if misses.contains(bundleID) {
            return nil
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            misses.insert(bundleID)
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 64, height: 64)
        cache.setObject(icon, forKey: bundleID as NSString)
        return icon
    }
}
