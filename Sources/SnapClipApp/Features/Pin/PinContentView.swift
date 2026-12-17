import AppKit
import SnapClipCore
import SwiftUI

private struct PinToolbarFrameKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        if let next = nextValue() {
            value = next
        }
    }
}

struct PinContentView: View {
    let item: PinItem
    let state: PinWindowViewState
    let onCopy: () -> Void
    let onSelectText: () -> Void
    let onCopySelection: () -> Void
    let onSave: () -> Void
    let onRecognize: (VisionRecognitionMode) -> Void
    let onSetOpacity: (CGFloat) -> Void
    let onZoomIn: () -> Void
    let onZoomOut: () -> Void
    let onResetSize: () -> Void
    let onClose: () -> Void
    let onToolbarFrameChanged: (CGRect?) -> Void

    private let cachedImage: NSImage?
    private let isImagePin: Bool
    private let isCode: Bool
    @Environment(\.displayScale) private var displayScale

    init(
        item: PinItem,
        state: PinWindowViewState,
        onCopy: @escaping () -> Void,
        onSelectText: @escaping () -> Void,
        onCopySelection: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onRecognize: @escaping (VisionRecognitionMode) -> Void,
        onSetOpacity: @escaping (CGFloat) -> Void,
        onZoomIn: @escaping () -> Void,
        onZoomOut: @escaping () -> Void,
        onResetSize: @escaping () -> Void,
        onClose: @escaping () -> Void,
        onToolbarFrameChanged: @escaping (CGRect?) -> Void
    ) {
        self.item = item
        self.state = state
        self.onCopy = onCopy
        self.onSelectText = onSelectText
        self.onCopySelection = onCopySelection
        self.onSave = onSave
        self.onRecognize = onRecognize
        self.onSetOpacity = onSetOpacity
        self.onZoomIn = onZoomIn
        self.onZoomOut = onZoomOut
        self.onResetSize = onResetSize
        self.onClose = onClose
        self.onToolbarFrameChanged = onToolbarFrameChanged
        if case .text(let text) = item.content {
            self.isCode = OCRCodeLayout.isCode(text)
        } else {
            self.isCode = false
        }
        if item.needsNativePresentation, case .image(let data, _) = item.content {
            self.cachedImage = NSImage(data: data)
            self.isImagePin = true
        } else if let cgImage = item.image {
            self.cachedImage = NSImage(
                cgImage: cgImage,
                size: NSSize(width: cgImage.width, height: cgImage.height)
            )
            self.isImagePin = true
        } else {
            self.cachedImage = nil
            self.isImagePin = false
        }
    }

    private var cornerRadius: CGFloat {
        guard !isImagePin else { return 0 }
        let minSide = min(state.currentSize.width, state.currentSize.height)
        if minSide < 24 { return 0 }
        return min(10, max(5, minSide * 0.16))
    }

    private var highlightedHandle: PinResizeHandle? {
        state.activeResizeHandle ?? state.hoveredResizeHandle
    }

    private var showToolbar: Bool {
        state.isHovering && !state.isInteracting && PinWindowGeometry.fitsInlineControls(state.currentSize)
    }

