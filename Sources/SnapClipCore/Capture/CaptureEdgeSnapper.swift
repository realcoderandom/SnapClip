import CoreGraphics
import Foundation

/// Display-local point coordinates. A missing coordinate leaves that axis free.
public struct CaptureSnapGuides: Equatable {
    public internal(set) var x: CGFloat?
    public internal(set) var y: CGFloat?
}

/// One small, reusable patch of the frozen display, allocated only during crop gestures.
final class CaptureEdgeSnapper {
    private let image: CGImage
    private var tile: CGContext?
    private var origin = CGPoint.zero

    init(image: CGImage) {
        self.image = image
    }

    func reset() {
        tile = nil
    }

    func snap(
        _ rect: CGRect, handle: CaptureResizeHandle, pointer: CGPoint,
        original: CGRect?, in bounds: CGSize, guides: inout CaptureSnapGuides
    ) -> CGRect {
        let held = guides
        guides = CaptureSnapGuides()
        let minimum = CaptureSelectionGeometry.minimumSelectionSide
        guard rect.width >= minimum, rect.height >= minimum, bounds.width > 0, bounds.height > 0 else { return rect }
        let anchor = handle.anchorPoint(in: rect)
        let initial = original.map { handle.anchorPoint(in: $0) }
        let adjustX = (handle.affectsLeft || handle.affectsRight) && anchor.x != initial?.x &&
            anchor.x > 0 && anchor.x < bounds.width
        let adjustY = (handle.affectsTop || handle.affectsBottom) && anchor.y != initial?.y &&
            anchor.y > 0 && anchor.y < bounds.height
        guard adjustX || adjustY else { return rect }

        // A handle may be grabbed off-center. Probe the actual edge, near the
        // pointer along a side or toward the interior at a corner.
        let sx = CGFloat(image.width) / bounds.width
        let sy = CGFloat(image.height) / bounds.height
        let px = (handle.affectsLeft || handle.affectsRight ? anchor.x : min(rect.maxX, max(rect.minX, pointer.x))) * sx
        let py = (handle.affectsTop || handle.affectsBottom ? anchor.y : min(rect.maxY, max(rect.minY, pointer.y))) * sy
        guard let tile = patch(at: CGPoint(x: px, y: py)), let data = tile.data else { return rect }

        var result = rect
        if adjustX, let x = boundary(
            in: tile, data: data, vertical: true, position: anchor.x, scale: sx, held: held.x,
            cross: py, span: (rect.minY * sy)...(rect.maxY * sy)
        ) {
            let width = handle.affectsLeft ? rect.maxX - x : x - rect.minX
            if width >= minimum {
                if handle.affectsLeft { result.origin.x = x }
                result.size.width = width
                guides.x = x
            }
        }
        if adjustY, let y = boundary(
            in: tile, data: data, vertical: false, position: anchor.y, scale: sy, held: held.y,
            cross: px, span: (rect.minX * sx)...(rect.maxX * sx)
        ) {
            let height = handle.affectsTop ? rect.maxY - y : y - rect.minY
            if height >= minimum {
                if handle.affectsTop { result.origin.y = y }
                result.size.height = height
                guides.y = y
            }
        }
        return result
    }

    private func patch(at point: CGPoint) -> CGContext? {
        let w = min(image.width, 128), h = min(image.height, 128)
        // Leave room for a one-sided sample at corners and the release radius.
        let x = min(max(0, Int(point.x) - w / 2), image.width - w)
        let y = min(max(0, Int(point.y) - h / 2), image.height - h)
        if let tile, abs(CGFloat(x) - origin.x) <= 24, abs(CGFloat(y) - origin.y) <= 24 {
            return tile
        }
        guard let crop = image.cropping(to: CGRect(x: x, y: y, width: w, height: h)),
              let context = tile ?? CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ) else { return nil }
        context.setBlendMode(.copy)
        context.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        origin = CGPoint(x: x, y: y)
        tile = context
        return context
    }

    private func boundary(
        in tile: CGContext, data: UnsafeRawPointer, vertical: Bool, position: CGFloat,
        scale: CGFloat, held: CGFloat?, cross: CGFloat, span: ClosedRange<CGFloat>
    ) -> CGFloat? {
        let base = Int(vertical ? origin.x : origin.y)
        let across = Int(vertical ? origin.y : origin.x)
        let length = vertical ? tile.width : tile.height
        let breadth = vertical ? tile.height : tile.width
        let lo = max(0, Int(ceil(span.lowerBound)) - across)
        let hi = min(breadth, Int(floor(span.upperBound)) - across)
        // Sample just inside the crop. At a corner the pointer may have
        // overshot the perpendicular edge while that edge is still snapped.
        let inset = min(8, max(0, (hi - lo - 24) / 2))
        let count = min(32, hi - lo - 2 * inset)
        guard count >= 12 else { return nil }
        let first = min(hi - inset - count, max(lo + inset, Int(cross) - across - count / 2))
        let step = vertical ? 4 : tile.bytesPerRow
        let stride = vertical ? tile.bytesPerRow : 4
        let pixels = UnsafeRawBufferPointer(start: data, count: tile.bytesPerRow * tile.height)

        // Reject short glyphs and texture. Signed RGB differences cancel out
        // noisy transitions but retain edges between equally bright colors.
        func strength(_ edge: Int) -> Int {
            guard edge > 0, edge < length else { return 0 }
            var r = 0, g = 0, b = 0, support = 0, total = 0
            var i = first * stride + edge * step
            for _ in 0..<count {
                let dr = Int(pixels[i]) - Int(pixels[i - step])
                let dg = Int(pixels[i + 1]) - Int(pixels[i + 1 - step])
                let db = Int(pixels[i + 2]) - Int(pixels[i + 2 - step])
                r += dr
                g += dg
                b += db
                let change = max(abs(dr), abs(dg), abs(db))
                total += change
                if change >= 12 { support += 1 }
                i += stride
            }
            let contrast = max(abs(r), abs(g), abs(b))
            guard support * 5 >= count * 4, contrast >= count * 18, contrast * 4 >= total * 3 else { return 0 }
            return contrast
        }

        if let held, abs(held - position) <= 7, strength(Int((held * scale).rounded()) - base) > 0 {
            return held
        }
        let lower = max(1, Int(ceil((position - 4) * scale)) - base)
        let upper = min(length - 1, Int(floor((position + 4) * scale)) - base)
        guard lower <= upper else { return nil }
        var best: CGFloat?
        var distance = CGFloat.infinity
        var contrast = 0
        for edge in lower...upper {
            let point = CGFloat(base + edge) / scale
            let delta = abs(point - position)
            guard delta <= distance else { continue }
            let score = strength(edge)
            if score > 0 && (delta < distance || score > contrast) {
                best = point
                distance = delta
                contrast = score
            }
        }
        return best
    }
}
