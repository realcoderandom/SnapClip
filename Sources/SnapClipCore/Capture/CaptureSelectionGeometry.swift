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
    public static let minimumSelectionSide: CGFloat = 6

    /// Reserve the restore hint only while reselecting. Its position stays fixed
    /// as the highlighted window or region changes underneath it.
    public static func restoreHintFrame(in screen: CGSize) -> CGRect {
        CGRect(x: screen.width / 2 - 62, y: 26, width: 124, height: 40)
    }

    public static func sizeBadgeFrame(
        for rect: CGRect, in screen: CGSize, toolbar: CGRect?, restoring: Bool
    ) -> CGRect {
        let width = min(280, max(120, screen.width - 16))
        let x = max(8, min(screen.width - width - 8, rect.minX))
        let top = rect.minY >= 30 ? rect.minY - 26 : min(screen.height - 28, rect.minY + 8)
        var badge = CGRect(x: x, y: top, width: width, height: 22)
        if restoring {
            let hint = restoreHintFrame(in: screen)
            if badge.intersects(hint) {
                let below = rect.maxY + 8
                let y = below + badge.height <= screen.height ? below : rect.minY + 8
                badge.origin.y = max(hint.maxY, y)
            }
        } else if let toolbar, toolbar.intersects(badge) {
            if toolbar.minY > 32 {
                badge.origin.y = toolbar.minY - 26
            } else if toolbar.maxY <= rect.minY, rect.maxY + 30 <= screen.height {
                badge.origin.y = rect.maxY + 8
            } else {
                // Clear both the toolbar and the top resize handles.
                badge.origin.y = min(screen.height - 28, max(rect.minY + 8, toolbar.maxY + 6))
            }
        }
        return badge
    }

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
        // Keep the outside grab area, but never let opposing handles consume the center.
        let innerRadius = min(handleHitRadius, min(rect.width, rect.height) * 0.3)
        let outerRadius = min(handleHitRadius, max(4, innerRadius))
        guard point.x >= rect.minX - outerRadius, point.x <= rect.maxX + outerRadius,
              point.y >= rect.minY - outerRadius, point.y <= rect.maxY + outerRadius else {
            return .outside
        }

        let left = point.x <= rect.minX + innerRadius
        let right = point.x >= rect.maxX - innerRadius
        if point.y <= rect.minY + innerRadius {
            if left { return .resize(.topLeft) }
            if right { return .resize(.topRight) }
            return .resize(.top)
        }
        if point.y >= rect.maxY - innerRadius {
            if left { return .resize(.bottomLeft) }
            if right { return .resize(.bottomRight) }
            return .resize(.bottom)
        }
        if left { return .resize(.left) }
        if right { return .resize(.right) }
        return .move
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

    /// Resize by the pointer's displacement, preserving its initial offset from the handle.
    public static func resizedRect(
        from initialRect: CGRect,
        handle: CaptureResizeHandle,
        startPointer: CGPoint,
        currentPointer: CGPoint,
        within bounds: CGSize
    ) -> CGRect {
        guard startPointer != currentPointer else { return initialRect }
        let anchor = handle.anchorPoint(in: initialRect)
        let target = CGPoint(
            x: anchor.x + (currentPointer.x - startPointer.x),
            y: anchor.y + (currentPointer.y - startPointer.y)
        )
        return resizedRect(from: initialRect, handle: handle, to: target, within: bounds)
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
        toolbarLayout(
            for: selectionRect, mainSize: toolbarSize, in: screenSize,
            optionsHeight: 0, gap: gap, screenMargin: screenMargin
        ).frame.origin
    }

    public struct ToolbarLayout: Equatable {
        /// Space reserved for the main bar and the contextual row, even when it is hidden.
        public let frame: CGRect
        public let mainSize: CGSize
        public let optionsAbove: Bool
        public let inside: Bool

        // Ten 28 pt buttons, seven 2 pt gaps, two 11 pt dividers and 12 pt padding.
        fileprivate static let singleRow = CGSize(width: 328, height: 38)
        fileprivate static let withCornerButton = CGSize(width: 367, height: 38)
        fileprivate static let twoRows = CGSize(width: 240, height: 75)
        public var stacked: Bool { mainSize == Self.twoRows }
    }

    /// Try the external toolbar first. The extra corner button can force a second
    /// row inside the crop, but that height must never influence the next placement.
    public static func toolbarLayout(
        for selection: CGRect, in screenSize: CGSize, alternateCorner: Bool = false
    ) -> ToolbarLayout {
        let margin: CGFloat = 8
        func place(_ row: CGSize) -> ToolbarLayout {
            let fits = row.width <= screenSize.width - margin * 2
            return toolbarLayout(
                for: selection, mainSize: fits ? row : ToolbarLayout.twoRows, in: screenSize,
                alternateCorner: alternateCorner, screenMargin: margin
            )
        }
        let outside = place(ToolbarLayout.singleRow)
        return outside.inside ? place(ToolbarLayout.withCornerButton) : outside
    }

    public static func toolbarLayout(
        for selection: CGRect, mainSize: CGSize, in screenSize: CGSize,
        optionsHeight: CGFloat = 42, alternateCorner: Bool = false,
        gap: CGFloat = 8, screenMargin: CGFloat = 8
    ) -> ToolbarLayout {
        let width = min(mainSize.width, max(0, screenSize.width - 2 * screenMargin))
        let height = min(mainSize.height + optionsHeight, max(0, screenSize.height - 2 * screenMargin))
        let below = selection.maxY + gap + height <= screenSize.height - screenMargin
        let above = selection.minY - gap - height >= screenMargin
        let inside = !below && !above
        let flip = inside && alternateCorner
        let x = flip ? selection.minX + gap : selection.maxX - width - (inside ? gap : 0)
        let y: CGFloat
        if below { y = selection.maxY + gap }
        else if above { y = selection.minY - gap - height }
        else if flip { y = selection.minY + gap }
        else { y = selection.maxY - gap - height }

        let frame = CGRect(
            x: max(screenMargin, min(x, screenSize.width - screenMargin - width)),
            y: max(screenMargin, min(y, screenSize.height - screenMargin - height)),
            width: width, height: height
        )
        return ToolbarLayout(frame: frame, mainSize: mainSize, optionsAbove: !below && !flip, inside: inside)
    }
}
