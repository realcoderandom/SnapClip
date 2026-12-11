import AppKit
import Carbon
import CoreGraphics
import Observation
import SnapClipCore
import SwiftUI

public enum CaptureAction: Sendable {
    case copy
    case pin
    case ocr
    case save
}

enum CaptureSelectionDragMode: Equatable {
    case creating(start: CGPoint, current: CGPoint)
    case moving(initialRect: CGRect, start: CGPoint)
    case resizing(handle: CaptureResizeHandle, initialRect: CGRect)
    case annotating
}

enum CaptureOverlayCursor: Equatable {
    case crosshair
    case arrow
    case openHand
    case closedHand
    case resize(CaptureResizeHandle)

    var nsCursor: NSCursor {
        switch self {
        case .crosshair:
            return .crosshair
        case .arrow:
            return .arrow
        case .openHand:
            return .openHand
        case .closedHand:
            return .closedHand
        case .resize(let handle):
            return Self.resizeCursor(for: handle)
        }
    }

    private static func resizeCursor(for handle: CaptureResizeHandle) -> NSCursor {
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
        case .topLeft, .topRight, .bottomRight, .bottomLeft:
            return .crosshair
        }
    }
}

@MainActor
@Observable
final class CaptureSelectionState {
    var hoveredWindow: CapturedWindowInfo?
    var pendingDragStart: CGPoint?
    var dragMode: CaptureSelectionDragMode?
    var finalizedRect: CGRect?
    var finalizedLabel: String?

    var activeTool: CaptureAnnotationTool?
    var selectedColor: CaptureAnnotationColor = .red
    var selectedStrokeSize: CaptureStrokeSize = .medium
    var selectedBlurMode: CaptureBlurMode = .pixelate
    var annotations: [CaptureAnnotation] = []
    var draftAnnotation: CaptureAnnotation?

    var pixelatedPreviewImage: CGImage?
    var blurredPreviewImage: CGImage?

    var isDraggingSelection: Bool {
        if case .creating = dragMode { return true }
        return false
    }

    var isManipulatingSelection: Bool {
        switch dragMode {
        case .moving, .resizing, .annotating:
            return true
        case .creating, .none:
            return false
        }
    }

    var allAnnotationsForRendering: [CaptureAnnotation] {
        if let draftAnnotation {
            return annotations + [draftAnnotation]
        }
        return annotations
    }

    var activeRect: CGRect? {
        if let finalizedRect { return finalizedRect }
        if case let .creating(start, current) = dragMode {
            return CGRect(
                x: min(start.x, current.x),
                y: min(start.y, current.y),
                width: abs(current.x - start.x),
                height: abs(current.y - start.y)
            )
        }
        return hoveredWindow?.frameInDisplay
    }

    var isPreviewingWindow: Bool {
        finalizedRect == nil && dragMode == nil && hoveredWindow != nil
    }

    func toggleTool(_ tool: CaptureAnnotationTool) {
        if activeTool == tool {
            activeTool = nil
        } else {
            activeTool = tool
        }
        draftAnnotation = nil
    }

    @discardableResult
    func undoLastAnnotation() -> Bool {
        if draftAnnotation != nil {
            draftAnnotation = nil
            if case .annotating = dragMode {
                dragMode = nil
            }
            return true
        }
        guard !annotations.isEmpty else { return false }
        annotations.removeLast()
        return true
    }

    func clearSelection() {
        finalizedRect = nil
        finalizedLabel = nil
        pendingDragStart = nil
        dragMode = nil
        activeTool = nil
        annotations.removeAll()
        draftAnnotation = nil
    }

    /// Returns true if an active state was stepped back / cleared; false if overlay should dismiss.
    func handleEscape() -> Bool {
        if draftAnnotation != nil {
            draftAnnotation = nil
            if case .annotating = dragMode {
                dragMode = nil
            }
            return true
        }
        if activeTool != nil {
            activeTool = nil
            return true
        }
        if finalizedRect != nil || dragMode != nil {
            clearSelection()
            return true
        }
        return false
    }
}

