import CoreGraphics
import Foundation

/// Resize handle positions around a floating pin window (AppKit bottom-left coordinate space).
public enum PinResizeHandle: CaseIterable, Equatable, Sendable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left

    public var affectsLeft: Bool {
        self == .topLeft || self == .left || self == .bottomLeft
    }

    public var affectsRight: Bool {
        self == .topRight || self == .right || self == .bottomRight
    }

    public var affectsTop: Bool {
        self == .topLeft || self == .top || self == .topRight
    }

    public var affectsBottom: Bool {
        self == .bottomLeft || self == .bottom || self == .bottomRight
    }

    public var isCorner: Bool {
        (affectsLeft || affectsRight) && (affectsTop || affectsBottom)
    }
}

/// Pure geometry helpers for floating pin windows in AppKit bottom-left coordinates.
public enum PinWindowGeometry {
    public static let defaultEdgeHitThickness: CGFloat = 8
    public static let defaultCornerHitSize: CGFloat = 16
    public static let minimumImageLongestSide: CGFloat = 80
    public static let minimumImageShortestSide: CGFloat = 32
    public static let maximumImageDimension: CGFloat = 4096
    public static let defaultMaxImageScale: CGFloat = 6.0
    public static let minimumTextSize = CGSize(width: 200, height: 110)
    public static let maximumTextSize = CGSize(width: 1600, height: 1200)

    /// Keep the center usable for moving, even when the whole screenshot is only a few points high.
    public static func fitsInlineControls(_ size: CGSize) -> Bool {
        size.width >= 100 && size.height >= 88
    }

    /// Return the smallest translation that restores a grab area on one display.
    /// Visible pins retain their exact position, including spans across displays.
    public static func reachableFrame(_ frame: CGRect, visibleScreens: [CGRect]) -> CGRect {
        guard !frame.isEmpty else { return frame }
        var result = frame
        var bestDistance = CGFloat.infinity
        for screen in visibleScreens where !screen.isEmpty {
            if screen.contains(CGPoint(x: frame.midX, y: frame.midY)) { return frame }
            let gripWidth = min(96, frame.width, screen.width)
            let gripHeight = min(72, frame.height, screen.height)
            let x = min(max(frame.minX, screen.minX + gripWidth - frame.width), screen.maxX - gripWidth)
            let y = min(max(frame.minY, screen.minY + gripHeight - frame.height), screen.maxY - gripHeight)
            let distance = hypot(x - frame.minX, y - frame.minY)
            if distance == 0 { return frame }
            if distance < bestDistance {
                bestDistance = distance
                result.origin = CGPoint(x: x, y: y)
            }
        }
        return result
    }

    /// Computes an aspect-ratio-preserving initial logical size for a pinned image.
    public static func initialImageSize(
        pixelSize: CGSize,
        backingScale: CGFloat,
        visibleScreenSize: CGSize,
        maxScreenCoverage: CGFloat = 0.6
    ) -> CGSize {
        let safeScale = max(1.0, backingScale)
        let rawW = pixelSize.width > 0 ? pixelSize.width / safeScale : 360
        let rawH = pixelSize.height > 0 ? pixelSize.height / safeScale : 240

        let maxW = max(120, visibleScreenSize.width * maxScreenCoverage)
        let maxH = max(120, visibleScreenSize.height * maxScreenCoverage)

        var width = rawW
        var height = rawH

        let downRatio = min(1.0, min(maxW / width, maxH / height))
        width *= downRatio
        height *= downRatio

        // If an image from clipboard is microscopic, scale uniformly up to a usable size
        // without ever distorting its aspect ratio.
        let longest = max(width, height)
        if longest < minimumImageLongestSide {
            let upRatio = min(
                minimumImageLongestSide / longest,
                min(maxW / width, maxH / height)
            )
            if upRatio > 1.0 {
                width *= upRatio
                height *= upRatio
            }
        }

        return CGSize(width: width, height: height)
    }

    /// Computes the valid scale range for an image pin given its 100% `baseSize`.
    /// `1.0` is always included in the returned range.
    public static func allowedScaleRange(for baseSize: CGSize) -> ClosedRange<CGFloat> {
        let safeW = max(1, baseSize.width)
        let safeH = max(1, baseSize.height)
        let longest = max(safeW, safeH)
        let shortest = min(safeW, safeH)

        let minFromLongest = minimumImageLongestSide / longest
        let minFromShortest = minimumImageShortestSide / shortest
        let minScale = min(1.0, max(0.1, max(minFromLongest, minFromShortest)))

        let maxFromDimension = maximumImageDimension / longest
        let maxScale = max(1.0, min(defaultMaxImageScale, maxFromDimension))

        return minScale...maxScale
    }

