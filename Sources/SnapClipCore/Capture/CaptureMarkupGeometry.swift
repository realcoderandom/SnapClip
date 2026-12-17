import CoreGraphics
import Foundation

public enum CaptureMarkupHandle: Equatable, Sendable {
    case start, end, resize(CaptureResizeHandle)
}

public struct CaptureMarkupControl: Equatable, Sendable {
    public let handle: CaptureMarkupHandle
    public let point: CGPoint
}

extension CaptureAnnotation {
    public var bounds: CGRect {
        switch geometry {
        case .rectangle(let r), .ellipse(let r), .redactBox(let r), .highlightBox(let r), .text(let r, _):
            return r
        case .arrow(let a, let b), .line(let a, let b):
            return CGRect(origin: a, size: .zero).union(CGRect(origin: b, size: .zero))
        case .number(let center, _, let tip):
            let badge = CGRect(origin: center, size: .zero).insetBy(dx: -style.width/2, dy: -style.width/2)
            return tip.map { badge.union(CGRect(origin: $0, size: .zero)) } ?? badge
        case .freehand(let p), .redact(let p), .highlight(let p):
            let radius = style.width / 2
            return p.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
                .insetBy(dx: -radius, dy: -radius)
        }
    }

    public var controls: [CaptureMarkupControl] {
        switch geometry {
        case .freehand(let points), .redact(let points), .highlight(let points):
            if points.count == 1 { return [] }
        case .arrow(let start, let end), .line(let start, let end):
            return [.init(handle: .start, point: start), .init(handle: .end, point: end)]
        case .number(let center, _, let tip):
            if let tip {
                return [.init(handle: .start, point: center), .init(handle: .end, point: tip)]
            }
        default: break
        }
        return Self.resizeControls(in: bounds)
    }

    static func resizeControls(in rect: CGRect) -> [CaptureMarkupControl] {
        let handles: [CaptureResizeHandle] = rect.width > 32 && rect.height > 32
            ? CaptureResizeHandle.allCases : [.topLeft, .topRight, .bottomRight, .bottomLeft]
        return handles.map { .init(handle: .resize($0), point: $0.anchorPoint(in: rect)) }
    }

    func contains(_ p: CGPoint, path: CaptureStrokeGeometry?) -> Bool {
        let box = path?.bounds ?? bounds
        let margin = tool == .arrow ? style.width * 2.5 + 4 : style.width / 2 + 5
        guard box.insetBy(dx: -margin, dy: -margin).contains(p) else { return false }
        switch geometry {
        case .rectangle(let rect), .ellipse(let rect):
            let shape = shapePath(rect)
            if style.filled && shape.contains(p) { return true }
            return shape.copy(strokingWithWidth: style.width + 9, lineCap: .round, lineJoin: .round,
                              miterLimit: 1).contains(p)
        case .line(let a, let b), .arrow(let a, let b):
            if Self.distance(p, from: a, to: b) <= style.width / 2 + 5 { return true }
            if tool == .arrow, let arrow = CaptureArrowShape.make(start: a, end: b, lineWidth: style.width) {
                return Self.distance(p, from: arrow.leftWing, to: arrow.rightWing) < 5
                    || (style.doubleArrow && hypot(a.x - p.x, a.y - p.y) < style.width * 2.5)
            }
            return false
        case .number(let center, _, let tip):
            if hypot(p.x - center.x, p.y - center.y) <= style.width / 2 + 4 { return true }
            return tip.map { Self.distance(p, from: center, to: $0) <= 7 } ?? false
        case .freehand(let points), .redact(let points), .highlight(let points):
            if points.count == 1, let first = points.first { return hypot(first.x - p.x, first.y - p.y) <= margin }
            return path?.path.copy(strokingWithWidth: style.width + 9, lineCap: .round,
                                   lineJoin: .round, miterLimit: 1).contains(p) == true
        default: return box.insetBy(dx: -3, dy: -3).contains(p)
        }
    }

    private static func distance(_ p: CGPoint, from a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let t = min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / max(0.001, dx * dx + dy * dy)))
        return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
    }

    static func constrained(_ point: CGPoint, from origin: CGPoint, in crop: CGRect, square: Bool) -> CGPoint {
        let dx = point.x - origin.x, dy = point.y - origin.y
        if !square {
            let tangent = tan(CGFloat.pi / 8)
            if abs(dy) <= abs(dx) * tangent { return CGPoint(x: point.x, y: origin.y) }
            if abs(dx) <= abs(dy) * tangent { return CGPoint(x: origin.x, y: point.y) }
        }
        let availableX = dx < 0 ? origin.x - crop.minX : crop.maxX - origin.x
        let availableY = dy < 0 ? origin.y - crop.minY : crop.maxY - origin.y
        let length = min(availableX, availableY, square ? max(abs(dx), abs(dy)) : (abs(dx) + abs(dy)) / 2)
        return CGPoint(x: origin.x + (dx < 0 ? -length : length), y: origin.y + (dy < 0 ? -length : length))
    }

    mutating func adjustEndpoint(_ handle: CaptureMarkupHandle, to target: CGPoint, in crop: CGRect, snap: Bool) {
        let first = handle == .start
        func moved(_ fixed: CGPoint) -> CGPoint {
            snap ? Self.constrained(target, from: fixed, in: crop, square: false) : target
        }
        switch geometry {
        case .arrow(let a, let b): geometry = first ? .arrow(moved(b), b) : .arrow(a, moved(a))
        case .line(let a, let b): geometry = first ? .line(moved(b), b) : .line(a, moved(a))
        case .number(let center, let n, let tip):
            geometry = first ? .number(center: target, value: n, tip: tip)
                : .number(center: center, value: n, tip: moved(center))
        default: break
        }
    }

    mutating func transform(from old: CGRect, to new: CGRect) {
        guard old != new else { return }
        let sx = old.width > 0 ? new.width / old.width : 1
        let sy = old.height > 0 ? new.height / old.height : 1
        func move(_ p: CGPoint) -> CGPoint {
            CGPoint(x: new.minX + (p.x - old.minX) * sx, y: new.minY + (p.y - old.minY) * sy)
        }
        func frame(_ r: CGRect) -> CGRect {
            CGRect(origin: move(r.origin), size: CGSize(width: r.width * sx, height: r.height * sy))
        }
        switch geometry {
        case .rectangle(let r): geometry = .rectangle(frame(r))
        case .ellipse(let r): geometry = .ellipse(frame(r))
        case .redactBox(let r): geometry = .redactBox(frame(r))
        case .highlightBox(let r): geometry = .highlightBox(frame(r))
        case .line(let a, let b): geometry = .line(move(a), move(b))
        case .arrow(let a, let b): geometry = .arrow(move(a), move(b))
        case .freehand(let p): geometry = .freehand(p.map(move))
        case .highlight(let p): geometry = .highlight(p.map(move))
        case .redact(let p): geometry = .redact(p.map(move))
        case .number(let center, let value, let tip):
            style.width = min(100, max(14, style.width * min(sx, sy)))
            geometry = .number(center: move(center), value: value, tip: tip.map(move))
        case .text(let r, let string):
            var adjusted = frame(r)
            guard old.size != new.size else {
                geometry = .text(adjusted, string)
                return
            }
            if sy != 1 { style.fontSize = min(144, max(8, (style.fontSize * sy).rounded())) }
            adjusted.size.width = max(style.fontSize + 10, adjusted.width)
            adjusted.size.height = CaptureTextLayout.size(
                of: string, style: style, maxWidth: adjusted.width
            ).height
            geometry = .text(adjusted, string)
        }
    }
}
