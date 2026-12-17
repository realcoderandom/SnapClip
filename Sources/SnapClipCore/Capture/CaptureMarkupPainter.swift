import AppKit
import CoreText

/// Adjacent masks with the same effect share a layer. Disconnected parts of
/// one highlighter gesture also share a layer, so their opacity applies once.
public struct CaptureMarkupLayer {
    public let marks: ArraySlice<CaptureAnnotation>
    public let effect: CaptureBlurMode?

    public init(_ items: [CaptureAnnotation], startingAt start: Int) {
        let first = items[start]
        var end = start + 1
        effect = first.redactMode
        if let effect {
            while end < items.count, items[end].redactMode == effect { end += 1 }
        } else if first.tool == .highlight {
            while end < items.count, items[end].groupID == first.groupID { end += 1 }
        }
        marks = items[start..<end]
    }

    public func bounds(paths: [UUID: CaptureStrokeGeometry]) -> CGRect {
        marks.reduce(.null) { $0.union(paths[$1.id]?.bounds ?? $1.bounds) }
    }

    public func draw(in context: CGContext, paths: [UUID: CaptureStrokeGeometry] = [:]) {
        if marks.count > 1, let first = marks.first, first.tool == .highlight {
            context.saveGState()
            context.setAlpha(first.style.opacity)
            context.beginTransparencyLayer(in: bounds(paths: paths).insetBy(dx: -1, dy: -1), auxiliaryInfo: nil)
            for var mark in marks {
                mark.style.opacity = 1
                mark.draw(in: context, path: paths[mark.id])
            }
            context.endTransparencyLayer()
            context.restoreGState()
        } else {
            for mark in marks { mark.draw(in: context, path: paths[mark.id]) }
        }
    }
}

/// The native text editor and the image renderer use the same font, color and wrapping.
public enum CaptureTextLayout {
    public static let inset: CGFloat = 4

    public static func attributes(_ style: CaptureMarkupStyle) -> [NSAttributedString.Key: Any] {
        let base = NSFont.systemFont(ofSize: style.fontSize, weight: style.bold ? .bold : .regular)
        var font = base
        if style.italic {
            if let italic = CTFontCreateCopyWithSymbolicTraits(base, 0, nil, .traitItalic, .traitItalic) {
                font = italic
            } else {
                var shear = CGAffineTransform(a: 1, b: 0, c: 0.22, d: 1, tx: 0, ty: 0)
                font = CTFontCreateCopyWithAttributes(base, 0, &shear, nil)
            }
        }
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor(cgColor: style.color.cgColor) ?? .black
        ]
        if style.underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        return attributes
    }

    public static func size(of text: String, style: CaptureMarkupStyle, maxWidth: CGFloat) -> CGSize {
        let sample = text.isEmpty || text.hasSuffix("\n") ? text + " " : text
        let string = NSAttributedString(string: sample, attributes: attributes(style))
        let limit = CGSize(width: max(1, maxWidth - 2 * inset), height: 100_000)
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            CTFramesetterCreateWithAttributedString(string), CFRange(), nil, limit, nil
        )
        return CGSize(width: min(maxWidth, ceil(size.width) + 2 * inset + 1),
                      height: ceil(max(style.fontSize * 1.25, size.height)) + 2 * inset + 2)
    }

    static func draw(_ text: String, frame: CGRect, style: CaptureMarkupStyle, in context: CGContext) {
        let string = NSAttributedString(string: text, attributes: attributes(style))
        let setter = CTFramesetterCreateWithAttributedString(string)
        context.clip(to: frame)
        context.translateBy(x: frame.minX + inset, y: frame.minY + inset)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        // Clip a partial last line at the crop instead of dropping it completely.
        let rect = CGRect(x: 0, y: -frame.height - 2 * style.fontSize,
                          width: max(1, frame.width - 2 * inset), height: frame.height + 2 * style.fontSize)
        let path = CGPath(rect: rect, transform: nil)
        CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(), path, nil), context)
    }
}

extension CaptureAnnotationColor {
    public var contrastColor: CGColor {
        let c = rgba
        let light = 0.299 * c.red + 0.587 * c.green + 0.114 * c.blue > 0.61
        return CGColor(gray: light ? 0 : 1, alpha: 1)
    }
}

