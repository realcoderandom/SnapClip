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

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "未授予屏幕录制权限，请在「系统设置 → 隐私与安全性 → 屏幕录制」中允许 SnapClip。"
        case .displayNotFound:
            return "未找到目标显示器。"
        case .captureFailed:
            return "截屏失败。"
        case .invalidSelection:
            return "所选区域过小，无法截取。"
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

    public func captureDisplaySnapshot(
        displayID: CGDirectDisplayID,
        scaleFactor: CGFloat
    ) async throws -> DisplayCaptureSnapshot {
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            throw ScreenCaptureError.permissionDenied
        }

        let content = try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: true
        )

        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenCaptureError.displayNotFound
        }

        let displayFrame = display.frame
        let windows = Self.detectOnScreenWindows(in: displayFrame)

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.width = Int((CGFloat(display.width) * scaleFactor).rounded())
        config.height = Int((CGFloat(display.height) * scaleFactor).rounded())
        config.scalesToFit = false
        config.showsCursor = false

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: config
        )

        return DisplayCaptureSnapshot(
            image: image,
            displayFrame: displayFrame,
            windows: windows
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

    public func crop(
        displayImage: CGImage,
        selectionRectInView: CGRect,
        viewSize: CGSize
    ) throws -> CGImage {
        guard selectionRectInView.width >= 4, selectionRectInView.height >= 4,
              viewSize.width > 0, viewSize.height > 0 else {
            throw ScreenCaptureError.invalidSelection
        }

        let scaleX = CGFloat(displayImage.width) / viewSize.width
        let scaleY = CGFloat(displayImage.height) / viewSize.height

        // SwiftUI / flipped view coordinates have origin at top-left, matching CGImage pixel coordinates.
        let pixelRect = CGRect(
            x: max(0, selectionRectInView.origin.x * scaleX),
            y: max(0, selectionRectInView.origin.y * scaleY),
            width: min(CGFloat(displayImage.width), selectionRectInView.width * scaleX),
            height: min(CGFloat(displayImage.height), selectionRectInView.height * scaleY)
        ).integral

        guard let cropped = displayImage.cropping(to: pixelRect) else {
            throw ScreenCaptureError.captureFailed
        }
        return cropped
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
