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

struct ClipboardRowImage: Equatable {
    static let previewHeight: CGFloat = 110
    let url: URL
    let width: Int?
    let height: Int?

    var fileName: String { url.lastPathComponent }

    /// The store names captured images with UUIDs. Keep those out of the title.
    var displayName: String? {
        UUID(uuidString: url.deletingPathExtension().lastPathComponent) == nil ? fileName : nil
    }

    var dimensions: String? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return "\(width) × \(height)"
    }

    /// Use the original aspect ratio even while a low-resolution thumbnail is on screen.
    func previewSize(fallback: CGSize?) -> CGSize {
        let original: CGSize
        if let width, let height, width > 0, height > 0 {
            original = CGSize(width: width, height: height)
        } else if let fallback, fallback.width > 0, fallback.height > 0 {
            original = fallback
        } else {
            original = CGSize(width: 1, height: 1)
        }
        let scale = min(432 / original.width, Self.previewHeight / original.height)
        return CGSize(width: max(1, original.width * scale), height: max(1, original.height * scale))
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
    let timeWidth: CGFloat
    let inlineText: ClipboardInlineText?
    let requiredWidth: CGFloat
    let summary: ClipboardTextSummary?

    let lookup: MatchLookup?

    struct MatchLookup: Equatable {
        let id: UUID
        let query: String
        let revision: Int
    }
    let image: ClipboardRowImage?
    let sourceAppBundleID: String?
    let trait: ClipboardTextTrait
    /// 1...9 when visible in the top nine slots, otherwise `nil`.
    let quickSlotIndex: Int?
    let accessibilitySummary: String

    func inlineText(in rowWidth: CGFloat) -> ClipboardInlineText? {
        let reserved = ClipboardRowLayout.reserved(timeWidth: timeWidth, matchingSource: !sourceMatchRanges.isEmpty)
        return rowWidth - reserved >= requiredWidth ? inlineText : nil
    }

    @MainActor
    func needsReader(in rowWidth: CGFloat) -> Bool {
        guard let summary else { return false }
        // Compare to the original detail column, before reserving space for the new action.
        let width = rowWidth - ClipboardRowLayout.reserved(timeWidth: timeWidth, matchingSource: false)
        guard requiredWidth > width else { return false }
        return summary.overflows(width: width)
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

struct ClipboardRowView<MenuContent: View>: View, Equatable {
    let row: ClipboardRowModel
    let isSelected: Bool
    let returnAction: ClipboardReturnAction
    let detail: ClipboardDetailPane?
    let inlineText: ClipboardInlineText?
    let selectedRange: NSRange?
    let needsReader: Bool
    let theme: ClipboardGlassTheme
    let loadMatch: (String) async -> ClipboardSearchSnippet?
    let onSelect: () -> Void
    let onSelection: (NSRange) -> Void
    let onCopy: () -> Void
    let onSubmit: () -> Void
    let onQuickSubmit: () -> Void
    let onPin: () -> Void
    let onDelete: () -> Void
    let onOpenQuickLook: () -> Void
    @ViewBuilder let menuContent: () -> MenuContent

    @Environment(ClipboardPanelState.self) private var panelState
    @State private var isHovered = false
    @State private var isSlotHovered = false
    @State private var loaded: (key: ClipboardRowModel.MatchLookup, snippet: ClipboardSearchSnippet)?

    nonisolated static func == (lhs: ClipboardRowView, rhs: ClipboardRowView) -> Bool {
        lhs.row == rhs.row && lhs.returnAction == rhs.returnAction &&
        lhs.detail?.item == rhs.detail?.item && lhs.detail?.query == rhs.detail?.query &&
        lhs.inlineText == rhs.inlineText && lhs.selectedRange == rhs.selectedRange &&
        lhs.needsReader == rhs.needsReader && lhs.isSelected == rhs.isSelected && lhs.theme == rhs.theme
    }

    var body: some View {
        let lookup = panelState.isPresented && panelState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == row.lookup?.query
            ? row.lookup : nil
        let match = loaded?.key == lookup ? loaded?.snippet : nil
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let headerHeight = detail == nil ? ClipboardRowLayout.height : ClipboardRowLayout.icon
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: ClipboardRowLayout.gap) {
                leadingVisual
                    .frame(width: ClipboardRowLayout.icon, height: headerHeight)
                    .contentShape(Rectangle())
                    .help(row.source.isEmpty ? row.kind.displayName : row.source)
                    .onTapGesture(perform: onSelect)

                VStack(alignment: .leading, spacing: 0) {
                    if needsReader, detail != nil {
                        summaryHeader.frame(height: headerHeight)
                    } else if let detail, row.kind != .image {
                        expandedText(detail, match: match)
                    } else {
                        title(match: match, height: headerHeight)
                        if let detail {
                            imageDetail(detail, match: match)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                trailingAccessory
                    .frame(height: headerHeight)
            }
            if needsReader, let detail {
                detail.textSummary(match: match)
                    .padding(.leading, ClipboardRowLayout.icon + ClipboardRowLayout.gap)
            }
        }
        .padding(.vertical, detail == nil ? 0 : 10)
        .padding(.horizontal, ClipboardRowLayout.inset)
        .background {
            // Only blank areas reach this handler. Native text selection, the
            // thumbnail and the action buttons continue to own their gestures.
            shape.fill(rowBackground)
                .contentShape(Rectangle())
                .onTapGesture(perform: onSelect)
        }
        .overlay(alignment: .topLeading) {
            if isSelected {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 2.5, height: 21)
                    .padding(.leading, 1)
                    .padding(.top, 9)
                    .allowsHitTesting(false)
                if theme.increasedContrast {
                    shape.strokeBorder(Color.accentColor, lineWidth: 1).allowsHitTesting(false)
                }
            }
        }
        .contentShape(Rectangle())
        .contextMenu { menuContent() }
        .onHover { isHovered = $0 }
        .onDisappear {
            isHovered = false
            isSlotHovered = false
        }
        .task(id: lookup) {
            loaded = nil
            guard let lookup, !Task.isCancelled,
                  let snippet = await loadMatch(lookup.query), !Task.isCancelled else { return }
            loaded = (lookup, snippet)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.accessibilitySummary)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { onSelect() }
        .accessibilityAction(named: Text(submitTitle)) { onSubmit() }
        .accessibilityAction(named: Text(L10n.Clipboard.copyAndKeepOpen)) { onCopy() }
        .accessibilityAction(named: Text(row.isPinned ? L10n.Clipboard.unpin : L10n.Clipboard.pin)) { onPin() }
        .accessibilityAction(named: Text(L10n.Clipboard.deleteItem)) { onDelete() }
    }

    private func title(match: ClipboardSearchSnippet?, height: CGFloat) -> some View {
        HStack(spacing: ClipboardRowLayout.gap) {
            if detail == nil, let image = row.image {
                ClipboardRowThumbnail(image: image, theme: theme)
            }
            rowTitle(match: match)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !row.sourceMatchRanges.isEmpty, detail == nil || row.kind == .image {
                sourceLabel.frame(width: ClipboardRowLayout.sourceMatch, alignment: .trailing)
            }
            if isSelected, needsReader { summaryCount }
        }
        .frame(height: height)
        .contentShape(Rectangle())
        // NSTextView tracks clicks and drags itself. Keep the rest of the title
        // area interactive, including the space above and below one-line text.
        .simultaneousGesture(TapGesture().onEnded(onSelect))
    }

    private var sourceLabel: some View {
        highlightedText(
            row.source, ranges: row.sourceMatchRanges, font: .system(size: 11.5), baseColor: theme.secondaryText
        )
        .lineLimit(1)
        .help(row.source)
    }

    private var summaryHeader: some View {
        HStack(spacing: 12) {
            if row.source.isEmpty {
                Text(row.kind.displayName)
                    .font(ClipboardType.callout())
                    .foregroundStyle(theme.secondaryText)
            } else {
                sourceLabel
            }
            summaryCount
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }

    @ViewBuilder
    private var summaryCount: some View {
        if let count = row.summary?.characterCount {
            Text(L10n.Clipboard.characterCount(count))
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(theme.secondaryText)
                .fixedSize()
        }
    }

    @ViewBuilder
    private func expandedText(_ detail: ClipboardDetailPane, match: ClipboardSearchSnippet?) -> some View {
        if inlineText != nil {
            // Preserve AppKit selection and partial transfers even when the entire
            // entry fits on one line. Do not mount a second copy of the text.
            title(match: match, height: ClipboardRowLayout.icon)
        } else {
            detail
        }
        HStack(spacing: 13) {
            if !row.source.isEmpty { sourceLabel }
            if let count = detail.item.fullTextCharacterCount ??
                (detail.item.isTextContentTruncated ? nil : detail.item.textContent?.count) {
                Text(L10n.Clipboard.characterCount(count))
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.secondaryText)
            }
            Spacer(minLength: 0)
            if inlineText != nil { detail.contextSpecificAction }
        }
        .padding(.top, 6)
        .lineLimit(1)
    }

    @ViewBuilder
    private func imageDetail(_ detail: ClipboardDetailPane, match: ClipboardSearchSnippet?) -> some View {
        if match != nil || !row.titleMatchRanges.isEmpty {
            highlightedText(
                match?.text ?? row.title, ranges: match?.matchRanges ?? row.titleMatchRanges,
                font: ClipboardType.callout(), baseColor: .primary
            )
            .lineLimit(1)
            .padding(.top, 3)
        }
        if let image = row.image {
            ClipboardPreviewImageView(image: image, theme: theme, onTapExpand: onOpenQuickLook)
                .modifier(ClipboardImageMetadata(url: image.url))
                .padding(.top, 6)
        }
        detail.padding(.top, 5)
    }

    @ViewBuilder
    private func rowTitle(match: ClipboardSearchSnippet?) -> some View {
        // A search hit replaces the compact caption, never the thumbnail.
        if row.kind == .image, detail != nil || (row.titleMatchRanges.isEmpty && match == nil) {
            let dimensions = row.image?.dimensions
            let fallback = detail != nil || dimensions == nil ? row.kind.displayName : nil
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                if let name = row.image?.displayName ?? fallback {
                    Text(verbatim: name)
                        .font(.system(size: 13.5, weight: detail == nil ? .regular : .medium))
                        .truncationMode(.middle)
                }
                if let dimensions {
                    Text(verbatim: dimensions)
                        .font(ClipboardType.callout())
                        .monospacedDigit()
                        .foregroundStyle(theme.secondaryText)
                        .fixedSize()
                }
            }
            .lineLimit(1)
        } else if isSelected, let inlineText {
            ClipboardRowText(
                text: inlineText.text, trait: row.trait, highlights: row.titleMatchRanges,
                selection: selectedRange, onSelection: onSelection, onClick: onSelect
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
        if case .color(let colorValue) = row.trait {
            colorSwatchTile(colorValue)
        } else if let bundleID = row.sourceAppBundleID, !bundleID.isEmpty {
            ClipboardRowAppIcon(bundleID: bundleID, fallbackSymbolName: fallbackSymbolName, theme: theme)
        } else {
            Image(systemName: fallbackSymbolName)
                .font(.system(size: 15))
                .foregroundStyle(theme.secondaryText)
        }
    }

    private func colorSwatchTile(_ colorValue: ClipboardColorValue) -> some View {
        ZStack {
            CheckerboardTile()
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(colorValue.swiftUIColor)
        }
        .frame(width: ClipboardRowLayout.icon, height: ClipboardRowLayout.icon)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(theme.imageFrameBorder, lineWidth: 0.75)
        )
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

    private var submitTitle: String {
        if selectedRange != nil {
            return returnAction == .paste ? L10n.Clipboard.pasteSelection : L10n.Clipboard.copySelection
        }
        return L10n.Clipboard.submit(returnAction, kind: row.kind)
    }

    private var trailingAccessory: some View {
        HStack(spacing: ClipboardRowLayout.slotGap) {
            if needsReader {
                let visible = isSelected || isHovered
                Button(action: onOpenQuickLook) {
                    HStack(spacing: 4) {
                        Image(systemName: "eye")
                        Text(L10n.Clipboard.previewFullText)
                    }
                    .foregroundStyle(theme.increasedContrast ? Color.primary : Color.accentColor)
                }
                .buttonStyle(ClipboardDetailButtonStyle(theme: theme))
                .help(L10n.Clipboard.previewFullText + "  ⌘Y")
                .opacity(visible ? 1 : 0)
                .allowsHitTesting(visible)
                .accessibilityHidden(!visible)
            }
            if selectedRange != nil {
                // The same space as the time label. Never resize an active text selection.
                HStack(spacing: 4) {
                    MinimalIconButton(
                        systemImage: "xmark", accessibilityTitle: L10n.Clipboard.cancelSelection,
                        size: 23, iconSize: 10, theme: theme
                    ) { onSelection(NSRange(location: 0, length: 0)) }
                    MinimalIconButton(
                        systemImage: returnAction == .paste ? "doc.on.clipboard" : ClipboardGlyph.copy,
                        accessibilityTitle: submitTitle, size: 23, theme: theme, action: onSubmit
                    )
                }
                .frame(width: row.timeWidth, alignment: .trailing)
            } else {
                Text(verbatim: row.time)
                    .font(Font(ClipboardRowLayout.timeFont))
                    .foregroundStyle(isSelected ? theme.secondaryText : theme.tertiaryText)
                    .frame(width: row.timeWidth, alignment: .trailing)
                    .lineLimit(1)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onSelect)
            }
            if let slot = row.quickSlotIndex {
                let highlighted = panelState.isCommandHeld || isSlotHovered
                Button(action: onQuickSubmit) {
                    Text(verbatim: "⌘\(slot)")
                        .font(ClipboardType.callout(.medium).monospacedDigit())
                        .foregroundStyle(highlighted ? Color.accentColor : isSelected ? theme.secondaryText : theme.tertiaryText)
                        .frame(width: ClipboardRowLayout.slotWidth, height: 22)
                        .background(highlighted ? theme.subtleSurfaceHover : .clear,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isSlotHovered = $0 }
                .help(L10n.Clipboard.submit(returnAction, kind: row.kind))
            } else {
                Color.clear.frame(width: ClipboardRowLayout.slotWidth, height: 22)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onSelect)
            }
        }
        .fixedSize()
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
    let fallbackSymbolName: String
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
                Image(nsImage: displayIcon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: ClipboardRowLayout.icon, height: ClipboardRowLayout.icon)
            } else {
                Image(systemName: fallbackSymbolName)
                    .font(.system(size: 15))
                    .foregroundStyle(theme.secondaryText)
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

private struct ClipboardRowThumbnail: View {
    let image: ClipboardRowImage
    let theme: ClipboardGlassTheme

    var body: some View {
        let size = ClipboardRowLayout.thumbnail
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        ClipboardImageView(fileName: image.fileName, url: image.url, size: .thumbnail) { displayImage in
            if let displayImage {
                Image(nsImage: displayImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 16))
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: size.width, height: size.height)
            }
        }
        .background(theme.imageBackdropFill)
        .clipShape(shape)
        .overlay(shape.strokeBorder(theme.imageFrameBorder, lineWidth: 0.5))
        // Keep the border on the image and the caption aligned, even while loading.
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }
}

/// Keep format and file size discoverable without changing the image title as metadata arrives.
private struct ClipboardImageMetadata: ViewModifier {
    let url: URL
    @State private var fileSize: Int64?

    func body(content: Content) -> some View {
        let size = fileSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        let label = [L10n.Clipboard.previewImage, url.pathExtension.uppercased(), size]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "　")
        content.help(label).accessibilityHint(label).task(id: url) {
            fileSize = nil
            // Only the expanded row needs a file stat. Never read the PNG into memory for this.
            let bytes = await Task.detached(priority: .utility) { [url] in
                try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            }.value
            guard !Task.isCancelled, let bytes else { return }
            fileSize = Int64(bytes)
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
