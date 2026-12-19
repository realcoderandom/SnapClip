import AppKit
import Observation
import SnapClipCore
import SwiftUI
import VisionKit

@MainActor
@Observable
public final class PinWindowManager {
    private var windows: [UUID: PinWindowController] = [:]
    let liveText = PinLiveTextCoordinator()

    func updateLiveTextPreference() {
        liveText.releaseResources()
        for controller in windows.values { controller.updateLiveTextPreference() }
    }

    public var activePinCount: Int {
        windows.count
    }

    var visibleWindowIDs: Set<CGWindowID> {
        Set(windows.values.compactMap(\.visibleWindowID))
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
        if windows.isEmpty { liveText.releaseResources() }
    }

    public func closeAll() {
        let all = Array(windows.values)
        windows.removeAll()
        for controller in all {
            controller.close()
        }
        liveText.releaseResources()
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
    var liveTextEnabled = false
    var hasTextSelection = false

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
        L10n.Pin.percentage(currentScale)
    }

    var sizeText: String {
        "\(Int(currentSize.width.rounded())) × \(Int(currentSize.height.rounded()))"
    }
}

@MainActor
private final class PinWindowController: NSObject, PinLiveTextHost {
    let item: PinItem
    private unowned let coordinator: AppCoordinator
    private let onClose: (UUID) -> Void
    private let panel: PinPanel
    var visibleWindowID: CGWindowID? {
        panel.isVisible ? CGWindowID(exactly: panel.windowNumber) : nil
    }
    private let containerView: PinWindowContainerView
    private let viewState: PinWindowViewState
    private let baseSize: CGSize
    private let isImagePin: Bool
    private var foundNoText = false
    private var liveText: PinLiveTextCoordinator { coordinator.pinManager.liveText }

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
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        self.panel = panel

        let containerView = PinWindowContainerView(frame: CGRect(origin: .zero, size: initialRect.size))
        self.containerView = containerView
        super.init()
        panel.isImagePin = isImagePin
        panel.isMovableByWindowBackground = !isImagePin
        updateLiveTextPreference()

        let contentView = PinContentView(
            item: item,
            state: viewState,
            onCopy: { [weak self] in self?.copyContent() },
            onSelectText: { [weak self] in self?.selectText() },
            onCopySelection: { [weak self] in self?.copySelection() },
            onSave: { [weak self] in self?.saveImage() },
            onRecognize: { [weak self] mode in self?.runVision(mode) },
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
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenLayoutChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        if !NSScreen.screens.contains(where: { $0.frame.intersects(panel.frame) }) {
            restoreReachability()
        }
        panel.orderFrontRegardless()
    }

    @objc private func screenLayoutChanged(_ notification: Notification) {
        guard !viewState.isInteracting else { return }
        restoreReachability()
    }

    private func restoreReachability() {
        let frame = PinWindowGeometry.reachableFrame(panel.frame, visibleScreens: NSScreen.screens.map(\.visibleFrame))
        if frame.origin != panel.frame.origin { panel.setFrameOrigin(frame.origin) }
    }

    func close() {
        liveText.close(self)
        viewState.liveTextEnabled = false
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        panel.pendingMenu?.cancel()
        panel.pendingMenu = nil
        zoomBadgeHideTask?.cancel()
        zoomBadgeHideTask = nil
        copiedResetTask?.cancel()
        copiedResetTask = nil
        shadowInvalidateTask?.cancel()
        shadowInvalidateTask = nil
        panel.orderOut(nil)
        panel.contentView = nil
    }

    // MARK: - Live Text

    // A toolbar or resize handle keeps the pin UI visible without requesting OCR.
    private(set) var isLiveTextHovered = false
    private var trackingMove = false

    private func setLiveTextHover(_ active: Bool) {
        guard active != isLiveTextHovered else { return }
        isLiveTextHovered = active
        if active {
            requestHoverAnalysis()
        } else {
            liveText.leave(self)
        }
    }

