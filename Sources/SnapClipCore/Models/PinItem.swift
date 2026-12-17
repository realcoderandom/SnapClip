import CoreGraphics
import Foundation
import ImageIO

public enum PinContent: Sendable {
    case image(data: Data, pixelSize: CGSize)
    case cgImage(CGImage)
    case text(String)
}

public struct PinItem: Identifiable, Sendable {
    public let id: UUID
    public let content: PinContent
    /// One image per window for display and analysis. The original encoded
    /// bytes in content remain authoritative for clipboard and save operations.
    public let image: CGImage?
    public let imageOrientation: CGImagePropertyOrientation
    public let hasMultipleFrames: Bool
    public let createdAt: Date
    public let title: String
    public let initialScreenRect: CGRect?

    /// AppKit handles image orientation and animations in the original data.
    public var needsNativePresentation: Bool {
        guard case .image = content else { return false }
        return image == nil || imageOrientation != .up || hasMultipleFrames
    }

    /// Large encoded files already have a dedicated ImageIO thumbnail path.
    public var canReuseImageForManualRecognition: Bool {
        guard let image, !needsNativePresentation else { return false }
        if case .cgImage = content { return true }
        return max(image.width, image.height) <= VisionRecognitionService.defaultMaxAnalysisDimension
    }

    public init(
        id: UUID = UUID(),
        content: PinContent,
        createdAt: Date = Date(),
        title: String = L10n.text("model.pin", "贴图"),
        initialScreenRect: CGRect? = nil
    ) {
        self.id = id
        self.content = content
        self.createdAt = createdAt
        self.title = title
        self.initialScreenRect = initialScreenRect
        switch content {
        case .cgImage(let captured):
            image = captured
            imageOrientation = .up
            hasMultipleFrames = false
        case .image(let data, _):
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
                image = nil
                imageOrientation = .up
                hasMultipleFrames = false
                return
            }
            // Let the first draw populate the pixel cache. Don't force a full
            // decode on the main thread just to construct the pin.
            let options = [kCGImageSourceShouldCache: true, kCGImageSourceShouldCacheImmediately: false]
            image = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary)
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let orientation = properties?[kCGImagePropertyOrientation] as? UInt32 ?? 1
            imageOrientation = CGImagePropertyOrientation(rawValue: orientation) ?? .up
            hasMultipleFrames = CGImageSourceGetCount(source) > 1
        case .text:
            image = nil
            imageOrientation = .up
            hasMultipleFrames = false
        }
    }
}
