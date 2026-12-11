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
@Observable
final class PinWindowViewState {
    var isHovering = false
    var hoveredResizeHandle: PinResizeHandle?
    var activeResizeHandle: PinResizeHandle?
    var isMoving = false
    var currentScale: CGFloat = 1.0
    var currentSize: CGSize
    var opacity: CGFloat = 1.0
    var showZoomBadge = false
    var justCopied = false

    init(initialSize: CGSize) {
        self.currentSize = initialSize
    }

    var isResizing: Bool {
        activeResizeHandle != nil
    }

    var isInteracting: Bool {
        isResizing || isMoving
    }

    var isScaled: Bool {
        abs(currentScale - 1.0) > 0.015
    }

    var zoomPercentageText: String {
        "\(Int((currentScale * 100).rounded()))%"
    }

    var sizeText: String {
        "\(Int(currentSize.width.rounded())) × \(Int(currentSize.height.rounded()))"
    }
}

@MainActor
private final class PinWindowController {
    let item: PinItem
    private unowned let coordinator: AppCoordinator
    private let onClose: (UUID) -> Void
    private let panel: PinPanel
    private let containerView: PinWindowContainerView
    private let viewState: PinWindowViewState
    private let baseSize: CGSize
    private let isImagePin: Bool

    private var zoomBadgeHideTask: Task<Void, Never>?
    private var copiedResetTask: Task<Void, Never>?
    private var shadowInvalidateTask: Task<Void, Never>?

    init(
        item: PinItem,
        coordinator: AppCoordinator,
        onClose: @escaping (UUID) -> Void
    ) {
        self.item = item
        self.coordinator = coordinator
        self.onClose = onClose
        switch item.content {
        case .image, .cgImage:
            self.isImagePin = true
        case .text:
            self.isImagePin = false
        }

        let initialRect = Self.computeInitialFrame(for: item)
        self.baseSize = initialRect.size
        self.viewState = PinWindowViewState(initialSize: initialRect.size)

        let panel = PinPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Image pins handle dragging via our tracking loop so resize handles and
        // drag-move never conflict; text pins keep background drag for interior margins.
        panel.isMovableByWindowBackground = !self.isImagePin
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        panel.isImagePin = self.isImagePin
        self.panel = panel

        let containerView = PinWindowContainerView(frame: CGRect(origin: .zero, size: initialRect.size))
        self.containerView = containerView

        let contentView = PinContentView(
            item: item,
            state: viewState,
            onCopy: { [weak self] in self?.copyContent() },
            onSave: { [weak self] in self?.saveImage() },
            onOCR: { [weak self] in self?.runVision() },
            onSetOpacity: { [weak self] alpha in self?.setOpacity(alpha) },
            onZoomIn: { [weak self] in self?.stepZoom(factor: 1.15) },
            onZoomOut: { [weak self] in self?.stepZoom(factor: 1.0 / 1.15) },
            onResetSize: { [weak self] in self?.resetSize() },
            onClose: { [weak self] in
                guard let self else { return }
                self.onClose(self.item.id)
            },
            onToolbarFrameChanged: { [weak self] rect in
                self?.containerView.setToolbarRectInTopLeft(rect)
            }
        )

        let hostingView = NSHostingView(rootView: contentView)
        hostingView.sizingOptions = []
        hostingView.frame = containerView.bounds
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        containerView.embedHostingView(hostingView)

        panel.contentView = containerView
        panel.containerView = containerView

        wireCallbacks()
    }

    func show() {
        panel.orderFrontRegardless()
    }

    func close() {
        zoomBadgeHideTask?.cancel()
        zoomBadgeHideTask = nil
        copiedResetTask?.cancel()
        copiedResetTask = nil
        shadowInvalidateTask?.cancel()
        shadowInvalidateTask = nil
        panel.orderOut(nil)
        panel.contentView = nil
    }

    // MARK: - Wiring

