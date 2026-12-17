import AppKit
import SnapClipCore
import SwiftUI

/// Keep a truncated display string separate from the complete payload used for actions.
struct ClipboardTextPreview: Sendable {
    struct Key: Equatable, Sendable {
        let itemID: UUID
        var ocrRevision: Int?
        var expanded = false
        var query = ""
    }

    let key: Key
    let fullText: String?
    let excerpt: String?
    let linkURL: URL?

    var visibleText: String? { excerpt ?? fullText }

    // SwiftUI lays out the entire selectable text, including off-screen lines.
    // Bound the initial layout for dense code and OCR even within the DB preview.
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
            text = item.kind == .image ? await store.loadOCRText(for: item) : await store.loadText(for: item)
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
            MinimalButton(title: L10n.Clipboard.expandText, style: .secondary, compact: true, theme: theme, action: onExpand)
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
    let imageURL: URL?
    let query: String
    let coordinator: AppCoordinator
    let theme: ClipboardGlassTheme
    let onOpenQuickLook: () -> Void
    let onShowToast: @MainActor (String) -> Void
    let onCollapse: () -> Void
    let onResize: () -> Void

    @Environment(ClipboardPanelState.self) private var panelState
    @State private var loadedPreview: ClipboardTextPreview?
    @State private var expandedSelection: Selection?
    @State private var contentHeight: CGFloat = 36
    @State private var viewportWidth: CGFloat = 0

    private struct Selection: Hashable {
        let item: UUID
        let query: String
    }