private enum CaptureKeyCommand {
    case escape
    case confirm
    case pin
    case ocr
    case save
    case undo
    case tool(CaptureAnnotationTool)
}

@MainActor
public final class CaptureOverlayController {
    private let screen: NSScreen
    private let snapshot: DisplayCaptureSnapshot
    private unowned let coordinator: AppCoordinator
    private let panel: OverlayPanel
    private let rootView: CaptureOverlayRootView
    private let selectionState: CaptureSelectionState
    private var hotKeySession: CaptureHotKeySession?
    private var pixelatePreviewTask: Task<Void, Never>?
    private var blurPreviewTask: Task<Void, Never>?
    private var isShown = false

    public init(
        screen: NSScreen,
        snapshot: DisplayCaptureSnapshot,
        coordinator: AppCoordinator
    ) {
        self.screen = screen
        self.snapshot = snapshot
        self.coordinator = coordinator

        let state = CaptureSelectionState()
        let mouseGlobal = NSEvent.mouseLocation
        let initialMouseInView = CGPoint(
            x: mouseGlobal.x - screen.frame.origin.x,
            y: screen.frame.maxY - mouseGlobal.y
        )
        state.hoveredWindow = snapshot.topWindow(at: initialMouseInView)
        self.selectionState = state

        let panel = OverlayPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = true
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = false
        panel.acceptsMouseMovedEvents = true
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        self.panel = panel

        let rootView = CaptureOverlayRootView(
            frame: CGRect(origin: .zero, size: screen.frame.size),
            backdropImage: snapshot.image,
            backingScaleFactor: screen.backingScaleFactor
        )
        self.rootView = rootView

        let overlayView = CaptureOverlayView(
            snapshot: snapshot,
            screenSize: screen.frame.size,
            state: state,
            onAction: { [weak self] action, selectionRect in
                self?.completeSelection(action: action, selectionRect: selectionRect)
            },
            onCancel: { [weak coordinator] in
                coordinator?.finishCaptureOverlay()
            },
            onToolbarHoverChanged: { [weak self] hovering in
                self?.rootView.setHoveringToolbar(hovering)
            },
            onInteractionCursorChanged: { [weak self] cursor in
                self?.handleInteractionCursorChanged(cursor)
            },
            onEnsureBlurPreview: { [weak self] mode in
                self?.ensureBlurPreviewImage(for: mode)
            }
        )

        let hostingView = CaptureHostingView(rootView: overlayView)
        hostingView.sizingOptions = []
        hostingView.frame = rootView.bounds
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        rootView.embedOverlayView(hostingView)

        rootView.onMouseMoved = { [weak self] topLeftPoint in
            self?.handleMouseMoved(at: topLeftPoint)
        }

        panel.onKeyCommand = { [weak self] command in
            self?.handleKeyCommand(command)
        }

        panel.contentView = rootView
    }

    public func show() {
        guard !isShown else { return }
        isShown = true

        // Place frame strictly matching screen.frame (unconstrained above menu bar / notch)
        // and display without activating SnapClip so active apps & fullscreen Spaces never jump.
        panel.setFrame(screen.frame, display: true)
        panel.orderFrontRegardless()
        panel.makeKey()
        rootView.applyCurrentCursor()

        let session = CaptureHotKeySession { [weak self] command in
            self?.handleKeyCommand(command)
        }
        session.activate()
        hotKeySession = session
    }

    public func close() {
        guard isShown else { return }
        isShown = false

        hotKeySession?.invalidate()
        hotKeySession = nil
        pixelatePreviewTask?.cancel()
        pixelatePreviewTask = nil
        blurPreviewTask?.cancel()
        blurPreviewTask = nil
        selectionState.pixelatedPreviewImage = nil
        selectionState.blurredPreviewImage = nil
        rootView.setHoveringToolbar(false)
        panel.orderOut(nil)
        NSCursor.arrow.set()
    }

