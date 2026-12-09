import AppKit
import Observation
import SnapClipCore
import SwiftUI

public enum VisionPanelState: Sendable {
    case loading
    case result(VisionAnalysisResult)
    case failure(String)
}

@MainActor
@Observable
final class VisionPanelModel {
    var state: VisionPanelState = .loading
}

@MainActor
public final class VisionResultPanelController {
    private unowned let coordinator: AppCoordinator
    private let model = VisionPanelModel()
    private let panel: FloatingPanel

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        self.panel = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 360)
        )
        panel.onEscape = { [weak self] in
            self?.hide()
        }

        let view = VisionResultView(
            model: model,
            coordinator: coordinator,
            onDismiss: { [weak self] in self?.hide() }
        )
        panel.contentView = NSHostingView(rootView: view)
    }

    public func show(state: VisionPanelState) {
        model.state = state
        if !panel.isVisible {
            centerOnActiveScreen()
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func hide() {
        panel.orderOut(nil)
        model.state = .loading
    }

    private func centerOnActiveScreen() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2
        ))
    }
}
