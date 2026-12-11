import AppKit
import Dispatch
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

    private struct DecodedImage: Sendable {
        let cgImage: CGImage
        let byteCost: Int
    }

    private var inFlightTasks: [String: Task<DecodedImage?, Never>] = [:]
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    private init() {
        installMemoryPressureHandler()
    }

    private func installMemoryPressureHandler() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            let event = source?.data ?? []
            MainActor.assumeIsolated {
                guard let self else { return }
                if event.contains(.critical) {
                    self.removeAll()
                } else {
                    self.removePreviews()
                }
            }
        }
        source.resume()
        memoryPressureSource = source
    }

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
        let nsKey = cacheKey as NSString
        if let cached = cache.object(forKey: nsKey) {
            return cached
        }

        let task: Task<DecodedImage?, Never>
        let isOwner: Bool
        if let existingTask = inFlightTasks[flightKey] {
            task = existingTask
            isOwner = false
        } else {
            let newTask = Task.detached(priority: .userInitiated) {
                Self.decodeDownsampledCGImage(url: url, maxPixelSize: maxPixelSize)
            }
            inFlightTasks[flightKey] = newTask
            task = newTask
            isOwner = true
        }

        let decoded = await task.value
        if isOwner, inFlightTasks[flightKey] == task {
            inFlightTasks.removeValue(forKey: flightKey)
        }

        guard !task.isCancelled else {
            return nil
        }
        if let cached = cache.object(forKey: nsKey) {
            return cached
        }
        guard let decoded else {
            return nil
        }

        let image = NSImage(
            cgImage: decoded.cgImage,
            size: NSSize(width: decoded.cgImage.width, height: decoded.cgImage.height)
        )
        cache.setObject(image, forKey: nsKey, cost: decoded.byteCost)
        return image
    }

    private nonisolated static func decodeDownsampledCGImage(
        url: URL,
        maxPixelSize: Int
    ) -> DecodedImage? {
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
        return DecodedImage(cgImage: cgImage, byteCost: byteCost)
    }
}
