import AppKit
import Observation
import SnapClipCore
import SwiftUI

extension ClipboardRowSection {
    var title: String {
        switch self {
        case .pinned: return L10n.Clipboard.pinned
        case .today: return L10n.Clipboard.today
        case .yesterday: return L10n.Clipboard.yesterday
        case .earlier: return L10n.Clipboard.earlier
        }
    }
}

struct ClipboardRowModel: Identifiable, Equatable {
    let id: UUID
    let isPinned: Bool
    let kind: ClipboardContentKind
    let title: String
    let titleMatchRanges: [NSRange]
    let source: String
    let sourceMatchRanges: [NSRange]
    let time: String
    let inlineText: ClipboardInlineText?
    let requiredWidth: CGFloat

    let lookup: MatchLookup?

    struct MatchLookup: Equatable {
        let id: UUID
        let query: String
        let revision: Int
    }
    let hasOCRText: Bool
    let hasQRCodes: Bool
    let imageFileName: String?
    let imageURL: URL?
    let sourceAppBundleID: String?
    let trait: ClipboardTextTrait
    /// 1...9 when visible in the top nine slots, otherwise `nil`.
    let quickSlotIndex: Int?
    let accessibilitySummary: String

    func inlineText(in rowWidth: CGFloat) -> ClipboardInlineText? {
        rowWidth - ClipboardRowLayout.reserved >= requiredWidth ? inlineText : nil
    }
}

/// Text content is immutable for a given history ID. Only path existence needs
/// rechecking between presentations, and only rows that use it need updating.
@MainActor
@Observable
final class ClipboardRowTraits {
    private(set) var value: ClipboardTextTrait
    private let path: String?
    @ObservationIgnored private var lastVerification: Int?

    init(item: ClipboardItem) {
        guard item.kind == .text, let text = item.textContent else {
            value = .plain
            path = nil
            return
        }
        if item.isTextContentTruncated {
            // A prefix can look like an address, path or color without representing the whole entry.
            value = ClipboardTextInspector.looksLikeCode(text) ? .code : .plain
            path = nil
            return
        }
        let trait = ClipboardTextInspector.fastTrait(for: text)
        value = trait
        path = trait == .plain ? ClipboardTextInspector.candidateFilePath(for: text) : nil
    }

    func verifyPath(presentation: Int) async {
        guard let path, lastVerification != presentation, !Task.isCancelled else { return }
        lastVerification = presentation
        // The row and the active detail may share this check. A newer presentation wins.
        let exists = await Task.detached(priority: .utility) {
            FileManager.default.fileExists(atPath: path)
        }.value
        guard lastVerification == presentation else { return }
        let result: ClipboardTextTrait = exists ? .filePath(path) : .plain
        if value != result { value = result }
    }
}

@MainActor
final class ClipboardRowCache {
    private final class Entry {
        let item: ClipboardItem
        let query: String
        let relativeTime: String
        let row: ClipboardRowModel

        init(item: ClipboardItem, query: String, relativeTime: String, row: ClipboardRowModel) {
            self.item = item
            self.query = query
            self.relativeTime = relativeTime
            self.row = row
        }
    }

    private let textTraits = NSCache<NSString, ClipboardRowTraits>()
    private let models = NSCache<NSUUID, Entry>()

    init() {
        textTraits.countLimit = 256
        models.countLimit = 96
    }

    func traits(for item: ClipboardItem) -> ClipboardRowTraits {
        // The row and detail may request different prefixes of the same immutable text.
        let length = item.textContent?.utf8.count ?? 0
        let key = "\(item.id.uuidString):\(length):\(item.isTextContentTruncated)" as NSString
        if let cached = textTraits.object(forKey: key) { return cached }
        let traits = ClipboardRowTraits(item: item)
        textTraits.setObject(traits, forKey: key)
        return traits
    }

    func model(
        for item: ClipboardItem,
        query: String,
        revision: Int,
        trait: ClipboardTextTrait,
        slot: Int?,
        relativeTime: String,
        build: () -> ClipboardRowModel
    ) -> ClipboardRowModel {
        let key = item.id as NSUUID
        if let cached = models.object(forKey: key),
           cached.query == query, cached.relativeTime == relativeTime, cached.item == item,
           cached.row.lookup == nil || cached.row.lookup?.revision == revision,
           cached.row.trait == trait, cached.row.quickSlotIndex == slot {
            return cached.row
        }
        let row = build()
        models.setObject(Entry(item: item, query: query, relativeTime: relativeTime, row: row), forKey: key)
        return row
    }