    func updateLiveTextPreference() {
        viewState.liveTextEnabled = isImagePin && coordinator.settings.pinLiveTextEnabled && ImageAnalyzer.isSupported
        if isLiveTextHovered { requestHoverAnalysis() }
    }

    private func requestHoverAnalysis() {
        guard viewState.liveTextEnabled, !foundNoText, !item.hasMultipleFrames,
              let image = item.image else { return }
        let pixels = CGSize(width: image.width, height: image.height)
        guard PinLiveTextPolicy.allowsHover(pixelSize: pixels) else { return }
        liveText.request(self, manual: false)
    }

    @objc private func selectText() {
        guard viewState.liveTextEnabled else { return }
        if containerView.textOverlay == nil {
            coordinator.showHUD(L10n.Vision.recognizingText, systemImage: "text.viewfinder", sourceScreen: panel.screen)
        }
        liveText.request(self, manual: true)
    }

    func liveTextUnavailable(failed: Bool, manual: Bool) {
        foundNoText = !failed
        guard manual else { return }
        coordinator.showHUD(failed ? L10n.Pin.liveTextFailed : L10n.Vision.emptyText,
                            systemImage: "text.viewfinder", sourceScreen: panel.screen)
    }

    func installLiveText(_ overlay: ImageAnalysisOverlayView?) {
        foundNoText = false
        viewState.hasTextSelection = false
        containerView.textOverlay = overlay
        if let overlay {
            overlay.frame = containerView.bounds
            overlay.autoresizingMask = [.width, .height]
            containerView.addSubview(overlay)
        }
        if viewState.isHovering { containerView.refreshLiveTextCursor() }
    }

    func selectionChanged(_ selected: Bool) {
        viewState.hasTextSelection = selected
    }

    @objc private func copySelection() {
        guard let overlay = containerView.textOverlay, overlay.hasActiveTextSelection else { return }
        let text = liveText.selectedText(in: overlay)
        guard !text.isEmpty else { return }
        let written = coordinator.copyTextToClipboard(text)
        if written { showCopyCheckmark() }
        coordinator.showHUD(written ? L10n.Pin.textCopied : L10n.Common.copyFailed,
                            systemImage: written ? "doc.on.doc.fill" : "exclamationmark.circle", sourceScreen: panel.screen)
    }

    // MARK: - Wiring

    private func wireCallbacks() {
        containerView.onHoverChanged = { [weak self] target in
            guard let self, !self.viewState.isInteracting else { return }
            let hovering = target != .outside
            if self.viewState.isHovering != hovering {
                withAnimation(.easeInOut(duration: 0.12)) {
                    self.viewState.isHovering = hovering
                }
            }
            if self.viewState.hoveredResizeHandle != target.resizeHandle {
                self.viewState.hoveredResizeHandle = target.resizeHandle
            }
            self.setLiveTextHover(
                target == .content && !self.trackingMove &&
                !self.viewState.showZoomBadge && self.panel.pendingMenu == nil
            )
        }

        panel.onContextMenu = { [weak self] in
            self?.setLiveTextHover(false)
        }

        panel.onEscape = { [weak self] in
            guard let self else { return }
            if let overlay = self.containerView.textOverlay, overlay.hasActiveTextSelection {
                overlay.resetSelection()
                return
            }
            self.onClose(self.item.id)
        }

        panel.onStartResize = { [weak self] handle, pointer in
            self?.trackResize(handle: handle, startPointer: pointer)
        }

        panel.onStartMove = { [weak self] pointer in
            self?.trackMove(startPointer: pointer)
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
            guard let self else { return }
            if self.containerView.textOverlay?.hasActiveTextSelection == true {
                self.copySelection()
            } else {
                self.copyContent()
            }
        }

        panel.onSaveShortcut = { [weak self] in
            self?.saveImage()
        }
    }

    // MARK: - Drag Resize & Move

