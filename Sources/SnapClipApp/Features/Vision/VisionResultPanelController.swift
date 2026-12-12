import AppKit
import SnapClipCore
import SwiftUI

@MainActor
public final class VisionResultPanelController: NSObject, NSWindowDelegate {
    private let session = VisionResultSession()
    private let panel: FloatingPanel

    var isVisible: Bool { panel.isVisible }

    public init(coordinator: AppCoordinator) {
        self.panel = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 380),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .closable, .resizable]
        )
        super.init()
        panel.delegate = self
        panel.title = L10n.Vision.title
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 370, height: 280)
        panel.animationBehavior = .none
        panel.onEscape = { [weak self] in self?.hide() }

        let view = VisionResultView(
            session: session,
            onDismiss: { [weak self] in self?.hide() },
            onRecapture: { [weak coordinator] in coordinator?.startRegionCapture() },
            onCopy: { [weak self, weak coordinator] text in
                guard let coordinator, coordinator.copyTextToClipboard(text) else { return false }
                self?.hide()
                coordinator.showHUD(L10n.Common.copiedToClipboard, systemImage: "doc.on.doc.fill")
                return true
            },
            onPin: { [weak self, weak coordinator] text in
                self?.hide()
                coordinator?.pinTextToScreen(text)
            }
        )
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        panel.contentView = hosting
    }

    func show(
        sourceScreen: NSScreen?, analyze: @escaping VisionResultSession.Analysis,
        onResult: @escaping VisionResultSession.Completion
    ) {
        session.start(analyze: analyze, onResult: onResult)
        if !isVisible || (sourceScreen != nil && panel.screen != sourceScreen) {
            center(on: sourceScreen)
        }
        // Only an explicit user request brings this nonactivating panel forward.
        // The result updates the existing view even if focus has since moved.
        panel.makeKeyAndOrderFront(nil)
    }

    public func hide() {
        session.close()
        panel.orderOut(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        session.close()
    }

    private func center(on sourceScreen: NSScreen?) {
        let mouse = NSEvent.mouseLocation
        let screen = sourceScreen ?? NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let width = min(visible.width, panel.frame.width)
        let height = min(visible.height, panel.frame.height)
        panel.setFrame(
            NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height),
            display: false
        )
    }
}
