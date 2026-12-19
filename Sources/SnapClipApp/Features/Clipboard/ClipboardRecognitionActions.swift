import SnapClipCore
import SwiftUI

/// Only the active result contributes an anchor. Resolving it at the panel level
/// keeps the popover out of the scrolling list's clipping and layout.
struct ClipboardRecognitionAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

struct ClipboardRecognitionActions: View {
    let item: ClipboardItem
    let coordinator: AppCoordinator
    let theme: ClipboardGlassTheme
    let onShowToast: @MainActor (String) -> Void
    let isActive: @MainActor () -> Bool

    @Environment(ClipboardPanelState.self) private var panelState
    @State private var previewCount: Int?
    @State private var pending: Request?

    private struct Request {
        let id: UUID
        let mode: VisionRecognitionMode
        let presentation: Int
    }

    private var store: ClipboardStore { coordinator.store }

    private var previewRevision: Int? {
        item.isOCRTextTruncated && panelState.isPresented ? store.revision : nil
    }

    private var textSummary: String? {
        guard item.hasOCRText else { return nil }
        let count = item.isOCRTextTruncated ? previewCount : item.ocrText.map(ClipboardItem.recognizedCharacterCount)
        return count.map(L10n.Clipboard.recognizedCharacters) ?? L10n.Clipboard.textDetected
    }

    private var canPresent: Bool {
        panelState.isPresented && !panelState.isSearchFocused && !panelState.isShowingQuickLook &&
            !panelState.isShowingShortcutsHelp && panelState.confirmation == nil && panelState.recognitionMode == nil
    }

    var body: some View {
        HStack(spacing: 6) {
            action(.text, summary: textSummary)
            action(.qrCode, summary: item.hasQRCodes ? L10n.Clipboard.qrCount(item.detectedQRCodes.count) : nil)
        }
        .padding(.leading, -5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear { pending = nil }
        .onChange(of: panelState.searchQuery) { pending = nil }
        .onChange(of: canPresent) { _, allowed in
            if !allowed { pending = nil }
        }
        .task(id: previewRevision) {
            previewCount = nil
            // The resident summary may hold just 128 characters. Never report a
            // prefix length as the total or load unbounded text just to count it.
            guard let revision = previewRevision,
                  let preview = await store.loadPreview(for: item), !preview.truncated,
                  !Task.isCancelled, store.revision == revision else { return }
            previewCount = ClipboardItem.recognizedCharacterCount(preview.text)
        }
    }

    private func action(_ mode: VisionRecognitionMode, summary: String?) -> some View {
        let state = coordinator.inlineState(for: item.id, mode: mode)
        let busy = state == .recognizing
        let text = mode == .text
        let title = text ? L10n.Common.recognizeText : L10n.Common.recognizeQR
        let viewTitle = text ? L10n.Clipboard.viewText : L10n.Clipboard.viewQR
        let busyTitle = text ? L10n.Vision.recognizingText : L10n.Vision.recognizingQRCode
        let label = busy ? busyTitle : (summary == nil ? title : viewTitle)

        return Button {
            panelState.focusList()
            if summary != nil {
                pending = nil
                panelState.recognitionMode = mode
            } else {
                pending = Request(id: item.id, mode: mode, presentation: panelState.presentationToken)
                coordinator.recognizeClipboardItemInline(item, mode: mode)
            }
        } label: {
            HStack(spacing: 5) {
                Group {
                    if busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: text ? "text.viewfinder" : "qrcode")
                            .resizable().scaledToFit()
                    }
                }
                .frame(width: 14, height: 14)
                .accessibilityHidden(true)
                Text(title)
            }
        }
        .buttonStyle(ClipboardDetailButtonStyle(theme: theme))
        .disabled(busy)
        .anchorPreference(key: ClipboardRecognitionAnchor.self, value: .bounds) {
            panelState.recognitionMode == mode ? $0 : nil
        }
        .help(summary.map { "\(label)　\($0)" } ?? label)
        .accessibilityLabel(label)
        .accessibilityValue(summary ?? "")
        .contextMenu {
            if summary != nil && !busy { copyResult(mode) }
        }
        .onChange(of: state) { _, value in
            switch value {
            case .empty, .failed:
                if pending?.mode == mode { pending = nil }
                guard panelState.isPresented, isActive() else { return }
                if case .failed(let message) = value {
                    onShowToast(message)
                } else {
                    onShowToast(text ? L10n.Vision.emptyText : L10n.Vision.emptyQR)
                }
            case .idle, .recognizing: break
            }
        }
        // The store revision and the scanner's idle state can arrive in either
        // order. Indexing, rescanning and results from an old panel never open UI.
        .onChange(of: summary != nil && state == .idle) { _, ready in
            guard ready, let request = pending, request.mode == mode else { return }
            pending = nil
            guard request.id == item.id, request.presentation == panelState.presentationToken,
                  canPresent, isActive() else { return }
            panelState.recognitionMode = mode
        }
    }

    private func copyResult(_ mode: VisionRecognitionMode) -> some View {
        let title = mode == .text ? L10n.Clipboard.copyText :
            (item.detectedQRCodes.count > 1 ? L10n.Vision.copyAllQRCodes : L10n.Vision.copyQRCode)
        return Button {
            if mode == .text {
                coordinator.copyRecognizedText(item, onResult: onShowToast)
            } else {
                let copied = coordinator.copyTextToClipboard(item.qrCodePayload)
                onShowToast(copied ? L10n.Clipboard.copiedQR : L10n.Common.copyFailed)
            }
        } label: {
            Label(title, systemImage: ClipboardGlyph.copy)
        }
    }
}

struct ClipboardDetailButtonStyle: ButtonStyle {
    let theme: ClipboardGlassTheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let highlighted = isEnabled && (isHovered || configuration.isPressed)
        let normal = theme.isDark ? theme.secondaryText : Color(red: 68 / 255, green: 83 / 255, blue: 100 / 255)
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(highlighted || theme.increasedContrast ? Color.primary : normal)
            .padding(.horizontal, 5)
            .frame(height: 24)
            .fixedSize()
            .background(highlighted ? theme.subtleSurfaceHover : Color.clear, in: shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.6)
            .contentShape(shape)
            .onHover { isHovered = $0 }
    }
}
