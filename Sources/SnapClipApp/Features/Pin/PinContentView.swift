import AppKit
import SnapClipCore
import SwiftUI

struct PinContentView: View {
    let item: PinItem
    let onCopy: () -> Void
    let onOCR: () -> Void
    let onSetOpacity: (CGFloat) -> Void
    let onResetSize: () -> Void
    let onClose: () -> Void

    private let cachedImage: NSImage?
    @State private var isHovering = false

    init(
        item: PinItem,
        onCopy: @escaping () -> Void,
        onOCR: @escaping () -> Void,
        onSetOpacity: @escaping (CGFloat) -> Void,
        onResetSize: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.item = item
        self.onCopy = onCopy
        self.onOCR = onOCR
        self.onSetOpacity = onSetOpacity
        self.onResetSize = onResetSize
        self.onClose = onClose
        if case .image(let data, _) = item.content {
            self.cachedImage = NSImage(data: data)
        } else {
            self.cachedImage = nil
        }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            contentBody
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(isHovering ? Color.accentColor : Color.primary.opacity(0.22), lineWidth: isHovering ? 2 : 1)
                )

            if isHovering {
                hoverToolbar
                    .padding(8)
                    .transition(.opacity)
            }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovering = hovering
            }
        }
        .contextMenu {
            Button("复制") { onCopy() }
            if case .image = item.content {
                Button("端侧识别 (OCR / 二维码)") { onOCR() }
            }
            Divider()
            Menu("透明度") {
                Button("100%") { onSetOpacity(1.0) }
                Button("85%") { onSetOpacity(0.85) }
                Button("65%") { onSetOpacity(0.65) }
                Button("45%") { onSetOpacity(0.45) }
            }
            Button("重置缩放") { onResetSize() }
            Divider()
            Button("关闭贴图 (Esc)") { onClose() }
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        switch item.content {
        case .image:
            if let nsImage = cachedImage {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color.secondary.opacity(0.2)
            }

        case .text(let text):
            ScrollView {
                Text(text)
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.ultraThickMaterial)
        }
    }

    private var hoverToolbar: some View {
        HStack(spacing: 4) {
            Button(action: onCopy) {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("复制")

            if case .image = item.content {
                Button(action: onOCR) {
                    Image(systemName: "text.viewfinder")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("OCR / 二维码识别")
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("关闭贴图")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.black.opacity(0.72))
        .clipShape(Capsule())
    }
}
