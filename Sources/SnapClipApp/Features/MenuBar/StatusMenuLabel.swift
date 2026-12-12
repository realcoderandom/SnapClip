import AppKit
import SnapClipCore

/// Leave selection, Return, type-to-select and dismissal to native NSMenuItems.
@MainActor
struct StatusMenuLabel {
    let itemID: UUID?
    let normal: NSAttributedString
    let highlighted: NSAttributedString

    init(title: String, detail: String, itemID: UUID? = nil, compact: Bool = false) {
        self.itemID = itemID
        let font = NSFont.menuFont(ofSize: 0)
        let detailFont = itemID == nil ? font : NSFont.systemFont(ofSize: 12)
        let width: CGFloat = compact ? 176 : 276
        let action = itemID == nil ? detail : "复制 ↵"
        let reserve = max(Self.width(of: detail, font: detailFont), Self.width(of: action, font: detailFont))
        let text = itemID == nil ? title : Self.fit(title, font: font, width: width - reserve - 14)
        let paragraph = NSMutableParagraphStyle()
        paragraph.baseWritingDirection = .leftToRight
        let tab = max(width, ceil(Self.width(of: text, font: font) + reserve + 14))
        paragraph.tabStops = [NSTextTab(textAlignment: .right, location: tab)]

        func label(_ suffix: String, selected: Bool) -> NSAttributedString {
            let result = NSMutableAttributedString(string: text + "\t", attributes: [
                .font: font, .paragraphStyle: paragraph
            ])
            var attributes: [NSAttributedString.Key: Any] = [.font: detailFont, .paragraphStyle: paragraph]
            if !selected { attributes[.foregroundColor] = NSColor.secondaryLabelColor }
            result.append(NSAttributedString(string: suffix, attributes: attributes))
            return result
        }
        normal = label(detail, selected: false)
        highlighted = label(action, selected: true)
    }

    func apply(to row: NSMenuItem) {
        row.representedObject = self
        row.attributedTitle = normal
    }

    private static func width(of text: String, font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    /// Truncate by rendered width, preserving composed characters and the trailing hint.
    private static func fit(_ title: String, font: NSFont, width: CGFloat) -> String {
        guard Self.width(of: title, font: font) > width else { return title }
        var low = 0
        var high = title.count
        while low < high {
            let mid = (low + high + 1) / 2
            if Self.width(of: String(title.prefix(mid)) + "…", font: font) <= width {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return String(title.prefix(low)) + "…"
    }

    private static let ageFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_Hans")
        return formatter
    }()

    static func age(of date: Date, relativeTo now: Date) -> String {
        now.timeIntervalSince(date) < 60 ? "刚刚" : ageFormatter.localizedString(for: date, relativeTo: now)
    }

    static func swatch(_ value: ClipboardColorValue) -> NSImage {
        tile { rect in
            NSColor(srgbRed: value.red, green: value.green, blue: value.blue, alpha: value.alpha).setFill()
            rect.fill()
        }
    }

    static func thumbnail(_ image: NSImage) -> NSImage {
        // Older SDKs don't allow capturing NSImage in the sendable drawing handler.
        guard let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return image }
        let side = min(pixels.width, pixels.height)
        let crop = CGRect(x: (pixels.width - side) / 2, y: (pixels.height - side) / 2, width: side, height: side)
        let square = pixels.cropping(to: crop) ?? pixels
        return tile { rect in
            NSGraphicsContext.current?.cgContext.draw(square, in: rect)
        }
    }

    private static func tile(_ draw: @escaping @Sendable (NSRect) -> Void) -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
            path.addClip()
            draw(rect)
            NSColor.separatorColor.setStroke()
            path.stroke()
            return true
        }
    }
}
