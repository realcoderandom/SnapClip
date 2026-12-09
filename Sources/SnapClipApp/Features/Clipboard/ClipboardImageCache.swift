import AppKit
import Foundation
import ImageIO

@MainActor
final class ClipboardImageCache {
    static let shared = ClipboardImageCache()

    private let thumbnailCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 8 * 1024 * 1024 // 8 MB
        cache.countLimit = 160
        return cache
    }()

    private let previewCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 20 * 1024 * 1024 // 20 MB
        cache.countLimit = 12
        return cache
    }()

    private var inFlightTasks: [String: Task<NSImage?, Never>] = [:]

    private init() {}

    func cachedThumbnail(for key: String) -> NSImage? {
        thumbnailCache.object(forKey: key as NSString)
    }

    func cachedPreview(for key: String) -> NSImage? {
        previewCache.object(forKey: key as NSString)
    }

    func thumbnail(for key: String, url: URL, maxPixelSize: Int = 72) async -> NSImage? {
        if let cached = cachedThumbnail(for: key) {
            return cached
        }
        return await loadImage(
            cache: thumbnailCache,
            cacheKey: key,
            flightKey: "thumb:\(key)",
            url: url,
            maxPixelSize: maxPixelSize
        )
    }

    func preview(for key: String, url: URL, maxPixelSize: Int = 640) async -> NSImage? {
        if let cached = cachedPreview(for: key) {
            return cached
        }
        return await loadImage(
            cache: previewCache,
            cacheKey: key,
            flightKey: "preview:\(key)",
            url: url,
            maxPixelSize: maxPixelSize
        )
    }

    func removeImage(for key: String) {
        let nsKey = key as NSString
        thumbnailCache.removeObject(forKey: nsKey)
        previewCache.removeObject(forKey: nsKey)
        inFlightTasks.removeValue(forKey: "thumb:\(key)")?.cancel()
        inFlightTasks.removeValue(forKey: "preview:\(key)")?.cancel()
    }

    func removePreviews() {
        previewCache.removeAllObjects()
        let previewKeys = inFlightTasks.keys.filter { $0.hasPrefix("preview:") }
        for key in previewKeys {
            inFlightTasks.removeValue(forKey: key)?.cancel()
        }
    }

    func removeAll() {
        for task in inFlightTasks.values {
            task.cancel()
        }
        inFlightTasks.removeAll()
        thumbnailCache.removeAllObjects()
        previewCache.removeAllObjects()
    }

    private func loadImage(
        cache: NSCache<NSString, NSImage>,
        cacheKey: String,
        flightKey: String,
        url: URL,
        maxPixelSize: Int
    ) async -> NSImage? {
        if let existingTask = inFlightTasks[flightKey] {
            return await existingTask.value
        }

        let task = Task<NSImage?, Never> {
            let decoded: (CGImage, Int)? = await Task.detached(priority: .userInitiated) {
                Self.decodeDownsampledCGImage(url: url, maxPixelSize: maxPixelSize)
            }.value

            guard let (cgImage, byteCost) = decoded else {
                return nil
            }
            let image = NSImage(
                cgImage: cgImage,
                size: NSSize(width: cgImage.width, height: cgImage.height)
            )
            cache.setObject(image, forKey: cacheKey as NSString, cost: byteCost)
            return image
        }

        inFlightTasks[flightKey] = task
        let result = await task.value
        inFlightTasks.removeValue(forKey: flightKey)
        return result
    }

    private nonisolated static func decodeDownsampledCGImage(
        url: URL,
        maxPixelSize: Int
    ) -> (CGImage, Int)? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }

        let downsampleOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            downsampleOptions as CFDictionary
        ) else {
            return nil
        }

        let byteCost = max(1, cgImage.bytesPerRow * cgImage.height)
        return (cgImage, byteCost)
    }
}
