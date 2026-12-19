import AppKit
import SnapClipCore
import SwiftUI

/// Stay in the nonactivating history panel. A separate key window would dismiss
/// history and lose its search, scroll position and original paste destination.
struct ClipboardRecognitionPopover: View {
    let item: ClipboardItem
    let mode: VisionRecognitionMode
    let query: String
    let anchor: Anchor<CGRect>?
    let coordinator: AppCoordinator
    let theme: ClipboardGlassTheme
    let onShowToast: @MainActor (String) -> Void

    @Environment(ClipboardPanelState.self) private var panelState
    @State private var text: String?
    @State private var readFailed = false
    @State private var editing = false
    @State private var selection = NSRange()
    @State private var codeListHeight: CGFloat = 161

    private var isText: Bool { mode == .text }
    private var codes: [String] { item.detectedQRCodes }
    private let headerHeight: CGFloat = 46
    private let footerHeight: CGFloat = 48

    private var surface: AnyShapeStyle {
        theme.reduceTransparency ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.thickMaterial)
    }

    var body: some View {
        GeometryReader { geometry in
            let bounds = geometry.size
            let source = anchor.map { geometry[$0] } ?? CGRect(x: bounds.width / 2, y: 64, width: 0, height: 0)
            let below = bounds.height - source.maxY - 25
            let above = source.minY - 25
            let preferredHeight = headerHeight + footerHeight + (isText ? 132 : codeListHeight)
            let opensDown = below >= preferredHeight || below >= above
            let width = min(380, bounds.width - 24)
            let height = min(preferredHeight, max(below, above))
            let x = min(max(source.midX, 12 + width / 2), bounds.width - 12 - width / 2)
            let y = opensDown ? source.maxY + 13 + height / 2 : source.minY - 13 - height / 2
            let shape = RecognitionBubble(tip: source.midX - x + width / 2, opensDown: opensDown)

            Color.clear.contentShape(Rectangle()).onTapGesture(perform: close)
            VStack(spacing: 0) {
                header
                results
                footer
            }
            .frame(width: width, height: height)
            .background {
                shape.fill(surface)
                    .shadow(color: .black.opacity(theme.isDark ? 0.45 : 0.19), radius: 15, y: 7)
                    .shadow(color: .black.opacity(0.09), radius: 2, y: 1)
                    .overlay(shape.stroke(theme.modalBorder, lineWidth: theme.increasedContrast ? 1 : 0.5))
            }
            .contentShape(Rectangle())
            .position(x: x, y: y)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
        .task {
            guard isText else { return }
            let result = await coordinator.store.loadOCRText(for: item)
            guard !Task.isCancelled else { return }
            text = result
            readFailed = result == nil
        }
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: isText ? "text.viewfinder" : "qrcode")
                .foregroundStyle(theme.secondaryText)
            Text(isText ? L10n.Clipboard.recognizedText : L10n.Clipboard.qrCodes)
                .font(.system(size: 15, weight: .semibold))
            if let text {
                Text(L10n.Clipboard.characterCount(ClipboardItem.recognizedCharacterCount(text)))
                    .font(ClipboardType.caption()).foregroundStyle(theme.secondaryText)
            } else if !isText {
                Text(L10n.Clipboard.itemCount(codes.count))
                    .font(ClipboardType.caption()).foregroundStyle(theme.secondaryText)
            }
            Spacer()
            options
            MinimalIconButton(
                systemImage: "xmark", accessibilityTitle: L10n.Vision.close,
                size: 22, iconSize: 12, theme: theme, action: close
            )
        }
        .padding(.horizontal, 14)
        .frame(height: headerHeight)
    }

    private var options: some View {
        MinimalMenuButton(
            systemImage: "ellipsis.circle", accessibilityTitle: L10n.Clipboard.recognitionOptions,
            size: 22, iconSize: 14, theme: theme
        ) {
            Button {
                close()
                coordinator.recognizeClipboardItemInline(item, mode: mode)
            } label: {
                Label(L10n.Clipboard.rescan, systemImage: "arrow.clockwise")
            }
            Divider()
            Button(role: .destructive) {
                close()
                Task { @MainActor in
                    let cleared = await coordinator.clearVisionMetadata(for: item, mode: mode)
                    onShowToast(cleared ? L10n.Clipboard.resultsCleared : L10n.Clipboard.resultsUpdateFailed)
                }
            } label: {
                Label(L10n.Clipboard.clearResults, systemImage: "trash")
            }
        }
    }

    private var results: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let tint = Color(nsColor: .textBackgroundColor).opacity(theme.reduceTransparency ? 1 : 0.4)
        return Group {
            if isText { textContent } else { codeList }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(tint)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                editing ? Color.accentColor.opacity(0.5) : theme.modalBorder,
                lineWidth: editing || theme.increasedContrast ? 1 : 0.5
            )
            .allowsHitTesting(false)
        }
        .padding(.horizontal, 14)
    }

    @ViewBuilder
    private var textContent: some View {
        if let draft = Binding($text) {
            ClipboardRecognitionTextView(text: draft, selection: $selection, query: query, editing: editing)
        } else if readFailed {
            Text(L10n.Clipboard.textUnreadable).foregroundStyle(theme.secondaryText)
        } else {
            ProgressView().controlSize(.small)
        }
    }

    private var codeList: some View {
        let firstMatch = codes.firstIndex { !ClipboardSearchHighlighter.matchRanges(of: query, in: $0).isEmpty }
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(codes.indices, id: \.self) { index in
                        let code = codes[index]
                        if index > 0 { Divider() }
                        HStack(alignment: .top, spacing: 8) {
                            DetailText(text: code, query: query, anchor: index == firstMatch)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if codes.count > 1 {
                                openButton(for: code)
                                MinimalIconButton(
                                    systemImage: ClipboardGlyph.copy, accessibilityTitle: L10n.Vision.copyItem,
                                    size: 24, theme: theme
                                ) { copy(code) }
                            }
                        }
                        .padding(.vertical, 10)
                    }
                }
                .padding(.horizontal, 15)
                .coordinateSpace(name: DetailMatchAnchor.content)
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height in
                    codeListHeight = min(161, max(48, height))
                }
            }
            .onPreferenceChange(DetailMatchPosition.self) { point in
                if point != nil { proxy.scrollTo(DetailMatchAnchor.first, anchor: .center) }
            }
        }
    }

    @ViewBuilder
    private func openButton(for code: String) -> some View {
        if let url = ClipboardDetailPane.openableURL(from: code) {
            Button(L10n.Clipboard.open, systemImage: "arrow.up.right") {
                if !NSWorkspace.shared.open(url) { onShowToast(L10n.Vision.openFailed) }
            }
            .buttonStyle(ClipboardDetailButtonStyle(theme: theme))
        }
    }

    private var selectedText: String? {
        guard selection.length > 0, let text, let range = Range(selection, in: text) else { return nil }
        return String(text[range])
    }

    private var footer: some View {
        let title = selection.length > 0 ? L10n.Clipboard.copySelection :
            (!isText && codes.count == 1 ? L10n.Common.copy : L10n.Clipboard.copyAll)
        let hasText = text?.allSatisfy(\.isWhitespace) == false
        return HStack(spacing: 6) {
            if isText {
                Button {
                    editing.toggle()
                } label: {
                    Label(editing ? L10n.Clipboard.finishEditing : L10n.Clipboard.editText,
                          systemImage: editing ? "checkmark" : "square.and.pencil")
                }
                .disabled(text == nil)
                .help(L10n.Clipboard.temporaryEdit)
                .accessibilityLabel(editing ? L10n.Clipboard.finishEditing : L10n.Clipboard.editResults)
            } else if codes.count == 1, let code = codes.first {
                openButton(for: code)
            }
            Spacer(minLength: 0)
            if isText {
                Button(L10n.Common.pinToScreen, systemImage: ClipboardGlyph.pinToScreen) {
                    guard let text else { return }
                    coordinator.pinTextToScreen(text)
                    onShowToast(L10n.Common.pinnedToScreen)
                }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(!hasText)
                .help(L10n.Clipboard.pinText)
                .accessibilityLabel(L10n.Clipboard.pinText)
            }
            Button(title, systemImage: ClipboardGlyph.copy) {
                if isText {
                    if let payload = selectedText ?? text { copy(payload) }
                } else {
                    copy(item.qrCodePayload)
                }
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(isText ? !hasText : codes.isEmpty)
        }
        .buttonStyle(ClipboardDetailButtonStyle(theme: theme))
        .padding(.horizontal, 10)
        .frame(height: footerHeight)
    }

    private func copy(_ payload: String) {
        let success = coordinator.copyTextToClipboard(payload)
        let message = isText ? L10n.Feedback.recognizedTextCopied : L10n.Clipboard.copiedQR
        onShowToast(success ? message : L10n.Common.copyFailed)
    }

    private func close() {
        panelState.recognitionMode = nil
    }
}

