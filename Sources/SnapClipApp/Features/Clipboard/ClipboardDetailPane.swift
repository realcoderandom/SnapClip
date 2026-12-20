import AppKit
import SnapClipCore
import SwiftUI

/// Keep a truncated display string separate from the complete payload used for actions.
struct ClipboardTextPreview: Sendable {
    struct Key: Equatable, Sendable {
        let itemID: UUID
        var expanded = false
        var query = ""
    }

    let key: Key
    let fullText: String?
    let excerpt: String?
    let linkURL: URL?

    var visibleText: String? { excerpt ?? fullText }

    // SwiftUI lays out the entire selectable text, including off-screen lines.
    // Bound the initial layout for dense code even within the DB preview.
    nonisolated private static func displayPrefix(_ text: String) -> Substring {
        var lines = 1
        return text.prefix(4096).prefix { character in
            if character.isNewline { lines += 1 }
            return lines <= 128
        }
    }

    nonisolated static func load(_ item: ClipboardItem, key: Key, store: ClipboardStore) async -> Self? {
        guard !Task.isCancelled else { return nil }
        let text: String?
        if key.expanded {
            text = await store.loadText(for: item)
        } else {
            guard let preview = await store.loadPreview(for: item) else {
                guard !Task.isCancelled else { return nil }
                return Self(key: key, fullText: nil, excerpt: nil, linkURL: nil)
            }
            guard !Task.isCancelled else { return nil }
            let prefix = item.kind == .link ? preview.text[...] : displayPrefix(preview.text)
            if preview.truncated || prefix.endIndex < preview.text.endIndex {
                var excerpt = String(prefix)
                // Fetch only the matching context, preserving indentation and line breaks.
                if !key.query.isEmpty, ClipboardSearchHighlighter.matchRanges(of: key.query, in: excerpt).isEmpty,
                   let snippet = await store.loadMatchSnippet(
                       for: item, query: key.query, maxLength: 1000, leadingContext: 100, preserveFormatting: true
                   ) {
                    excerpt = snippet.text
                }
                return Self(key: key, fullText: nil, excerpt: excerpt, linkURL: nil)
            }
            text = preview.text
        }
        guard !Task.isCancelled else { return nil }
        var linkURL: URL?
        if let text, item.kind == .link {
            linkURL = ClipboardDetailPane.openableURL(from: text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return Self(key: key, fullText: text, excerpt: nil, linkURL: linkURL)
    }
}

struct ClipboardTextPreviewNotice: View {
    let preview: ClipboardTextPreview?
    let theme: ClipboardGlassTheme
    let onExpand: () -> Void

    var body: some View {
        if preview?.excerpt != nil {
            Button(L10n.Clipboard.expandText, action: onExpand)
                .buttonStyle(ClipboardDetailButtonStyle(theme: theme))
        } else if preview?.fullText == nil {
            Text(preview == nil ? L10n.Common.loading : L10n.Clipboard.textUnavailable)
                .font(ClipboardType.caption())
                .foregroundStyle(theme.secondaryText)
        }
    }
}

struct ClipboardDetailPane: View {
    let item: ClipboardItem
    let trait: ClipboardTextTrait
    let query: String
    let coordinator: AppCoordinator
    let theme: ClipboardGlassTheme
    let onShowToast: @MainActor (String) -> Void
    let isActive: @MainActor () -> Bool
    let onTapText: () -> Void
    let onResize: () -> Void

    @Environment(ClipboardPanelState.self) private var panelState
    @State private var loadedPreview: ClipboardTextPreview?
    @State private var expandedSelection: Selection?
    @State private var contentHeight: CGFloat = 36
    @State private var viewportWidth: CGFloat = 0
    private static let maxTextHeight: CGFloat = 175

    private struct Selection: Hashable {
        let item: UUID
        let query: String
    }

    private var selection: Selection { Selection(item: item.id, query: query) }

    var body: some View {
        if item.kind == .image {
            ClipboardRecognitionActions(
                item: item, coordinator: coordinator, theme: theme, onShowToast: onShowToast, isActive: isActive
            )
        } else {
            scrollableDetails
        }
    }

    /// The expanded long-text row shares the history scroll view. Text outside
    /// the resident prefix is read only by search and the full reader.
    func textSummary(match: ClipboardSearchSnippet?) -> some View {
        let text = item.textContent ?? ""
        let hit = match ?? ClipboardSearchHighlighter.snippet(
            in: text, query: query, maxLength: 1_000, leadingContext: 2, preserveFormatting: true
        )
        return ClipboardRowText(
            text: hit?.text ?? text, trait: trait, highlights: hit?.matchRanges ?? [],
            mode: .summary, onClick: onTapText
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { _ in onResize() }
    }

    private var scrollableDetails: some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollViewReader { proxy in
                ScrollView(trait == .code ? [.horizontal, .vertical] : .vertical) {
                    textDetailContent
                        .frame(minWidth: viewportWidth, maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .coordinateSpace(name: DetailMatchAnchor.content)
                        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height in
                            let newHeight = max(24, height)
                            if contentHeight != newHeight {
                                contentHeight = newHeight
                                onResize()
                            }
                        }
                }
                .frame(maxWidth: .infinity)
                .frame(height: min(contentHeight, Self.maxTextHeight))
                .clipboardBottomFade(contentHeight > Self.maxTextHeight ? 14 : 0)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewportWidth = $0 }
                .scrollBounceBehavior(.basedOnSize)
                .onPreferenceChange(DetailMatchPosition.self) { point in
                    if point != nil { proxy.scrollTo(DetailMatchAnchor.first, anchor: .center) }
                }
                .id(selection)
            }
            if item.isTextContentTruncated || currentPreview?.excerpt != nil {
                ClipboardTextPreviewNotice(preview: currentPreview, theme: theme) {
                    expandedSelection = selection
                }
            }
        }
        .onChange(of: selection) { expandedSelection = nil }
        .task(id: panelState.isPresented ? previewKey : nil) {
            loadedPreview = nil
            guard panelState.isPresented, !Task.isCancelled,
                  item.isTextContentTruncated else { return }
            let key = previewKey
            let result = await ClipboardTextPreview.load(item, key: key, store: coordinator.store)
            guard !Task.isCancelled, panelState.isPresented, key == previewKey else { return }
            loadedPreview = result
        }
    }

