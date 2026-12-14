import AppKit
import SnapClipCore
import SwiftUI

/// Keep a truncated display string separate from the complete payload used for actions.
struct ClipboardTextPreview: Sendable {
    struct Key: Equatable, Sendable {
        let itemID: UUID
        var countLines = false
        var ocrRevision: Int?
        var expanded = false
        var query = ""
    }

    let key: Key
    let fullText: String?
    let excerpt: String?
    let lines: Int?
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
                return Self(key: key, fullText: nil, excerpt: nil, lines: nil, linkURL: nil)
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
                return Self(key: key, fullText: nil, excerpt: excerpt, lines: nil, linkURL: nil)
            }
            text = preview.text
        }
        guard !Task.isCancelled else { return nil }
        var lines: Int?
        var linkURL: URL?
        if let text {
            if key.countLines {
                var count = 1
                for byte in text.utf8 where byte == 0x0A {
                    count += 1
                }
                lines = count
            }
            if item.kind == .link {
                linkURL = ClipboardDetailPane.openableURL(from: text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return Self(key: key, fullText: text, excerpt: nil, lines: lines, linkURL: linkURL)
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
    let onDelete: () -> Void

    @Environment(ClipboardPanelState.self) private var panelState
    @State private var loadedPreview: ClipboardTextPreview?
    @State private var expandedSelection: Selection?

    private struct Selection: Hashable {
        let item: UUID
        let query: String
    }

    private var selection: Selection { Selection(item: item.id, query: query) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            metadataHeader
            GeometryReader { bounds in
                ScrollViewReader { proxy in
                    ScrollView(trait == .code ? [.horizontal, .vertical] : .vertical) {
                        VStack(alignment: .leading, spacing: 12) {
                            switch item.kind {
                            case .image:
                                imageDetailContent(availableHeight: bounds.size.height)
                            case .text, .link:
                                textDetailContent(availableWidth: bounds.size.width)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .padding(.top, 4)
                        .padding(.bottom, 16)
                        .frame(minWidth: bounds.size.width, minHeight: bounds.size.height, alignment: .topLeading)
                        .coordinateSpace(name: DetailMatchAnchor.content)
                    }
                    .onPreferenceChange(DetailMatchPosition.self) { point in
                        if point != nil { proxy.scrollTo(DetailMatchAnchor.first, anchor: .center) }
                    }
                    .id(selection)
                    .task(id: panelState.isPresented ? previewKey : nil) {
                        guard !Task.isCancelled else { return }
                        loadedPreview = nil
                        guard panelState.isPresented else {
                            expandedSelection = nil
                            return
                        }
                        let key = previewKey
                        if item.isTextContentTruncated || item.isOCRTextTruncated || key.countLines {
                            let result = await ClipboardTextPreview.load(item, key: key, store: coordinator.store)
                            guard !Task.isCancelled, panelState.isPresented, key == previewKey else { return }
                            loadedPreview = result
                        }
                    }
                }
            }
        }
        .onChange(of: selection) { expandedSelection = nil }
    }

    // MARK: - Metadata Header

    private var metadataHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: headerSymbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.tertiaryText)

            Text(headerLabel)
                .font(ClipboardType.caption(.medium))
                .foregroundStyle(theme.secondaryText)

            if let detailSpec = itemSpecSummary {
                Text(detailSpec)
                    .font(ClipboardType.caption())
                    .monospacedDigit()
                    .foregroundStyle(theme.tertiaryText)
            }

            Spacer(minLength: 8)

            // Keep the expansion action reachable even when code is scrolled horizontally.
            if item.isTextContentTruncated || item.isOCRTextTruncated || currentPreview?.excerpt != nil {
                ClipboardTextPreviewNotice(preview: currentPreview, theme: theme) {
                    expandedSelection = selection
                }
                .fixedSize()
            }

            MinimalIconButton(
                systemImage: item.isPinned ? ClipboardGlyph.pinToTopActive : ClipboardGlyph.pinToTop,
                accessibilityTitle: item.isPinned ? L10n.Clipboard.unpinShortcut : L10n.Clipboard.pinShortcut,
                activeColor: item.isPinned ? theme.pinTint : nil,
                theme: theme
            ) {
                coordinator.store.enqueueTogglePin(id: item.id)
            }
            MinimalIconButton(
                systemImage: "trash",
                accessibilityTitle: L10n.Clipboard.deleteItem,
                destructiveOnHover: true,
                theme: theme,
                action: onDelete
            )
        }
        .lineLimit(1)
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .padding(.top, 9)
        .padding(.bottom, 6)
    }

    private var headerSymbol: String {
        if item.kind == .image || item.kind == .link { return item.kind.systemImage }
        switch trait {
        case .color: return "paintpalette"
        case .email: return "envelope"
        case .phone: return "phone"
        case .filePath: return "folder"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .plain: return item.kind.systemImage
        }
    }

    private var headerLabel: String {
        if item.kind == .image || item.kind == .link { return item.kind.displayName }
        switch trait {
        case .color: return L10n.Common.color
        case .email: return L10n.Clipboard.email
        case .phone: return L10n.Clipboard.phone
        case .filePath: return L10n.Clipboard.path
        case .code: return L10n.Common.code
        case .plain: return item.kind.displayName
        }
    }

    private var itemSpecSummary: String? {
        switch item.kind {
        case .image:
            if let w = item.imageWidth, let h = item.imageHeight {
                return "\(w) × \(h)"
            }
            return nil
        case .link:
            return nil
        case .text:
            if case .color = trait { return nil }
            let count = item.fullTextCharacterCount ?? (item.textContent?.count ?? 0)
            guard count > 0 else { return nil }
            if let lines = currentPreview?.lines {
                return L10n.Clipboard.textSize(lines: lines, characters: count)
            }
            return L10n.Clipboard.characterCount(count)
        }
    }

    private var previewKey: ClipboardTextPreview.Key {
        // Re-recognition can replace OCR without changing the image ID or the inline prefix.
        ClipboardTextPreview.Key(
            itemID: item.id,
            countLines: item.kind == .text && trait == .code,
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
    private func imageDetailContent(availableHeight: CGFloat) -> some View {
        let textState = coordinator.inlineState(for: item.id, mode: .text)
        let qrState = coordinator.inlineState(for: item.id, mode: .qrCode)
        let ocr = currentPreview?.visibleText ?? item.ocrText ?? ""
        let ocrMatch = !ClipboardSearchHighlighter.matchRanges(of: query, in: ocr).isEmpty
        let matchingCode = item.detectedQRCodes.firstIndex {
            !ClipboardSearchHighlighter.matchRanges(of: query, in: $0).isEmpty
        }

        if let fileName = item.imageFileName, let imageURL {
            // Leave room for two OCR lines and the first QR action in a short panel.
            let reserve: CGFloat = if item.hasOCRText && item.hasQRCodes { 196 }
                else if item.hasVisionMetadata { 188 }
                else { 78 }
            ClipboardPreviewImageView(
                fileName: fileName, imageURL: imageURL, width: item.imageWidth, height: item.imageHeight,
                theme: theme, maxHeight: max(90, availableHeight - reserve), onTapExpand: onOpenQuickLook
            )
        }

        if !item.hasOCRText || !item.hasQRCodes {
            HStack(spacing: 8) {
                if !item.hasOCRText { recognizeButton(.text, state: textState) }
                if !item.hasQRCodes { recognizeButton(.qrCode, state: qrState) }
            }
        }
        recognitionNotice(textState, mode: .text)
        recognitionNotice(qrState, mode: .qrCode)

        if item.hasOCRText {
            VStack(alignment: .leading, spacing: 8) {
                Rectangle().fill(theme.hairline).frame(height: 0.5)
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
            VStack(alignment: .leading, spacing: 8) {
                Rectangle().fill(theme.hairline).frame(height: 0.5)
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
    private func textDetailContent(availableWidth: CGFloat) -> some View {
        if case .color(let colorValue) = trait {
            colorDetailContent(colorValue)
        } else {
            let text = currentPreview?.visibleText ?? item.textContent ?? ""
            if trait == .code {
                DetailText(text: text, query: query, code: true)
                    .frame(minWidth: max(0, availableWidth - 60), alignment: .leading)
                    .clipboardCard(theme, padding: 12)
            } else {
                DetailText(text: text, query: query)
            }
            contextSpecificAction
        }
    }

    private func colorDetailContent(_ colorValue: ClipboardColorValue) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                CheckerboardTile(squareSize: 10)
                Rectangle().fill(colorValue.swiftUIColor)
            }
            .frame(height: 112)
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
            .clipboardCard(theme)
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
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(theme.imageBackdropFill)

                        Image(nsImage: currentImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: maxHeight)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(theme.imageFrameBorder, lineWidth: 0.5)
                            )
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
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(theme.cardBorder, lineWidth: 0.5)
                )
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
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(theme.imageBackdropFill)
                    .frame(height: maxHeight)
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(theme.cardBorder, lineWidth: 0.5)
                    )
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
