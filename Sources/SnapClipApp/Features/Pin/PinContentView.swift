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

    init(
        item: PinItem,
        state: PinWindowViewState,
        onCopy: @escaping () -> Void,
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
        self.onSave = onSave
        self.onRecognize = onRecognize
        self.onSetOpacity = onSetOpacity
        self.onZoomIn = onZoomIn
        self.onZoomOut = onZoomOut
        self.onResetSize = onResetSize
        self.onClose = onClose
        self.onToolbarFrameChanged = onToolbarFrameChanged
        switch item.content {
        case .image(let data, _):
            self.cachedImage = NSImage(data: data)
            self.isImagePin = true
        case .cgImage(let cgImage):
            self.cachedImage = NSImage(
                cgImage: cgImage,
                size: NSSize(width: cgImage.width, height: cgImage.height)
            )
            self.isImagePin = true
        case .text:
            self.cachedImage = nil
            self.isImagePin = false
        }
    }

    private var cornerRadius: CGFloat {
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
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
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
            Button(L10n.Pin.copy) { onCopy() }
            if isImagePin {
                Button(L10n.Pin.savePNG) { onSave() }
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
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.ultraThickMaterial)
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

        return RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(strokeColor, lineWidth: state.isResizing ? 2 : (isHighlighted ? 1.5 : 1))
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

            Button(action: onCopy) {
                Image(systemName: state.justCopied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(state.justCopied ? Color.green : Color.white)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.justCopied ? L10n.Common.copied : L10n.Common.copy)
            .help(L10n.Pin.copy)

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

            // Always show a subtle bottom-right resize arc on hover so the affordance is discoverable.
            let bottomRightHighlighted = highlightedHandle == .bottomRight
            drawCornerArc(
                in: &context,
                size: size,
                corner: .bottomRight,
                radius: cornerRadius,
                emphasized: bottomRightHighlighted
            )

            // When hovering or dragging any other corner/edge, highlight that specific handle.
            if let handle = highlightedHandle, handle != .bottomRight {
                if handle.isCorner {
                    drawCornerArc(
                        in: &context,
                        size: size,
                        corner: handle,
                        radius: cornerRadius,
                        emphasized: true
                    )
                } else {
                    drawEdgeGrip(in: &context, size: size, edge: handle)
                }
            }
        }
    }

    private func drawCornerArc(
        in context: inout GraphicsContext,
        size: CGSize,
        corner: PinResizeHandle,
        radius: CGFloat,
        emphasized: Bool
    ) {
        let inset: CGFloat = 4.5
        let arcRadius = max(4.5, radius - inset + 1.5)
        let armLength: CGFloat = emphasized ? 7 : 5

        let path = Path { p in
            switch corner {
            case .bottomRight:
                let cx = size.width - inset - arcRadius
                let cy = size.height - inset - arcRadius
                p.move(to: CGPoint(x: size.width - inset, y: cy - armLength))
                p.addLine(to: CGPoint(x: size.width - inset, y: cy))
                p.addArc(
                    center: CGPoint(x: cx, y: cy),
                    radius: arcRadius,
                    startAngle: .degrees(0),
                    endAngle: .degrees(90),
                    clockwise: false
                )
                p.addLine(to: CGPoint(x: cx - armLength, y: size.height - inset))

            case .bottomLeft:
                let cx = inset + arcRadius
                let cy = size.height - inset - arcRadius
                p.move(to: CGPoint(x: cx + armLength, y: size.height - inset))
                p.addLine(to: CGPoint(x: cx, y: size.height - inset))
                p.addArc(
                    center: CGPoint(x: cx, y: cy),
                    radius: arcRadius,
                    startAngle: .degrees(90),
                    endAngle: .degrees(180),
                    clockwise: false
                )
                p.addLine(to: CGPoint(x: inset, y: cy - armLength))

            case .topLeft:
                let cx = inset + arcRadius
                let cy = inset + arcRadius
                p.move(to: CGPoint(x: inset, y: cy + armLength))
                p.addLine(to: CGPoint(x: inset, y: cy))
                p.addArc(
                    center: CGPoint(x: cx, y: cy),
                    radius: arcRadius,
                    startAngle: .degrees(180),
                    endAngle: .degrees(270),
                    clockwise: false
                )
                p.addLine(to: CGPoint(x: cx + armLength, y: inset))

            case .topRight:
                let cx = size.width - inset - arcRadius
                let cy = inset + arcRadius
                p.move(to: CGPoint(x: cx - armLength, y: inset))
                p.addLine(to: CGPoint(x: cx, y: inset))
                p.addArc(
                    center: CGPoint(x: cx, y: cy),
                    radius: arcRadius,
                    startAngle: .degrees(270),
                    endAngle: .degrees(360),
                    clockwise: false
                )
                p.addLine(to: CGPoint(x: size.width - inset, y: cy + armLength))

            default:
                break
            }
        }

        let haloWidth: CGFloat = emphasized ? 4.8 : 4.0
        let coreWidth: CGFloat = emphasized ? 2.6 : 2.0
        let style = StrokeStyle(lineWidth: haloWidth, lineCap: .round, lineJoin: .round)
        let coreStyle = StrokeStyle(lineWidth: coreWidth, lineCap: .round, lineJoin: .round)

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