    /// Hit-tests a point in window-local bottom-left coordinates against the 8 resize zones.
    /// Returns `nil` when the point is outside `bounds`, inside `excludedRect`, or in the interior.
    public static func hitTestResizeHandle(
        point: CGPoint,
        in bounds: CGRect,
        excludedRect: CGRect? = nil,
        edgeThickness: CGFloat = defaultEdgeHitThickness,
        cornerSize: CGFloat = defaultCornerHitSize
    ) -> PinResizeHandle? {
        guard bounds.width > 0, bounds.height > 0, bounds.contains(point) else {
            return nil
        }

        if let excludedRect, excludedRect.contains(point) {
            return nil
        }

        let shortSide = min(bounds.width, bounds.height)
        let effectiveEdge = min(edgeThickness, shortSide * 0.2)
        let effectiveCorner = min(cornerSize, shortSide * 0.3)

        let nearLeft = point.x <= bounds.minX + effectiveCorner
        let nearRight = point.x >= bounds.maxX - effectiveCorner
        let nearBottom = point.y <= bounds.minY + effectiveCorner
        let nearTop = point.y >= bounds.maxY - effectiveCorner

        if nearLeft && nearTop { return .topLeft }
        if nearRight && nearTop { return .topRight }
        if nearRight && nearBottom { return .bottomRight }
        if nearLeft && nearBottom { return .bottomLeft }

        if point.y >= bounds.maxY - effectiveEdge { return .top }
        if point.y <= bounds.minY + effectiveEdge { return .bottom }
        if point.x <= bounds.minX + effectiveEdge { return .left }
        if point.x >= bounds.maxX - effectiveEdge { return .right }

        return nil
    }

    /// Resizes an image pin frame while strictly preserving `baseSize`'s aspect ratio.
    /// By default, the opposite corner or edge remains anchored; when `centered` is true (Option-drag),
    /// the window resizes symmetrically around its center.
    public static func resizedAspectLockedFrame(
        from initialFrame: CGRect,
        baseSize: CGSize,
        handle: PinResizeHandle,
        startPointer: CGPoint,
        currentPointer: CGPoint,
        centered: Bool = false
    ) -> (frame: CGRect, scale: CGFloat) {
        let safeBaseW = max(1, baseSize.width)
        let safeBaseH = max(1, baseSize.height)

        let deltaX = currentPointer.x - startPointer.x
        let deltaY = currentPointer.y - startPointer.y
        let multiplier: CGFloat = centered ? 2.0 : 1.0

        let outwardX: CGFloat
        if handle.affectsRight {
            outwardX = deltaX
        } else if handle.affectsLeft {
            outwardX = -deltaX
        } else {
            outwardX = 0
        }

        let outwardY: CGFloat
        if handle.affectsTop {
            outwardY = deltaY
        } else if handle.affectsBottom {
            outwardY = -deltaY
        } else {
            outwardY = 0
        }

        let rawScale: CGFloat
        if handle.isCorner {
            let candidateW = initialFrame.width + outwardX * multiplier
            let candidateH = initialFrame.height + outwardY * multiplier
            // Project (candidateW, candidateH) onto the aspect-ratio vector (baseW, baseH)
            // for smooth, kink-free diagonal scaling that tracks 1:1 along the diagonal.
            let denom = safeBaseW * safeBaseW + safeBaseH * safeBaseH
            rawScale = (candidateW * safeBaseW + candidateH * safeBaseH) / denom
        } else if handle.affectsLeft || handle.affectsRight {
            rawScale = (initialFrame.width + outwardX * multiplier) / safeBaseW
        } else {
            rawScale = (initialFrame.height + outwardY * multiplier) / safeBaseH
        }

        let range = allowedScaleRange(for: baseSize)
        let clampedScale = max(range.lowerBound, min(range.upperBound, rawScale))
        let newSize = CGSize(
            width: safeBaseW * clampedScale,
            height: safeBaseH * clampedScale
        )

        let origin = anchoredOrigin(
            from: initialFrame,
            newSize: newSize,
            handle: handle,
            centered: centered
        )
        return (CGRect(origin: origin, size: newSize), clampedScale)
    }

