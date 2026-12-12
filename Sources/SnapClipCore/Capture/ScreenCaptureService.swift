import AppKit
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

public enum ScreenCaptureError: Error, LocalizedError, Sendable {
    case permissionDenied
    case displayNotFound
    case captureFailed
    case invalidSelection
    case redactionFailed

    /// Keep OS errors that require a retry separate from errors requiring user authorization.
    public static func classify(_ error: Error) -> ScreenCaptureError {
        if let error = error as? ScreenCaptureError { return error }
        let failure = error as NSError
        guard failure.domain == SCStreamErrorDomain else { return .captureFailed }
        switch failure.code {
        case SCStreamError.Code.userDeclined.rawValue: return .permissionDenied
        case SCStreamError.Code.noDisplayList.rawValue, SCStreamError.Code.noCaptureSource.rawValue:
            return .displayNotFound
        default: return .captureFailed
        }
    }

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return L10n.text("error.permissionDenied", "未授予屏幕录制权限，请在「系统设置 → 隐私与安全性 → 屏幕录制」中允许 SnapClip。")
        case .displayNotFound:
            return L10n.text("error.displayNotFound", "未找到目标显示器。")
        case .captureFailed:
            return L10n.text("error.captureFailed", "截屏失败。")
        case .invalidSelection:
            return L10n.text("error.invalidSelection", "所选区域过小，无法截取。")
        case .redactionFailed:
            return L10n.text("error.redactionFailed", "打码处理失败，已停止导出。请重试。")
        }
    }
}

public struct CapturedWindowInfo: Identifiable, Hashable, Sendable {
    public let id: CGWindowID
    /// Window bounds clipped to the target display, in display-local top-left coordinates (points).
    public let frameInDisplay: CGRect
    public let ownerName: String
    public let title: String?

    public init(
        id: CGWindowID,
        frameInDisplay: CGRect,
        ownerName: String,
        title: String? = nil
    ) {
        self.id = id
        self.frameInDisplay = frameInDisplay
        self.ownerName = ownerName
        self.title = title
    }

    public var displayLabel: String {
        if let title, !title.isEmpty, title != ownerName {
            return "\(ownerName) — \(title)"
        }
        return ownerName
    }
}

public struct DisplayCaptureSnapshot: Sendable {
    public let image: CGImage
    public let displayFrame: CGRect
    /// Visible windows on this display, ordered front-to-back (Z-order).
    public let windows: [CapturedWindowInfo]

    public init(image: CGImage, displayFrame: CGRect, windows: [CapturedWindowInfo]) {
        self.image = image
        self.displayFrame = displayFrame
        self.windows = windows
    }

    public func topWindow(at pointInDisplay: CGPoint) -> CapturedWindowInfo? {
        windows.first { $0.frameInDisplay.contains(pointInDisplay) }
    }
}

public struct ScreenCaptureService: Sendable {
    private static let ignoredOwnerNames: Set<String> = [
        "Window Server",
        "Dock",
        "Wallpaper"
    ]

    public init() {}

    public func captureDisplay(
        displayID: CGDirectDisplayID,
        scaleFactor: CGFloat
    ) async throws -> CGImage {
        try await captureDisplaySnapshot(displayID: displayID, scaleFactor: scaleFactor).image
    }

