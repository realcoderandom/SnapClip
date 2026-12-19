import AppKit
import SnapClipCore
import SwiftUI

@MainActor
final class GIFRecordingControls {
    enum Mode: Equatable {
        case countdown(Int), starting, recording(Int), finishing
    }

    private let borders: [RecordingPanel]
    private let panel: RecordingPanel
    private let host: NSHostingView<GIFControlBar>
    private let action: () -> Void
    private let shortcut: String?

    init(region: GIFCaptureRegion, screen: NSScreen, shortcut: String?, action: @escaping () -> Void) {
        self.action = action
        self.shortcut = shortcut
        // Four thin surfaces avoid a transparent, full-resolution overlay during capture.
        let rect = region.screenRect(in: screen.frame)
        let thickness: CGFloat = 2
        let frames = [
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: thickness),
            CGRect(x: rect.minX, y: rect.maxY - thickness, width: rect.width, height: thickness),
            CGRect(x: rect.minX, y: rect.minY, width: thickness, height: rect.height),
            CGRect(x: rect.maxX - thickness, y: rect.minY, width: thickness, height: rect.height)
        ]
        borders = frames.map { RecordingPanel(frame: $0, isBorder: true) }
        let frame = region.controlFrame(size: GIFControlBar.size, screen: screen.frame, visible: screen.visibleFrame)
        panel = RecordingPanel(frame: frame, isBorder: false)
        host = GIFControlsHost(rootView: GIFControlBar(mode: .countdown(3), shortcut: shortcut, action: action))
        host.sizingOptions = []
        panel.contentView = host
        for border in borders { border.orderFrontRegardless() }
        panel.orderFrontRegardless()
    }

    func update(_ mode: Mode) {
        host.rootView = GIFControlBar(mode: mode, shortcut: shortcut, action: action)
        if mode == .finishing { borders.forEach { $0.orderOut(nil) } }
    }

    func hide() {
        panel.orderOut(nil)
        borders.forEach { $0.orderOut(nil) }
    }
}

private final class GIFControlsHost: NSHostingView<GIFControlBar> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
}

private final class RecordingPanel: NSPanel {
    init(frame: CGRect, isBorder: Bool) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isMovable = !isBorder
        isMovableByWindowBackground = !isBorder
        ignoresMouseEvents = isBorder
        hasShadow = !isBorder
        isOpaque = isBorder
        backgroundColor = isBorder ? .systemRed : .clear
        animationBehavior = .none
        setFrame(frame, display: true)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

struct GIFControlBar: View {
    static let size = CGSize(width: 194, height: 40)
    let mode: GIFRecordingControls.Mode
    let shortcut: String?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            switch mode {
            case .countdown(let count):
                Image(systemName: "record.circle").foregroundStyle(.red)
                Text(verbatim: "GIF  \(count)").fontWeight(.semibold).monospacedDigit()
                Divider().frame(height: 16)
                Button(action: action) {
                    HStack(spacing: 5) {
                        Text(L10n.Common.cancel)
                        Text(verbatim: "Esc").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(height: 28)
                    .contentShape(Rectangle())
                }
            case .starting:
                ProgressView().controlSize(.small)
                Text(L10n.GIF.starting)
                Button(L10n.Common.cancel, action: action)
            case .recording(let elapsed):
                Circle().fill(.red).frame(width: 8, height: 8)
                HStack(spacing: 4) {
                    Text(verbatim: String(format: "00:%02d", elapsed)).fontWeight(.medium)
                    Text(verbatim: "/ 00:\(GIFCaptureRegion.maximumDuration)").foregroundStyle(.secondary)
                }.monospacedDigit()
                Divider().frame(height: 16)
                Button(action: action) {
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(.red).frame(width: 11, height: 11)
                        Text(L10n.GIF.stop).fontWeight(.medium)
                    }
                    .frame(height: 28)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(L10n.GIF.stopRecording)
                .help(shortcut.map { "\(L10n.GIF.stopRecording) (\($0))" } ?? L10n.GIF.stopRecording)
            case .finishing:
                ProgressView().controlSize(.small)
                Text(L10n.GIF.finishing)
            }
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .buttonStyle(.plain)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.12)))
    }
}
