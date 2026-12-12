import AppKit
import SwiftUI

/// A small, non-interactive HUD that briefly confirms an action ("已粘贴", "已复制"…)
/// after the clipboard panel has been dismissed.
@MainActor
final class StatusHUDController {
    static let shared = StatusHUDController()

    private var panel: NSPanel?
    private var hostingView: NSHostingView<StatusHUDView>?
    private var hideTask: Task<Void, Never>?
    var isVisible: Bool { panel?.isVisible == true }

    private init() {}

    func hide() {
        hideTask?.cancel()
        hideTask = nil
        panel?.orderOut(nil)
    }

    func show(
        _ message: String, systemImage: String = "checkmark.circle.fill",
        duration: Duration = .milliseconds(1100), sourceScreen: NSScreen? = nil
    ) {
        let panel = ensurePanel()
        let view = StatusHUDView(message: message, systemImage: systemImage)
        hostingView?.rootView = view

        let fitting = hostingView?.fittingSize ?? NSSize(width: 160, height: 40)
        let mouse = NSEvent.mouseLocation
        let screen = sourceScreen ?? NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        let origin = NSPoint(
            x: visible.midX - fitting.width / 2,
            y: visible.minY + max(72, visible.height * 0.12)
        )
        panel.setFrame(NSRect(origin: origin, size: fitting), display: true)

        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )

        hideTask?.cancel()
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !panel.isVisible {
            panel.alphaValue = reduceMotion ? 1 : 0
            panel.orderFrontRegardless()
        }
        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
        }

        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self, let panel = self.panel else { return }
            if reduceMotion {
                panel.orderOut(nil)
                return
            }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.22
                    panel.animator().alphaValue = 0
                }, completionHandler: {
                    continuation.resume()
                })
            }
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 160, height: 40),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false

        let hosting = NSHostingView(rootView: StatusHUDView(message: "", systemImage: "checkmark.circle.fill"))
        hosting.sizingOptions = [.intrinsicContentSize]
        panel.contentView = hosting
        self.hostingView = hosting
        self.panel = panel
        return panel
    }
}

struct StatusHUDView: View {
    let message: String
    let systemImage: String

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background {
            if reduceTransparency {
                Capsule().fill(Color(nsColor: .windowBackgroundColor))
            } else {
                Capsule().fill(.regularMaterial)
            }
        }
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        .padding(14)
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}
