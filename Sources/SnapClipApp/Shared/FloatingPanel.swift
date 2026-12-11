import AppKit

@MainActor
public final class FrostedPanelEffectView: NSVisualEffectView {
    public let cornerRadius: CGFloat

    public init(cornerRadius: CGFloat = 16) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        blendingMode = .behindWindow
        state = .active
        isEmphasized = true
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        maskImage = Self.makeRoundedMaskImage(cornerRadius: cornerRadius)
        applyAppearanceMaterial()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceMaterial()
    }

    public func setActive(_ active: Bool) {
        let target: NSVisualEffectView.State = active ? .active : .inactive
        if state != target {
            state = target
        }
    }

    private func applyAppearanceMaterial() {
        let match = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
        material = (match == .darkAqua) ? .hudWindow : .popover
    }

    private static func makeRoundedMaskImage(cornerRadius: CGFloat) -> NSImage {
        let edge = cornerRadius * 2 + 1
        let size = NSSize(width: edge, height: edge)
        let image = NSImage(size: size, flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.capInsets = NSEdgeInsets(
            top: cornerRadius,
            left: cornerRadius,
            bottom: cornerRadius,
            right: cornerRadius
        )
        image.resizingMode = .stretch
        return image
    }
}

@MainActor
public final class FloatingPanel: NSPanel {
    public var onEscape: (() -> Void)?

    public override init(
        contentRect: NSRect,
        styleMask: NSWindow.StyleMask = [.nonactivatingPanel, .titled, .fullSizeContentView, .closable],
        backing: NSWindow.BackingStoreType = .buffered,
        defer flag: Bool = false
    ) {
        super.init(contentRect: contentRect, styleMask: styleMask, backing: backing, defer: flag)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .utilityWindow
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public override func cancelOperation(_ sender: Any?) {
        if let onEscape {
            onEscape()
        } else {
            orderOut(nil)
        }
    }
}
