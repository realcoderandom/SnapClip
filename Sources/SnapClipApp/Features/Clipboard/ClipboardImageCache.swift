import AppKit
import Dispatch
import ImageIO
import SwiftUI

/// One serial decoder for list thumbnails, one for detail and Quick Look. ImageIO's
/// synchronous work can't be interrupted, but cancelled requests skip the next decode.
private actor ClipboardImageDecoder {
    func decode(url: URL, maxPixelSize: Int) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return autoreleasepool {
            let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary),
                  !Task.isCancelled else { return nil }
            let downsample: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, downsample as CFDictionary)
        }
    }
}

@MainActor
final class ClipboardImageCache {
    static let shared = ClipboardImageCache()

    enum Size: Hashable, Sendable {
        case thumbnail
        case preview
        case quickLook(Int)

        var pixels: Int {
            switch self {
            case .thumbnail: Int(ClipboardRowLayout.thumbnail.width * 2)
            case .preview: 640
            case .quickLook(let pixels): pixels
            }
        }

        /// An original that already fits the smaller tier needs only one decode.
        func fitting(width: Int?, height: Int?) -> Size {
            guard let width, let height, width > 0, height > 0 else { return self }
            if max(width, height) <= Self.thumbnail.pixels { return .thumbnail }
            if max(width, height) <= Self.preview.pixels, self != .thumbnail { return .preview }
            return self
        }
    }

    struct Request: Hashable, Sendable {
        let fileName: String
        let size: Size
    }

    private final class Flight {
        let task: Task<CGImage?, Never>
        var subscribers = Set<UUID>()
        var image: NSImage?
        var mayCache = true

        init(task: Task<CGImage?, Never>) {
            self.task = task
        }
    }

    private let thumbnailDecoder = ClipboardImageDecoder()
    private let previewDecoder = ClipboardImageDecoder()
    private let thumbnails = NSCache<NSString, NSImage>()
    private let previews = NSCache<NSString, NSImage>()
    private var flights: [Request: Flight] = [:]
    private let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    var onMemoryPressure: (() -> Void)?

    private init() {
        thumbnails.totalCostLimit = 2 * 1024 * 1024
        thumbnails.countLimit = 96
        previews.totalCostLimit = 6 * 1024 * 1024
        previews.countLimit = 6
        pressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.trimWhileVisible()
                self?.onMemoryPressure?()
            }
        }
        pressure.resume()
    }

    private func cache(for size: Size) -> NSCache<NSString, NSImage>? {
        switch size {
        case .thumbnail: thumbnails
        case .preview: previews
        case .quickLook: nil // Large images belong only to the visible overlay.
        }
    }

    func placeholder(for request: Request) -> NSImage? {
        let key = request.fileName as NSString
        if request.size != .thumbnail, let preview = previews.object(forKey: key) {
            return preview
        }
        if case .quickLook = request.size { return nil }
        return thumbnails.object(forKey: key)
    }

    func image(for request: Request, url: URL) async -> NSImage? {
        guard !Task.isCancelled else { return nil }
        let key = request.fileName as NSString
        let cache = cache(for: request.size)
        if let cached = cache?.object(forKey: key) { return cached }

        let flight: Flight
        if let existing = flights[request] {
            flight = existing
        } else {
            let decoder = request.size == .thumbnail ? thumbnailDecoder : previewDecoder
            flight = Flight(task: Task(priority: .userInitiated) {
                await decoder.decode(url: url, maxPixelSize: request.size.pixels)
            })
            flights[request] = flight
        }

        let subscriber = UUID()
        flight.subscribers.insert(subscriber)
        defer { unsubscribe(subscriber, from: request) }
        let decoded = await withTaskCancellationHandler {
            await flight.task.value
        } onCancel: {
            Task { @MainActor in self.unsubscribe(subscriber, from: request) }
        }
        // A clear or deletion can be followed by a fresh request with the same key.
        guard !Task.isCancelled, flights[request] === flight, let decoded else { return nil }
        if let image = flight.image { return image }

        let image = NSImage(cgImage: decoded, size: NSSize(width: decoded.width, height: decoded.height))
        flight.image = image
        if let cache, flight.mayCache {
            let cost = decoded.bytesPerRow * decoded.height
            if cost <= cache.totalCostLimit {
                cache.setObject(image, forKey: key, cost: cost)
            }
        }
        return image
    }

    private func unsubscribe(_ subscriber: UUID, from request: Request) {
        guard let flight = flights[request],
              flight.subscribers.remove(subscriber) != nil,
              flight.subscribers.isEmpty else { return }
        flights.removeValue(forKey: request)
        flight.task.cancel()
    }

    func removeImage(for key: String) {
        thumbnails.removeObject(forKey: key as NSString)
        previews.removeObject(forKey: key as NSString)
        for request in flights.keys.filter({ $0.fileName == key }) {
            flights.removeValue(forKey: request)?.task.cancel()
        }
    }

    func panelDidHide() {
        for flight in flights.values { flight.task.cancel() }
        flights.removeAll()
        previews.removeAllObjects()
    }

    func removeAll() {
        panelDidHide()
        thumbnails.removeAllObjects()
    }

    func trimWhileVisible() {
        // A visible subscriber still needs its result. Don't repopulate the cleared caches.
        for flight in flights.values { flight.mayCache = false }
        thumbnails.removeAllObjects()
        previews.removeAllObjects()
    }
}

/// SwiftUI can keep off-screen lazy rows alive. Drop their image references on
/// disappearance and never display the previous item's bitmap during a fast selection.
struct ClipboardImageView<Content: View>: View {
    let fileName: String
    let url: URL
    let size: ClipboardImageCache.Size
    var deferUnderQuickLook = false
    @ViewBuilder let content: (NSImage?) -> Content

    @Environment(ClipboardPanelState.self) private var panelState
    @State private var loaded: (request: ClipboardImageCache.Request, image: NSImage)?

    private struct LoadID: Equatable {
        let request: ClipboardImageCache.Request
        let presentation: Int
    }

    var body: some View {
        let request = ClipboardImageCache.Request(fileName: fileName, size: size)
        let active = panelState.isPresented && !(deferUnderQuickLook && panelState.isShowingQuickLook)
        let loadID = active ? LoadID(request: request, presentation: panelState.presentationToken) : nil
        let current = loaded?.request == request ? loaded?.image : nil
        content(panelState.isPresented ? current : nil)
            .task(id: loadID) {
                guard !Task.isCancelled else { return }
                guard let loadID, panelState.isPresented, panelState.presentationToken == loadID.presentation else {
                    loaded = nil
                    return
                }
                // Looking up the placeholder in body would re-retain the image when
                // clearing state on disappearance, bypassing the cache's eviction budget.
                let cache = ClipboardImageCache.shared
                loaded = cache.placeholder(for: request).map { (request, $0) }
                guard let image = await cache.image(for: request, url: url),
                      !Task.isCancelled, panelState.isPresented,
                      panelState.presentationToken == loadID.presentation else { return }
                if loaded?.image !== image { loaded = (request, image) }
            }
            .onDisappear { loaded = nil }
    }
}