    private func handleMouseMoved(at topLeftPoint: CGPoint) {
        if let finalizedRect = selectionState.finalizedRect {
            guard !selectionState.isManipulatingSelection else { return }
            updateHoverCursor(at: topLeftPoint, in: finalizedRect)
            return
        }

        rootView.setContentCursor(.crosshair)
        guard !selectionState.isDraggingSelection else {
            return
        }
        let matched = snapshot.topWindow(at: topLeftPoint)
        if selectionState.hoveredWindow?.id != matched?.id {
            selectionState.hoveredWindow = matched
        }
    }

    private func handleInteractionCursorChanged(_ cursor: CaptureOverlayCursor?) {
        if let cursor {
            rootView.setContentCursor(cursor)
            return
        }

        // Interaction ended: recompute cursor for the current mouse position.
        let mouseGlobal = NSEvent.mouseLocation
        let topLeftPoint = CGPoint(
            x: max(0, min(screen.frame.width, mouseGlobal.x - screen.frame.origin.x)),
            y: max(0, min(screen.frame.height, screen.frame.maxY - mouseGlobal.y))
        )
        if let finalizedRect = selectionState.finalizedRect {
            updateHoverCursor(at: topLeftPoint, in: finalizedRect)
        } else {
            rootView.setContentCursor(.crosshair)
            selectionState.hoveredWindow = snapshot.topWindow(at: topLeftPoint)
        }
    }

    private func updateHoverCursor(at topLeftPoint: CGPoint, in rect: CGRect) {
        if selectionState.activeTool != nil {
            rootView.setContentCursor(.crosshair)
            return
        }
        switch CaptureSelectionGeometry.hitTest(point: topLeftPoint, in: rect) {
        case .resize(let handle):
            rootView.setContentCursor(.resize(handle))
        case .move:
            rootView.setContentCursor(.openHand)
        case .outside:
            rootView.setContentCursor(.crosshair)
        }
    }

    private func ensureBlurPreviewImage(for mode: CaptureBlurMode) {
        let sourceImage = snapshot.image
        let targetSize = screen.frame.size

        switch mode {
        case .pixelate:
            guard selectionState.pixelatedPreviewImage == nil, pixelatePreviewTask == nil else { return }
            let blockSize = max(4, Int(CaptureAnnotationRenderer.defaultBlockPoints.rounded()))
            pixelatePreviewTask = Task { [weak self] in
                let image = await Task.detached(priority: .userInitiated) {
                    autoreleasepool {
                        CaptureAnnotationRenderer.makePixelatedImage(
                            from: sourceImage,
                            blockSizePixels: blockSize,
                            targetSize: targetSize
                        )
                    }
                }.value
                guard !Task.isCancelled, let self, self.isShown else { return }
                self.selectionState.pixelatedPreviewImage = image
                self.pixelatePreviewTask = nil
            }

        case .gaussian:
            guard selectionState.blurredPreviewImage == nil, blurPreviewTask == nil else { return }
            let radius = CaptureAnnotationRenderer.defaultBlurRadiusPoints
            blurPreviewTask = Task { [weak self] in
                let image = await Task.detached(priority: .userInitiated) {
                    autoreleasepool {
                        CaptureAnnotationRenderer.makeBlurredImage(
                            from: sourceImage,
                            radiusPixels: radius,
                            targetSize: targetSize
                        )
                    }
                }.value
                guard !Task.isCancelled, let self, self.isShown else { return }
                self.selectionState.blurredPreviewImage = image
                self.blurPreviewTask = nil
            }
        }
    }

