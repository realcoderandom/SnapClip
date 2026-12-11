import AppKit
import ImageIO
import SnapClipCore
import SwiftUI

// MARK: - Inline Toast / Undo Banner

struct ClipboardInlineBanner: View {
    let message: String
    let systemImage: String
    let undoTitle: String?
    let theme: ClipboardGlassTheme
    let onUndo: (() -> Void)?
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(undoTitle != nil ? Color.orange : Color.accentColor)

            Text(message)
                .font(ClipboardType.callout(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)

            if let undoTitle, let onUndo {
                MinimalButton(
                    title: undoTitle,
                    keyHint: "⌘Z",
                    style: .primary,
                    compact: true,
                    theme: theme,
                    action: onUndo
                )
            }

            MinimalIconButton(
                systemImage: "xmark",
                accessibilityTitle: "关闭提示",
                size: 20,
                iconSize: 9.5,
                theme: theme,
                action: onDismiss
            )
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .background {
            if theme.reduceTransparency {
                Capsule().fill(Color(nsColor: .controlBackgroundColor))
            } else {
                Capsule().fill(.regularMaterial)
            }
        }
        .overlay(
            Capsule().strokeBorder(theme.modalBorder, lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(theme.isDark ? 0.45 : 0.16), radius: 14, y: 6)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Quick Look Overlay

struct ClipboardQuickLookOverlay: View {
    let item: ClipboardItem
    let trait: ClipboardTextTrait
    let imageURL: URL?
    let relativeTime: String
    let coordinator: AppCoordinator
    let theme: ClipboardGlassTheme
    let onClose: () -> Void

    @State private var fullImage: NSImage?

    var body: some View {
        ZStack {
            theme.scrim
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)

            VStack(spacing: 0) {
                headerBar
                Rectangle().fill(theme.hairline).frame(height: 0.5)
                contentBody
                Rectangle().fill(theme.hairline).frame(height: 0.5)
                bottomBar
            }
            .background {
                if theme.reduceTransparency {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor))
                } else {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.regularMaterial)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(theme.modalBorder, lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(theme.isDark ? 0.55 : 0.22), radius: 28, y: 12)
            .padding(22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: item.id) {
            guard item.kind == .image, let imageURL else {
                fullImage = nil
                return
            }
            if let fileName = item.imageFileName,
               let cached = ClipboardImageCache.shared.cachedPreview(for: fileName) {
                fullImage = cached
            }
            let scale = NSScreen.main?.backingScaleFactor ?? 2.0
            let maxPixelSize = Int(
                min(2560, max(1440, ClipboardPanelController.maxPanelSize.width * scale))
            )
            let decoded: CGImage? = await Task.detached(priority: .userInitiated) {
                let sourceOptions: [CFString: Any] = [
                    kCGImageSourceShouldCache: false
                ]
                guard let source = CGImageSourceCreateWithURL(
                    imageURL as CFURL,
                    sourceOptions as CFDictionary
                ) else {
                    return nil
                }
                let downsampleOptions: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
                ]
                return CGImageSourceCreateThumbnailAtIndex(
                    source,
                    0,
                    downsampleOptions as CFDictionary
                )
            }.value
            if !Task.isCancelled, let decoded {
                fullImage = NSImage(
                    cgImage: decoded,
                    size: NSSize(width: decoded.width, height: decoded.height)
                )
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: item.kind.systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.secondaryText)

            Text(headerTitle)
                .font(ClipboardType.body(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer()

            Text(sourceSummary)
                .font(ClipboardType.caption())
                .foregroundStyle(theme.tertiaryText)
                .lineLimit(1)

            MinimalIconButton(
                systemImage: "xmark",
                accessibilityTitle: "关闭快速预览 (Esc)",
                size: 24,
                iconSize: 11,
                theme: theme,
                action: onClose
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var headerTitle: String {
        switch item.kind {
        case .image:
            if let w = item.imageWidth, let h = item.imageHeight {
                return "图片预览 · \(w) × \(h)"
            }
            return "图片预览"
        case .link:
            return "链接预览"
        case .text:
            switch trait {
            case .color(let c): return "颜色预览 · \(c.hexString)"
            case .code: return "代码预览"
            default:
                let count = item.fullTextCharacterCount ?? (coordinator.store.fullTextContent(for: item) ?? "").count
                return "全文预览 · \(count) 字"
            }
        }
    }

    private var sourceSummary: String {
        if let app = item.sourceAppName, !app.isEmpty {
            return "\(app) · \(relativeTime)"
        }
        return relativeTime
    }

    @ViewBuilder
    private var contentBody: some View {
        switch item.kind {
        case .image:
            ZStack {
                theme.imageBackdropFill
                if let fullImage {
                    Image(nsImage: fullImage)
                        .resizable()
                        .scaledToFit()
                        .padding(16)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .text, .link:
            if case .color(let colorValue) = trait {
                VStack(spacing: 16) {
                    ZStack {
                        CheckerboardTile(squareSize: 12)
                        Rectangle().fill(colorValue.swiftUIColor)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(theme.cardBorder, lineWidth: 0.75)
                    )

                    HStack(spacing: 16) {
                        Text(colorValue.hexString)
                            .font(ClipboardType.mono(15))
                            .textSelection(.enabled)
                        Text(colorValue.rgbString)
                            .font(ClipboardType.mono(15))
                            .foregroundStyle(theme.secondaryText)
                            .textSelection(.enabled)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView([.vertical, trait == .code ? .horizontal : []]) {
                    Text(coordinator.store.fullTextContent(for: item) ?? "")
                        .font(trait == .code ? ClipboardType.mono(ClipboardType.bodySize) : ClipboardType.body())
                        .lineSpacing(5)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var bottomBar: some View {
        let returnAction = coordinator.settings.clipboardReturnAction
        return HStack(spacing: 8) {
            KeycapLabel(key: "Space", theme: theme)
            Text("或")
                .font(ClipboardType.caption())
                .foregroundStyle(theme.tertiaryText)
            KeycapLabel(key: "Esc", theme: theme)
            Text("返回")
                .font(ClipboardType.caption())
                .foregroundStyle(theme.tertiaryText)

            Spacer()

            if item.kind == .image {
                MinimalButton(title: "保存 PNG…", systemImage: "square.and.arrow.down", style: .secondary, theme: theme) {
                    coordinator.saveClipboardImage(item)
                }
            }

            MinimalButton(
                title: returnAction.shortLabel,
                systemImage: returnAction == .paste ? "arrow.turn.down.left" : "doc.on.doc",
                keyHint: "↵",
                style: .primary,
                theme: theme
            ) {
                coordinator.performClipboardReturnAction(item)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

// MARK: - Keyboard Shortcuts Help Overlay

struct ClipboardShortcutsOverlay: View {
    let returnAction: ClipboardReturnAction
    let theme: ClipboardGlassTheme
    let onClose: () -> Void

    private var navigationItems: [(String, String)] {
        [
            ("↑ / ↓", "上下选择条目"),
            ("⌘↑ / ⌘↓", "跳到顶部 / 底部"),
            ("PgUp / PgDn", "快速翻页"),
            ("Tab / ⇧Tab", "切换分类筛选"),
            ("⌘← / ⌘→", "切换分类筛选"),
            ("⌘F", "聚焦搜索框"),
            ("Esc", "清空搜索 / 关闭面板")
        ]
    }

    private var actionItems: [(String, String)] {
        [
            ("↵", returnAction.title),
            ("⌘↵", returnAction.alternate.title),
            ("⇧↵", "以纯文本\(returnAction.shortLabel)"),
            ("⌘1 – ⌘9", "直达前 9 条记录"),
            ("Space / ⌘Y", "快速预览大图或全文"),
            ("⌘P", "置顶 / 取消置顶"),
            ("⌘E", "贴到屏幕浮窗"),
            ("⌘O", "打开链接 / 邮箱 / 路径"),
            ("⌘⌫", "删除条目（支持撤销）"),
            ("⌘Z", "撤销最近删除"),
            ("⌘/", "打开 / 关闭此快捷键表")
        ]
    }

    var body: some View {
        ZStack {
            theme.scrim
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("键盘快捷键", systemImage: "keyboard")
                        .font(ClipboardType.body(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    MinimalIconButton(
                        systemImage: "xmark",
                        accessibilityTitle: "关闭快捷键帮助",
                        size: 24,
                        iconSize: 11,
                        theme: theme,
                        action: onClose
                    )
                }

                Rectangle().fill(theme.hairline).frame(height: 0.5)

                HStack(alignment: .top, spacing: 24) {
                    shortcutColumn(title: "导航与筛选", items: navigationItems)
                    shortcutColumn(title: "常用操作", items: actionItems)
                }
            }
            .padding(20)
            .frame(width: 540)
            .background {
                if theme.reduceTransparency {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor))
                } else {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.regularMaterial)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(theme.modalBorder, lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(theme.isDark ? 0.55 : 0.22), radius: 26, y: 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func shortcutColumn(title: String, items: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(ClipboardType.caption(.semibold))
                .foregroundStyle(theme.tertiaryText)

            ForEach(Array(items.enumerated()), id: \.offset) { _, pair in
                HStack(spacing: 8) {
                    KeycapLabel(key: pair.0, theme: theme)
                    Text(pair.1)
                        .font(ClipboardType.callout())
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
