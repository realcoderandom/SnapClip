import CoreGraphics
import Foundation

public enum CaptureNumberStyle: String, Codable, CaseIterable, Sendable {
    case circle, ring, square, letters

    public func label(_ number: Int) -> String {
        guard self == .letters else { return String(number) }
        var n = max(1, number)
        var title = ""
        while n > 0 {
            n -= 1
            title = String(UnicodeScalar(65 + n % 26)!) + title
            n /= 26
        }
        return title
    }

    public func value(for text: String) -> Int? {
        if let number = Int(text), (1...9999).contains(number) { return number }
        guard self == .letters, !text.isEmpty, text.utf8.count <= 3 else { return nil }
        var value = 0
        for letter in text.uppercased().utf8 {
            guard (65...90).contains(letter) else { return nil }
            value = value * 26 + Int(letter) - 64
        }
        return value <= 9999 ? value : nil
    }
}

public struct CaptureMarkupStyle: Equatable, Codable, Sendable {
    public var color: CaptureAnnotationColor = .red
    public var width: CGFloat = 4
    public var opacity: CGFloat = 1
    public var filled = false
    public var rounded = false
    public var dashed = false
    public var doubleArrow = false
    public var box = false
    /// A nil effect is an opaque cover, independent of the preview cache.
    public var effect: CaptureBlurMode? = .pixelate
    public var numberStyle: CaptureNumberStyle = .circle
    public var fontSize: CGFloat = 20
    public var bold = false
    public var italic = false
    public var underline = false

    public init(for tool: CaptureAnnotationTool) {
        switch tool {
        case .highlight:
            color = .yellow
            opacity = 0.4
            width = 24
        case .redact:
            color = .black
            width = 24
        case .number: width = 30
        default: break
        }
    }

    public static func widths(for tool: CaptureAnnotationTool) -> [CGFloat] {
        switch tool {
        case .number: [22, 30, 40]
        case .highlight, .redact: CaptureStrokeSize.allCases.map(\.redactBrushWidth)
        default: CaptureStrokeSize.allCases.map(\.strokeWidth)
        }
    }
}

/// Keep only tool defaults. No screenshot, annotation content or numbering is persisted.
@MainActor
struct CaptureStyleBook {
    private let defaults: UserDefaults?
    private var styles: [CaptureAnnotationTool: CaptureMarkupStyle] = [:]
    private static let key = "snapclip.annotationStyles"
    private(set) var recent: [CaptureAnnotationColor] = []

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        let decoder = JSONDecoder()
        if let data = defaults?.data(forKey: Self.key),
           let saved = try? decoder.decode([CaptureAnnotationTool: CaptureMarkupStyle].self, from: data) {
            styles = saved.filter { _, style in
                (1...100).contains(style.width) && (8...144).contains(style.fontSize) && (0.1...1).contains(style.opacity)
            }
        }
        if let data = defaults?.data(forKey: Self.key + ".colors"),
           let colors = try? decoder.decode([CaptureAnnotationColor].self, from: data) {
            recent = Array(colors.prefix(5))
        }
    }

    subscript(tool: CaptureAnnotationTool) -> CaptureMarkupStyle {
        get { styles[tool] ?? CaptureMarkupStyle(for: tool) }
        set {
            styles[tool] = newValue
            defaults?.set(try? JSONEncoder().encode(styles), forKey: Self.key)
            if case .custom = newValue.color {
                recent.removeAll { $0 == newValue.color }
                recent.insert(newValue.color, at: 0)
                recent = Array(recent.prefix(5))
                defaults?.set(try? JSONEncoder().encode(recent), forKey: Self.key + ".colors")
            }
        }
    }
}

/// Coordinates are in display-local points, with the origin at the top left.
public struct CaptureAnnotation: Identifiable, Equatable, Sendable {
    public enum Geometry: Equatable, Sendable {
        case rectangle(CGRect), ellipse(CGRect)
        case arrow(CGPoint, CGPoint), line(CGPoint, CGPoint)
        case freehand([CGPoint]), highlight([CGPoint]), redact([CGPoint])
        case highlightBox(CGRect), redactBox(CGRect)
        case text(CGRect, String)
        case number(center: CGPoint, value: Int, tip: CGPoint?)

