import AppKit
import SnapClipCore
import SwiftUI

enum ClipboardRowSection: String, CaseIterable, Identifiable, Hashable {
    case pinned
    case today
    case yesterday
    case earlier

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pinned: return "已置顶"
        case .today: return "今天"
        case .yesterday: return "昨天"
        case .earlier: return "更早"
        }
    }

    static func classify(item: ClipboardItem, relativeTo now: Date) -> ClipboardRowSection {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday)
            ?? startOfToday.addingTimeInterval(-86_400)
        return classify(item: item, startOfToday: startOfToday, startOfYesterday: startOfYesterday)
    }

    static func classify(
        item: ClipboardItem,
        startOfToday: Date,
        startOfYesterday: Date
    ) -> ClipboardRowSection {
        if item.isPinned { return .pinned }
        if item.updatedAt >= startOfToday { return .today }
        if item.updatedAt >= startOfYesterday { return .yesterday }
        return .earlier
    }
}

struct ClipboardRowModel: Identifiable, Equatable {
    let id: UUID
    let section: ClipboardRowSection
    let kind: ClipboardContentKind
    let title: String
    let titleMatchRanges: [NSRange]
    let subtitle: String
    let searchMatchSnippet: ClipboardSearchSnippet?
    let isPinned: Bool
    let hasOCRText: Bool
    let hasQRCodes: Bool
    let imageFileName: String?
    let imageURL: URL?
    let sourceAppName: String?
    let sourceAppBundleID: String?
    let trait: ClipboardTextTrait
    /// 1...9 when visible in the top nine slots, otherwise `nil`.
    let quickSlotIndex: Int?
    let accessibilitySummary: String
}

struct ClipboardRowView: View, Equatable {
    let row: ClipboardRowModel
    let isSelected: Bool
    let theme: ClipboardGlassTheme
    let onTogglePin: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    nonisolated static func == (lhs: ClipboardRowView, rhs: ClipboardRowView) -> Bool {
        lhs.row == rhs.row && lhs.isSelected == rhs.isSelected && lhs.theme == rhs.theme
    }

