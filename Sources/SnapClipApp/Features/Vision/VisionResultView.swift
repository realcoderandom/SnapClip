import AppKit
import SnapClipCore
import SwiftUI

struct VisionResultView: View {
    let session: VisionResultSession
    let onDismiss: () -> Void
    let onRecapture: () -> Void
    let onCopy: (String) -> Bool
    let onPin: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label(L10n.Vision.title, systemImage: "text.viewfinder")
                    .font(.system(size: 13.5, weight: .semibold))
                if case .result(let result) = session.state {
                    Text(result.processingTimeMs > 0 ? L10n.Vision.duration(result.processingTimeMs) : L10n.Vision.cached)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(L10n.Vision.close)
                .help(L10n.Vision.closeHelp)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            Divider()
            content
                .id(session.requestID)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12))
        )
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var content: some View {
        switch session.state {
        case .loading:
            VStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(L10n.Vision.recognizing).foregroundStyle(.secondary)
                Button(L10n.Common.cancel, action: onDismiss)
            }
        case .failure(let message):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title)
                    .foregroundStyle(.orange)
                Text(message).multilineTextAlignment(.center)
                HStack {
                    Button(L10n.Capture.reselect, action: onRecapture)
                    Button(L10n.Common.retry, action: session.retry)
                        .buttonStyle(.borderedProminent)
                }
            }
        case .result(let result):
            if result.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.title)
                        .foregroundStyle(.secondary)
                    Text(L10n.Vision.empty)
                    Button(L10n.Capture.reselect, action: onRecapture)
                        .buttonStyle(.borderedProminent)
                }
            } else {
                VisionOutputView(session: session, result: result, onCopy: onCopy, onPin: onPin)
            }
        }
    }
}

private struct VisionOutputView: View {
    @Bindable var session: VisionResultSession
    let result: VisionAnalysisResult
    let onCopy: (String) -> Bool
    let onPin: (String) -> Void

    @State private var showCodes = false
    @State private var feedback: String?

    var body: some View {
        let hasText = !result.fullText.allSatisfy(\.isWhitespace)
        let codesOnly = !hasText || showCodes
        VStack(alignment: .leading, spacing: 12) {
            if hasText && !result.barcodes.isEmpty {
                Picker(L10n.Vision.resultType, selection: $showCodes) {
                    Text(L10n.Vision.text).tag(false)
                    Text(L10n.Vision.barcodes(result.barcodes.count)).tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .onChange(of: showCodes) { _, _ in feedback = nil }
            }

            if codesOnly {
                codeList
            } else {
                TextEditor(text: $session.editableText)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel(L10n.Vision.editableText)
            }

            if let feedback {
                Text(feedback)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
            HStack(spacing: 8) {
                Button {
                    copy(payload(showCodes: codesOnly))
                } label: {
                    let copyCodes = result.barcodes.count > 1 ? L10n.Vision.copyAllBarcodes : L10n.Vision.copyBarcode
                    Label(codesOnly ? copyCodes : L10n.Vision.copyText, systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                Button {
                    onPin(payload(showCodes: codesOnly))
                } label: {
                    Label(L10n.Common.pinToScreen, systemImage: "pin")
                }
                .buttonStyle(.bordered)
            }
            .disabled(!codesOnly && session.editableText.allSatisfy(\.isWhitespace))
        }
    }

    private var codeList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(result.barcodes) { barcode in
                    VStack(alignment: .leading, spacing: 6) {
                        if barcode.url != nil || result.barcodes.count > 1 {
                            HStack {
                                if let url = barcode.url {
                                    Button(L10n.Common.openLink) {
                                        if !NSWorkspace.shared.open(url) {
                                            feedback = L10n.Vision.openFailed
                                        }
                                    }
                                }
                                if result.barcodes.count > 1 {
                                    Button(L10n.Vision.copyItem) { copy(barcode.payload) }
                                }
                            }
                            .controlSize(.small)
                        }
                        Text(verbatim: barcode.payload)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func payload(showCodes: Bool) -> String {
        showCodes ? result.barcodes.map(\.payload).joined(separator: "\n") : session.editableText
    }

    private func copy(_ value: String) {
        if !onCopy(value) { feedback = L10n.Vision.copyFailed }
    }
}