    /// Resizes a text pin frame freely along the dragged edge(s) within min/max bounds.
    public static func resizedFreeFrame(
        from initialFrame: CGRect,
        handle: PinResizeHandle,
        startPointer: CGPoint,
        currentPointer: CGPoint,
        minSize: CGSize = minimumTextSize,
        maxSize: CGSize = maximumTextSize,
        centered: Bool = false
    ) -> CGRect {
        let deltaX = currentPointer.x - startPointer.x
        let deltaY = currentPointer.y - startPointer.y
        let multiplier: CGFloat = centered ? 2.0 : 1.0

        var newWidth = initialFrame.width
        if handle.affectsRight {
            newWidth = initialFrame.width + deltaX * multiplier
        } else if handle.affectsLeft {
            newWidth = initialFrame.width - deltaX * multiplier
        }
        newWidth = max(minSize.width, min(maxSize.width, newWidth))

        var newHeight = initialFrame.height
        if handle.affectsTop {
            newHeight = initialFrame.height + deltaY * multiplier
        } else if handle.affectsBottom {
            newHeight = initialFrame.height - deltaY * multiplier
        }
        newHeight = max(minSize.height, min(maxSize.height, newHeight))

        let newSize = CGSize(width: newWidth, height: newHeight)
        let origin = anchoredOrigin(
            from: initialFrame,
            newSize: newSize,
            handle: handle,
            centered: centered
        )
        return CGRect(origin: origin, size: newSize)
    }

    /// Scales an image pin frame to `targetScale`, keeping `anchorPoint` (if inside `currentFrame`)
    /// or the frame's center stationary on screen.
    public static func scaledFrame(
        from currentFrame: CGRect,
        baseSize: CGSize,
        targetScale: CGFloat,
        anchorPoint: CGPoint? = nil
    ) -> (frame: CGRect, scale: CGFloat) {
        let range = allowedScaleRange(for: baseSize)
        let clampedScale = max(range.lowerBound, min(range.upperBound, targetScale))
        let newSize = CGSize(
            width: max(1, baseSize.width) * clampedScale,
            height: max(1, baseSize.height) * clampedScale
        )

        let origin: CGPoint
        if let anchor = anchorPoint,
           currentFrame.width > 0,
           currentFrame.height > 0,
           currentFrame.contains(anchor) {
            let fx = (anchor.x - currentFrame.minX) / currentFrame.width
            let fy = (anchor.y - currentFrame.minY) / currentFrame.height
            origin = CGPoint(
                x: anchor.x - fx * newSize.width,
                y: anchor.y - fy * newSize.height
            )
        } else {
            origin = CGPoint(
                x: currentFrame.midX - newSize.width / 2,
                y: currentFrame.midY - newSize.height / 2
            )
        }

        return (CGRect(origin: origin, size: newSize), clampedScale)
    }

    /// Converts scroll-wheel delta into a smooth zoom multiplier.
    public static func scrollZoomFactor(deltaY: CGFloat, hasPreciseDeltas: Bool) -> CGFloat {
        if hasPreciseDeltas {
            let clamped = max(-60, min(60, deltaY))
            return exp(clamped * 0.0055)
        }
        guard abs(deltaY) > 0.001 else { return 1.0 }
        let signedSteps: CGFloat
        if deltaY > 0 {
            signedSteps = max(0.75, min(3.0, deltaY))
        } else {
            signedSteps = min(-0.75, max(-3.0, deltaY))
        }
        return pow(1.08, signedSteps)
    }

    private static func anchoredOrigin(
        from initialFrame: CGRect,
        newSize: CGSize,
        handle: PinResizeHandle,
        centered: Bool
    ) -> CGPoint {
        if centered {
            return CGPoint(
                x: initialFrame.midX - newSize.width / 2,
                y: initialFrame.midY - newSize.height / 2
            )
        }

        let originX: CGFloat
        if handle.affectsLeft {
            originX = initialFrame.maxX - newSize.width
        } else if handle.affectsRight {
            originX = initialFrame.minX
        } else {
            originX = initialFrame.midX - newSize.width / 2
        }

        let originY: CGFloat
        if handle.affectsBottom {
            originY = initialFrame.maxY - newSize.height
        } else if handle.affectsTop {
            originY = initialFrame.minY
        } else {
            originY = initialFrame.midY - newSize.height / 2
        }

        return CGPoint(x: originX, y: originY)
    }
}