    func removeModels() {
        models.removeAllObjects()
    }
}

struct ClipboardRowView: View, Equatable {
    let row: ClipboardRowModel
    let isSelected: Bool
    let isExpanded: Bool
    let inlineText: ClipboardInlineText?
    let selectedRange: NSRange?
    let doubleClickSubmits: Bool
    let theme: ClipboardGlassTheme
    let loadMatch: (String) async -> ClipboardSearchSnippet?
    let onSelect: () -> Void
    let onSelection: (NSRange) -> Void
    let onCopy: () -> Void
    let onSubmit: () -> Void
    let onPin: () -> Void
    let onDelete: () -> Void
    let onOpen: () -> Void

    @Environment(ClipboardPanelState.self) private var panelState
    @State private var isHovered = false
    @State private var loaded: (key: ClipboardRowModel.MatchLookup, snippet: ClipboardSearchSnippet)?

    nonisolated static func == (lhs: ClipboardRowView, rhs: ClipboardRowView) -> Bool {
        lhs.row == rhs.row && lhs.isSelected == rhs.isSelected && lhs.isExpanded == rhs.isExpanded &&
        lhs.inlineText == rhs.inlineText && lhs.selectedRange == rhs.selectedRange &&
        lhs.doubleClickSubmits == rhs.doubleClickSubmits && lhs.theme == rhs.theme
    }