    private func wireCallbacks() {
        containerView.onHoverChanged = { [weak self] hovering in
            guard let self, !self.viewState.isInteracting else { return }
            guard self.viewState.isHovering != hovering else { return }
            withAnimation(.easeInOut(duration: 0.12)) {
                self.viewState.isHovering = hovering
            }
            if !hovering {
                self.viewState.hoveredResizeHandle = nil
            }
        }

        containerView.onHoveredHandleChanged = { [weak self] handle in
            guard let self, !self.viewState.isInteracting else { return }
            self.viewState.hoveredResizeHandle = handle
        }

        panel.onEscape = { [weak self] in
            guard let self else { return }
            self.onClose(self.item.id)
        }

        panel.onStartResize = { [weak self] handle in
            self?.trackResize(handle: handle)
        }

        panel.onStartMove = { [weak self] in
            self?.trackMove()
        }

        panel.onDoubleClick = { [weak self] in
            self?.handleDoubleClick()
        }

        panel.onScrollZoom = { [weak self] deltaY, hasPreciseDeltas, anchorPoint in
            self?.handleScrollZoom(deltaY: deltaY, hasPreciseDeltas: hasPreciseDeltas, anchorPoint: anchorPoint)
        }

        panel.onMagnifyZoom = { [weak self] factor, anchorPoint in
            self?.applyScaleFactor(factor, anchorPoint: anchorPoint)
        }

        panel.onZoomStep = { [weak self] factor in
            self?.stepZoom(factor: factor)
        }

        panel.onResetZoom = { [weak self] in
            self?.resetSize()
        }

        panel.onCopyShortcut = { [weak self] in
            self?.copyContent()
        }

        panel.onSaveShortcut = { [weak self] in
            self?.saveImage()
        }
    }

    // MARK: - Drag Resize & Move

