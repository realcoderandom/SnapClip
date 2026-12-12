import CoreGraphics
import Foundation

/// Queries a frozen screenshot on the hover worker. Inputs and results use
/// display-local points with a top-left origin. A nil result keeps the parent.
struct CaptureHoverRegionDetector: Sendable {
    let image: CGImage
    let viewSize: CGSize

    private static let bandWidth = 16
    private static let minimumSize = CGSize(width: 44, height: 28)

    func region(at point: CGPoint, window: CGRect, occludedBy front: [CGRect] = []) -> CGRect? {
        guard !Task.isCancelled, viewSize.width.isFinite, viewSize.height.isFinite,
              viewSize.width > 0, viewSize.height > 0, point.x.isFinite, point.y.isFinite,
              window.minX.isFinite, window.minY.isFinite, window.maxX.isFinite, window.maxY.isFinite,
              !window.isEmpty else { return nil }
        let visible = window.intersection(CGRect(origin: .zero, size: viewSize))
        guard visible.contains(point), visible.width >= Self.minimumSize.width,
              visible.height >= Self.minimumSize.height, !front.contains(where: { $0.contains(point) })
        else { return nil }

        let x = Axis(start: visible.minX, end: visible.maxX, point: point.x,
                     scale: CGFloat(image.width) / viewSize.width, limit: image.width)
        let y = Axis(start: visible.minY, end: visible.maxY, point: point.y,
                     scale: CGFloat(image.height) / viewSize.height, limit: image.height)

        // Scan a cross through the pointer. Keep all pixel offsets local to the
        // clipped window so the same offsets also index the verification strips.
        guard x.length >= Self.bandWidth, y.length >= Self.bandWidth,
              let xs = edges(along: x, cross: y, vertical: true),
              let ys = edges(along: y, cross: x, vertical: false),
              !xs.isEmpty || !ys.isEmpty,
              !x.isCrowded(xs) || !y.isCrowded(ys) else { return nil }

        let left = sides(xs, along: x, cross: y, vertical: true, before: true)
        let right = sides(xs, along: x, cross: y, vertical: true, before: false)
        let top = sides(ys, along: y, cross: x, vertical: false, before: true)
        let bottom = sides(ys, along: y, cross: x, vertical: false, before: false)

        // Prefer the smallest verified target. Ignore near-copies of the window.
        var best: CGRect?
        var bestArea = CGFloat(x.length) * CGFloat(y.length) * 0.95
        for leading in left {
            for trailing in right {
                if Task.isCancelled { return nil }
                let columns = leading.offset..<trailing.offset
                guard CGFloat(columns.count) >= Self.minimumSize.width * x.scale else { continue }
                for upper in top where upper.covers(columns, scale: x.scale) {
                    for lower in bottom {
                        let rows = upper.offset..<lower.offset
                        let area = CGFloat(columns.count) * CGFloat(rows.count)
                        guard CGFloat(rows.count) >= Self.minimumSize.height * y.scale, area < bestArea else { continue }

                        // A pane spans the window on one axis. For a card, require
                        // four matching sides to avoid splicing its frame with an inset photo.
                        let pane = (leading.band == nil && trailing.band == nil)
                            || (upper.band == nil && lower.band == nil)
                        let closed = leading.kind == trailing.kind && upper.kind == lower.kind && leading.kind == upper.kind
                        guard pane || closed, lower.covers(columns, scale: x.scale),
                              leading.covers(rows, scale: y.scale), trailing.covers(rows, scale: y.scale) else { continue }
                        let rect = CGRect(x: CGFloat(x.origin + columns.lowerBound) / x.scale,
                                          y: CGFloat(y.origin + rows.lowerBound) / y.scale,
                                          width: CGFloat(columns.count) / x.scale,
                                          height: CGFloat(rows.count) / y.scale).intersection(visible)
                        guard rect.contains(point), !front.contains(where: { !$0.intersection(rect).isEmpty }) else { continue }
                        best = rect
                        bestArea = area
                    }
                }
            }
        }
        return Task.isCancelled ? nil : best
    }

    private struct Axis {
        let origin: Int
        let length: Int
        let cursor: Int
        let scale: CGFloat

        init(start: CGFloat, end: CGFloat, point: CGFloat, scale: CGFloat, limit: Int) {
            self.scale = scale
            origin = Int(floor(start * scale))
            length = min(limit, Int(ceil(end * scale))) - origin
            cursor = Int(point * scale) - origin
        }

        // Dense grids can form many plausible but arbitrary rectangles.
        func isCrowded(_ edges: [Edge]) -> Bool {
            var count = 0
            var last: Int?
            for edge in edges where CGFloat(abs(edge.offset - cursor)) < 100 * scale {
                if let last, CGFloat(edge.offset - last) <= 2 * scale { continue }
                count += 1
                if count == 10 { return true }
                last = edge.offset
            }
            return false
        }
    }

    private struct Edge {
        enum Kind { case fill, border, window }
        let offset: Int
        var kind: Kind
    }

