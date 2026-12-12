import CoreGraphics
import Foundation

/// Active annotation tool in the screenshot overlay.
public enum CaptureAnnotationTool: String, CaseIterable, Equatable, Sendable {
    case rectangle
    case arrow
    case freehand
    case redact
}

/// Brush effect style for redacting sensitive regions.
public enum CaptureBlurMode: String, CaseIterable, Equatable, Sendable {
    case pixelate
    case gaussian

    public var displayName: String {
        switch self {
        case .pixelate:
            return L10n.text("annotation.pixelate", "马赛克")
        case .gaussian:
            return L10n.text("annotation.blur", "高斯模糊")
        }
    }

    public var accessibilityName: String {
        self == .gaussian ? L10n.text("annotation.gaussianBlur", "高斯模糊") : displayName
    }
}

/// Five basic high-contrast annotation colors (Red / Yellow / Blue / Green / White).
public enum CaptureAnnotationColor: String, CaseIterable, Equatable, Sendable {
    case red
    case yellow
    case blue
    case green
    case white

    public var displayName: String {
        switch self {
        case .red: return L10n.text("annotation.red", "红色")
        case .yellow: return L10n.text("annotation.yellow", "黄色")
        case .blue: return L10n.text("annotation.blue", "蓝色")
        case .green: return L10n.text("annotation.green", "绿色")
        case .white: return L10n.text("annotation.white", "白色")
        }
    }

    public var rgba: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        switch self {
        case .red:
            return (1.0, 0.231, 0.188, 1.0)     // #FF3B30
        case .yellow:
            return (1.0, 0.800, 0.000, 1.0)     // #FFCC00
        case .blue:
            return (0.0, 0.478, 1.000, 1.0)     // #007AFF
        case .green:
            return (0.204, 0.780, 0.349, 1.0)   // #34C759
        case .white:
            return (1.0, 1.0, 1.0, 1.0)         // #FFFFFF
        }
    }

    public var cgColor: CGColor {
        let c = rgba
        return CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
    }
}

/// Preset stroke & redaction brush widths (in display points).
public enum CaptureStrokeSize: String, CaseIterable, Equatable, Sendable {
    case small
    case medium
    case large

    public var strokeWidth: CGFloat {
        switch self {
        case .small: return 2.5
        case .medium: return 4.0
        case .large: return 6.5
        }
    }

    public var redactBrushWidth: CGFloat {
        switch self {
        case .small: return 14
        case .medium: return 24
        case .large: return 38
        }
    }
}

/// A single annotation item in display-local top-left coordinates (points).
public struct CaptureAnnotation: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case rectangle(rect: CGRect, color: CaptureAnnotationColor, lineWidth: CGFloat)
        case arrow(start: CGPoint, end: CGPoint, color: CaptureAnnotationColor, lineWidth: CGFloat)
        case freehand(points: [CGPoint], color: CaptureAnnotationColor, lineWidth: CGFloat)
        case redact(points: [CGPoint], mode: CaptureBlurMode, brushWidth: CGFloat)
    }

    public let id: UUID
    public var kind: Kind

    public init(id: UUID = UUID(), kind: Kind) {
        self.id = id
        self.kind = kind
    }

    public var redactMode: CaptureBlurMode? {
        if case .redact(_, let mode, _) = kind {
            return mode
        }
        return nil
    }
}

/// Shared geometry for vector arrows so SwiftUI preview and CoreGraphics export match identically.
public struct CaptureArrowShape: Equatable, Sendable {
    public let shaftStart: CGPoint
    public let shaftEnd: CGPoint
    public let tip: CGPoint
    public let leftWing: CGPoint
    public let rightWing: CGPoint

    public static func make(start: CGPoint, end: CGPoint, lineWidth: CGFloat) -> CaptureArrowShape? {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 2 else { return nil }

        let ux = dx / length
        let uy = dy / length
        let px = -uy
        let py = ux

        let headLength = min(length * 0.45, max(12, lineWidth * 4.2))
        let headHalfWidth = headLength * 0.52

        let baseCenter = CGPoint(
            x: end.x - ux * headLength,
            y: end.y - uy * headLength
        )
        let shaftEnd = CGPoint(
            x: end.x - ux * (headLength * 0.72),
            y: end.y - uy * (headLength * 0.72)
        )
        let leftWing = CGPoint(
            x: baseCenter.x + px * headHalfWidth,
            y: baseCenter.y + py * headHalfWidth
        )
        let rightWing = CGPoint(
            x: baseCenter.x - px * headHalfWidth,
            y: baseCenter.y - py * headHalfWidth
        )

        return CaptureArrowShape(
            shaftStart: start,
            shaftEnd: shaftEnd,
            tip: end,
            leftWing: leftWing,
            rightWing: rightWing
        )
    }
}