    private func handleKeyCommand(_ command: CaptureKeyCommand) {
        guard isShown else { return }

        switch command {
        case .escape:
            if selectionState.handleEscape() {
                handleInteractionCursorChanged(nil)
            } else {
                coordinator.finishCaptureOverlay()
            }

        case .confirm:
            if let rect = selectionState.finalizedRect {
                completeSelection(action: .copy, selectionRect: rect)
            } else if let window = selectionState.hoveredWindow {
                selectionState.finalizedRect = window.frameInDisplay
                selectionState.finalizedLabel = window.ownerName
                handleInteractionCursorChanged(nil)
            }

        case .pin:
            if let rect = selectionState.finalizedRect {
                completeSelection(action: .pin, selectionRect: rect)
            }

        case .ocr:
            if let rect = selectionState.finalizedRect {
                completeSelection(action: .ocr, selectionRect: rect)
            }

        case .save:
            if let rect = selectionState.finalizedRect {
                completeSelection(action: .save, selectionRect: rect)
            }

        case .undo:
            _ = selectionState.undoLastAnnotation()

        case .tool(let tool):
            guard selectionState.finalizedRect != nil else { return }
            selectionState.toggleTool(tool)
            if selectionState.activeTool == .redact {
                ensureBlurPreviewImage(for: selectionState.selectedBlurMode)
            }
            handleInteractionCursorChanged(nil)
        }
    }

    private func completeSelection(action: CaptureAction, selectionRect: CGRect) {
        guard let cropped = try? CaptureAnnotationRenderer.render(
            displayImage: snapshot.image,
            selectionRectInView: selectionRect,
            viewSize: screen.frame.size,
            annotations: selectionState.annotations
        ) else {
            coordinator.finishCaptureOverlay()
            return
        }

        // Convert SwiftUI top-left rect into AppKit bottom-left screen coordinates for seamless pinning.
        let screenRect = CGRect(
            x: screen.frame.origin.x + selectionRect.origin.x,
            y: screen.frame.origin.y + (screen.frame.height - selectionRect.origin.y - selectionRect.height),
            width: selectionRect.width,
            height: selectionRect.height
        )

        coordinator.handleCapturedImage(cropped, action: action, screenRect: screenRect)
    }
}

// MARK: - Unconstrained Full-Display Overlay Panel

private final class OverlayPanel: NSPanel {
    var onKeyCommand: ((CaptureKeyCommand) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // Prevent AppKit from pushing the full-display overlay below the menu bar / notch.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override func cancelOperation(_ sender: Any?) {
        onKeyCommand?(.escape)
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "z" {
            onKeyCommand?(.undo)
            return
        }

        switch event.keyCode {
        case UInt16(kVK_Escape):
            onKeyCommand?(.escape)
        case UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter):
            onKeyCommand?(.confirm)
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "p":
                onKeyCommand?(.pin)
            case "o":
                onKeyCommand?(.ocr)
            case "s":
                onKeyCommand?(.save)
            case "1":
                onKeyCommand?(.tool(.rectangle))
            case "2":
                onKeyCommand?(.tool(.arrow))
            case "3":
                onKeyCommand?(.tool(.freehand))
            case "4":
                onKeyCommand?(.tool(.redact))
            default:
                super.keyDown(with: event)
            }
        }
    }
}

// MARK: - Pixel-Locked Backdrop & Always-Active Cursor/Hover Root View

private final class CaptureOverlayRootView: NSView {
    private let backdropLayer = CALayer()
    private var trackingAreaRef: NSTrackingArea?
    private var isHoveringToolbar = false
    private var contentCursor: CaptureOverlayCursor = .crosshair

    var onMouseMoved: ((CGPoint) -> Void)?

