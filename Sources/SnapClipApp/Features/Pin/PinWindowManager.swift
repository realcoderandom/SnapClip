import AppKit
import Observation
import SnapClipCore
import SwiftUI

@MainActor
@Observable
public final class PinWindowManager {
    private var windows: [UUID: PinWindowController] = [:]

    public var activePinCount: Int {
        windows.count
    }

    public init() {}

    public func pin(_ item: PinItem, coordinator: AppCoordinator) {
        let controller = PinWindowController(
            item: item,
            coordinator: coordinator,
            onClose: { [weak self] id in
                self?.close(id: id)
            }
        )
        windows[item.id] = controller
        controller.show()
    }

    public func close(id: UUID) {
        guard let controller = windows.removeValue(forKey: id) else { return }
        controller.close()
    }

    public func closeAll() {
        let all = Array(windows.values)
        windows.removeAll()
        for controller in all {
            controller.close()
        }
    }
}

@MainActor
private final class PinWindowController {
    let item: PinItem
    private unowned let coordinator: AppCoordinator
    private let onClose: (UUID) -> Void
    private let panel: PinPanel
    private let baseSize: CGSize
    private var currentScale: CGFloat = 1.0

    init(
        item: PinItem,
        coordinator: AppCoordinator,
        onClose: @escaping (UUID) -> Void
    ) {
        self.item = item
        self.coordinator = coordinator
        self.onClose = onClose

        let initialRect = Self.computeInitialFrame(for: item)
        self.baseSize = initialRect.size

        let panel = PinPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        self.panel = panel

        panel.onEscape = { [weak self] in
            guard let self else { return }
            self.onClose(self.item.id)
        }
        panel.onScrollZoom = { [weak self] delta in
            self?.adjustScale(by: delta)
        }

        let contentView = PinContentView(
            item: item,
            onCopy: { [weak self] in self?.copyContent() },
            onOCR: { [weak self] in self?.runVision() },
            onSetOpacity: { [weak self] alpha in self?.panel.alphaValue = alpha },
            onResetSize: { [weak self] in self?.resetScale() },
            onClose: { [weak self] in
                guard let self else { return }
                self.onClose(self.item.id)
            }
        )
        panel.contentView = NSHostingView(rootView: contentView)
    }

    func show() {
        panel.orderFrontRegardless()
    }

    func close() {
        panel.orderOut(nil)
        panel.contentView = nil
    }

    private func adjustScale(by deltaY: CGFloat) {
        let factor: CGFloat = deltaY > 0 ? 1.06 : 0.94
        let nextScale = max(0.35, min(3.0, currentScale * factor))
        guard abs(nextScale - currentScale) > 0.001 else { return }
        currentScale = nextScale

        let oldFrame = panel.frame
        let newWidth = max(120, baseSize.width * currentScale)
        let newHeight = max(80, baseSize.height * currentScale)
        let newOrigin = NSPoint(
            x: oldFrame.midX - newWidth / 2,
            y: oldFrame.midY - newHeight / 2
        )
        panel.setFrame(NSRect(origin: newOrigin, size: NSSize(width: newWidth, height: newHeight)), display: true)
    }

    private func resetScale() {
        currentScale = 1.0
        let oldFrame = panel.frame
        let newOrigin = NSPoint(
            x: oldFrame.midX - baseSize.width / 2,
            y: oldFrame.midY - baseSize.height / 2
        )
        panel.setFrame(NSRect(origin: newOrigin, size: baseSize), display: true)
    }

    private func copyContent() {
        switch item.content {
        case .image(let data, let size):
            _ = coordinator.monitor.writeImagePNG(
                data,
                width: Int(size.width),
                height: Int(size.height),
                recordInStore: true
            )
        case .text(let text):
            coordinator.copyTextToClipboard(text)
        }
    }

    private func runVision() {
        if case .image(let data, _) = item.content {
            coordinator.analyzeAndPresent(imageData: data)
        }
    }

    private static func computeInitialFrame(for item: PinItem) -> NSRect {
        if let preferred = item.initialScreenRect {
            return preferred
        }

        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1200, height: 800)

        let targetSize: CGSize
        switch item.content {
        case .image(_, let pixelSize):
            let scale = screen?.backingScaleFactor ?? 2.0
            let logicalW = max(160, pixelSize.width / scale)
            let logicalH = max(120, pixelSize.height / scale)
            let maxW = visible.width * 0.55
            let maxH = visible.height * 0.55
            let ratio = min(1.0, min(maxW / logicalW, maxH / logicalH))
            targetSize = CGSize(width: logicalW * ratio, height: logicalH * ratio)
        case .text:
            targetSize = CGSize(width: 340, height: 220)
        }

        let origin = NSPoint(
            x: visible.midX - targetSize.width / 2,
            y: visible.midY - targetSize.height / 2
        )
        return NSRect(origin: origin, size: targetSize)
    }
}

private final class PinPanel: NSPanel {
    var onEscape: (() -> Void)?
    var onScrollZoom: ((CGFloat) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) > 0.1 {
            onScrollZoom?(event.scrollingDeltaY)
        }
    }
}