    private var selection: Selection { Selection(item: item.id, query: query) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                ScrollViewReader { proxy in
                    ScrollView(trait == .code ? [.horizontal, .vertical] : .vertical) {
                        VStack(alignment: .leading, spacing: 6) {
                            switch item.kind {
                            case .image: imageDetailContent
                            case .text, .link: textDetailContent
                            }
                        }
                        .frame(minWidth: viewportWidth, maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .coordinateSpace(name: DetailMatchAnchor.content)
                        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height in
                            let newHeight = min(216, max(24, height))
                            if contentHeight != newHeight {
                                contentHeight = newHeight
                                onResize()
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: contentHeight)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewportWidth = $0 }
                    .scrollBounceBehavior(.basedOnSize)
                    .onPreferenceChange(DetailMatchPosition.self) { point in
                        if point != nil { proxy.scrollTo(DetailMatchAnchor.first, anchor: .center) }
                    }
                    .id(selection)
                }
                MinimalIconButton(
                    systemImage: "chevron.up", accessibilityTitle: L10n.Clipboard.collapse,
                    size: 24, iconSize: 11, theme: theme, action: onCollapse
                )
            }
            if item.isTextContentTruncated || item.isOCRTextTruncated || currentPreview?.excerpt != nil {
                ClipboardTextPreviewNotice(preview: currentPreview, theme: theme) {
                    expandedSelection = selection
                }
            }
        }
        .padding(.leading, ClipboardRowLayout.titleInset)
        .padding(.trailing, 7)
        .padding(.vertical, 8)
        .onChange(of: selection) { expandedSelection = nil }
        .task(id: panelState.isPresented ? previewKey : nil) {
            loadedPreview = nil
            guard panelState.isPresented, !Task.isCancelled,
                  item.isTextContentTruncated || item.isOCRTextTruncated else { return }
            let key = previewKey
            let result = await ClipboardTextPreview.load(item, key: key, store: coordinator.store)
            guard !Task.isCancelled, panelState.isPresented, key == previewKey else { return }
            loadedPreview = result
        }
    }

    private var previewKey: ClipboardTextPreview.Key {
        // Re-recognition can replace OCR without changing the image ID or the inline prefix.
        ClipboardTextPreview.Key(
            itemID: item.id,
            ocrRevision: item.isOCRTextTruncated ? coordinator.store.revision : nil,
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

    // MARK: - Image Detail

    @ViewBuilder
    private var imageDetailContent: some View {
        HStack(alignment: .top, spacing: 14) {
            if let fileName = item.imageFileName, let imageURL {
                ClipboardPreviewImageView(
                    fileName: fileName, imageURL: imageURL, width: item.imageWidth, height: item.imageHeight,
                    theme: theme, maxHeight: 96, onTapExpand: onOpenQuickLook
                )
                .frame(width: 196, height: 104)
            }
            VStack(alignment: .leading, spacing: 6) {
                recognitionContent
            }
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
        }
    }

    @ViewBuilder
    private var recognitionContent: some View {
        let textState = coordinator.inlineState(for: item.id, mode: .text)
        let qrState = coordinator.inlineState(for: item.id, mode: .qrCode)
        let ocr = currentPreview?.visibleText ?? item.ocrText ?? ""
        let ocrMatch = !ClipboardSearchHighlighter.matchRanges(of: query, in: ocr).isEmpty
        let matchingCode = item.detectedQRCodes.firstIndex {
            !ClipboardSearchHighlighter.matchRanges(of: query, in: $0).isEmpty
        }

        if !item.hasOCRText || !item.hasQRCodes {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { recognitionActions(textState, qrState) }
                VStack(alignment: .leading, spacing: 5) { recognitionActions(textState, qrState) }
            }
        }
        recognitionNotice(textState, mode: .text)
        recognitionNotice(qrState, mode: .qrCode)

        if item.hasOCRText {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Label(L10n.Clipboard.recognizedText, systemImage: "text.viewfinder")
                        .font(ClipboardType.callout(.medium))
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    Button {
                        coordinator.copyRecognizedText(item, onResult: onShowToast)
                    } label: {
                        Label(L10n.Clipboard.copyText, systemImage: "doc.on.doc")
                            .font(ClipboardType.callout(.medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    visionOverflowMenu(mode: .text, state: textState)
                }
                DetailText(text: ocr, query: query)
            }
        }

        if !item.detectedQRCodes.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Label(L10n.Clipboard.qrCodes, systemImage: "qrcode")
                        .font(ClipboardType.callout(.medium))
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    visionOverflowMenu(mode: .qrCode, state: qrState)
                }
                ForEach(item.detectedQRCodes.indices, id: \.self) { index in
                    let code = item.detectedQRCodes[index]
                    HStack(alignment: .center, spacing: 6) {
                        DetailText(text: code, query: query, anchor: !ocrMatch && index == matchingCode)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let url = Self.openableURL(from: code) {
                            MinimalButton(title: L10n.Clipboard.open, compact: true, theme: theme) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        MinimalButton(title: L10n.Common.copy, compact: true, theme: theme) {
                            let copied = coordinator.copyTextToClipboard(code)
                            onShowToast(copied ? L10n.Clipboard.copiedQR : L10n.Common.copyFailed)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func recognitionActions(_ text: ClipboardRecognitionState, _ qr: ClipboardRecognitionState) -> some View {
        if !item.hasOCRText { recognizeButton(.text, state: text) }
        if !item.hasQRCodes { recognizeButton(.qrCode, state: qr) }
    }

    private func recognizeButton(_ mode: VisionRecognitionMode, state: ClipboardRecognitionState) -> some View {
        MinimalButton(
            title: mode == .text ? L10n.Common.recognizeText : L10n.Common.recognizeQR,
            systemImage: mode == .text ? "text.viewfinder" : "qrcode",
            isDisabled: state == .recognizing, theme: theme
        ) {
            coordinator.recognizeClipboardItemInline(item, mode: mode)
        }
    }

    @ViewBuilder
    private func recognitionNotice(_ state: ClipboardRecognitionState, mode: VisionRecognitionMode) -> some View {
        switch state {
        case .idle:
            EmptyView()
        case .recognizing:
            HStack(spacing: 7) {
                ProgressView().controlSize(.small)
                Text(mode == .text ? L10n.Vision.recognizingText : L10n.Vision.recognizingQRCode)
                    .font(ClipboardType.callout())
                    .foregroundStyle(theme.secondaryText)
            }
        case .empty:
            Text(mode == .text ? L10n.Vision.emptyText : L10n.Vision.emptyQR)
                .font(ClipboardType.caption())
                .foregroundStyle(theme.secondaryText)
        case .failed(let message):
            Label(message, systemImage: mode == .text ? "text.viewfinder" : "qrcode")
                .font(ClipboardType.caption())
                .foregroundStyle(theme.secondaryText)
        }
    }

    private func visionOverflowMenu(mode: VisionRecognitionMode, state: ClipboardRecognitionState) -> some View {
        MinimalMenuButton(
            systemImage: "ellipsis",
            accessibilityTitle: L10n.Clipboard.recognitionOptions,
            size: 24,
            iconSize: 11,
            theme: theme
        ) {
            if mode == .text {
                Button {
                    Task { @MainActor in
                        guard let text = await coordinator.store.loadOCRText(for: item) else {
                            onShowToast(L10n.Clipboard.textUnreadable)
                            return
                        }
                        coordinator.pinTextToScreen(text)
                        onShowToast(L10n.Common.pinnedToScreen)
                    }
                } label: {
                    Label(L10n.Clipboard.pinText, systemImage: ClipboardGlyph.pinToScreen)
                }
            }

            Button {
                coordinator.presentCachedVisionResult(for: item, mode: mode)
            } label: {
                if mode == .text {
                    Label(L10n.Clipboard.editResults, systemImage: "square.and.pencil")
                } else {
                    Label(L10n.Clipboard.viewQR, systemImage: "qrcode")
                }
            }

            Button {
                coordinator.recognizeClipboardItemInline(item, mode: mode)
            } label: {
                Label(L10n.Clipboard.rescan, systemImage: "arrow.clockwise")
            }
            .disabled(state == .recognizing)

            Divider()

            Button(role: .destructive) {
                Task { @MainActor in
                    let cleared = await coordinator.clearVisionMetadata(for: item, mode: mode)
                    onShowToast(cleared ? L10n.Clipboard.resultsCleared : L10n.Clipboard.resultsUpdateFailed)
                }
            } label: {
                Label(L10n.Clipboard.clearResults, systemImage: "trash")
            }
            .disabled(state == .recognizing)
        }
    }

    // MARK: - Text & links

    @ViewBuilder
    private var textDetailContent: some View {
        if case .color(let colorValue) = trait {
            colorDetailContent(colorValue)
        } else {
            let text = currentPreview?.visibleText ?? item.textContent ?? ""
            if trait == .code {
                DetailText(text: text, query: query, code: true)
                    .padding(.vertical, 3)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    DetailText(text: text, query: query)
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
            .frame(width: 196, height: 84)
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

            DetailText(text: value, query: query, code: true, anchor: false)

            Spacer(minLength: 0)

            MinimalIconButton(
                systemImage: "doc.on.doc", accessibilityTitle: L10n.Clipboard.copyColor(label), size: 26, theme: theme
            ) {
                coordinator.copyTextToClipboard(value)
                onShowToast(L10n.Clipboard.copiedColor(label))
            }
        }
    }

    @ViewBuilder
    private var contextSpecificAction: some View {
        if item.kind == .link {
            if let url = linkURL {
                MinimalButton(title: L10n.Common.openLink, systemImage: "arrow.up.right", style: .secondary, theme: theme) {
                    NSWorkspace.shared.open(url)
                }
            }
        } else if !item.isTextContentTruncated {
            switch trait {
            case .email(let email):
                let addr = email.lowercased().hasPrefix("mailto:") ? email : "mailto:\(email)"
                if let url = URL(string: addr) {
                    MinimalButton(title: L10n.Clipboard.emailAction, systemImage: "envelope", style: .secondary, theme: theme) {
                        NSWorkspace.shared.open(url)
                    }
                }
            case .phone(let phone):
                let digits = phone.filter { $0.isNumber || $0 == "+" }
                if let url = URL(string: "tel:\(digits)") {
                    MinimalButton(title: L10n.Clipboard.callAction, systemImage: "phone", style: .secondary, theme: theme) {
                        NSWorkspace.shared.open(url)
                    }
                }
            case .filePath:
                MinimalButton(title: L10n.Common.showInFinder, systemImage: "folder", style: .secondary, theme: theme) {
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

private enum DetailMatchAnchor { case content, first }

/// Use content coordinates so an asynchronously loaded preview can move the hit,
/// while a user scrolling the viewport never causes another automatic scroll.
private struct DetailMatchPosition: PreferenceKey {
    static var defaultValue: CGPoint? { nil }
    static func reduce(value: inout CGPoint?, nextValue: () -> CGPoint?) {
        value = value ?? nextValue()
    }
}

/// Keep a single selectable string. Only measure a prefix when scrolling to a
/// search hit, so a selection can extend across the highlighted range unchanged.
private struct DetailText: View {
    let text: String
    let query: String
    var code = false
    var anchor = true
    @Environment(\.colorScheme) private var colorScheme

    private var font: Font {
        code ? ClipboardType.mono(ClipboardType.bodySize) : .system(size: 14)
    }

    var body: some View {
        let matches = ClipboardSearchHighlighter.matchRanges(of: query, in: text)
        ZStack(alignment: .topLeading) {
            highlightedText(matches)
                .textSelection(.enabled)
            if anchor, let first = matches.first, let range = Range(first, in: text) {
                let prefix = text[..<range.upperBound]
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: String(prefix)).hidden()
                    HStack(spacing: 0) {
                        if code {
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
        .lineSpacing(4)
        .foregroundStyle(.primary)
        .fixedSize(horizontal: code, vertical: true)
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
    let fileName: String
    let imageURL: URL
    let width: Int?
    let height: Int?
    let theme: ClipboardGlassTheme
    let maxHeight: CGFloat
    let onTapExpand: () -> Void

    @Environment(ClipboardPanelState.self) private var panelState
    @State private var isHovered = false

    var body: some View {
        let size = ClipboardImageCache.Size.preview.fitting(width: width, height: height)
        ClipboardImageView(
            fileName: fileName,
            url: imageURL,
            size: size,
            deferUnderQuickLook: max(width ?? 0, height ?? 0) > ClipboardImageCache.Size.preview.pixels
        ) { currentImage in
            if let currentImage {
                ZStack(alignment: .bottomTrailing) {
                    ZStack {
                        Rectangle()
                            .fill(theme.imageBackdropFill)

                        Image(nsImage: currentImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: maxHeight)
                            .overlay(Rectangle().strokeBorder(theme.imageFrameBorder, lineWidth: 0.5))
                            .padding(6)
                    }

                    if isHovered {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10, weight: .medium))
                            Text(L10n.Clipboard.preview)
                                .font(ClipboardType.micro(.medium))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.62), in: Capsule())
                        .padding(10)
                    }
                }
                .overlay(Rectangle().strokeBorder(theme.cardBorder, lineWidth: 0.5))
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onHover { hovering in
                    if isHovered != hovering { isHovered = hovering }
                }
                .onTapGesture(perform: onTapExpand)
                .accessibilityLabel(L10n.Clipboard.previewImage)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { onTapExpand() }
            } else {
                Rectangle()
                    .fill(theme.imageBackdropFill)
                    .frame(height: maxHeight)
                    .overlay(Rectangle().strokeBorder(theme.cardBorder, lineWidth: 0.5))
                    .overlay {
                        if panelState.isPresented, !panelState.isShowingQuickLook {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity)
            }
        }
    }
}