    var body: some View {
        HStack(spacing: 10) {
            leadingVisual

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 5) {
                    if row.isPinned {
                        Image(systemName: ClipboardGlyph.pinToTopActive)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(theme.pinTint)
                    }
                    highlightedText(
                        row.title,
                        ranges: row.titleMatchRanges,
                        font: ClipboardType.body(isSelected ? .medium : .regular),
                        baseColor: Color.primary.opacity(isSelected ? 1 : 0.90)
                    )
                    .lineLimit(1)
                    .truncationMode(.tail)
                }

                if let snippet = row.searchMatchSnippet {
                    HStack(spacing: 3) {
                        Text("匹配")
                            .font(ClipboardType.micro(.medium))
                            .foregroundStyle(Color.accentColor)
                        highlightedText(
                            snippet.text,
                            ranges: snippet.matchRanges,
                            font: ClipboardType.caption(),
                            baseColor: theme.secondaryText
                        )
                        .lineLimit(1)
                        .truncationMode(.tail)
                    }
                } else {
                    Text(row.subtitle)
                        .font(ClipboardType.caption())
                        .foregroundStyle(isSelected ? theme.secondaryText : theme.tertiaryText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            trailingAccessory
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7.5)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isSelected ? theme.selectedRowBorder : .clear, lineWidth: 0.75)
        )
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.accessibilitySummary)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: - Leading Visual

    @ViewBuilder
    private var leadingVisual: some View {
        if row.kind == .image, let fileName = row.imageFileName, let imageURL = row.imageURL {
            ClipboardRowThumbnail(
                fileName: fileName,
                imageURL: imageURL,
                isSelected: isSelected,
                theme: theme
            )
        } else if case .color(let colorValue) = row.trait {
            colorSwatchTile(colorValue)
        } else if let bundleID = row.sourceAppBundleID, !bundleID.isEmpty {
            ClipboardRowAppIcon(
                bundleID: bundleID,
                contentBadgeSymbol: contentBadgeSymbol,
                fallbackSymbolName: fallbackSymbolName,
                isSelected: isSelected,
                theme: theme
            )
        } else {
            Image(systemName: fallbackSymbolName)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(isSelected ? .primary : theme.secondaryText)
                .frame(width: 30, height: 30)
                .background(
                    isSelected ? theme.iconTileSelectedFill : theme.iconTileFill,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
        }
    }

    private func colorSwatchTile(_ colorValue: ClipboardColorValue) -> some View {
        ZStack {
            CheckerboardTile()
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(colorValue.swiftUIColor)
        }
        .frame(width: 30, height: 30)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(theme.imageFrameBorder, lineWidth: 0.75)
        )
    }

    private var contentBadgeSymbol: String? {
        if row.kind == .link { return "link" }
        switch row.trait {
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .email: return "envelope.fill"
        case .phone: return "phone.fill"
        case .filePath: return "folder.fill"
        case .color, .plain: return nil
        }
    }

    private var fallbackSymbolName: String {
        switch row.trait {
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .email: return "envelope"
        case .phone: return "phone"
        case .filePath: return "folder"
        case .color: return "paintpalette"
        case .plain: return row.kind.systemImage
        }
    }

    // MARK: - Trailing Accessory

    @ViewBuilder
    private var trailingAccessory: some View {
        if isHovered {
            HStack(spacing: 2) {
                MinimalIconButton(
                    systemImage: row.isPinned ? ClipboardGlyph.pinToTopActive : ClipboardGlyph.pinToTop,
                    accessibilityTitle: row.isPinned ? "取消置顶" : "置顶",
                    activeColor: row.isPinned ? theme.pinTint : nil,
                    size: 22,
                    iconSize: 10.5,
                    theme: theme,
                    action: onTogglePin
                )
                MinimalIconButton(
                    systemImage: "trash",
                    accessibilityTitle: "删除",
                    destructiveOnHover: true,
                    size: 22,
                    iconSize: 10.5,
                    theme: theme,
                    action: onDelete
                )
            }
        } else {
            HStack(spacing: 4) {
                if row.kind == .image && (row.hasOCRText || row.hasQRCodes) {
                    if row.hasOCRText {
                        Text("OCR")
                            .font(.system(size: ClipboardType.microSize, weight: .medium, design: .rounded))
                            .foregroundStyle(theme.secondaryText)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1.5)
                            .background(theme.microBadgeFill, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    if row.hasQRCodes {
                        Image(systemName: "qrcode")
                            .font(.system(size: ClipboardType.microSize, weight: .regular))
                            .foregroundStyle(theme.secondaryText)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1.5)
                            .background(theme.microBadgeFill, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }
                if let slot = row.quickSlotIndex {
                    Text("⌘\(slot)")
                        .font(.system(size: ClipboardType.microSize, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? theme.secondaryText : theme.tertiaryText)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                }
            }
        }
    }

    private var rowBackground: Color {
        if isSelected { return theme.selectedRowFill }
        if isHovered { return theme.hoveredRowFill }
        return .clear
    }

    private func highlightedText(
        _ string: String,
        ranges: [NSRange],
        font: Font,
        baseColor: Color
    ) -> Text {
        guard !ranges.isEmpty else {
            return Text(string).font(font).foregroundStyle(baseColor)
        }
        var attributed = AttributedString(string)
        attributed.font = font
        attributed.foregroundColor = baseColor
        let nsString = string as NSString
        for nsRange in ranges {
            guard nsRange.location >= 0, nsRange.location + nsRange.length <= nsString.length,
                  let swiftRange = Range(nsRange, in: string),
                  let attrRange = Range(swiftRange, in: attributed) else {
                continue
            }
            attributed[attrRange].backgroundColor = Color.accentColor.opacity(theme.isDark ? 0.38 : 0.24)
            attributed[attrRange].foregroundColor = .primary
        }
        return Text(attributed)
    }
}

struct ClipboardRowAppIcon: View {
    let bundleID: String
    let contentBadgeSymbol: String?
    let fallbackSymbolName: String
    let isSelected: Bool
    let theme: ClipboardGlassTheme

    @State private var loadedIcon: NSImage?
    @State private var loadedBundleID: String?

    var body: some View {
        let displayIcon: NSImage? = {
            if loadedBundleID == bundleID, let loadedIcon {
                return loadedIcon
            }
            return AppIconProvider.shared.cachedIcon(forBundleID: bundleID)
        }()

        Group {
            if let displayIcon {
                ZStack(alignment: .bottomTrailing) {
                    Image(nsImage: displayIcon)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 28, height: 28)

                    if let badge = contentBadgeSymbol {
                        Image(systemName: badge)
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(theme.isDark ? Color.white : Color.primary)
                            .frame(width: 13, height: 13)
                            .background(
                                (theme.isDark ? Color(white: 0.18) : Color.white).opacity(0.95),
                                in: Circle()
                            )
                            .overlay(Circle().strokeBorder(theme.hairline, lineWidth: 0.5))
                            .offset(x: 2, y: 2)
                    }
                }
                .frame(width: 30, height: 30)
            } else {
                Image(systemName: fallbackSymbolName)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(isSelected ? .primary : theme.secondaryText)
                    .frame(width: 30, height: 30)
                    .background(
                        isSelected ? theme.iconTileSelectedFill : theme.iconTileFill,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
            }
        }
        .task(id: bundleID) {
            if let cached = AppIconProvider.shared.cachedIcon(forBundleID: bundleID) {
                loadedBundleID = bundleID
                loadedIcon = cached
                return
            }
            let icon = await AppIconProvider.shared.loadIcon(forBundleID: bundleID)
            if !Task.isCancelled {
                loadedBundleID = bundleID
                loadedIcon = icon
            }
        }
    }
}

struct ClipboardRowThumbnail: View {
    let fileName: String
    let imageURL: URL
    let isSelected: Bool
    let theme: ClipboardGlassTheme

    @State private var loadedImage: NSImage?
    @State private var loadedFileName: String?

    var body: some View {
        let displayImage: NSImage? = {
            if loadedFileName == fileName, let loadedImage {
                return loadedImage
            }
            return ClipboardImageCache.shared.cachedThumbnail(for: fileName)
        }()

        Group {
            if let displayImage {
                Image(nsImage: displayImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 30, height: 30)
                    .background(theme.imageBackdropFill)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(theme.imageFrameBorder, lineWidth: 0.5)
                    )
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(isSelected ? .primary : theme.secondaryText)
                    .frame(width: 30, height: 30)
                    .background(
                        isSelected ? theme.iconTileSelectedFill : theme.iconTileFill,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
            }
        }
        .task(id: fileName) {
            if let cached = ClipboardImageCache.shared.cachedThumbnail(for: fileName) {
                loadedFileName = fileName
                loadedImage = cached
                return
            }
            let decoded = await ClipboardImageCache.shared.thumbnail(for: fileName, url: imageURL)
            if !Task.isCancelled {
                loadedFileName = fileName
                loadedImage = decoded
            }
        }
    }
}

/// Subtle checkerboard for showing transparency on colour swatches.
struct CheckerboardTile: View {
    var squareSize: CGFloat = 6

    var body: some View {
        Canvas { context, size in
            let cols = Int(ceil(size.width / squareSize))
            let rows = Int(ceil(size.height / squareSize))
            for r in 0..<rows {
                for c in 0..<cols where (r + c).isMultiple(of: 2) {
                    let rect = CGRect(
                        x: CGFloat(c) * squareSize,
                        y: CGFloat(r) * squareSize,
                        width: squareSize,
                        height: squareSize
                    )
                    context.fill(Path(rect), with: .color(.gray.opacity(0.24)))
                }
            }
        }
        .background(Color.white.opacity(0.6))
    }
}
