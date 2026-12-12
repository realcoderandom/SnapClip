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
            return .ocr(rendered)
        case .pin:
            let screenRect = CGRect(
                x: screenFrame.minX + selection.minX, y: screenFrame.maxY - selection.maxY,
                width: selection.width, height: selection.height
            )
            return .pin(rendered, screenRect: screenRect)
        }
    }
}