    private func trackResize(handle: PinResizeHandle) {
        let initialFrame = panel.frame
        let startPointer = NSEvent.mouseLocation
        let resizeCursor = PinResizeCursor.cursor(for: handle)

        viewState.activeResizeHandle = handle
        viewState.hoveredResizeHandle = handle
        showZoomBadge(keepVisible: true)
        containerView.setToolbarRectInTopLeft(nil)
        resizeCursor.set()

        panel.trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp, .flagsChanged],
            timeout: NSEvent.foreverDuration,
            mode: .eventTracking
        ) { [weak self] event, stop in
            guard let self, let event else {
                stop.pointee = true
                return
            }

            switch event.type {
            case .leftMouseDragged, .flagsChanged:
                let currentPointer = NSEvent.mouseLocation
                let centered = event.modifierFlags.contains(.option)
                self.applyDragResize(
                    initialFrame: initialFrame,
                    handle: handle,
                    startPointer: startPointer,
                    currentPointer: currentPointer,
                    centered: centered
                )
                resizeCursor.set()

            case .leftMouseUp:
                stop.pointee = true

            default:
                break
            }
        }

        viewState.activeResizeHandle = nil
        shadowInvalidateTask?.cancel()
        shadowInvalidateTask = nil
        panel.invalidateShadow()
        scheduleZoomBadgeHide()
        containerView.refreshHoverStateFromCurrentMouse()
    }

    private func applyDragResize(
        initialFrame: CGRect,
        handle: PinResizeHandle,
        startPointer: CGPoint,
        currentPointer: CGPoint,
        centered: Bool
    ) {
        if isImagePin {
            let result = PinWindowGeometry.resizedAspectLockedFrame(
                from: initialFrame,
                baseSize: baseSize,
                handle: handle,
                startPointer: startPointer,
                currentPointer: currentPointer,
                centered: centered
            )
            viewState.currentScale = result.scale
            viewState.currentSize = result.frame.size
            panel.setFrame(result.frame, display: true)
        } else {
            let nextFrame = PinWindowGeometry.resizedFreeFrame(
                from: initialFrame,
                handle: handle,
                startPointer: startPointer,
                currentPointer: currentPointer,
                centered: centered
            )
            viewState.currentSize = nextFrame.size
            panel.setFrame(nextFrame, display: true)
        }
    }

    private func trackMove() {
        let initialOrigin = panel.frame.origin
        let startPointer = NSEvent.mouseLocation
        var didBeginMoving = false

        panel.trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp],
            timeout: NSEvent.foreverDuration,
            mode: .eventTracking
        ) { [weak self] event, stop in
            guard let self, let event else {
                stop.pointee = true
                return
            }

            switch event.type {
            case .leftMouseDragged:
                let currentPointer = NSEvent.mouseLocation
                let dx = currentPointer.x - startPointer.x
                let dy = currentPointer.y - startPointer.y
                if !didBeginMoving, hypot(dx, dy) >= 2.0 {
                    didBeginMoving = true
                    self.viewState.isMoving = true
                    self.containerView.setToolbarRectInTopLeft(nil)
                    NSCursor.closedHand.set()
                }
                if didBeginMoving {
                    self.panel.setFrameOrigin(NSPoint(x: initialOrigin.x + dx, y: initialOrigin.y + dy))
                    NSCursor.closedHand.set()
                }

            case .leftMouseUp:
                stop.pointee = true

            default:
                break
            }
        }

        if didBeginMoving {
            viewState.isMoving = false
        }
        containerView.refreshHoverStateFromCurrentMouse()
    }

    // MARK: - Zoom & Actions

    private func handleDoubleClick() {
        guard isImagePin else { return }
        if viewState.isScaled {
            resetSize()
        } else {
            showZoomBadge(keepVisible: false)
        }
    }

    private func handleScrollZoom(deltaY: CGFloat, hasPreciseDeltas: Bool, anchorPoint: CGPoint) {
        guard isImagePin else { return }
        let factor = PinWindowGeometry.scrollZoomFactor(deltaY: deltaY, hasPreciseDeltas: hasPreciseDeltas)
        applyScaleFactor(factor, anchorPoint: anchorPoint)
    }

    private func stepZoom(factor: CGFloat) {
        guard isImagePin else { return }
        applyScaleFactor(factor, anchorPoint: nil)
    }

    private func applyScaleFactor(_ factor: CGFloat, anchorPoint: CGPoint?) {
        guard isImagePin else { return }
        let targetScale = viewState.currentScale * factor
        let result = PinWindowGeometry.scaledFrame(
            from: panel.frame,
            baseSize: baseSize,
            targetScale: targetScale,
            anchorPoint: anchorPoint
        )

        if abs(result.scale - viewState.currentScale) > 0.0005 {
            viewState.currentScale = result.scale
            viewState.currentSize = result.frame.size
            panel.setFrame(result.frame, display: true)
            scheduleShadowInvalidation()
        }
        showZoomBadge(keepVisible: false)
    }

    private func scheduleShadowInvalidation() {
        shadowInvalidateTask?.cancel()
        shadowInvalidateTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self else { return }
            self.panel.invalidateShadow()
            self.shadowInvalidateTask = nil
        }
    }

    private func resetSize() {
        let oldFrame = panel.frame
        let newOrigin = NSPoint(
            x: oldFrame.midX - baseSize.width / 2,
            y: oldFrame.midY - baseSize.height / 2
        )
        viewState.currentScale = 1.0
        viewState.currentSize = baseSize
        shadowInvalidateTask?.cancel()
        shadowInvalidateTask = nil
        panel.setFrame(NSRect(origin: newOrigin, size: baseSize), display: true)
        panel.invalidateShadow()
        showZoomBadge(keepVisible: false)
    }

    private func setOpacity(_ alpha: CGFloat) {
        viewState.opacity = alpha
        panel.alphaValue = alpha
    }

    private func showZoomBadge(keepVisible: Bool) {
        zoomBadgeHideTask?.cancel()
        if !viewState.showZoomBadge {
            withAnimation(.easeOut(duration: 0.12)) {
                viewState.showZoomBadge = true
            }
        }
        if !keepVisible {
            scheduleZoomBadgeHide()
        }
    }

    private func scheduleZoomBadgeHide() {
        zoomBadgeHideTask?.cancel()
        zoomBadgeHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(850))
            guard !Task.isCancelled, let self, !self.viewState.isResizing else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                self.viewState.showZoomBadge = false
            }
        }
    }

    private func copyContent() {
        switch item.content {
        case .image(let data, let size):
            let width = Int(size.width)
            let height = Int(size.height)
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = await self.coordinator.monitor.writeImagePNGAsync(
                    data,
                    width: width,
                    height: height,
                    recordInStore: true
                )
            }
            coordinator.showHUD("贴图已复制到剪贴板", systemImage: "doc.on.doc.fill")
        case .cgImage(let cgImage):
            let captureService = coordinator.captureService
            let width = cgImage.width
            let height = cgImage.height
            Task { @MainActor [weak self] in
                let pngData = await Task.detached(priority: .userInitiated) {
                    autoreleasepool {
                        captureService.pngData(from: cgImage)
                    }
                }.value
                guard let self, let pngData else { return }
                _ = await self.coordinator.monitor.writeImagePNGAsync(
                    pngData,
                    width: width,
                    height: height,
                    recordInStore: true
                )
                self.coordinator.showHUD("贴图已复制到剪贴板", systemImage: "doc.on.doc.fill")
            }
        case .text(let text):
            coordinator.copyTextToClipboard(text)
            coordinator.showHUD("文本已复制到剪贴板", systemImage: "doc.on.doc.fill")
        }

        copiedResetTask?.cancel()
        withAnimation(.easeInOut(duration: 0.14)) {
            viewState.justCopied = true
        }
        copiedResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, let self else { return }
            withAnimation(.easeInOut(duration: 0.18)) {
                self.viewState.justCopied = false
            }
        }
    }

    private func saveImage() {
        switch item.content {
        case .image(let data, _):
            coordinator.saveImageData(data)
        case .cgImage(let cgImage):
            coordinator.saveCGImage(cgImage)
        case .text:
            break
        }
    }

    private func runVision() {
        switch item.content {
        case .image(let data, _):
            coordinator.analyzeAndPresent(imageData: data)
        case .cgImage(let cgImage):
            coordinator.analyzeAndPresent(cgImage: cgImage)
        case .text:
            break
        }
    }

    // MARK: - Initial Frame

    private static func computeInitialFrame(for item: PinItem) -> NSRect {
        if let preferred = item.initialScreenRect {
            return preferred
        }

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1200, height: 800)

        let targetSize: CGSize
        switch item.content {
        case .image(_, let pixelSize):
            targetSize = PinWindowGeometry.initialImageSize(
                pixelSize: pixelSize,
                backingScale: screen?.backingScaleFactor ?? 2.0,
                visibleScreenSize: visible.size
            )
        case .cgImage(let cgImage):
            targetSize = PinWindowGeometry.initialImageSize(
                pixelSize: CGSize(width: cgImage.width, height: cgImage.height),
                backingScale: screen?.backingScaleFactor ?? 2.0,
                visibleScreenSize: visible.size
            )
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

// MARK: - PinPanel

private final class PinPanel: NSPanel {
    var isImagePin = true
    weak var containerView: PinWindowContainerView?

    var onEscape: (() -> Void)?
    var onStartResize: ((PinResizeHandle) -> Void)?
    var onStartMove: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onScrollZoom: ((CGFloat, Bool, CGPoint) -> Void)?
    var onMagnifyZoom: ((CGFloat, CGPoint) -> Void)?
    var onZoomStep: ((CGFloat) -> Void)?
    var onResetZoom: (() -> Void)?
    var onCopyShortcut: (() -> Void)?
    var onSaveShortcut: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // Allow pins to resize/move freely near screen edges and across displays without AppKit distorting frames.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown,
           !event.modifierFlags.contains(.control),
           let containerView {
            let localPoint = containerView.convert(event.locationInWindow, from: nil)
            if containerView.bounds.contains(localPoint) {
                // Let toolbar buttons receive clicks directly without being hijacked by resize or move.
                if containerView.isPointInToolbar(localPoint) {
                    super.sendEvent(event)
                    return
                }

                // 8-direction edge/corner drag resize works for both image and text pins.
                if let handle = containerView.resizeHandle(at: localPoint) {
                    makeKey()
                    orderFrontRegardless()
                    onStartResize?(handle)
                    return
                }

                // Image pin interior: double-click resets zoom, drag moves the floating pin.
                if isImagePin {
                    makeKey()
                    orderFrontRegardless()
                    if event.clickCount == 2 {
                        onDoubleClick?()
                    } else {
                        onStartMove?()
                    }
                    return
                }

                // Text pin interior: focus & let SwiftUI handle text selection or background drag.
                orderFrontRegardless()
            }
        }

        super.sendEvent(event)
    }

    override func scrollWheel(with event: NSEvent) {
        guard isImagePin else {
            super.scrollWheel(with: event)
            return
        }
        // Ignore inertial coasting so two-finger scroll zoom stops immediately when fingers lift.
        guard event.momentumPhase.isEmpty else { return }
        guard abs(event.scrollingDeltaY) > 0.05 else { return }
        onScrollZoom?(event.scrollingDeltaY, event.hasPreciseScrollingDeltas, NSEvent.mouseLocation)
    }

    override func magnify(with event: NSEvent) {
        guard isImagePin else {
            super.magnify(with: event)
            return
        }
        let factor = max(0.5, min(2.0, 1.0 + event.magnification))
        onMagnifyZoom?(factor, NSEvent.mouseLocation)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if flags == .command {
            switch chars {
            case "=", "+":
                onZoomStep?(1.15)
                return
            case "-":
                onZoomStep?(1.0 / 1.15)
                return
            case "0":
                onResetZoom?()
                return
            case "c" where isImagePin:
                onCopyShortcut?()
                return
            case "s" where isImagePin:
                onSaveShortcut?()
                return
            default:
                break
            }
        } else if flags.isEmpty && isImagePin {
            switch chars {
            case "=", "+":
                onZoomStep?(1.15)
                return
            case "-":
                onZoomStep?(1.0 / 1.15)
                return
            case "0":
                onResetZoom?()
                return
            default:
                break
            }
        }

        super.keyDown(with: event)
    }
}