    var body: some View {
        let lookup = panelState.isPresented && panelState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == row.lookup?.query
            ? row.lookup : nil
        let match = loaded?.key == lookup ? loaded?.snippet : nil
        HStack(spacing: ClipboardRowLayout.gap) {
            HStack(spacing: ClipboardRowLayout.gap) {
                leadingVisual
                    .frame(width: ClipboardRowLayout.icon)
                rowTitle(match: match)
                    .frame(maxWidth: .infinity, alignment: .leading)
                highlightedText(
                    row.source, ranges: row.sourceMatchRanges, font: ClipboardType.caption(), baseColor: theme.secondaryText
                )
                .lineLimit(1)
                .frame(width: ClipboardRowLayout.source, alignment: .trailing)
            }
            .frame(height: 36)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture(count: 1).onEnded(onSelect))
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                if doubleClickSubmits { onSubmit() }
            }, including: doubleClickSubmits ? .all : .subviews)

            trailingAccessory
                .frame(width: ClipboardRowLayout.actions, alignment: .trailing)
        }
        .padding(.horizontal, ClipboardRowLayout.inset)
        .background(rowBackground)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
            if hovering { panelState.hoveredRowID = row.id }
            else if panelState.hoveredRowID == row.id { panelState.hoveredRowID = nil }
        }
        .onDisappear {
            if panelState.hoveredRowID == row.id { panelState.hoveredRowID = nil }
            isHovered = false
        }
        .task(id: lookup) {
            loaded = nil
            guard let lookup, !Task.isCancelled,
                  let snippet = await loadMatch(lookup.query), !Task.isCancelled else { return }
            loaded = (lookup, snippet)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilitySummary)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { onSelect() }
        .accessibilityAction(named: Text(copyTitle)) { onCopy() }
        .accessibilityAction(named: Text(row.isPinned ? L10n.Clipboard.unpin : L10n.Clipboard.pin)) { onPin() }
        .accessibilityAction(named: Text(L10n.Clipboard.deleteItem)) { onDelete() }
    }

    @ViewBuilder
    private func rowTitle(match: ClipboardSearchSnippet?) -> some View {
        if isSelected, let inlineText {
            ClipboardInlineTitle(
                source: inlineText, trait: row.trait, highlights: row.titleMatchRanges,
                selection: selectedRange, onSelection: onSelection
            )
        } else {
            highlightedText(
                match?.text ?? row.title, ranges: match?.matchRanges ?? row.titleMatchRanges,
                font: Font(ClipboardRowLayout.font(for: row.trait)), baseColor: .primary
            )
            .lineLimit(1)
            .truncationMode(.tail)
        }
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
            .overlay(alignment: .bottomTrailing) {
                if row.hasOCRText || row.hasQRCodes {
                    Image(systemName: row.hasQRCodes ? "qrcode" : "text.viewfinder")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 13, height: 13)
                        .background(Color(nsColor: .controlBackgroundColor), in: Circle())
                        .offset(x: 3, y: 2)
                }
            }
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
                .frame(width: 23, height: 23)
                .background(
                    isSelected ? theme.iconTileSelectedFill : theme.iconTileFill,
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
        }
    }

    private func colorSwatchTile(_ colorValue: ClipboardColorValue) -> some View {
        ZStack {
            CheckerboardTile()
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(colorValue.swiftUIColor)
        }
        .frame(width: 23, height: 23)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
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

    private var copyTitle: String {
        selectedRange == nil ? L10n.Common.copy : L10n.Clipboard.copySelection
    }

    @ViewBuilder
    private var trailingAccessory: some View {
        if isHovered || selectedRange != nil || (isSelected && inlineText != nil && panelState.hoveredRowID == nil) {
            HStack(spacing: 1) {
                Button(action: onCopy) {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc")
                        Text(copyTitle)
                    }
                    .font(ClipboardType.caption(.medium))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 5)
                    .frame(height: 26)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(copyTitle)
                if selectedRange != nil {
                    accessory("xmark", L10n.Clipboard.cancelSelection) {
                        onSelection(NSRange(location: 0, length: 0))
                    }
                } else {
                    if inlineText != nil {
                        switch row.trait {
                        case .email: accessory("envelope", L10n.Clipboard.sendEmail, action: onOpen)
                        case .phone: accessory("phone", L10n.Clipboard.makeCall, action: onOpen)
                        case .filePath: accessory("folder", L10n.Common.showInFinder, action: onOpen)
                        default: EmptyView()
                        }
                    } else {
                        accessory(isExpanded ? "chevron.up" : "chevron.down",
                                  isExpanded ? L10n.Clipboard.collapse : L10n.Clipboard.expand, action: onSelect)
                    }
                    MinimalIconButton(
                        systemImage: row.isPinned ? ClipboardGlyph.pinToTopActive : ClipboardGlyph.pinToTop,
                        accessibilityTitle: row.isPinned ? L10n.Clipboard.unpin : L10n.Clipboard.pin,
                        activeColor: row.isPinned ? theme.pinTint : nil, size: 25, iconSize: 11, theme: theme, action: onPin
                    )
                    MinimalIconButton(
                        systemImage: "trash", accessibilityTitle: L10n.Clipboard.deleteItem,
                        destructiveOnHover: true, size: 25, iconSize: 11, theme: theme, action: onDelete
                    )
                }
            }
            .fixedSize()
        } else {
            HStack(spacing: 10) {
                Text(verbatim: row.time)
                    .foregroundStyle(theme.secondaryText)
                Text(verbatim: row.quickSlotIndex.map { "⌘\($0)" } ?? "")
                    .foregroundStyle(theme.tertiaryText)
                    .frame(width: 30, alignment: .trailing)
            }
            .font(ClipboardType.caption())
            .monospacedDigit()
            .lineLimit(1)
        }
    }

    private func accessory(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        MinimalIconButton(systemImage: symbol, accessibilityTitle: title, size: 25, theme: theme, action: action)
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
            attributed[attrRange].backgroundColor = Color.yellow.opacity(theme.isDark ? 0.34 : 0.52)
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
                        .frame(width: 25, height: 25)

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
                .frame(width: 23, height: 23)
            } else {
                Image(systemName: fallbackSymbolName)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(isSelected ? .primary : theme.secondaryText)
                    .frame(width: 23, height: 23)
                    .background(
                        isSelected ? theme.iconTileSelectedFill : theme.iconTileFill,
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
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

    var body: some View {
        ClipboardImageView(fileName: fileName, url: imageURL, size: .thumbnail) { displayImage in
            if let displayImage {
                Image(nsImage: displayImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 23, height: 23)
                    .background(theme.imageBackdropFill)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(theme.imageFrameBorder, lineWidth: 0.5)
                    )
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(isSelected ? .primary : theme.secondaryText)
                    .frame(width: 23, height: 23)
                    .background(
                        isSelected ? theme.iconTileSelectedFill : theme.iconTileFill,
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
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