    /// The caller handles authorization before preparing the UI for capture.
    /// ScreenCaptureKit can still decline access at the point of capture.
    public func captureDisplaySnapshot(
        displayID: CGDirectDisplayID,
        scaleFactor: CGFloat,
        excludingWindowIDs: Set<CGWindowID> = []
    ) async throws -> DisplayCaptureSnapshot {
        try Task.checkCancellation()
        let content = try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: true
        )
        try Task.checkCancellation()

        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenCaptureError.displayNotFound
        }

        let displayFrame = display.frame
        let excluded = excludingWindowIDs.isEmpty ? [] : content.windows.filter { excludingWindowIDs.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        let config = SCStreamConfiguration()
        config.width = Int((CGFloat(display.width) * scaleFactor).rounded())
        config.height = Int((CGFloat(display.height) * scaleFactor).rounded())
        config.scalesToFit = false
        config.showsCursor = false

        // Collect hit-test information alongside the image request.
        async let windows = Self.detectOnScreenWindows(in: displayFrame)

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: config
        )
        let orderedWindows = await windows
        try Task.checkCancellation()
        return DisplayCaptureSnapshot(
            image: image,
            displayFrame: displayFrame,
            windows: orderedWindows
        )
    }

    /// Detects visible application windows intersecting `displayFrame` (Quartz global top-left coordinates),
    /// ordered front-to-back by system Z-order.
    public static func detectOnScreenWindows(
        in displayFrame: CGRect,
        excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> [CapturedWindowInfo] {
        guard let rawList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }

        var results: [CapturedWindowInfo] = []
        results.reserveCapacity(rawList.count)

        for entry in rawList {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 else {
                continue
            }

            if let alpha = entry[kCGWindowAlpha as String] as? Double, alpha <= 0.01 {
                continue
            }

            if let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t, ownerPID == excludingPID {
                continue
            }

            guard let windowNumber = entry[kCGWindowNumber as String] as? UInt32,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let globalBounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }

            let ownerName = (entry[kCGWindowOwnerName as String] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if ownerName.isEmpty || ignoredOwnerNames.contains(ownerName) {
                continue
            }

            let clipped = globalBounds.intersection(displayFrame)
            guard !clipped.isNull, !clipped.isEmpty, clipped.width >= 24, clipped.height >= 24 else {
                continue
            }

            let localFrame = CGRect(
                x: clipped.origin.x - displayFrame.origin.x,
                y: clipped.origin.y - displayFrame.origin.y,
                width: clipped.width,
                height: clipped.height
            ).integral

            guard localFrame.width >= 24, localFrame.height >= 24 else { continue }

            let title = (entry[kCGWindowName as String] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)

            results.append(
                CapturedWindowInfo(
                    id: windowNumber,
                    frameInDisplay: localFrame,
                    ownerName: ownerName,
                    title: title?.isEmpty == true ? nil : title
                )
            )
        }

        return results
    }

    /// The HUD and export use the same top-left pixel edges, including fractional Retina selections.
    /// A live drag can have a valid pixel footprint before reaching the minimum size for export.
    public static func pixelRect(
        displayImage: CGImage,
        selectionRectInView: CGRect,
        viewSize: CGSize
    ) -> CGRect? {
        let rect = selectionRectInView
        guard viewSize.width.isFinite, viewSize.height.isFinite, viewSize.width > 0, viewSize.height > 0,
              !rect.isInfinite, rect.size.width > 0, rect.size.height > 0,
              rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite,
              rect.minX < viewSize.width, rect.minY < viewSize.height, rect.maxX > 0, rect.maxY > 0 else {
            return nil
        }

        let width = CGFloat(displayImage.width)
        let height = CGFloat(displayImage.height)
        let scaleX = width / viewSize.width
        let scaleY = height / viewSize.height
        guard scaleX.isFinite, scaleY.isFinite else { return nil }

        // A snapped boundary can land a few ulps either side of its exact
        // pixel after conversion through points. Keep real fractions intact.
        func edge(_ value: CGFloat, _ rounding: FloatingPointRoundingRule) -> CGFloat {
            let integer = value.rounded()
            return abs(value - integer) <= 4 * value.ulp ? integer : value.rounded(rounding)
        }
        let left = max(0, edge(rect.minX * scaleX, .down))
        let top = max(0, edge(rect.minY * scaleY, .down))
        let right = min(width, edge(rect.maxX * scaleX, .up))
        let bottom = min(height, edge(rect.maxY * scaleY, .up))
        guard right > left, bottom > top else { return nil }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    static func cropWithPixelRect(
        displayImage: CGImage,
        selectionRectInView: CGRect,
        viewSize: CGSize
    ) throws -> (image: CGImage, pixelRect: CGRect) {
        guard selectionRectInView.width >= 4, selectionRectInView.height >= 4,
              let pixelRect = pixelRect(
                displayImage: displayImage,
                selectionRectInView: selectionRectInView,
                viewSize: viewSize
              ) else {
            throw ScreenCaptureError.invalidSelection
        }
        guard let cropped = displayImage.cropping(to: pixelRect) else {
            throw ScreenCaptureError.captureFailed
        }
        return (cropped, pixelRect)
    }

    public func crop(
        displayImage: CGImage,
        selectionRectInView: CGRect,
        viewSize: CGSize
    ) throws -> CGImage {
        try Self.cropWithPixelRect(
            displayImage: displayImage,
            selectionRectInView: selectionRectInView,
            viewSize: viewSize
        ).image
    }

    public func pngData(from cgImage: CGImage) -> Data? {
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return mutableData as Data
    }
}
