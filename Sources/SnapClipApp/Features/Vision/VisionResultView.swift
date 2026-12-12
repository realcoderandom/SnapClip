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
                Label("识别文字与条码", systemImage: "text.viewfinder")
                    .font(.system(size: 13.5, weight: .semibold))
                if case .result(let result) = session.state {
                    Text(result.processingTimeMs > 0 ? String(format: "%.0f ms", result.processingTimeMs) : "已缓存")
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
                .accessibilityLabel("关闭识别结果")
                .help("关闭 (Esc)")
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
                Text("正在本机识别文字与条码…").foregroundStyle(.secondary)
                Button("取消", action: onDismiss)
            }
        case .failure(let message):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title)
                    .foregroundStyle(.orange)
                Text(message).multilineTextAlignment(.center)
                HStack {
                    Button("重新框选", action: onRecapture)
                    Button("重试", action: session.retry)
                        .buttonStyle(.borderedProminent)
                }
            }
        case .result(let result):
            if result.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.title)
                        .foregroundStyle(.secondary)
                    Text("未检测到文字或条码")
                    Button("重新框选", action: onRecapture)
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
                Picker("结果类型", selection: $showCodes) {
                    Text("文字").tag(false)
                    Text("条码 (\(result.barcodes.count))").tag(true)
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
                    .accessibilityLabel("可编辑的识别文字")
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
                    Label(codesOnly ? (result.barcodes.count > 1 ? "复制全部条码" : "复制条码") : "复制文本",
                          systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                Button {
                    onPin(payload(showCodes: codesOnly))
                } label: {
                    Label("贴到屏幕", systemImage: "pin")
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
                                    Button("打开链接") {
                                        if !NSWorkspace.shared.open(url) {
                                            feedback = "无法打开链接，请复制后重试"
                                        }
                                    }
                                }
                                if result.barcodes.count > 1 {
                                    Button("复制此条") { copy(barcode.payload) }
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
        if !onCopy(value) { feedback = "无法写入剪贴板，请重试" }
    }
}