        public var tool: CaptureAnnotationTool {
            switch self {
            case .rectangle: .rectangle
            case .ellipse: .ellipse
            case .arrow: .arrow
            case .line: .line
            case .freehand: .freehand
            case .highlight, .highlightBox: .highlight
            case .redact, .redactBox: .redact
            case .text: .text
            case .number: .number
            }
        }
    }

    public struct Kind: Equatable, Sendable {
        public var geometry: Geometry
        public var style: CaptureMarkupStyle

        public init(_ geometry: Geometry, style: CaptureMarkupStyle) {
            self.geometry = geometry
            self.style = style
        }

        private static func vector(_ geometry: Geometry, color: CaptureAnnotationColor, width: CGFloat) -> Self {
            var style = CaptureMarkupStyle(for: geometry.tool)
            style.color = color
            style.width = width
            return Self(geometry, style: style)
        }

        public static func rectangle(rect: CGRect, color: CaptureAnnotationColor, lineWidth: CGFloat) -> Self {
            vector(.rectangle(rect), color: color, width: lineWidth)
        }

        public static func arrow(start: CGPoint, end: CGPoint, color: CaptureAnnotationColor, lineWidth: CGFloat) -> Self {
            vector(.arrow(start, end), color: color, width: lineWidth)
        }

        public static func freehand(points: [CGPoint], color: CaptureAnnotationColor, lineWidth: CGFloat) -> Self {
            vector(.freehand(points), color: color, width: lineWidth)
        }

        public static func redact(points: [CGPoint], mode: CaptureBlurMode, brushWidth: CGFloat) -> Self {
            var style = CaptureMarkupStyle(for: .redact)
            style.effect = mode
            style.width = brushWidth
            return Self(.redact(points), style: style)
        }
    }

    public let id: UUID
    /// One pointer gesture can span several disconnected paths at the crop boundary.
    public let groupID: UUID
    public var kind: Kind
    public var geometry: Geometry {
        get { kind.geometry }
        set { kind.geometry = newValue }
    }
    public var style: CaptureMarkupStyle {
        get { kind.style }
        set { kind.style = newValue }
    }

    public init(id: UUID = UUID(), groupID: UUID? = nil, kind: Kind) {
        self.id = id
        self.groupID = groupID ?? id
        self.kind = kind
    }

    public var tool: CaptureAnnotationTool { geometry.tool }
    public var redactMode: CaptureBlurMode? { tool == .redact ? style.effect : nil }
    public var isSolidCover: Bool { tool == .redact && style.effect == nil }

    public var strokePoints: [CGPoint]? {
        switch geometry {
        case .freehand(let p), .redact(let p), .highlight(let p): p
        default: nil
        }
    }

    func strokeKind(points: [CGPoint]) -> Kind {
        switch geometry {
        case .freehand: Kind(.freehand(points), style: style)
        case .redact: Kind(.redact(points), style: style)
        case .highlight: Kind(.highlight(points), style: style)
        default: kind
        }
    }

    func strokeGeometry() -> CaptureStrokeGeometry? {
        guard let points = strokePoints, let start = points.first else { return nil }
        let stroke = CaptureStrokeBuilder(start: start, width: style.width, isRedaction: tool == .redact)
        for point in points.dropFirst() { stroke.append(point) }
        return stroke.geometry.committed
    }

    public var hasVisibleGeometry: Bool {
        switch geometry {
        case .rectangle(let r), .ellipse(let r), .redactBox(let r), .highlightBox(let r):
            r.width >= 3 && r.height >= 3
        case .arrow(let a, let b), .line(let a, let b): hypot(b.x - a.x, b.y - a.y) >= 4
        case .freehand(let p), .redact(let p), .highlight(let p): !p.isEmpty
        case .text(_, let text): !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .number: true
        }
    }
}