    private var previewKey: ClipboardTextPreview.Key {
        ClipboardTextPreview.Key(
            itemID: item.id,
            expanded: expandedSelection == selection,
            query: query
        )
    }

    private var currentPreview: ClipboardTextPreview? {
        loadedPreview?.key == previewKey ? loadedPreview : nil
    }

    private var linkURL: URL? {
        if item.isTextContentTruncated { return currentPreview?.linkURL }
        guard let text = item.textContent else { return nil }
        return Self.openableURL(from: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: - Text & links

    @ViewBuilder
    private var textDetailContent: some View {
        if case .color(let colorValue) = trait {
            colorDetailContent(colorValue)
        } else {
            let text = currentPreview?.visibleText ?? item.textContent ?? ""
            if trait == .code {
                DetailText(text: text, query: query, trait: trait, onClick: onTapText)
                    .padding(.vertical, 3)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    DetailText(text: text, query: query, trait: trait, onClick: onTapText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    contextSpecificAction
                        .fixedSize()
                }
            }
        }
    }

    private func colorDetailContent(_ colorValue: ClipboardColorValue) -> some View {
        HStack(spacing: 16) {
            ZStack {
                CheckerboardTile(squareSize: 10)
                Rectangle().fill(colorValue.swiftUIColor)
            }
            .frame(width: 96, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(theme.cardBorder, lineWidth: 0.75)
            )

            VStack(spacing: 8) {
                colorValueRow(label: "HEX", value: colorValue.hexString)
                Divider().opacity(0.4)
                colorValueRow(label: "RGB", value: colorValue.rgbString)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func colorValueRow(label: String, value: String) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(ClipboardType.caption(.medium))
                .foregroundStyle(theme.tertiaryText)
                .frame(width: 28, alignment: .leading)

            DetailText(text: value, query: query, trait: .code, anchor: false)

            Spacer(minLength: 0)

            MinimalIconButton(
                systemImage: ClipboardGlyph.copy, accessibilityTitle: L10n.Clipboard.copyColor(label), size: 26, theme: theme
            ) {
                coordinator.copyTextToClipboard(value)
                onShowToast(L10n.Clipboard.copiedColor(label))
            }
        }
    }

    var contextSpecificAction: some View {
        contextButton.buttonStyle(ClipboardDetailButtonStyle(theme: theme))
    }

    @ViewBuilder
    private var contextButton: some View {
        if item.kind == .link {
            if let url = linkURL {
                Button(L10n.Common.openLink, systemImage: "arrow.up.right") {
                    NSWorkspace.shared.open(url)
                }
            }
        } else if !item.isTextContentTruncated {
            switch trait {
            case .email(let email):
                let addr = email.lowercased().hasPrefix("mailto:") ? email : "mailto:\(email)"
                if let url = URL(string: addr) {
                    Button(L10n.Clipboard.emailAction, systemImage: "envelope") {
                        NSWorkspace.shared.open(url)
                    }
                }
            case .phone(let phone):
                let digits = phone.filter { $0.isNumber || $0 == "+" }
                if let url = URL(string: "tel:\(digits)") {
                    Button(L10n.Clipboard.callAction, systemImage: "phone") {
                        NSWorkspace.shared.open(url)
                    }
                }
            case .filePath:
                Button(L10n.Common.showInFinder, systemImage: "folder") {
                    coordinator.revealClipboardItemInFinder(item)
                }
            case .color, .code, .plain:
                EmptyView()
            }
        }
    }

    nonisolated static func openableURL(from payload: String) -> URL? {
        guard let candidate = URL(string: payload),
              let scheme = candidate.scheme?.lowercased(),
              ["http", "https", "mailto", "tel"].contains(scheme) else {
            return nil
        }
        return candidate
    }
}

enum DetailMatchAnchor { case content, first }

/// Use content coordinates so an asynchronously loaded preview can move the hit,
/// while a user scrolling the viewport never causes another automatic scroll.
struct DetailMatchPosition: PreferenceKey {
    static var defaultValue: CGPoint? { nil }
    static func reduce(value: inout CGPoint?, nextValue: () -> CGPoint?) {
        value = value ?? nextValue()
    }
}

/// Keep a single selectable string. Only measure a prefix when scrolling to a
/// search hit, so a selection can extend across the highlighted range unchanged.
struct DetailText: View {
    let text: String
    let query: String
    var trait: ClipboardTextTrait = .plain
    var anchor = true
    var onClick: (() -> Void)?
    @Environment(\.colorScheme) private var colorScheme

    private var font: Font {
        Font(ClipboardRowLayout.font(for: trait))
    }

    var body: some View {
        let matches = ClipboardSearchHighlighter.matchRanges(of: query, in: text)
        ZStack(alignment: .topLeading) {
            if let onClick {
                ClipboardRowText(text: text, trait: trait, highlights: matches, mode: .detail, onClick: onClick)
            } else {
                highlightedText(matches)
                    .textSelection(.enabled)
            }
            if anchor, let first = matches.first, let range = Range(first, in: text) {
                let prefix = text[..<range.upperBound]
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: String(prefix)).hidden()
                    HStack(spacing: 0) {
                        if trait == .code {
                            let newline = prefix.lastIndex(where: \.isNewline)
                            let start = newline.map { prefix.index(after: $0) } ?? prefix.startIndex
                            Text(verbatim: String(prefix[start...])).hidden()
                        }
                        GeometryReader { geometry in
                            Color.clear.preference(
                                key: DetailMatchPosition.self,
                                value: geometry.frame(in: .named(DetailMatchAnchor.content)).origin
                            )
                        }
                        .frame(width: 1, height: 1)
                        .id(DetailMatchAnchor.first)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .font(font)
        .lineSpacing(3)
        .foregroundStyle(.primary)
        .fixedSize(horizontal: trait == .code, vertical: true)
    }

    private func highlightedText(_ matches: [NSRange]) -> Text {
        guard !matches.isEmpty else { return Text(verbatim: text) }
        var value = AttributedString(text)
        for match in matches {
            guard let range = Range(match, in: text), let span = Range(range, in: value) else { continue }
            value[span].backgroundColor = .yellow.opacity(colorScheme == .dark ? 0.34 : 0.52)
        }
        return Text(value)
    }
}

// MARK: - Preview Image View

struct ClipboardPreviewImageView: View {
    let image: ClipboardRowImage
    let theme: ClipboardGlassTheme
    let onTapExpand: () -> Void
    @State private var isHovered = false

    var body: some View {
        let size = ClipboardImageCache.Size.preview.fitting(width: image.width, height: image.height)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        ClipboardImageView(
            fileName: image.fileName,
            url: image.url,
            size: size,
            deferUnderQuickLook: max(image.width ?? 0, image.height ?? 0) > ClipboardImageCache.Size.preview.pixels
        ) { currentImage in
            let bounds = image.previewSize(fallback: currentImage?.size)
            Group {
                if let currentImage {
                    Image(nsImage: currentImage)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(bounds, contentMode: .fit)
                        .clipShape(shape)
                        .frame(maxWidth: bounds.width, maxHeight: bounds.height, alignment: .leading)
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(theme.tertiaryText)
                        .frame(width: bounds.width, height: bounds.height)
                }
            }
            .brightness(isHovered && currentImage != nil ? -0.025 : 0)
        }
        .frame(minWidth: 24, minHeight: 24, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onTapExpand)
        .accessibilityLabel(L10n.Clipboard.previewImage)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTapExpand() }
    }
}
