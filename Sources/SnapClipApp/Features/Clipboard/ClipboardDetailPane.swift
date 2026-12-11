import AppKit
import SnapClipCore
import SwiftUI

struct ClipboardDetailPane: View {
    private static let previewTextCharacterLimit = 16_000

    let item: ClipboardItem
    let trait: ClipboardTextTrait
    let imageURL: URL?
    let relativeTime: String
    let coordinator: AppCoordinator
    let theme: ClipboardGlassTheme
    let onOpenQuickLook: () -> Void
    let onShowToast: (String) -> Void

    @State private var showFullText = false
    @State private var headerAppIcon: NSImage?
    @State private var headerAppIconBundleID: String?
    @State private var cachedCodeLineCount: (itemID: UUID, lines: Int)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            metadataHeader

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch item.kind {
                    case .image:
                        imageDetailContent
                    case .link:
                        linkDetailContent
                    case .text:
                        textVariantDetailContent
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
            .onChange(of: item.id) { _, _ in
                showFullText = false
                cachedCodeLineCount = nil
            }
            .task(id: item.sourceAppBundleID) {
                guard let bundleID = item.sourceAppBundleID, !bundleID.isEmpty else {
                    headerAppIconBundleID = nil
                    headerAppIcon = nil
                    return
                }
                if let cached = AppIconProvider.shared.cachedIcon(forBundleID: bundleID) {
                    headerAppIconBundleID = bundleID
                    headerAppIcon = cached
                    return
                }
                let loaded = await AppIconProvider.shared.loadIcon(forBundleID: bundleID)
                if !Task.isCancelled {
                    headerAppIconBundleID = bundleID
                    headerAppIcon = loaded
                }
            }
            .task(id: item.id) {
                guard item.kind == .text, case .code = trait else {
                    cachedCodeLineCount = nil
                    return
                }
                let text = resolvedText
                let lines = Self.countLines(in: text)
                cachedCodeLineCount = (item.id, lines)
            }

            Rectangle()
                .fill(theme.hairline)
                .frame(height: 0.5)

            actionBar
        }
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
                Text("·")
                    .font(ClipboardType.caption())
                    .foregroundStyle(theme.tertiaryText)
                Text(detailSpec)
                    .font(ClipboardType.caption())
                    .monospacedDigit()
                    .foregroundStyle(theme.tertiaryText)
            }

            Spacer(minLength: 8)

            if let appIcon = currentHeaderAppIcon {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 14, height: 14)
            }

            Text(sourceAndTimeSummary)
                .font(ClipboardType.caption())
                .foregroundStyle(theme.tertiaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 18)
        .padding(.top, 13)
        .padding(.bottom, 8)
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
        case .color: return "颜色"
        case .email: return "邮箱"
        case .phone: return "电话"
        case .filePath: return "路径"
        case .code: return "代码"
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
            if let text = item.textContent?.trimmingCharacters(in: .whitespacesAndNewlines),
               let host = URL(string: text)?.host {
                return host
            }
            return nil
        case .text:
            if case .color(let c) = trait {
                return c.hexString
            }
            if case .code = trait {
                let count = item.fullTextCharacterCount ?? resolvedText.count
                guard count > 0 else { return nil }
                let lines: Int
                if let cached = cachedCodeLineCount, cached.itemID == item.id {
                    lines = cached.lines
                } else {
                    lines = Self.countLines(in: resolvedText)
                }
                return "\(lines) 行 · \(count) 字"
            }
            let count = item.fullTextCharacterCount ?? (item.textContent?.count ?? 0)
            guard count > 0 else { return nil }
            return "\(count) 字"
        }
    }

    private var currentHeaderAppIcon: NSImage? {
        guard let bundleID = item.sourceAppBundleID, !bundleID.isEmpty else { return nil }
        if headerAppIconBundleID == bundleID, let headerAppIcon {
            return headerAppIcon
        }
        return AppIconProvider.shared.cachedIcon(forBundleID: bundleID)
    }

    private static func countLines(in text: String) -> Int {
        var count = 1
        for byte in text.utf8 where byte == 0x0A {
            count += 1
        }
        return count
    }

    private var resolvedText: String {
        coordinator.store.fullTextContent(for: item) ?? ""
    }

    private var resolvedOCRText: String? {
        coordinator.store.fullOCRText(for: item)
    }

    private var sourceAndTimeSummary: String {
        if let app = item.sourceAppName, !app.isEmpty {
            return "\(app) · \(relativeTime)"
        }
        return relativeTime
    }

    // MARK: - Image Detail

    @ViewBuilder
    private var imageDetailContent: some View {
        let ocrState = coordinator.inlineOCRState(for: item.id)

        if let fileName = item.imageFileName, let imageURL {
            ClipboardPreviewImageView(
                fileName: fileName,
                imageURL: imageURL,
                theme: theme,
                onTapExpand: onOpenQuickLook
            )
        }

        if ocrState == .recognizing {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("正在本地识别文字与二维码…")
                    .font(ClipboardType.callout())
                    .foregroundStyle(theme.secondaryText)
                Spacer()
            }
            .clipboardCard(theme)
        } else if case .failed(let message) = ocrState {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                Text(message)
                    .font(ClipboardType.caption())
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(2)
                Spacer()
                MinimalButton(title: "重新识别", style: .secondary, compact: true, theme: theme) {
                    coordinator.recognizeClipboardItemInline(item, forceRefresh: true)
                }
            }
            .clipboardCard(theme)
        } else if ocrState == .empty && !item.hasVisionMetadata {
            HStack(spacing: 8) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.tertiaryText)
                Text("未检测到文字或二维码")
                    .font(ClipboardType.caption())
                    .foregroundStyle(theme.secondaryText)
                Spacer()
                MinimalButton(title: "重新识别", style: .secondary, compact: true, theme: theme) {
                    coordinator.recognizeClipboardItemInline(item, forceRefresh: true)
                }
            }
            .clipboardCard(theme)
        }

        if !item.detectedQRCodes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Label("二维码", systemImage: "qrcode")
                        .font(ClipboardType.caption(.medium))
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    if !item.hasOCRText {
                        visionOverflowMenu(isRecognizing: ocrState == .recognizing)
                    }
                }
                ForEach(item.detectedQRCodes, id: \.self) { code in
                    HStack(alignment: .center, spacing: 6) {
                        Text(code)
                            .font(ClipboardType.mono(ClipboardType.calloutSize))
                            .foregroundStyle(.primary.opacity(0.92))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if let url = Self.openableURL(from: code) {
                            MinimalButton(title: "打开", style: .primary, compact: true, theme: theme) {
                                NSWorkspace.shared.open(url)
                            }
                        }

                        MinimalButton(title: "复制", style: .secondary, compact: true, theme: theme) {
                            coordinator.copyTextToClipboard(code)
                            onShowToast("已复制二维码内容")
                        }
                    }
                }
            }
            .clipboardCard(theme)
        }

        if item.hasOCRText, let ocr = resolvedOCRText {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Label("识别文字", systemImage: "text.viewfinder")
                        .font(ClipboardType.caption(.medium))
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    MinimalButton(title: "复制", style: .secondary, compact: true, theme: theme) {
                        coordinator.copyTextToClipboard(ocr)
                        onShowToast("已复制识别文字")
                    }
                    MinimalButton(title: "贴到屏幕", style: .secondary, compact: true, theme: theme) {
                        coordinator.pinTextToScreen(ocr)
                        onShowToast("已贴到屏幕")
                    }
                    visionOverflowMenu(isRecognizing: ocrState == .recognizing)
                }
                Text(ocr)
                    .font(ClipboardType.body())
                    .lineSpacing(3.5)
                    .foregroundStyle(.primary.opacity(0.92))
                    .textSelection(.enabled)
            }
            .clipboardCard(theme)
        }
    }

    private func visionOverflowMenu(isRecognizing: Bool) -> some View {
        MinimalMenuButton(
            systemImage: "ellipsis",
            accessibilityTitle: "更多识别操作",
            size: 24,
            iconSize: 11,
            theme: theme
        ) {
            Button {
                coordinator.presentCachedVisionResult(for: item)
            } label: {
                Label("编辑识别结果", systemImage: "square.and.pencil")
            }

            Button {
                coordinator.recognizeClipboardItemInline(item, forceRefresh: true)
            } label: {
                Label("重新识别", systemImage: "arrow.clockwise")
            }
            .disabled(isRecognizing)

            Divider()

            Button(role: .destructive) {
                coordinator.clearVisionMetadata(for: item)
                onShowToast("已清除识别结果")
            } label: {
                Label("清除识别结果", systemImage: "trash")
            }
            .disabled(isRecognizing)
        }
    }

    // MARK: - Link Detail

    @ViewBuilder
    private var linkDetailContent: some View {
        let raw = resolvedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: raw), let host = url.host {
            HStack(spacing: 10) {
                Image(systemName: "globe")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 34)
                    .background(Color.accentColor.opacity(theme.isDark ? 0.18 : 0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(host)
                        .font(ClipboardType.body(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !url.path.isEmpty && url.path != "/" {
                        Text(url.path)
                            .font(ClipboardType.caption())
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 4)
            }
            .clipboardCard(theme)
        }

        plainTextCard(text: resolvedText, isMonospace: false)
    }

    // MARK: - Text Variants

    @ViewBuilder
    private var textVariantDetailContent: some View {
        switch trait {
        case .color(let colorValue):
            colorDetailContent(colorValue)
        case .code:
            plainTextCard(text: resolvedText, isMonospace: true)
        case .email, .phone, .filePath, .plain:
            plainTextCard(text: resolvedText, isMonospace: false)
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
        HStack(spacing: 10) {
            Text(label)
                .font(ClipboardType.caption(.medium))
                .foregroundStyle(theme.tertiaryText)
                .frame(width: 34, alignment: .leading)

            Text(value)
                .font(ClipboardType.mono(ClipboardType.bodySize))
                .foregroundStyle(.primary)
                .textSelection(.enabled)

            Spacer()

            MinimalButton(title: "复制", style: .secondary, compact: true, theme: theme) {
                coordinator.copyTextToClipboard(value)
                onShowToast("已复制 \(label) 色值")
            }
        }
    }

    @ViewBuilder
    private func plainTextCard(text fullText: String, isMonospace: Bool) -> some View {
        let isTruncated = !showFullText && fullText.count > Self.previewTextCharacterLimit
        let visibleText = isTruncated
            ? String(fullText.prefix(Self.previewTextCharacterLimit))
            : fullText

        if isMonospace {
            ScrollView(.horizontal, showsIndicators: true) {
                Text(visibleText)
                    .font(ClipboardType.mono(ClipboardType.calloutSize))
                    .lineSpacing(4)
                    .foregroundStyle(.primary.opacity(0.92))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .clipboardCard(theme, padding: 14)
        } else {
            Text(visibleText)
                .font(ClipboardType.body())
                .lineSpacing(4.5)
                .foregroundStyle(.primary.opacity(0.92))
                .textSelection(.enabled)
                .clipboardCard(theme, padding: 14)
        }

        if isTruncated {
            HStack(spacing: 8) {
                Text("已截取前 \(Self.previewTextCharacterLimit) 字符预览（复制保留完整内容）")
                    .font(ClipboardType.caption())
                    .foregroundStyle(theme.secondaryText)
                Spacer()
                MinimalButton(title: "展开全文", style: .secondary, compact: true, theme: theme) {
                    showFullText = true
                }
            }
            .clipboardCard(theme, radius: 10, padding: 10)
        }
    }

    // MARK: - Bottom Action Bar

    private var actionBar: some View {
        let returnAction = coordinator.settings.clipboardReturnAction
        let primaryTitle = returnAction.shortLabel
        let primaryIcon = returnAction == .paste ? "arrow.turn.down.left" : "doc.on.doc"

        return HStack(spacing: 8) {
            MinimalButton(
                title: primaryTitle,
                systemImage: primaryIcon,
                keyHint: "↵",
                style: .primary,
                theme: theme
            ) {
                coordinator.performClipboardReturnAction(item)
            }

            MinimalButton(
                title: "贴到屏幕",
                systemImage: ClipboardGlyph.pinToScreen,
                style: .secondary,
                theme: theme
            ) {
                coordinator.pinClipboardItem(item)
                onShowToast("已贴到屏幕")
            }

            contextSpecificAction

            Spacer()

            MinimalIconButton(
                systemImage: "eye",
                accessibilityTitle: "快速预览 (Space)",
                theme: theme,
                action: onOpenQuickLook
            )

            MinimalIconButton(
                systemImage: item.isPinned ? ClipboardGlyph.pinToTopActive : ClipboardGlyph.pinToTop,
                accessibilityTitle: item.isPinned ? "取消置顶 (⌘P)" : "置顶条目 (⌘P)",
                activeColor: item.isPinned ? theme.pinTint : nil,
                theme: theme
            ) {
                coordinator.store.togglePin(id: item.id)
            }

            MinimalIconButton(
                systemImage: "trash",
                accessibilityTitle: "删除条目 (⌘⌫)",
                destructiveOnHover: true,
                theme: theme
            ) {
                coordinator.deleteClipboardItem(item)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var contextSpecificAction: some View {
        if item.kind == .link,
           let url = Self.openableURL(from: resolvedText.trimmingCharacters(in: .whitespacesAndNewlines)) {
            MinimalButton(title: "打开", systemImage: "arrow.up.right", style: .secondary, theme: theme) {
                NSWorkspace.shared.open(url)
            }
        } else if item.kind == .image {
            let ocrState = coordinator.inlineOCRState(for: item.id)
            if ocrState == .recognizing {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("识别中…")
                        .font(ClipboardType.callout())
                        .foregroundStyle(theme.secondaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(theme.subtleSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(theme.hairline, lineWidth: 0.5)
                )
            } else if !item.hasVisionMetadata {
                MinimalButton(
                    title: "提取文字",
                    systemImage: "text.viewfinder",
                    style: .secondary,
                    theme: theme
                ) {
                    coordinator.recognizeClipboardItemInline(item)
                }
                .help("按需识别图片中的文字与二维码，并本地缓存供搜索")
            }
        } else {
            switch trait {
            case .email(let email):
                let addr = email.lowercased().hasPrefix("mailto:") ? email : "mailto:\(email)"
                if let url = URL(string: addr) {
                    MinimalButton(title: "发邮件", systemImage: "envelope", style: .secondary, theme: theme) {
                        NSWorkspace.shared.open(url)
                    }
                }
            case .phone(let phone):
                let digits = phone.filter { $0.isNumber || $0 == "+" }
                if let url = URL(string: "tel:\(digits)") {
                    MinimalButton(title: "拨号", systemImage: "phone", style: .secondary, theme: theme) {
                        NSWorkspace.shared.open(url)
                    }
                }
            case .filePath:
                MinimalButton(title: "在 Finder 中显示", systemImage: "folder", style: .secondary, theme: theme) {
                    coordinator.revealClipboardItemInFinder(item)
                }
            case .color, .code, .plain:
                EmptyView()
            }
        }
    }

    static func openableURL(from payload: String) -> URL? {
        guard let candidate = URL(string: payload),
              let scheme = candidate.scheme?.lowercased(),
              ["http", "https", "mailto", "tel"].contains(scheme) else {
            return nil
        }
        return candidate
    }
}

// MARK: - Preview Image View

struct ClipboardPreviewImageView: View {
    let fileName: String
    let imageURL: URL
    let theme: ClipboardGlassTheme
    var maxHeight: CGFloat = 248
    var onTapExpand: (() -> Void)? = nil

    @State private var loadedImage: NSImage?
    @State private var loadedFileName: String?
    @State private var isHovered = false

    var body: some View {
        let currentImage: NSImage? = {
            if loadedFileName == fileName, let loadedImage {
                return loadedImage
            }
            if let cachedPreview = ClipboardImageCache.shared.cachedPreview(for: fileName) {
                return cachedPreview
            }
            return ClipboardImageCache.shared.cachedThumbnail(for: fileName)
        }()

        Group {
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
                            .shadow(color: theme.imageShadow, radius: 10, x: 0, y: 4)
                            .padding(12)
                    }

                    if onTapExpand != nil && isHovered {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10, weight: .medium))
                            Text("预览")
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
                .onTapGesture {
                    onTapExpand?()
                }
                .accessibilityLabel("图片预览，点击或按空格放大查看")
            } else {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(theme.imageBackdropFill)
                    .frame(height: 190)
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(theme.cardBorder, lineWidth: 0.5)
                    )
                    .overlay {
                        ProgressView()
                            .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity)
            }
        }
        .task(id: fileName) {
            if let cached = ClipboardImageCache.shared.cachedPreview(for: fileName) {
                loadedFileName = fileName
                loadedImage = cached
                return
            }
            let decoded = await ClipboardImageCache.shared.preview(for: fileName, url: imageURL)
            if !Task.isCancelled {
                loadedFileName = fileName
                loadedImage = decoded
            }
        }
    }
}
