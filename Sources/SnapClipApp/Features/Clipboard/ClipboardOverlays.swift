import AppKit
import SnapClipCore
import SwiftUI

struct ClipboardClearConfirmation: View {
    let count: Int
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "trash")
                .font(.system(size: 28))
                .foregroundStyle(.red)
                .accessibilityHidden(true)
            Text(L10n.Settings.confirmClear(count))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(L10n.Clipboard.clearUnpinnedScope)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(action: onCancel) {
                    Text(L10n.Common.cancel).frame(minWidth: 88)
                }
                .keyboardShortcut(.cancelAction)
                Button(role: .destructive, action: onConfirm) {
                    Text(L10n.Settings.clear).frame(minWidth: 88)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
            .controlSize(.large)
            .padding(.top, 8)
        }
        .multilineTextAlignment(.center)
        .padding(22)
        .frame(width: 338)
        .fixedSize(horizontal: false, vertical: true)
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

            if item.kind == .image {
                MinimalIconButton(
                    systemImage: "square.and.arrow.down", accessibilityTitle: L10n.Common.savePNG,
                    size: 25, iconSize: 13, theme: theme
                ) { coordinator.saveClipboardImage(item) }
            }
            let action = coordinator.effectiveClipboardReturnAction
            ClipboardSubmitButton(title: L10n.Clipboard.submit(action, kind: item.kind), theme: theme) {
                coordinator.performClipboardReturnAction(item)
            }
            .help(action == .copy ? L10n.Clipboard.copyAndClose : action.title)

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

}

// MARK: - Keyboard Shortcuts

struct ClipboardShortcutsOverlay: View {
    let returnAction: ClipboardReturnAction
    let canPaste: Bool
    let theme: ClipboardGlassTheme
    let onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear.contentShape(Rectangle()).onTapGesture(perform: onClose)

            VStack(spacing: 0) {
                HStack(spacing: 7) {
                    Image(systemName: "keyboard")
                        .foregroundStyle(theme.secondaryText)
                    Text(L10n.Common.keyboardShortcuts)
                        .font(ClipboardType.body(.semibold))
                    Spacer()
                    MinimalIconButton(
                        systemImage: "xmark.circle.fill", accessibilityTitle: L10n.Clipboard.closeShortcuts,
                        size: 22, iconSize: 15, theme: theme, action: onClose
                    )
                }
                .frame(height: 38)
                theme.hairline.frame(height: 0.5)
                VStack(spacing: 0) {
                    shortcut("↑ ↓", L10n.Clipboard.selectItem)
                    shortcut("↵", actionTitle(returnAction))
                    shortcut("⌘↵", canPaste ? actionTitle(returnAction.alternate) : L10n.Settings.copyOnlyForNow)
                    shortcut("⌘P", L10n.Common.pinToScreen)
                    shortcut("Space", L10n.Clipboard.inlineAction)
                    shortcut("⌘⌫", L10n.Clipboard.deleteItem)
                    shortcut("Tab", L10n.Clipboard.switchFilter)
                    shortcut("⌘1–⌘9", returnAction == .copy ? L10n.Clipboard.copyByNumber : L10n.Clipboard.pasteByNumber)
                }
                .padding(.top, 7)
                theme.hairline.frame(height: 0.5).padding(.vertical, 4)
                VStack(spacing: 0) {
                    shortcut("⌘Y", L10n.Clipboard.quickLook)
                    shortcut("⇧Space", L10n.Clipboard.insertSpace)
                    shortcut("⌘Z", L10n.Clipboard.undo)
                    shortcut("Esc", L10n.Clipboard.backOrClose)
                }
                .padding(.bottom, 7)
                theme.hairline.frame(height: 0.5)
                Text(L10n.Clipboard.deleteInSearch)
                    .font(ClipboardType.caption())
                    .foregroundStyle(theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 9)
            }
            .padding(.horizontal, 14)
            .frame(width: 276)
            .background {
                let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
                Group {
                    if theme.reduceTransparency {
                        shape.fill(Color(nsColor: .controlBackgroundColor))
                    } else {
                        shape.fill(.regularMaterial)
                    }
                }
                .shadow(color: .black.opacity(theme.isDark ? 0.45 : 0.19), radius: 15, y: 7)
                .overlay(shape.strokeBorder(theme.modalBorder, lineWidth: 0.5))
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .padding(.trailing, 12)
            .padding(.top, 46)
        }
    }

    private func actionTitle(_ action: ClipboardReturnAction) -> String {
        action == .copy ? L10n.Clipboard.copyAndClose : action.title
    }

    private func shortcut(_ key: String, _ title: String) -> some View {
        HStack(spacing: 7) {
            Text(title)
                .font(ClipboardType.callout())
            Spacer()
            KeycapLabel(key: key, theme: theme)
        }
        .frame(height: 24)
        .accessibilityElement(children: .combine)
    }
}