    private func edges(along axis: Axis, cross: Axis, vertical: Bool) -> [Edge]? {
        let breadth = Self.bandWidth
        let start = cross.origin + min(max(0, cross.cursor - breadth / 2), cross.length - breadth)
        let rect = vertical
            ? CGRect(x: axis.origin, y: start, width: axis.length, height: breadth)
            : CGRect(x: start, y: axis.origin, width: breadth, height: axis.length)
        guard !Task.isCancelled, let band = Band(image, rect, vertical: vertical) else { return nil }
        var edges = [Edge]()
        for i in 1..<axis.length {
            if i.isMultiple(of: 256), Task.isCancelled { return nil }
            guard band.support(at: i, over: 0..<breadth) >= 14 else { continue }
            var kind = Edge.Kind.fill
            // Treat a thin line as one border. Ignore thicker paired transitions
            // over an unchanged background, e.g. the strokes of large text.
            if let last = edges.last, CGFloat(i - last.offset) <= 9 * axis.scale,
               band.similarBackground(before: last.offset - 1, after: i) {
                if CGFloat(i - last.offset) > 2 * axis.scale {
                    edges.removeLast()
                    continue
                }
                edges[edges.count - 1].kind = .border
                kind = .border
            }
            edges.append(Edge(offset: i, kind: kind))
        }
        return edges
    }

    private func sides(_ edges: [Edge], along axis: Axis, cross: Axis, vertical: Bool, before: Bool) -> [Side] {
        let limit = before ? 0 : axis.length
        var sides = [Side]()
        for index in edges.indices {
            if sides.count == 10 || Task.isCancelled { break }
            let edge = edges[before ? edges.count - 1 - index : index]
            guard (edge.offset <= axis.cursor) == before, abs(edge.offset - limit) > 1 else { continue }
            if let last = sides.last, abs(edge.offset - last.offset) <= 2 { continue }
            let start = axis.origin + edge.offset - 1
            let rect = vertical
                ? CGRect(x: start, y: cross.origin, width: 2, height: cross.length)
                : CGRect(x: cross.origin, y: start, width: cross.length, height: 2)
            if let band = Band(image, rect, vertical: vertical) {
                sides.append(Side(offset: edge.offset, kind: edge.kind, band: band))
            }
        }
        sides.append(Side(offset: limit, kind: .window, band: nil))
        return sides
    }

    private struct Side {
        let offset: Int
        let kind: Edge.Kind
        let band: Band?

        func covers(_ range: Range<Int>, scale: CGFloat) -> Bool {
            guard let band else { return true }
            // Reject lines continuing beyond a proposed corner. Trim the ends
            // of the interior span to allow rounded corners.
            let pad = Int(3 * scale), check = Int(6 * scale)
            if check > 0 {
                let a = range.lowerBound - pad, b = range.upperBound + pad
                if a >= check, band.support(at: 1, over: (a - check)..<a) * 4 >= 3 * check { return false }
                if b + check <= band.length, band.support(at: 1, over: b..<(b + check)) * 4 >= 3 * check { return false }
            }
            let trim = min(Int(14 * scale), range.count / 4)
            let span = (range.lowerBound + trim)..<(range.upperBound - trim)
            guard span.count >= 12 else { return false }
            let step = max(1, span.count / 64)
            let votes = band.support(at: 1, over: span, step: step)
            guard votes * 4 >= 3 * ((span.count + step - 1) / step) else { return false }
            let tail = min(10, span.count / 2)
            return band.support(at: 1, over: span.prefix(tail)) >= tail / 2
                && band.support(at: 1, over: span.suffix(tail)) >= tail / 2
        }
    }

    /// A narrow BGRA crop. The two strides let the same checks run in both directions.
    private struct Band {
        let length: Int
        let across: Int
        let along: Int
        let bytes: [UInt8]

        init?(_ image: CGImage, _ rect: CGRect, vertical: Bool) {
            guard let section = image.cropping(to: rect) else { return nil }
            let w = section.width, h = section.height
            guard w == Int(rect.width), h == Int(rect.height) else { return nil }
            var buffer = [UInt8](repeating: 0, count: w * h * 4)
            // Converting every narrow P3 crop to device RGB can dominate detection time.
            let rgb = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
            let valid = buffer.withUnsafeMutableBytes { data -> Bool in
                guard let ctx = CGContext(
                    data: data.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                    space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                ) else { return false }
                ctx.setBlendMode(.copy)
                ctx.draw(section, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard valid else { return nil }
            length = vertical ? h : w
            across = vertical ? 4 : 4 * w
            along = vertical ? 4 * w : 4
            bytes = buffer
        }

        func similarBackground(before: Int, after: Int) -> Bool {
            var matched = 0
            for k in 0..<length {
                let i = before * across + k * along, j = after * across + k * along
                if max(abs(Int(bytes[i]) - Int(bytes[j])), abs(Int(bytes[i + 1]) - Int(bytes[j + 1])),
                       abs(Int(bytes[i + 2]) - Int(bytes[j + 2]))) < 12 { matched += 1 }
            }
            return matched >= 10
        }

        /// Count substantial changes with consistent polarity along one boundary.
        func support(at edge: Int, over range: Range<Int>, step: Int = 1) -> Int {
            var votes = 0, blue = 0, green = 0, red = 0, total = 0
            for n in stride(from: range.lowerBound, to: range.upperBound, by: step) {
                let i = edge * across + n * along
                let j = i - across
                let db = Int(bytes[i]) - Int(bytes[j])
                let dg = Int(bytes[i + 1]) - Int(bytes[j + 1])
                let dr = Int(bytes[i + 2]) - Int(bytes[j + 2])
                let change = max(abs(dr), abs(dg), abs(db))
                if change >= 14 {
                    votes += 1
                    red += dr
                    green += dg
                    blue += db
                    total += change
                }
            }
            return max(abs(red), abs(green), abs(blue)) * 10 >= total * 6 ? votes : 0
        }
    }
}
