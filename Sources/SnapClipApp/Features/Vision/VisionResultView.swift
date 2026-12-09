import AppKit
import SnapClipCore
import SwiftUI

struct VisionResultView: View {
    let model: VisionPanelModel
    let coordinator: AppCoordinator
    let onDismiss: () -> Void

    @State private var editableText: String = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .frame(width: 460, height: 360)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .onChange(of: resultText) { _, newValue in
            editableText = newValue
        }
        .onAppear {
            editableText = resultText
        }
    }

    private var resultText: String {
        if case .result(let res) = model.state {
            return res.fullText
        }
        return ""
    }

    private var header: some View {
        HStack {
            Label("端侧 AI 识别", systemImage: "text.viewfinder")
                .font(.system(size: 13.5, weight: .semibold))

            if case .result(let res) = model.state {
                Text(res.processingTimeMs > 0 ? String(format: "%.0f ms", res.processingTimeMs) : "已缓存")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
            }

            Spacer()

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            VStack(spacing: 10) {
                ProgressView()
                Text("正在使用本地 Vision 引擎识别文本与二维码…")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .failure(let message):
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 26))
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .result(let result):
            if result.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 26))
                        .foregroundStyle(.tertiary)
                    Text("未检测到文字或二维码")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if !result.barcodes.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("二维码 / 条码 (\(result.barcodes.count))", systemImage: "qrcode")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)

                            ForEach(result.barcodes) { barcode in
                                HStack(spacing: 8) {
                                    Text(barcode.payload)
                                        .font(.system(size: 12, design: .monospaced))
                                        .lineLimit(2)
                                        .textSelection(.enabled)
                                    Spacer()
                                    if let url = barcode.url {
                                        Button("打开") {
                                            NSWorkspace.shared.open(url)
                                        }
                                        .controlSize(.mini)
                                        .buttonStyle(.borderedProminent)
                                    }
                                    Button("复制") {
                                        coordinator.copyTextToClipboard(barcode.payload)
                                    }
                                    .controlSize(.mini)
                                    .buttonStyle(.bordered)
                                }
                                .padding(8)
                                .background(Color.primary.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }

                    if !result.fullText.isEmpty {
                        TextEditor(text: $editableText)
                            .font(.system(size: 13))
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .background(Color.primary.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    HStack(spacing: 8) {
                        Button {
                            coordinator.copyTextToClipboard(editableText)
                            onDismiss()
                        } label: {
                            Label("复制文本", systemImage: "doc.on.doc")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(editableText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Button {
                            coordinator.pinTextToScreen(editableText)
                            onDismiss()
                        } label: {
                            Label("贴图文本", systemImage: "pin")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(editableText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Spacer()
                    }
                }
                .padding(14)
            }
        }
    }
}
