import CoreGraphics
import Foundation

/// Active annotation tool in the screenshot overlay.
public enum CaptureAnnotationTool: String, Codable, CaseIterable, Equatable, Sendable {
    case rectangle
    case arrow
    case freehand
    case redact
    case ellipse
    case line
    case text
    case number
    case highlight
}

/// Brush effect style for redacting sensitive regions.
public enum CaptureBlurMode: String, Codable, CaseIterable, Equatable, Sendable {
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

public enum CaptureAnnotationColor: CaseIterable, Codable, Hashable, Sendable {
    case red
    case yellow
    case blue
    case green
    case white
    case black
    case custom(UInt32)

    public static let allCases: [Self] = [.red, .yellow, .green, .blue, .white, .black]

    public var displayName: String {
        switch self {
        case .red: return L10n.text("annotation.red", "红色")
        case .yellow: return L10n.text("annotation.yellow", "黄色")
        case .blue: return L10n.text("annotation.blue", "蓝色")
        case .green: return L10n.text("annotation.green", "绿色")
        case .black: return L10n.text("annotation.black", "黑色")
        case .custom(let rgb): return String(format: "#%06X", rgb & 0xffffff)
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
        case .black: return (0, 0, 0, 1)
        case .custom(let rgb):
            return (CGFloat((rgb >> 16) & 255) / 255, CGFloat((rgb >> 8) & 255) / 255, CGFloat(rgb & 255) / 255, 1)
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