// MARK: - Container View & Cursor Tracking

@MainActor
private final class PinWindowContainerView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    var onHoveredHandleChanged: ((PinResizeHandle?) -> Void)?

    private var trackingArea: NSTrackingArea?
    private var toolbarRectInTopLeft: CGRect?
    private var currentHoveredHandle: PinResizeHandle?
    private var desiredCursor: NSCursor = .arrow

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    func embedHostingView(_ hostingView: NSView) {
        hostingView.frame = bounds
        hostingView.autoresizingMask = [.width, .height]
        addSubview(hostingView)
    }

    func setToolbarRectInTopLeft(_ rect: CGRect?) {
        toolbarRectInTopLeft = rect
        // Re-evaluate cursor if mouse is currently inside window.
        if let window {
            let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
            let localPoint = convert(windowPoint, from: nil)
            if bounds.contains(localPoint) {
                updateHoverHandle(at: localPoint)
            }
        }
    }

    func isPointInToolbar(_ localPoint: CGPoint) -> Bool {
        guard let toolbarBounds = toolbarRectInBounds() else { return false }
        return toolbarBounds.contains(localPoint)
    }

    func resizeHandle(at localPoint: CGPoint) -> PinResizeHandle? {
        PinWindowGeometry.hitTestResizeHandle(
            point: localPoint,
            in: bounds,
            excludedRect: toolbarRectInBounds()
        )
    }

    func refreshHoverStateFromCurrentMouse() {
        guard let window else { return }
        let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let localPoint = convert(windowPoint, from: nil)
        let inside = bounds.contains(localPoint)
        onHoverChanged?(inside)
        if inside {
            updateHoverHandle(at: localPoint)
        } else {
            applyHoveredHandle(nil)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverChanged?(true)
        let localPoint = convert(event.locationInWindow, from: nil)
        updateHoverHandle(at: localPoint)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let localPoint = convert(event.locationInWindow, from: nil)
        onHoverChanged?(bounds.contains(localPoint))
        updateHoverHandle(at: localPoint)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverChanged?(false)
        applyHoveredHandle(nil)
    }

    override func cursorUpdate(with event: NSEvent) {
        desiredCursor.set()
    }

    private func toolbarRectInBounds() -> CGRect? {
        guard let topLeft = toolbarRectInTopLeft,
              topLeft.width > 0,
              topLeft.height > 0 else {
            return nil
        }
        let converted = CGRect(
            x: topLeft.minX,
            y: bounds.height - topLeft.maxY,
            width: topLeft.width,
            height: topLeft.height
        )
        return converted.insetBy(dx: -2, dy: -2)
    }

    private func updateHoverHandle(at localPoint: CGPoint) {
        let handle = resizeHandle(at: localPoint)
        applyHoveredHandle(handle)
    }

    private func applyHoveredHandle(_ handle: PinResizeHandle?) {
        if currentHoveredHandle != handle {
            currentHoveredHandle = handle
            onHoveredHandleChanged?(handle)
        }
        desiredCursor = handle.map(PinResizeCursor.cursor(for:)) ?? .arrow
        desiredCursor.set()
    }
}

