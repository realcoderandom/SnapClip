import AppKit
import SnapClipCore
import SwiftUI

// MARK: - Quick Look Overlay

struct ClipboardQuickLookOverlay: View {
    let item: ClipboardItem
    let trait: ClipboardTextTrait
    let imageURL: URL?
    let relativeTime: String
    let coordinator: AppCoordinator
    let theme: ClipboardGlassTheme
    let onClose: () -> Void

    @Environment(\.displayScale) private var displayScale
    @State private var loadedPreview: ClipboardTextPreview?
    @State private var expandedID: UUID?

    private var previewKey: ClipboardTextPreview.Key {
        .init(itemID: item.id, expanded: expandedID == item.id)
    }

    private var currentPreview: ClipboardTextPreview? {
        loadedPreview?.key == previewKey ? loadedPreview : nil
    }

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
        .onChange(of: item.id) { expandedID = nil }
        .task(id: previewKey) {
            guard !Task.isCancelled else { return }
            loadedPreview = nil
            guard item.kind != .image, item.isTextContentTruncated else { return }
            let key = previewKey
            let result = await ClipboardTextPreview.load(item, key: key, store: coordinator.store)
            guard !Task.isCancelled, key == previewKey else { return }
            loadedPreview = result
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

            Text(L10n.Clipboard.sourceTime(item.sourceAppName, time: relativeTime))
                .font(ClipboardType.caption())
                .foregroundStyle(theme.tertiaryText)
                .lineLimit(1)

            MinimalIconButton(
                systemImage: "xmark",
                accessibilityTitle: L10n.Clipboard.closeQuickLook,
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
                return L10n.Clipboard.imagePreviewSize(width: w, height: h)
            }
            return L10n.Clipboard.imagePreview
        case .link:
            return L10n.Clipboard.linkPreview
        case .text:
            switch trait {
            case .color(let c): return L10n.Clipboard.colorPreview(c.hexString)
            case .code: return L10n.Clipboard.codePreview
            default:
                let count = item.fullTextCharacterCount ?? (item.textContent?.count ?? 0)
                return L10n.Clipboard.textPreview(count)
            }
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        switch item.kind {
        case .image:
            ZStack {
                theme.imageBackdropFill
                if let fileName = item.imageFileName, let imageURL {
                    let pixels = Int(min(2560, max(1440, ClipboardPanelController.maxPanelSize.width * displayScale)))
                    let size = ClipboardImageCache.Size.quickLook(pixels)
                        .fitting(width: item.imageWidth, height: item.imageHeight)
                    ClipboardImageView(fileName: fileName, url: imageURL, size: size) { image in
                        if let image {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFit()
                                .padding(16)
                        } else {
                            ProgressView()
                        }
                    }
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
                    Text(verbatim: currentPreview?.visibleText ?? item.textContent ?? "")
                        .font(trait == .code ? ClipboardType.mono(ClipboardType.bodySize) : ClipboardType.body())
                        .lineSpacing(5)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if item.isTextContentTruncated {
                    ClipboardTextPreviewNotice(preview: currentPreview, theme: theme) {
                        expandedID = item.id
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }
            }
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            KeycapLabel(key: "Space", theme: theme)
            Text(L10n.Clipboard.or)
                .font(ClipboardType.caption())
                .foregroundStyle(theme.tertiaryText)
            KeycapLabel(key: "Esc", theme: theme)
            Text(L10n.Clipboard.back)
                .font(ClipboardType.caption())
                .foregroundStyle(theme.tertiaryText)

            Spacer()

            if item.kind == .image {
                MinimalButton(title: L10n.Common.savePNG, systemImage: "square.and.arrow.down", style: .secondary, theme: theme) {
                    coordinator.saveClipboardImage(item)
                }
            }

            ClipboardSubmitButton(item: item, coordinator: coordinator, theme: theme)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

// MARK: - Keyboard Shortcuts Help Overlay

struct ClipboardShortcutsOverlay: View {
    let returnAction: ClipboardReturnAction
    let canPaste: Bool
    let canSubmitText: Bool
    let theme: ClipboardGlassTheme
    let onClose: () -> Void

    private var navigationItems: [(String, String)] {
        [
            ("↑ / ↓", L10n.Clipboard.selectItem),
            ("⌘↑ / ⌘↓", L10n.Clipboard.jump),
            ("PgUp / PgDn", L10n.Clipboard.page),
            ("Tab / ⇧Tab", L10n.Clipboard.switchFilter),
            ("⌘← / ⌘→", L10n.Clipboard.switchListFilter),
            ("⌘F", L10n.Clipboard.focusSearch),
            ("⌘A", L10n.Clipboard.selectAll),
            ("⌘C", L10n.Clipboard.copySelection),
            ("Esc", L10n.Clipboard.clearOrClose)
        ]
    }

    private var actionItems: [(String, String)] {
        let submitItems = canPaste
            ? [("↵", returnAction.title), ("⌘↵", returnAction.alternate.title)]
            : [("↵ / ⌘↵", returnAction.title)]
        let textItems = canSubmitText ? [("⇧↵", L10n.Clipboard.plainText(returnAction))] : []
        return submitItems + textItems + [
            ("⌘1 – ⌘9", L10n.Clipboard.byNumber(returnAction)),
            ("Space", L10n.Clipboard.inlineAction),
            ("⌘Y", L10n.Clipboard.quickLook),
            ("⌘P", L10n.Clipboard.togglePin),
            ("⌘E", L10n.Common.pinToScreen),
            ("⌘O", L10n.Clipboard.openItem),
            ("⌘⌫", L10n.Clipboard.deleteSelected),
            ("⌘Z", L10n.Clipboard.undoDelete),
            ("⌘/", L10n.Common.keyboardShortcuts)
        ]
    }

    var body: some View {
        ZStack {
            theme.scrim
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label(L10n.Common.keyboardShortcuts, systemImage: "keyboard")
                        .font(ClipboardType.body(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    MinimalIconButton(
                        systemImage: "xmark",
                        accessibilityTitle: L10n.Clipboard.closeShortcuts,
                        size: 24,
                        iconSize: 11,
                        theme: theme,
                        action: onClose
                    )
                }

                Rectangle().fill(theme.hairline).frame(height: 0.5)

                HStack(alignment: .top, spacing: 24) {
                    shortcutColumn(title: L10n.Clipboard.navigation, items: navigationItems)
                    shortcutColumn(title: L10n.Clipboard.actions, items: actionItems)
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
