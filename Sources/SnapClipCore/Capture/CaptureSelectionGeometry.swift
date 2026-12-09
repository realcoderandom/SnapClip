import CoreGraphics
import Foundation

/// Resize handle positions around a finalized screenshot selection rectangle (top-left coordinate space).
public enum CaptureResizeHandle: CaseIterable, Equatable, Sendable {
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

    public func anchorPoint(in rect: CGRect) -> CGPoint {
        let x: CGFloat
        if affectsLeft {
            x = rect.minX
        } else if affectsRight {
            x = rect.maxX
        } else {
            x = rect.midX
        }

        let y: CGFloat
        if affectsTop {
            y = rect.minY
        } else if affectsBottom {
            y = rect.maxY
        } else {
            y = rect.midY
        }

        return CGPoint(x: x, y: y)
    }
}

/// Hit-test target on an existing finalized selection rectangle.
public enum CaptureSelectionHitTarget: Equatable, Sendable {
    case resize(CaptureResizeHandle)
    case move
    case outside
}

/// Pure geometry helpers for screenshot selection manipulation and floating toolbar placement
/// in display-local top-left coordinates.
public enum CaptureSelectionGeometry {
    public static let minimumSelectionSide: CGFloat = 8

    public static func clampPoint(_ point: CGPoint, to bounds: CGSize) -> CGPoint {
        CGPoint(
            x: max(0, min(bounds.width, point.x)),
            y: max(0, min(bounds.height, point.y))
        )
    }

    /// Hit-tests `point` against a finalized selection rectangle.
    /// Corners take precedence over edges, which take precedence over the interior move area.
    public static func hitTest(
        point: CGPoint,
        in rect: CGRect,
        handleHitRadius: CGFloat = 9
    ) -> CaptureSelectionHitTarget {
        let effectiveRadius = min(
            handleHitRadius,
            max(4, min(rect.width, rect.height) * 0.3)
        )

        let corners: [CaptureResizeHandle] = [.topLeft, .topRight, .bottomRight, .bottomLeft]
        for corner in corners {
            let anchor = corner.anchorPoint(in: rect)
            if abs(point.x - anchor.x) <= effectiveRadius && abs(point.y - anchor.y) <= effectiveRadius {
                return .resize(corner)
            }
        }

        // Edge hit zones (slightly inset along the parallel axis so corners stay clean)
        if abs(point.y - rect.minY) <= effectiveRadius,
           point.x >= rect.minX - effectiveRadius,
           point.x <= rect.maxX + effectiveRadius {
            return .resize(.top)
        }
        if abs(point.y - rect.maxY) <= effectiveRadius,
           point.x >= rect.minX - effectiveRadius,
           point.x <= rect.maxX + effectiveRadius {
            return .resize(.bottom)
        }
        if abs(point.x - rect.minX) <= effectiveRadius,
           point.y >= rect.minY - effectiveRadius,
           point.y <= rect.maxY + effectiveRadius {
            return .resize(.left)
        }
        if abs(point.x - rect.maxX) <= effectiveRadius,
           point.y >= rect.minY - effectiveRadius,
           point.y <= rect.maxY + effectiveRadius {
            return .resize(.right)
        }

        if rect.contains(point) {
            return .move
        }

        return .outside
    }

    /// Translates `initialRect` by `translation`, preserving its size and keeping it within `bounds`.
    public static func movedRect(
        from initialRect: CGRect,
        translation: CGSize,
        within bounds: CGSize
    ) -> CGRect {
        let maxX = max(0, bounds.width - initialRect.width)
        let maxY = max(0, bounds.height - initialRect.height)
        let nextX = max(0, min(maxX, initialRect.origin.x + translation.width))
        let nextY = max(0, min(maxY, initialRect.origin.y + translation.height))
        return CGRect(
            x: nextX,
            y: nextY,
            width: initialRect.width,
            height: initialRect.height
        )
    }

    /// Resizes `initialRect` by dragging `handle` to `pointer`, clamping within `bounds`
    /// and enforcing `minSide`.
    public static func resizedRect(
        from initialRect: CGRect,
        handle: CaptureResizeHandle,
        to pointer: CGPoint,
        within bounds: CGSize,
        minSide: CGFloat = minimumSelectionSide
    ) -> CGRect {
        let clamped = clampPoint(pointer, to: bounds)
        var minX = initialRect.minX
        var maxX = initialRect.maxX
        var minY = initialRect.minY
        var maxY = initialRect.maxY

        if handle.affectsLeft {
            minX = min(clamped.x, maxX - minSide)
        }
        if handle.affectsRight {
            maxX = max(clamped.x, minX + minSide)
        }
        if handle.affectsTop {
            minY = min(clamped.y, maxY - minSide)
        }
        if handle.affectsBottom {
            maxY = max(clamped.y, minY + minSide)
        }

        minX = max(0, minX)
        minY = max(0, minY)
        maxX = min(bounds.width, max(minX + minSide, maxX))
        maxY = min(bounds.height, max(minY + minSide, maxY))

        return CGRect(
            x: minX,
            y: minY,
            width: maxX - minX,
            height: maxY - minY
        )
    }

    /// Computes the top-left origin of the floating action toolbar anchored to the bottom-right
    /// corner of `selectionRect`, falling back above or inside the bottom-right when near screen edges.
    public static func bottomRightToolbarOrigin(
        for selectionRect: CGRect,
        toolbarSize: CGSize,
        in screenSize: CGSize,
        gap: CGFloat = 8,
        screenMargin: CGFloat = 8
    ) -> CGPoint {
        let maxOriginX = max(screenMargin, screenSize.width - screenMargin - toolbarSize.width)
        let maxOriginY = max(screenMargin, screenSize.height - screenMargin - toolbarSize.height)

        let fitsBelow = selectionRect.maxY + gap + toolbarSize.height + screenMargin <= screenSize.height
        let fitsAbove = selectionRect.minY - gap - toolbarSize.height >= screenMargin

        let idealX: CGFloat
        let originY: CGFloat

        if fitsBelow {
            idealX = selectionRect.maxX - toolbarSize.width
            originY = selectionRect.maxY + gap
        } else if fitsAbove {
            idealX = selectionRect.maxX - toolbarSize.width
            originY = selectionRect.minY - gap - toolbarSize.height
        } else {
            // Selection spans nearly full screen height: tuck inside bottom-right corner.
            idealX = selectionRect.maxX - gap - toolbarSize.width
            originY = max(screenMargin, min(maxOriginY, selectionRect.maxY - gap - toolbarSize.height))
        }

        let originX = max(screenMargin, min(maxOriginX, idealX))
        return CGPoint(x: originX, y: originY)
    }
}