// MARK: - Resize Cursors

@MainActor
private enum PinResizeCursor {
    private static let diagonalNWSECursor: NSCursor = makeDiagonalCursor(nwse: true)
    private static let diagonalNESWCursor: NSCursor = makeDiagonalCursor(nwse: false)

    static func cursor(for handle: PinResizeHandle) -> NSCursor {
        if #available(macOS 15.0, *) {
            switch handle {
            case .topLeft:
                return .frameResize(position: .topLeft, directions: .all)
            case .top:
                return .frameResize(position: .top, directions: .all)
            case .topRight:
                return .frameResize(position: .topRight, directions: .all)
            case .right:
                return .frameResize(position: .right, directions: .all)
            case .bottomRight:
                return .frameResize(position: .bottomRight, directions: .all)
            case .bottom:
                return .frameResize(position: .bottom, directions: .all)
            case .bottomLeft:
                return .frameResize(position: .bottomLeft, directions: .all)
            case .left:
                return .frameResize(position: .left, directions: .all)
            }
        }

        switch handle {
        case .left, .right:
            return .resizeLeftRight
        case .top, .bottom:
            return .resizeUpDown
        case .topLeft, .bottomRight:
            return diagonalNWSECursor
        case .topRight, .bottomLeft:
            return diagonalNESWCursor
        }
    }

    /// Fallback diagonal resize cursor for macOS 14.
    private static func makeDiagonalCursor(nwse: Bool) -> NSCursor {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.rotate(by: nwse ? -CGFloat.pi / 4 : CGFloat.pi / 4)

            // Double-headed arrow along the X axis before rotation
            let path = CGMutablePath()
            path.move(to: CGPoint(x: -7, y: 0))
            path.addLine(to: CGPoint(x: -3, y: 3.5))
            path.addLine(to: CGPoint(x: -3, y: 1.3))
            path.addLine(to: CGPoint(x: 3, y: 1.3))
            path.addLine(to: CGPoint(x: 3, y: 3.5))
            path.addLine(to: CGPoint(x: 7, y: 0))
            path.addLine(to: CGPoint(x: 3, y: -3.5))
            path.addLine(to: CGPoint(x: 3, y: -1.3))
            path.addLine(to: CGPoint(x: -3, y: -1.3))
            path.addLine(to: CGPoint(x: -3, y: -3.5))
            path.closeSubpath()

            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(2.2)
            ctx.setLineJoin(.round)
            ctx.addPath(path)
            ctx.strokePath()

            ctx.setFillColor(NSColor.black.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 9, y: 9))
    }
}
