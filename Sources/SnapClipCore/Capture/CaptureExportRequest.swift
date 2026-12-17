import CoreGraphics
import Foundation
import os

/// Frozen on mouse-up. Rendering never consults live UI state or a different display.
public struct CaptureExportRequest: Sendable {
    public enum Output: Sendable {
        case copy(Data, width: Int, height: Int)
        case save(CGImage)
        case pin(CGImage, screenRect: CGRect)
        case ocr(CGImage)
        case qrCode(CGImage)
    }

    private static let signposter = OSSignposter(subsystem: "SnapClip", category: "Capture")
    public let action: CaptureAction
    private let displayImage: CGImage
    private let screenFrame: CGRect
    private let selection: CGRect
    private let annotations: [CaptureAnnotation]

    public init(
        action: CaptureAction, displayImage: CGImage, screenFrame: CGRect,
        selection: CGRect, annotations: [CaptureAnnotation]
    ) {
        self.action = action
        self.displayImage = displayImage
        self.screenFrame = screenFrame
        self.selection = selection
        self.annotations = annotations
    }

    public func prepare() async throws -> Output {
        try Task.checkCancellation()
        let worker = Task.detached(priority: .userInitiated) {
            try autoreleasepool { try render() }
        }
        let result = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
        try Task.checkCancellation()
        return result
    }

    private func render() throws -> Output {
        try Task.checkCancellation()
        let log = Self.signposter
        let rendered = try log.withIntervalSignpost("Composite") {
            try CaptureAnnotationRenderer.render(
                displayImage: displayImage,
                selectionRectInView: selection,
                viewSize: screenFrame.size,
                annotations: annotations
            )
        }
        try Task.checkCancellation()
        switch action {
        case .copy:
            let data = log.withIntervalSignpost("Encode clipboard PNG") {
                ScreenCaptureService().pngData(from: rendered)
            }
            guard let data else { throw ScreenCaptureError.captureFailed }
            return .copy(data, width: rendered.width, height: rendered.height)
        case .save:
            // The save panel and PNG encoding can run concurrently.
            return .save(rendered)
        case .ocr:
            return .ocr(recognitionImage(rendered))
        case .qrCode:
            return .qrCode(recognitionImage(rendered))
        case .pin:
            let screenRect = CGRect(
                x: screenFrame.minX + selection.minX, y: screenFrame.maxY - selection.maxY,
                width: selection.width, height: selection.height
            )
            return .pin(detachingSmallCrop(rendered), screenRect: screenRect)
        }
    }

    private func recognitionImage(_ crop: CGImage) -> CGImage {
        // Apply the existing Vision limit before the overlay releases the display.
        // The analysis and retry closures then retain only the bounded pixels.
        let limit = VisionRecognitionService.defaultMaxAnalysisDimension
        if max(crop.width, crop.height) > limit {
            return VisionRecognitionService.downscaleIfNeeded(crop, maxDimension: limit)
        }
        return detachingSmallCrop(crop)
    }

    // A pin or recognition retry can outlive the overlay. Detach small crops from
    // the full display without resampling. Marked images already own their bitmap.
    private func detachingSmallCrop(_ crop: CGImage) -> CGImage {
        guard annotations.isEmpty,
              crop.width * crop.height <= displayImage.width * displayImage.height / 2,
              let space = crop.colorSpace,
              let context = CGContext(
                  data: nil, width: crop.width, height: crop.height,
                  bitsPerComponent: crop.bitsPerComponent, bytesPerRow: 0,
                  space: space, bitmapInfo: crop.bitmapInfo.rawValue
              ) else { return crop }
        context.setBlendMode(.copy)
        context.interpolationQuality = .none
        context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        return context.makeImage() ?? crop
    }
}
