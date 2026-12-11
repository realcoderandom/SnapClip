import AppKit
import CoreGraphics
import Dispatch

/// Resolves and caches compact 64×64px rasterized application icons by bundle identifier
/// without blocking `@MainActor` on LaunchServices IPC or retaining multi-resolution `.icns` reps.
@MainActor
final class AppIconProvider {
    static let shared = AppIconProvider()

    private nonisolated static let rasterPixelSize = 64
    private nonisolated static let displayPointSize = NSSize(width: 32, height: 32)

    private let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        cache.totalCostLimit = 2 * 1024 * 1024 // 2 MB (~128 rasterized 64×64 RGBA icons)
        return cache
    }()
    private var misses = Set<String>()
    private var inFlightTasks: [String: Task<CGImage?, Never>] = [:]
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    private init() {
        installMemoryPressureHandler()
    }

    /// Non-blocking O(1) lookup for an already-cached compact icon.
    func cachedIcon(forBundleID bundleID: String?) -> NSImage? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        return cache.object(forKey: bundleID as NSString)
    }

    /// Asynchronously resolves and rasterizes the application icon off `@MainActor`.
    func loadIcon(forBundleID bundleID: String?) async -> NSImage? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        let nsKey = bundleID as NSString
        if let cached = cache.object(forKey: nsKey) {
            return cached
        }
        if misses.contains(bundleID) {
            return nil
        }

        let task: Task<CGImage?, Never>
        let isOwner: Bool
        if let existing = inFlightTasks[bundleID] {
            task = existing
            isOwner = false
        } else {
            let newTask = Task.detached(priority: .utility) {
                Self.resolveAndRasterizeIcon(forBundleID: bundleID)
            }
            inFlightTasks[bundleID] = newTask
            task = newTask
            isOwner = true
        }

        let cgImage = await task.value
        if isOwner, inFlightTasks[bundleID] == task {
            inFlightTasks.removeValue(forKey: bundleID)
        }

        guard !task.isCancelled else { return nil }
        if let cached = cache.object(forKey: nsKey) {
            return cached
        }
        guard let cgImage else {
            misses.insert(bundleID)
            return nil
        }

        let image = NSImage(cgImage: cgImage, size: Self.displayPointSize)
        let cost = max(1, cgImage.bytesPerRow * cgImage.height)
        cache.setObject(image, forKey: nsKey, cost: cost)
        return image
    }

    func removeAll() {
        for task in inFlightTasks.values {
            task.cancel()
        }
        inFlightTasks.removeAll()
        cache.removeAllObjects()
        misses.removeAll()
    }

    private func installMemoryPressureHandler() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.removeAll()
            }
        }
        source.resume()
        memoryPressureSource = source
    }

    private nonisolated static func resolveAndRasterizeIcon(forBundleID bundleID: String) -> CGImage? {
        autoreleasepool {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                return nil
            }
            let workspaceIcon = NSWorkspace.shared.icon(forFile: url.path)
            var proposedRect = NSRect(origin: .zero, size: displayPointSize)
            let cgIcon = workspaceIcon.cgImage(forProposedRect: &proposedRect, context: nil, hints: [
                .ctm: AffineTransform(scale: 2.0)
            ])

            let size = rasterPixelSize
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
            guard let ctx = CGContext(
                data: nil,
                width: size,
                height: size,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else {
                return cgIcon
            }

            ctx.interpolationQuality = .high
            if let cgIcon {
                ctx.draw(cgIcon, in: CGRect(x: 0, y: 0, width: size, height: size))
            } else {
                let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = nsCtx
                workspaceIcon.draw(
                    in: NSRect(x: 0, y: 0, width: size, height: size),
                    from: .zero,
                    operation: .copy,
                    fraction: 1.0
                )
                NSGraphicsContext.restoreGraphicsState()
            }
            return ctx.makeImage()
        }
    }
}