    init(frame: NSRect, backdropImage: CGImage, backingScaleFactor: CGFloat) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        backdropLayer.contents = backdropImage
        backdropLayer.contentsGravity = .resize
        backdropLayer.contentsScale = backingScaleFactor
        backdropLayer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "frame": NSNull(),
            "contents": NSNull()
        ]
        backdropLayer.frame = bounds
        layer?.addSublayer(backdropLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    func embedOverlayView(_ view: NSView) {
        addSubview(view)
    }

    func setHoveringToolbar(_ hovering: Bool) {
        guard isHoveringToolbar != hovering else { return }
        isHoveringToolbar = hovering
        applyCurrentCursor()
    }

    func setContentCursor(_ cursor: CaptureOverlayCursor) {
        guard contentCursor != cursor else { return }
        contentCursor = cursor
        applyCurrentCursor()
    }

    func applyCurrentCursor() {
        (isHoveringToolbar ? NSCursor.arrow : contentCursor.nsCursor).set()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropLayer.frame = bounds
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        applyCurrentCursor()
        let pointInView = convert(event.locationInWindow, from: nil)
        let topLeftPoint = CGPoint(
            x: max(0, min(bounds.width, pointInView.x)),
            y: max(0, min(bounds.height, bounds.height - pointInView.y))
        )
        onMouseMoved?(topLeftPoint)
    }

    override func cursorUpdate(with event: NSEvent) {
        applyCurrentCursor()
    }
}

private final class CaptureHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

// MARK: - Temporary Overlay Hotkeys (Works Without Activating App or Accessibility Permission)

@MainActor
private final class CaptureHotKeySession {
    private static let signature: OSType = 0x534E434F // 'SNCO'

    private final class HandleBox: @unchecked Sendable {
        var eventHandlerRef: EventHandlerRef?
        var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]

        deinit {
            for ref in hotKeyRefs.values {
                UnregisterEventHotKey(ref)
            }
            if let handler = eventHandlerRef {
                RemoveEventHandler(handler)
            }
        }
    }

    private let handles = HandleBox()
    private let onCommand: (CaptureKeyCommand) -> Void
    private var commandMap: [UInt32: CaptureKeyCommand] = [:]
    private var nextID: UInt32 = 1

    init(onCommand: @escaping (CaptureKeyCommand) -> Void) {
        self.onCommand = onCommand
    }

    func activate() {
        installEventHandler()
        register(keyCode: UInt32(kVK_Escape), modifiers: 0, command: .escape)
        register(keyCode: UInt32(kVK_Return), modifiers: 0, command: .confirm)
        register(keyCode: UInt32(kVK_ANSI_KeypadEnter), modifiers: 0, command: .confirm)
        register(keyCode: UInt32(kVK_ANSI_P), modifiers: 0, command: .pin)
        register(keyCode: UInt32(kVK_ANSI_O), modifiers: 0, command: .ocr)
        register(keyCode: UInt32(kVK_ANSI_S), modifiers: 0, command: .save)
        register(keyCode: UInt32(kVK_ANSI_Z), modifiers: UInt32(cmdKey), command: .undo)
        register(keyCode: UInt32(kVK_ANSI_1), modifiers: 0, command: .tool(.rectangle))
        register(keyCode: UInt32(kVK_ANSI_2), modifiers: 0, command: .tool(.arrow))
        register(keyCode: UInt32(kVK_ANSI_3), modifiers: 0, command: .tool(.freehand))
        register(keyCode: UInt32(kVK_ANSI_4), modifiers: 0, command: .tool(.redact))
    }

    func invalidate() {
        for ref in handles.hotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        handles.hotKeyRefs.removeAll()
        commandMap.removeAll()
        if let handler = handles.eventHandlerRef {
            RemoveEventHandler(handler)
            handles.eventHandlerRef = nil
        }
    }

    private func register(keyCode: UInt32, modifiers: UInt32, command: CaptureKeyCommand) {
        let id = nextID
        nextID += 1

        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            handles.hotKeyRefs[id] = ref
            commandMap[id] = command
        }
    }

    private func installEventHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, eventRef, userData -> OSStatus in
            guard let eventRef, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == CaptureHotKeySession.signature else {
                return OSStatus(eventNotHandledErr)
            }

            let session = Unmanaged<CaptureHotKeySession>.fromOpaque(userData).takeUnretainedValue()
            let id = hotKeyID.id
            Task { @MainActor in
                session.handleHotKey(id: id)
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            selfPtr,
            &handles.eventHandlerRef
        )
    }

    private func handleHotKey(id: UInt32) {
        guard let command = commandMap[id] else { return }
        onCommand(command)
    }
}
