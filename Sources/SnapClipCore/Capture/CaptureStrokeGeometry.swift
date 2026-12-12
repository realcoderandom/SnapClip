import CoreGraphics

/// Immutable display-local geometry. A live stroke reuses its finished curves
/// across frames. A committed stroke has a single, continuous path.
public struct CaptureStrokeGeometry: Equatable {
    fileprivate let prefix: [CGPath]
    fileprivate let tail: CGPath
    public let bounds: CGRect

    /// Stroke these paths with round caps and joins. Adjacent pieces meet at a shared midpoint.
    public func forEachPath(_ draw: (CGPath) -> Void) {
        prefix.forEach(draw)
        draw(tail)
    }

    /// Use forEachPath during dragging to avoid joining an entire long stroke each frame.
    public var path: CGPath {
        guard !prefix.isEmpty else { return tail }
        let result = CGMutablePath()
        forEachPath { piece in
            piece.applyWithBlock { element in
                let points = element.pointee.points
                switch element.pointee.type {
                case .moveToPoint:
                    if result.isEmpty { result.move(to: points[0]) }
                case .addQuadCurveToPoint:
                    result.addQuadCurve(to: points[1], control: points[0])
                case .addLineToPoint:
                    result.addLine(to: points[0])
                default:
                    // CaptureStrokeBuilder emits only moves, quadratic curves and lines.
                    assertionFailure("Unexpected stroke segment")
                }
            }
        }
        return result
    }

    var committed: Self {
        Self(prefix: [], tail: path, bounds: bounds)
    }
}

/// The preview and export use the same corner rule. At t = 0.5 the quadratic
/// misses its control point by (start + end - 2 * control) / 4. If that exceeds
/// half the brush radius, pass through the actual sample to keep it covered.
struct CaptureStrokeJoin {
    let midpoint: CGPoint
    let preserveCorner: Bool

    init(start: CGPoint, control: CGPoint, next: CGPoint, redactionWidth: CGFloat?) {
        midpoint = CGPoint(x: (control.x + next.x) * 0.5, y: (control.y + next.y) * 0.5)
        if let width = redactionWidth {
            let dx = start.x + midpoint.x - 2 * control.x
            let dy = start.y + midpoint.y - 2 * control.y
            preserveCorner = dx * dx + dy * dy > width * width
        } else {
            preserveCorner = false
        }
    }
}

/// All points except the current tip have stable geometry. Keep only the active
/// piece mutable so snapshots held by the canvas never force a copy of the full path.
final class CaptureStrokeBuilder {
    private static let curvesPerPiece = 128
    private var prefix: [CGPath] = []
    private var piece = CGMutablePath()
    private var minPoint: CGPoint
    private var maxPoint: CGPoint
    private let padding: CGFloat
    private let redactionWidth: CGFloat?
    private(set) var points: [CGPoint]

    init(start: CGPoint, width: CGFloat, isRedaction: Bool) {
        points = [start]
        minPoint = start
        maxPoint = start
        padding = width * 0.5 + 2
        redactionWidth = isRedaction ? width : nil
        piece.move(to: start)
    }

    func append(_ point: CGPoint) {
        if points.count >= 2, let previous = points.last {
            let join = CaptureStrokeJoin(
                start: piece.currentPoint, control: previous, next: point, redactionWidth: redactionWidth
            )
            if join.preserveCorner {
                piece.addLine(to: previous)
                piece.addLine(to: join.midpoint)
            } else {
                piece.addQuadCurve(to: join.midpoint, control: previous)
            }
            if (points.count - 1).isMultiple(of: Self.curvesPerPiece) {
                prefix.append(piece)
                piece = CGMutablePath()
                piece.move(to: join.midpoint)
            }
        }
        points.append(point)
        minPoint.x = min(minPoint.x, point.x)
        minPoint.y = min(minPoint.y, point.y)
        maxPoint.x = max(maxPoint.x, point.x)
        maxPoint.y = max(maxPoint.y, point.y)
    }

    var geometry: CaptureStrokeGeometry {
        let tail = CGMutablePath()
        tail.addPath(piece)
        if points.count > 1, let last = points.last { tail.addLine(to: last) }
        let bounds = CGRect(
            x: minPoint.x - padding,
            y: minPoint.y - padding,
            width: maxPoint.x - minPoint.x + 2 * padding,
            height: maxPoint.y - minPoint.y + 2 * padding
        )
        return CaptureStrokeGeometry(prefix: prefix, tail: tail, bounds: bounds)
    }
}
