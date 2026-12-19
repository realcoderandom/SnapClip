import AppKit
import SnapClipCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class GIFPreviewPanel {
    @Observable
    final class State {
        var message: String?
        var canRetry = true
        var saving = false
    }

    private let panel: FloatingPanel
    private var sheet: NSSavePanel?
    let state = State()

    init(recording: GIFRecording, screen: NSScreen, discard: @escaping () -> Void,
         retry: @escaping () -> Void, save: @escaping () -> Void) {
        let visible = screen.visibleFrame
        let aspect = CGFloat(recording.width) / CGFloat(recording.height)
        let maxWidth = min(640, visible.width - 56)
        let maxHeight = min(440, max(90, visible.height - 164))
        let width = min(maxWidth, max(358, min(CGFloat(recording.width), maxHeight * aspect)))
        let height = min(maxHeight, max(104, width / aspect))
        let size = CGSize(width: width + 28, height: height + 120)
        let frame = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                           width: size.width, height: size.height).integral
        panel = FloatingPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel])
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.onEscape = discard
        panel.title = L10n.GIF.preview
        let host = NSHostingView(rootView: GIFPreviewView(
            recording: recording, state: state, discard: discard, retry: retry, save: save
        ))
        host.sizingOptions = []
        panel.contentView = host
        panel.setFrame(frame, display: true)
    }

    func show() {
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    func close() {
        sheet?.cancel(nil)
        sheet = nil
        panel.orderOut(nil)
        panel.contentView = nil
    }

    func chooseDestination() async -> URL? {
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [.gif]
        dialog.nameFieldStringValue = "SnapClip-\(AppCoordinator.saveFileDateFormatter.string(from: Date())).gif"
        sheet = dialog
        defer { sheet = nil }
        let result = await dialog.beginSheetModal(for: panel)
        return result == .OK ? dialog.url : nil
    }
}

struct GIFPreviewView: View {
    let recording: GIFRecording
    let state: GIFPreviewPanel.State
    let discard: () -> Void
    let retry: () -> Void
    let save: () -> Void

    private var details: String {
        let time = String(format: "00:%04.1f", recording.duration)
        let bytes = ByteCountFormatter.string(fromByteCount: recording.byteCount, countStyle: .file)
        return "\(time)   ·   \(recording.width) × \(recording.height)   ·   \(bytes)"
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Label(L10n.GIF.preview, systemImage: "film")
                    .font(.headline)
                Spacer()
                if let message = state.message {
                    Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(height: 20)
            GIFPlayback(recording: recording)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 7))
            Text(verbatim: details)
                .font(.system(size: 12)).monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(spacing: 10) {
                Button(L10n.GIF.discard, role: .destructive, action: discard)
                Spacer()
                Button(action: retry) { Label(L10n.GIF.retry, systemImage: "arrow.counterclockwise") }
                    .disabled(!state.canRetry)
                Button(state.saving ? L10n.GIF.saving : L10n.GIF.save, action: save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .disabled(state.saving)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.12)))
    }
}

private struct GIFPlayback: View {
    let recording: GIFRecording
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if failed {
                Text(L10n.GIF.previewFailed).foregroundStyle(.secondary)
            } else if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task {
            let decoder = GIFPreviewDecoder(recording: recording)
            var deadline = ContinuousClock.now
            do {
                repeat {
                    let frame = try await decoder.next()
                    try Task.checkCancellation()
                    image = frame.image
                    if recording.isStill { return }
                    deadline += .milliseconds(frame.delay * 10)
                    if deadline < .now { deadline = .now }
                    try await Task.sleep(until: deadline, clock: .continuous)
                } while !Task.isCancelled
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}