private struct RecognitionBubble: Shape {
    let tip: CGFloat
    let opensDown: Bool

    func path(in rect: CGRect) -> Path {
        let x = min(max(30, tip), rect.width - 30)
        let w = rect.width
        let h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: 16, y: 0))
        path.addLine(to: CGPoint(x: x - 14, y: 0))
        path.addCurve(to: CGPoint(x: x, y: -9), control1: CGPoint(x: x - 7, y: 0), control2: CGPoint(x: x - 4, y: -9))
        path.addCurve(to: CGPoint(x: x + 14, y: 0), control1: CGPoint(x: x + 4, y: -9), control2: CGPoint(x: x + 7, y: 0))
        path.addLine(to: CGPoint(x: w - 16, y: 0))
        path.addQuadCurve(to: CGPoint(x: w, y: 16), control: CGPoint(x: w, y: 0))
        path.addLine(to: CGPoint(x: w, y: h - 16))
        path.addQuadCurve(to: CGPoint(x: w - 16, y: h), control: CGPoint(x: w, y: h))
        path.addLine(to: CGPoint(x: 16, y: h))
        path.addQuadCurve(to: CGPoint(x: 0, y: h - 16), control: CGPoint(x: 0, y: h))
        path.addLine(to: CGPoint(x: 0, y: 16))
        path.addQuadCurve(to: CGPoint(x: 16, y: 0), control: .zero)
        path.closeSubpath()
        return opensDown ? path : path.applying(CGAffineTransform(translationX: 0, y: h).scaledBy(x: 1, y: -1))
    }
}