extension CaptureAnnotation {
    /// Common paths and typography for the canvas and all five export actions.
    /// Effect annotations draw their opaque mask here, then composite separately.
    public func draw(in context: CGContext, path: CaptureStrokeGeometry? = nil) {
        guard hasVisibleGeometry else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let width = style.width
        let color = style.color.cgColor
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setAlpha(tool == .redact ? 1 : style.opacity)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch geometry {
        case .rectangle(let rect), .ellipse(let rect):
            context.addPath(shapePath(rect))
            if style.filled { context.fillPath() } else { context.strokePath() }
        case .line(let start, let end):
            if style.dashed { context.setLineDash(phase: 0, lengths: [width * 2.5, width * 2]) }
            context.move(to: start)
            context.addLine(to: end)
            context.strokePath()
        case .arrow(let start, let end):
            drawArrow(from: start, to: end, width: width, double: style.doubleArrow, in: context)
        case .freehand(let points), .redact(let points), .highlight(let points):
            guard let first = points.first else { return }
            if points.count == 1 {
                context.fillEllipse(in: CGRect(origin: first, size: .zero).insetBy(dx: -width/2, dy: -width/2))
            } else if let geometry = path ?? strokeGeometry() {
                // Stroke once so overlapping segments of a translucent marker stay uniform.
                geometry.forEachPath { context.addPath($0) }
                context.strokePath()
            }
        case .highlightBox(let rect), .redactBox(let rect):
            if tool == .redact {
                let aligned = context.convertToDeviceSpace(rect).integral
                context.setShouldAntialias(false)
                context.fill(context.convertToUserSpace(aligned))
            } else {
                context.fill(rect)
            }
        case .text(let frame, let text):
            CaptureTextLayout.draw(text, frame: frame, style: style, in: context)
        case .number(let center, let value, let tip):
            if let tip {
                let dx = tip.x - center.x, dy = tip.y - center.y
                let fraction = min(1, width * 0.48 / max(1, hypot(dx, dy)))
                let start = CGPoint(x: center.x + dx * fraction, y: center.y + dy * fraction)
                drawArrow(from: start, to: tip, width: max(2, width * 0.1), double: false, in: context)
            }
            drawNumber(center: center, value: value, diameter: width, in: context)
        }
    }

    func shapePath(_ rect: CGRect) -> CGPath {
        if tool == .ellipse { return CGPath(ellipseIn: rect, transform: nil) }
        let radius = style.rounded ? min(10, min(rect.width, rect.height) * 0.25) : 0
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    private func drawArrow(from start: CGPoint, to end: CGPoint, width: CGFloat, double: Bool, in context: CGContext) {
        guard let arrow = CaptureArrowShape.make(start: start, end: end, lineWidth: width) else { return }
        let back = double ? CaptureArrowShape.make(start: end, end: start, lineWidth: width) : nil
        context.setLineWidth(width)
        context.move(to: back?.shaftEnd ?? start)
        context.addLine(to: arrow.shaftEnd)
        context.strokePath()
        for head in [arrow, back].compactMap({ $0 }) {
            context.move(to: head.tip)
            context.addLine(to: head.leftWing)
            context.addLine(to: head.rightWing)
            context.closePath()
            context.fillPath()
        }
    }

    private func drawNumber(center: CGPoint, value: Int, diameter: CGFloat, in context: CGContext) {
        let rect = CGRect(origin: center, size: .zero).insetBy(dx: -diameter/2, dy: -diameter/2)
        let ring = style.numberStyle == .ring
        if style.numberStyle == .square {
            context.addPath(CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil))
            context.fillPath()
        } else if ring {
            context.setLineWidth(2)
            context.strokeEllipse(in: rect.insetBy(dx: 1, dy: 1))
        } else {
            context.fillEllipse(in: rect)
        }
        let title = style.numberStyle.label(value)
        let size = min(diameter * 0.6, diameter * 1.12 / CGFloat(title.count))
        let color = ring ? style.color.cgColor : style.color.contrastColor
        let label = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .bold),
            .foregroundColor: NSColor(cgColor: color) ?? .white
        ])
        let line = CTLineCreateWithAttributedString(label)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.translateBy(x: center.x, y: center.y)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
        CTLineDraw(line, context)
    }
}
