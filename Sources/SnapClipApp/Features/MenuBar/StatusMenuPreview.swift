import AppKit
import SnapClipCore
import SwiftUI

/// The menu keeps mouse and keyboard tracking while a read-only preview sits alongside it.
@MainActor
final class StatusMenuPreview {
    private var pending: Task<Void, Never>?
    private var panel: NSPanel?

    func schedule(for row: NSMenuItem, id: UUID, store: ClipboardStore) {
        pending = Task { [weak self, weak row] in
            do {
                try await Task.sleep(for: .milliseconds(320))
            } catch { return }
            guard let row, let menu = row.menu, menu.highlightedItem === row,
                  let item = store.items.first(where: { $0.id == id }) else { return }

            var text = ""
            var image: NSImage?
            if item.kind == .image {
                if let name = item.imageFileName, let url = store.imageURL(for: item) {
                    let size = ClipboardImageCache.Size.preview.fitting(width: item.imageWidth, height: item.imageHeight)
                    image = await ClipboardImageCache.shared.image(for: .init(fileName: name, size: size), url: url)
                }
            } else if let preview = await store.loadPreview(for: item) {
                text = item.menuDetailText(preview.text, truncated: preview.truncated)
            }

            guard !Task.isCancelled, menu.highlightedItem === row,
                  store.items.contains(where: { $0.id == id }) else { return }
            let content = MenuDetailView(item: item, text: text, image: image)
            self?.present(content, row: row.accessibilityFrame(), menu: menu.accessibilityFrame())
        }
    }

    func hide() {
        pending?.cancel()
        pending = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    private func present(_ content: MenuDetailView, row: NSRect, menu: NSRect) {
        let anchor = row.isEmpty ? menu : row
        let center = NSPoint(x: anchor.midX, y: anchor.midY)
        guard !anchor.isEmpty, let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) else { return }
        let hosting = NSHostingView(rootView: content)
        let size = hosting.fittingSize
        guard let frame = Self.frame(size: size, menu: menu.isEmpty ? anchor : menu, rowY: center.y,
                                     visible: screen.visibleFrame) else { return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.contentView = hosting
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }

    static func frame(size: NSSize, menu: NSRect, rowY: CGFloat, visible: NSRect) -> NSRect? {
        let gap: CGFloat = 8
        let area = visible.insetBy(dx: gap, dy: gap)
        guard size.width <= area.width, size.height <= area.height else { return nil }
        let y = min(max(area.minY, rowY - size.height / 2), area.maxY - size.height)
        let x = min(max(area.minX, menu.midX - size.width / 2), area.maxX - size.width)
        let origins = [
            NSPoint(x: menu.maxX + gap, y: y),
            NSPoint(x: menu.minX - gap - size.width, y: y),
            NSPoint(x: x, y: menu.minY - gap - size.height),
            NSPoint(x: x, y: menu.maxY + gap)
        ]
        return origins.lazy.map { NSRect(origin: $0, size: size) }.first { area.contains($0) }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.animationBehavior = .none
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        return panel
    }
}

private struct MenuDetailView: View {
    let item: ClipboardItem
    let text: String
    let image: NSImage?

    private func heading(for preview: ClipboardItem.MenuPreview) -> String {
        if item.kind == .image { return preview.summary }
        if preview.isCode { return L10n.Common.code }
        if preview.color != nil { return L10n.Common.color }
        return item.kind.displayName
    }

    var body: some View {
        let preview = item.menuPreview
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: preview.symbolName)
                Text(heading(for: preview))
                    .fontWeight(.medium)
                    .fixedSize()
                Spacer(minLength: 4)
                if let source = item.sourceAppName {
                    Text(verbatim: source).lineLimit(1)
                }
                Text(item.updatedAt, format: L10n.shortDateTime)
                    .monospacedDigit().fixedSize()
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)

            if let image {
                Image(nsImage: image)
                    .resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else if let color = preview.color {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.separator))
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(color.hexString)
                        Text(color.rgbString).foregroundStyle(.secondary)
                    }
                    .font(.system(size: 13, design: .monospaced))
                }
            } else if !text.isEmpty {
                Text(verbatim: text)
                    .font(.system(size: 13, design: preview.isCode ? .monospaced : .default))
                    .lineSpacing(2)
                    .lineLimit(10)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L10n.Menu.previewUnavailable).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 320, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: shape)
        .overlay(shape.strokeBorder(.separator, lineWidth: 0.5))
    }
}