    var body: some View {
        ZStack {
            contentBody
                .overlay(borderOverlay)
                .overlay(resizeAffordanceOverlay)

            if showToolbar {
                VStack {
                    HStack {
                        Spacer(minLength: 0)
                        hoverToolbar
                            .background(
                                GeometryReader { proxy in
                                    Color.clear.preference(
                                        key: PinToolbarFrameKey.self,
                                        value: proxy.frame(in: .named("pinRoot"))
                                    )
                                }
                            )
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .transition(.opacity)
                .onDisappear {
                    onToolbarFrameChanged(nil)
                }
            }

            if state.showZoomBadge && PinWindowGeometry.fitsInlineControls(state.currentSize) {
                zoomBadgeOverlay
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .coordinateSpace(name: "pinRoot")
        .help(PinWindowGeometry.fitsInlineControls(state.currentSize) ? "" : L10n.Pin.compactHelp)
        .onPreferenceChange(PinToolbarFrameKey.self) { rect in
            onToolbarFrameChanged(showToolbar ? rect : nil)
        }
        .contextMenu {
            if state.hasTextSelection {
                Button(L10n.Pin.copySelectedText) { onCopySelection() }
            }
            Button(state.hasTextSelection ? L10n.Clipboard.copyImage : L10n.Pin.copy) { onCopy() }
            if isImagePin {
                Button(L10n.Pin.savePNG) { onSave() }
                if state.liveTextEnabled {
                    Button(L10n.Pin.selectText) { onSelectText() }
                        .help(L10n.Pin.liveTextHelp)
                }
                Button(L10n.Common.recognizeText) { onRecognize(.text) }
                Button(L10n.Common.recognizeQR) { onRecognize(.qrCode) }
                Divider()
                Button(L10n.Pin.zoomIn) { onZoomIn() }
                Button(L10n.Pin.zoomOut) { onZoomOut() }
                Button(state.isScaled ? L10n.Pin.resetZoomFrom(state.zoomPercentageText) : L10n.Pin.resetZoom) {
                    onResetSize()
                }
            } else {
                Divider()
                Button(L10n.Pin.resetSize) { onResetSize() }
            }
            Divider()
            Menu(L10n.Pin.opacity) {
                opacityMenuButton(value: 1.0)
                opacityMenuButton(value: 0.85)
                opacityMenuButton(value: 0.65)
                opacityMenuButton(value: 0.45)
            }
            Divider()
            Button(L10n.Pin.closeHelp) { onClose() }
        }
    }

    @ViewBuilder
    private func opacityMenuButton(value: CGFloat) -> some View {
        let label = L10n.Pin.percentage(value)
        let isSelected = abs(state.opacity - value) < 0.02
        Button {
            onSetOpacity(value)
        } label: {
            if isSelected {
                Label(label, systemImage: "checkmark")
            } else {
                Text(label)
            }
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        switch item.content {
        case .image, .cgImage:
            if let nsImage = cachedImage {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transaction { transaction in
                        transaction.animation = nil
                    }
            } else {
                Color.secondary.opacity(0.2)
            }

        case .text(let text):
            ScrollView {
                Text(verbatim: text)
                    .font(.system(size: 13, design: isCode ? .monospaced : .default))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.ultraThickMaterial)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }

    private var borderOverlay: some View {
        let isHighlighted = state.isHovering || state.isResizing
        let strokeColor: Color = if state.isResizing {
            Color.accentColor
        } else if isHighlighted {
            Color.accentColor.opacity(0.82)
        } else {
            Color.primary.opacity(0.22)
        }

        let restingWidth: CGFloat = isImagePin ? 1 / displayScale : 1
        return RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(strokeColor, lineWidth: state.isResizing ? 2 : (isHighlighted ? 1.5 : restingWidth))
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private var resizeAffordanceOverlay: some View {
        if state.isHovering || state.isResizing, !state.isMoving {
            PinResizeCueOverlay(
                cornerRadius: cornerRadius,
                highlightedHandle: highlightedHandle,
                isResizing: state.isResizing
            )
            .allowsHitTesting(false)
        }
    }

    private var hoverToolbar: some View {
        ViewThatFits(in: .horizontal) {
            if isImagePin && state.isScaled {
                toolbarButtons(showZoom: true, showRecognition: true)
            }
            if isImagePin {
                toolbarButtons(showZoom: false, showRecognition: true)
            }
            // Both recognition commands remain available in the context menu.
            toolbarButtons(showZoom: false, showRecognition: false)
        }
    }

    private func toolbarButtons(showZoom: Bool, showRecognition: Bool) -> some View {
        let compact = state.currentSize.width < 176

        return HStack(spacing: compact ? 2 : 4) {
            if showZoom {
                Button(action: onResetSize) {
                    Text(state.zoomPercentageText)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .frame(height: 22)
                        .background(Color.white.opacity(0.14))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.Pin.resetZoomFrom(state.zoomPercentageText))
                .help(L10n.Pin.resetZoomHelp)
            }

            Button(action: state.hasTextSelection ? onCopySelection : onCopy) {
                Image(systemName: state.justCopied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(state.justCopied ? Color.green : Color.white)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.justCopied ? L10n.Common.copied : (state.hasTextSelection ? L10n.Pin.copySelectedText : L10n.Common.copy))
            .help(state.hasTextSelection ? L10n.Pin.copySelectedText : L10n.Pin.copy)

            if showRecognition {
                recognitionButton(.text, title: L10n.Common.recognizeText, symbol: "text.viewfinder")
                recognitionButton(.qrCode, title: L10n.Common.recognizeQR, symbol: "qrcode")
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.Pin.close)
            .help(L10n.Pin.closeHelp)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, compact ? 4 : 6)
        .padding(.vertical, 3)
        .background(.black.opacity(0.74))
        .overlay(
            Capsule()
                .strokeBorder(.white.opacity(0.16), lineWidth: 0.5)
        )
        .clipShape(Capsule())
        .fixedSize()
    }

    private func recognitionButton(_ mode: VisionRecognitionMode, title: String, symbol: String) -> some View {
        Button { onRecognize(mode) } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }

    private var zoomBadgeOverlay: some View {
        let showDimensions = state.currentSize.width >= 165
        let badgeText: String = if isImagePin {
            showDimensions ? "\(state.zoomPercentageText)　\(state.sizeText)" : state.zoomPercentageText
        } else {
            state.sizeText
        }

        return VStack {
            Spacer(minLength: 0)
            Text(badgeText)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(.black.opacity(0.78))
                .overlay(
                    Capsule()
                        .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                )
                .clipShape(Capsule())
        }
        .padding(.bottom, 10)
    }
}

/// Renders subtle corner/edge resize indicators inside the pin frame.
private struct PinResizeCueOverlay: View {
    let cornerRadius: CGFloat
    let highlightedHandle: PinResizeHandle?
    let isResizing: Bool

    var body: some View {
        Canvas { context, size in
            guard size.width >= 32, size.height >= 24 else { return }

            // Keep the bottom-right grip visible on hover.
            let bottomRightHighlighted = highlightedHandle == .bottomRight
            drawCornerGrip(
                in: &context,
                size: size,
                corner: .bottomRight,
                emphasized: bottomRightHighlighted
            )

            // When hovering or dragging any other corner/edge, highlight that specific handle.
            if let handle = highlightedHandle, handle != .bottomRight {
                if handle.isCorner {
                    drawCornerGrip(
                        in: &context,
                        size: size,
                        corner: handle,
                        emphasized: true
                    )
                } else {
                    drawEdgeGrip(in: &context, size: size, edge: handle)
                }
            }
        }
    }

    private func drawCornerGrip(
        in context: inout GraphicsContext,
        size: CGSize,
        corner: PinResizeHandle,
        emphasized: Bool
    ) {
        let inset: CGFloat = 4.5
        let rounded = cornerRadius > 0
        let arcRadius = max(4.5, cornerRadius - inset + 1.5)
        let length = arcRadius + (emphasized ? 7 : 5)
        let point = CGPoint(
            x: corner.affectsLeft ? inset : size.width - inset,
            y: corner.affectsTop ? inset : size.height - inset
        )
        let start = CGPoint(x: point.x + (corner.affectsLeft ? length : -length), y: point.y)
        let end = CGPoint(x: point.x, y: point.y + (corner.affectsTop ? length : -length))

        let path = Path { p in
            p.move(to: start)
            if rounded {
                p.addArc(tangent1End: point, tangent2End: end, radius: arcRadius)
            } else {
                p.addLine(to: point)
            }
            p.addLine(to: end)
        }

        let haloWidth: CGFloat = emphasized ? 4.8 : 4.0
        let coreWidth: CGFloat = emphasized ? 2.6 : 2.0
        let cap: CGLineCap = rounded ? .round : .square
        let style = StrokeStyle(lineWidth: haloWidth, lineCap: cap)
        let coreStyle = StrokeStyle(lineWidth: coreWidth, lineCap: cap)

        context.stroke(path, with: .color(.black.opacity(emphasized ? 0.52 : 0.38)), style: style)
        let coreColor: Color = emphasized
            ? (isResizing ? Color.accentColor : Color.white)
            : Color.white.opacity(0.86)
        context.stroke(path, with: .color(coreColor), style: coreStyle)
    }

    private func drawEdgeGrip(
        in context: inout GraphicsContext,
        size: CGSize,
        edge: PinResizeHandle
    ) {
        let inset: CGFloat = 4.5
        let barLength = min(28, max(12, min(size.width, size.height) * 0.22))

        let path = Path { p in
            switch edge {
            case .top:
                p.move(to: CGPoint(x: size.width / 2 - barLength / 2, y: inset))
                p.addLine(to: CGPoint(x: size.width / 2 + barLength / 2, y: inset))
            case .bottom:
                p.move(to: CGPoint(x: size.width / 2 - barLength / 2, y: size.height - inset))
                p.addLine(to: CGPoint(x: size.width / 2 + barLength / 2, y: size.height - inset))
            case .left:
                p.move(to: CGPoint(x: inset, y: size.height / 2 - barLength / 2))
                p.addLine(to: CGPoint(x: inset, y: size.height / 2 + barLength / 2))
            case .right:
                p.move(to: CGPoint(x: size.width - inset, y: size.height / 2 - barLength / 2))
                p.addLine(to: CGPoint(x: size.width - inset, y: size.height / 2 + barLength / 2))
            default:
                break
            }
        }

        context.stroke(
            path,
            with: .color(.black.opacity(0.45)),
            style: StrokeStyle(lineWidth: 4.6, lineCap: .round)
        )
        context.stroke(
            path,
            with: .color(isResizing ? Color.accentColor : Color.white),
            style: StrokeStyle(lineWidth: 2.4, lineCap: .round)
        )
    }
}