    private func trackResize(handle: PinResizeHandle, startPointer: CGPoint) {
        let initialFrame = panel.frame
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
            case .leftMouseDragged, .flagsChanged, .leftMouseUp:
                let currentPointer = event.type == .flagsChanged ? NSEvent.mouseLocation : self.panel.screenPoint(for: event)
                let centered = event.modifierFlags.contains(.option)
                self.applyDragResize(
                    initialFrame: initialFrame,
                    handle: handle,
                    startPointer: startPointer,
                    currentPointer: currentPointer,
                    centered: centered
                )
                resizeCursor.set()
                if event.type == .leftMouseUp { stop.pointee = true }

            default:
                break
            }
        }

        viewState.activeResizeHandle = nil
        restoreReachability()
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

    private func trackMove(startPointer: CGPoint) {
        trackingMove = true
        setLiveTextHover(false)
        let initialOrigin = panel.frame.origin
        var didBeginMoving = false
        var released = false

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
            case .leftMouseDragged, .leftMouseUp:
                let currentPointer = self.panel.screenPoint(for: event)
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

                if event.type == .leftMouseUp {
                    released = true
                    stop.pointee = true
                }

            default:
                break
            }
        }

        let compactClick = !didBeginMoving && released && !PinWindowGeometry.fitsInlineControls(panel.frame.size)
        if didBeginMoving {
            viewState.isMoving = false
            restoreReachability()
        } else if compactClick {
            if viewState.isScaled {
                // Give a second click the opportunity to reset a scaled pin.
                panel.pendingMenu = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
                    guard !Task.isCancelled, let self else { return }
                    self.panel.pendingMenu = nil
                    guard self.panel.isKeyWindow, self.panel.frame.contains(NSEvent.mouseLocation) else { return }
                    self.showCompactMenu()
                }
            } else {
                showCompactMenu()
            }
        }
        // A menu action can leave the pointer over the pin. Wait for actual movement
        // before starting Live Text, especially after the separate OCR/QR actions.
        if !compactClick { trackingMove = false }
        containerView.refreshHoverStateFromCurrentMouse()
        trackingMove = false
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
        restoreReachability()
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

    @objc private func resetSize() {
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
        restoreReachability()
        panel.invalidateShadow()
        showZoomBadge(keepVisible: false)
    }

    private func setOpacity(_ alpha: CGFloat) {
        viewState.opacity = alpha
        panel.alphaValue = alpha
    }

    private func showZoomBadge(keepVisible: Bool) {
        setLiveTextHover(false)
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
            if self.viewState.isHovering { self.containerView.refreshHoverStateFromCurrentMouse() }
        }
    }

    /// A tiny image remains fully visible. A click exposes the same primary
    /// actions without placing buttons over its move and resize targets.
    private func showCompactMenu() {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, key: String = "") {
            menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
        }
        if viewState.hasTextSelection {
            add(L10n.Pin.copySelectedText, #selector(copySelection), key: "c")
        }
        add(viewState.hasTextSelection ? L10n.Clipboard.copyImage : L10n.Common.copy,
            #selector(copyContent), key: viewState.hasTextSelection ? "" : "c")
        add(L10n.Common.savePNG, #selector(saveImage), key: "s")
        if viewState.liveTextEnabled { add(L10n.Pin.selectText, #selector(selectText)) }
        add(L10n.Common.recognizeText, #selector(recognizeText))
        add(L10n.Common.recognizeQR, #selector(recognizeQR))
        if viewState.isScaled { add(L10n.Pin.resetZoom, #selector(resetSize), key: "0") }
        menu.addItem(.separator())
        add(L10n.Pin.close, #selector(closeFromMenu))
        let point = panel.convertPoint(fromScreen: NSEvent.mouseLocation)
        menu.popUp(positioning: nil, at: point, in: containerView)
    }

    @objc private func closeFromMenu() {
        onClose(item.id)
    }

    @objc private func copyContent() {
        copiedResetTask?.cancel()
        viewState.justCopied = false
        let message = isImagePin ? L10n.Pin.imageCopied : L10n.Pin.textCopied
        let complete: @MainActor (ClipboardMonitor.ImageWriteResult) -> Void = { [weak self, coordinator] result in
            switch result {
            case .written:
                self?.showCopyCheckmark()
                coordinator.showHUD(message, systemImage: "doc.on.doc.fill")
            case .failed:
                coordinator.showHUD(L10n.Common.copyFailed, systemImage: "exclamationmark.circle")
            case .superseded:
                break
            }
        }

        switch item.content {
        case .image(let data, let size):
            let ticket = coordinator.monitor.beginCopy()
            complete(coordinator.publishImagePNG(data, width: Int(size.width), height: Int(size.height), ticket: ticket))
        case .cgImage(let cgImage):
            let ticket = coordinator.monitor.beginCopy()
            let captureService = coordinator.captureService
            // Closing the pin releases its UI but never abandons a requested copy.
            Task { @MainActor [coordinator] in
                let pngData = await Task.detached(priority: .userInitiated) {
                    autoreleasepool {
                        captureService.pngData(from: cgImage)
                    }
                }.value
                guard let pngData else {
                    if coordinator.monitor.isCurrent(ticket) { complete(.failed) }
                    return
                }
                complete(coordinator.publishImagePNG(pngData, width: cgImage.width, height: cgImage.height, ticket: ticket))
            }
        case .text(let text):
            complete(coordinator.copyTextToClipboard(text) ? .written : .failed)
        }
    }

    private func showCopyCheckmark() {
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

    @objc private func saveImage() {
        switch item.content {
        case .image(let data, _):
            coordinator.saveImageData(data)
        case .cgImage(let cgImage):
            coordinator.saveCGImage(cgImage)
        case .text:
            break
        }
    }

    @objc private func recognizeText() { runVision(.text) }
    @objc private func recognizeQR() { runVision(.qrCode) }

    private func runVision(_ mode: VisionRecognitionMode) {
        setLiveTextHover(false)
        if case .image(let data, _) = item.content, !item.canReuseImageForManualRecognition {
            // Preserve ImageIO's bounded thumbnail decoder for oversized history images.
            coordinator.analyzeAndPresent(imageData: data, sourceScreen: panel.screen, mode: mode)
        } else if let image = item.image {
            coordinator.analyzeAndPresent(cgImage: image, sourceScreen: panel.screen, mode: mode)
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
    var pendingMenu: Task<Void, Never>?
    weak var containerView: PinWindowContainerView?

    var onEscape: (() -> Void)?
    var onContextMenu: (() -> Void)?
    var onStartResize: ((PinResizeHandle, CGPoint) -> Void)?
    var onStartMove: ((CGPoint) -> Void)?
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

    func screenPoint(for event: NSEvent) -> CGPoint {
        event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
    }

    // Route copy through SnapClip even when VisionKit is the first responder.
    private func handlesCopy(_ event: NSEvent) -> Bool {
        guard isImagePin, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              event.charactersIgnoringModifiers?.lowercased() == "c" else { return false }
        onCopyShortcut?()
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handlesCopy(event) || super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
            onContextMenu?()
        }
        if pendingMenu != nil {
            switch event.type {
            case .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel, .magnify:
                pendingMenu?.cancel()
                pendingMenu = nil
            default:
                break
            }
        }
        if event.type == .keyDown, isImagePin {
            if handlesCopy(event) { return }
            if event.keyCode == 53 {
                onEscape?()
                return
            }
        }
        if event.type == .leftMouseDown,
           !event.modifierFlags.contains(.control),
           let containerView {
            let localPoint = containerView.convert(event.locationInWindow, from: nil)
            let target = containerView.hoverTarget(at: localPoint)
            if target != .outside {
                // Let toolbar buttons receive clicks directly without being hijacked by resize or move.
                if target == .toolbar {
                    super.sendEvent(event)
                    return
                }

                // 8-direction edge/corner drag resize works for both image and text pins.
                if let handle = target.resizeHandle {
                    makeKey()
                    orderFrontRegardless()
                    onStartResize?(handle, screenPoint(for: event))
                    return
                }

                // Decide once at mouse-down, before trackMove consumes the whole drag.
                if isImagePin {
                    makeKey()
                    orderFrontRegardless()
                    if containerView.hasText(at: localPoint),
                       !event.modifierFlags.contains(.option),
                       !CGEventSource.keyState(.combinedSessionState, key: 49) {
                        super.sendEvent(event)
                        return
                    }
                    containerView.textOverlay?.resetSelection()
                    if event.clickCount == 2 {
                        onDoubleClick?()
                    } else {
                        onStartMove?(screenPoint(for: event))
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
        onScrollZoom?(event.scrollingDeltaY, event.hasPreciseScrollingDeltas, screenPoint(for: event))
    }

    override func magnify(with event: NSEvent) {
        guard isImagePin else {
            super.magnify(with: event)
            return
        }
        let factor = max(0.5, min(2.0, 1.0 + event.magnification))
        onMagnifyZoom?(factor, screenPoint(for: event))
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
    var onHoverChanged: ((PinHoverTarget) -> Void)?
    weak var textOverlay: ImageAnalysisOverlayView?
    private weak var hostingView: NSView?

    private var trackingArea: NSTrackingArea?
    private var toolbarRectInTopLeft: CGRect?
    private var hoverPoint: CGPoint?
    private var desiredCursor: NSCursor = .arrow

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    func embedHostingView(_ hostingView: NSView) {
        self.hostingView = hostingView
        hostingView.frame = bounds
        hostingView.autoresizingMask = [.width, .height]
        addSubview(hostingView)
    }

    func hasText(at point: CGPoint) -> Bool {
        guard let overlay = textOverlay, hoverTarget(at: point) == .content else { return false }
        return overlay.hasText(at: overlay.convert(point, from: self))
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard textOverlay != nil else { return super.hitTest(point) }
        let local = convert(point, from: superview)
        // Keep the original SwiftUI menus, toolbar, and resize targets above the text layer.
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true ||
            hoverTarget(at: local) != .content {
            return hostingView?.hitTest(local)
        }
        return super.hitTest(point)
    }

    func refreshLiveTextCursor() {
        guard let point = hoverPoint else { return }
        updateCursor(at: point, target: hoverTarget(at: point))
    }

    func setToolbarRectInTopLeft(_ rect: CGRect?) {
        guard toolbarRectInTopLeft != rect else { return }
        toolbarRectInTopLeft = rect
        // SwiftUI reports the toolbar after mouseEntered, sometimes with a stationary pointer.
        if let hoverPoint { updateHover(at: hoverPoint) }
    }

    func hoverTarget(at point: CGPoint) -> PinHoverTarget {
        PinHoverTarget(point: point, in: bounds, toolbar: toolbarRectInBounds())
    }

    func refreshHoverStateFromCurrentMouse() {
        guard let window else { return }
        let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        updateHover(at: convert(windowPoint, from: nil))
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
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        updateHover(at: nil)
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

    private func updateHover(at point: CGPoint?) {
        let target = point.map { hoverTarget(at: $0) } ?? .outside
        hoverPoint = target == .outside ? nil : point
        onHoverChanged?(target)
        updateCursor(at: hoverPoint, target: target)
    }

    private func updateCursor(at point: CGPoint?, target: PinHoverTarget) {
        if let handle = target.resizeHandle {
            desiredCursor = PinResizeCursor.cursor(for: handle)
        } else if target == .content, let point, let overlay = textOverlay,
                  overlay.hasText(at: overlay.convert(point, from: self)) {
            desiredCursor = .iBeam
        } else {
            desiredCursor = .arrow
        }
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
