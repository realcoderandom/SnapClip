import AppKit
import Carbon
import CoreGraphics
import SnapClipCore
import SwiftUI

enum CaptureOverlayCursor: Equatable {
    case crosshair
    case arrow
    case openHand
    case closedHand
    case resize(CaptureResizeHandle)
    case unavailable
    case brush(CaptureStrokeSize)

    @MainActor private static let brushes = Dictionary(uniqueKeysWithValues: CaptureStrokeSize.allCases.map { size in
        let diameter = size.redactBrushWidth
        let side = diameter + 4
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2))
            NSColor.black.setStroke()
            ring.lineWidth = 3
            ring.stroke()
            NSColor.white.setStroke()
            ring.lineWidth = 1.5
            ring.stroke()
            return true
        }
        return (size, NSCursor(image: image, hotSpot: NSPoint(x: side / 2, y: side / 2)))
    })

    @MainActor var nsCursor: NSCursor {
        switch self {
        case .unavailable:
            return .operationNotAllowed
        case .brush(let size):
            return Self.brushes[size] ?? .crosshair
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
enum CaptureStartupEscape {
    static func install(_ action: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        let session = CaptureHotKeySession { _ in action() }
        session.activate(escapeOnly: true)
        return { session.invalidate() }
    }
}

@MainActor
public final class CaptureOverlayController {
    let screen: NSScreen
    private let snapshot: DisplayCaptureSnapshot
    private unowned let coordinator: AppCoordinator
    private let panel: OverlayPanel
    private let rootView: CaptureOverlayRootView
    private let selectionState: CaptureSelectionState
    private var hotKeySession: CaptureHotKeySession?
    private let previews: CapturePreviewCache
    private var exportTask: Task<Void, Never>?
    private var isShown = false

    public init(
        screen: NSScreen,
        snapshot: DisplayCaptureSnapshot,
        coordinator: AppCoordinator
    ) {
        self.screen = screen
        self.snapshot = snapshot
        self.coordinator = coordinator

        let state = CaptureSelectionState(snapshot: snapshot, viewSize: screen.frame.size)
        self.selectionState = state
        self.previews = CapturePreviewCache(source: snapshot.image, targetSize: screen.frame.size)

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
            previews: previews,
            onAction: { [weak self] action in
                self?.requestAction(action)
            },
            onCancel: { [weak coordinator] in
                coordinator?.finishCaptureOverlay()
            },
            onToolbarHoverChanged: { [weak self] hovering in
                self?.rootView.setHoveringToolbar(hovering)
            },
            onInteractionCursorChanged: { [weak self] cursor in
                self?.handleInteractionCursorChanged(cursor)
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
        rootView.onMouseExited = { [weak state] in state?.stopHover() }

        panel.onKeyCommand = { [weak self] command in
            self?.handleKeyCommand(command)
        }
        panel.onOptionChanged = { [weak state] held in
            state?.setSnappingBypassed(held)
        }
        panel.onOptionReturn = { [weak self] in
            guard let self, self.selectionState.finalizedRect == nil,
                  self.selectionState.dragMode == nil else { return }
            self.handleKeyCommand(.confirm)
        }
        panel.observeMenuTracking { [weak self] tracking in
            guard let self else { return }
            if tracking {
                self.suspendCommands()
                self.selectionState.stopHover()
            } else {
                self.activateCommands()
                self.handleInteractionCursorChanged(nil)
            }
        }

        panel.onKeyStatusChanged = { [weak self] key in
            guard let self, self.isShown else { return }
            if key {
                self.activateCommands()
                self.handleInteractionCursorChanged(nil)
            } else {
                self.suspendCommands()
                self.selectionState.stopHover()
                self.selectionState.cancelDrag()
                self.rootView.setHoveringToolbar(false)
                NSCursor.arrow.set()
            }
        }
        panel.contentView = rootView
    }

    public func show() {
        guard !isShown else { return }
        isShown = true

        // Place frame strictly matching screen.frame (unconstrained above menu bar / notch)
        // and display without activating SnapClip so active apps & fullscreen Spaces never jump.
        panel.setFrame(screen.frame, display: true)
        selectionState.setSnappingBypassed(NSEvent.modifierFlags.contains(.option))
        selectionState.updateHover(at: mouseInDisplay)
        panel.orderFrontRegardless()
        panel.makeKey()
        rootView.applyCurrentCursor()

        activateCommands()
    }

    private func activateCommands() {
        guard isShown, panel.isKeyWindow, panel.isVisible, !panel.isTrackingMenu, hotKeySession == nil else { return }
        let session = CaptureHotKeySession { [weak self] command in
            self?.handleKeyCommand(command)
        }
        session.activate()
        hotKeySession = session
    }

    private func suspendCommands() {
        hotKeySession?.invalidate()
        hotKeySession = nil
    }

    public func close() {
        guard isShown else { return }
        isShown = false

        suspendCommands()
        selectionState.stopHover()
        previews.close()
        exportTask?.cancel()
        exportTask = nil
        rootView.setHoveringToolbar(false)
        panel.orderOut(nil)
        NSCursor.arrow.set()
    }

    private var mouseInDisplay: CGPoint {
        let mouse = NSEvent.mouseLocation
        return CGPoint(x: mouse.x - screen.frame.minX, y: screen.frame.maxY - mouse.y)
    }

    private func handleMouseMoved(at topLeftPoint: CGPoint) {
        guard isShown, panel.isKeyWindow, !panel.isTrackingMenu, !selectionState.isExporting else { return }
        if let finalizedRect = selectionState.finalizedRect {
            guard !selectionState.isManipulatingSelection else { return }
            updateHoverCursor(at: topLeftPoint, in: finalizedRect)
            return
        }

        rootView.setContentCursor(.crosshair)
        selectionState.updateHover(at: topLeftPoint)
    }

    private func handleInteractionCursorChanged(_ cursor: CaptureOverlayCursor?) {
        if let cursor {
            rootView.setHoveringToolbar(false)
            rootView.setContentCursor(cursor)
            return
        }

        // Interaction ended: recompute cursor for the current mouse position.
        selectionState.setSnappingBypassed(NSEvent.modifierFlags.contains(.option))
        handleMouseMoved(at: mouseInDisplay)
    }

    private func updateHoverCursor(at topLeftPoint: CGPoint, in rect: CGRect) {
        if selectionState.activeTool != nil {
            if !selectionState.canBeginAnnotation(at: topLeftPoint) {
                rootView.setContentCursor(.unavailable)
            } else {
                rootView.setContentCursor(selectionState.activeTool == .redact ? .brush(selectionState.selectedBrushSize) : .crosshair)
            }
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

    private func handleKeyCommand(_ command: CaptureKeyCommand) {
        guard isShown, panel.isKeyWindow, panel.isVisible, !panel.isTrackingMenu else { return }
        if selectionState.isExporting {
            if case .escape = command, let exportTask {
                exportTask.cancel()
                resumeEditing(nil)
            }
            return
        }

        switch command {
        case .escape:
            if selectionState.handleEscape() {
                handleInteractionCursorChanged(nil)
            } else {
                coordinator.finishCaptureOverlay()
            }

        case .confirm:
            if selectionState.finalizedRect == nil, selectionState.dragMode == nil {
                selectionState.lockHover(at: mouseInDisplay)
                handleInteractionCursorChanged(nil)
            } else {
                requestAction(.copy)
            }
        case .pin: requestAction(.pin)
        case .ocr: requestAction(.ocr)
        case .save: requestAction(.save)
        case .undo:
            _ = selectionState.undoLastAnnotation()
            handleInteractionCursorChanged(nil)

        case .tool(let tool):
            guard selectionState.finalizedRect != nil else { return }
            selectionState.toggleTool(tool)
            if selectionState.activeTool == .redact {
                previews.ensure(selectionState.selectedBlurMode)
            }
            handleInteractionCursorChanged(nil)
        }
    }

    private func requestAction(_ action: CaptureAction) {
        guard isShown, let selectionRect = selectionState.requestAction(action) else { return }
        selectionState.exportingAction = action
        selectionState.feedback = nil
        let ticket = action == .copy ? coordinator.monitor.beginCopy() : nil
        let request = CaptureExportRequest(
            action: action, displayImage: snapshot.image, screenFrame: screen.frame,
            selection: selectionRect, annotations: selectionState.annotations
        )
        exportTask = Task { [weak self] in
            do {
                let output = try await request.prepare()
                guard !Task.isCancelled, let self, self.isShown else { return }
                self.exportTask = nil
                if case .save = output {
                    self.suspendCommands()
                    self.panel.orderOut(nil)
                    NSCursor.arrow.set()
                }
                self.coordinator.deliverCapture(output, from: self, ticket: ticket) { [weak self] message in
                    self?.resumeEditing(message)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.resumeEditing(error.localizedDescription)
            }
        }
    }

    private func resumeEditing(_ message: String?) {
        guard isShown else { return }
        exportTask = nil
        selectionState.exportingAction = nil
        selectionState.feedback = message
        if !panel.isVisible {
            panel.orderFrontRegardless()
            panel.makeKey()
            activateCommands()
        }
        handleInteractionCursorChanged(nil)
    }
}

// MARK: - Unconstrained Full-Display Overlay Panel

private final class OverlayPanel: NSPanel {
    var onKeyCommand: ((CaptureKeyCommand) -> Void)?
    var onKeyStatusChanged: ((Bool) -> Void)?
    var onOptionChanged: ((Bool) -> Void)?
    var onOptionReturn: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        // A modifier can predate the overlay (the capture shortcut uses Option).
        // Also handle flagsChanged during a stationary drag, before SwiftUI commits it.
        switch event.type {
        case .flagsChanged, .mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown:
            if !isTrackingMenu { onOptionChanged?(event.modifierFlags.contains(.option)) }
        default: break
        }
        super.sendEvent(event)
    }

    // Native menus can track without making the overlay resign key. Let the
    // menu own Return and Escape until the matching menu finishes tracking.
    private weak var trackingMenu: NSMenu?
    private var onMenuTrackingChanged: ((Bool) -> Void)?
    var isTrackingMenu: Bool { trackingMenu != nil }

    func observeMenuTracking(_ changed: @escaping (Bool) -> Void) {
        onMenuTrackingChanged = changed
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(menuBegan), name: NSMenu.didBeginTrackingNotification, object: nil)
        center.addObserver(self, selector: #selector(menuEnded), name: NSMenu.didEndTrackingNotification, object: nil)
    }

    @objc private func menuBegan(_ notification: Notification) {
        guard isKeyWindow, isVisible, !isTrackingMenu, let menu = notification.object as? NSMenu else { return }
        trackingMenu = menu
        onMenuTrackingChanged?(true)
    }

    @objc private func menuEnded(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu, menu === trackingMenu else { return }
        trackingMenu = nil
        onMenuTrackingChanged?(false)
    }

    override func becomeKey() {
        super.becomeKey()
        onKeyStatusChanged?(true)
    }

    override func resignKey() {
        super.resignKey()
        onKeyStatusChanged?(false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // Prevent AppKit from pushing the full-display overlay below the menu bar / notch.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override func cancelOperation(_ sender: Any?) {
        onKeyCommand?(.escape)
    }

    private func dispatchShortcut(_ event: NSEvent) -> Bool {
        guard let command = CaptureKeyCommand.match(
            keyCode: Int(event.keyCode), modifiers: HotKeyBinding.carbonModifiers(from: event.modifierFlags)
        ) else { return false }
        if !event.isARepeat { onKeyCommand?(command) }
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), dispatchShortcut(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        // Option is local to the picker. Leave global capture shortcuts unchanged.
        if !isTrackingMenu, HotKeyBinding.carbonModifiers(from: event.modifierFlags) == UInt32(optionKey),
           event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter {
            if !event.isARepeat { onOptionReturn?() }
            return
        }
        if !dispatchShortcut(event) { super.keyDown(with: event) }
    }
}

// MARK: - Pixel-Locked Backdrop & Always-Active Cursor/Hover Root View

private final class CaptureOverlayRootView: NSView {
    private let backdropLayer = CALayer()
    private var trackingAreaRef: NSTrackingArea?
    private var isHoveringToolbar = false
    private var contentCursor: CaptureOverlayCursor = .crosshair

    var onMouseMoved: ((CGPoint) -> Void)?
    var onMouseExited: (() -> Void)?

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
            options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pointInView = convert(event.locationInWindow, from: nil)
        let topLeftPoint = CGPoint(
            x: max(0, min(bounds.width, pointInView.x)),
            y: max(0, min(bounds.height, bounds.height - pointInView.y))
        )
        onMouseMoved?(topLeftPoint)
    }

    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        onMouseExited?()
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
    private let onCommand: @MainActor (CaptureKeyCommand) -> Void
    private var commandMap: [UInt32: CaptureKeyCommand] = [:]
    private var pressed: Set<UInt32> = []
    private static var nextID: UInt32 = 1

    init(onCommand: @escaping @MainActor (CaptureKeyCommand) -> Void) {
        self.onCommand = onCommand
    }

    func activate(escapeOnly: Bool = false) {
        installEventHandler()
        guard handles.eventHandlerRef != nil else { return }
        for binding in CaptureKeyCommand.bindings where !escapeOnly || binding.command == .escape {
            register(keyCode: UInt32(binding.keyCode), modifiers: binding.modifiers, command: binding.command)
        }
    }

    func invalidate() {
        for ref in handles.hotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        handles.hotKeyRefs.removeAll()
        commandMap.removeAll()
        pressed.removeAll()
        if let handler = handles.eventHandlerRef {
            RemoveEventHandler(handler)
            handles.eventHandlerRef = nil
        }
    }

    private func register(keyCode: UInt32, modifiers: UInt32, command: CaptureKeyCommand) {
        // An event queued by a previous overlay must never match a new session.
        let id = Self.nextID
        Self.nextID &+= 1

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
        let events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }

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
            let down = GetEventKind(eventRef) == UInt32(kEventHotKeyPressed)
            DispatchQueue.main.async {
                session.handleHotKey(id: id, down: down)
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            events.count,
            events,
            selfPtr,
            &handles.eventHandlerRef
        )
    }

    private func handleHotKey(id: UInt32, down: Bool) {
        guard down else { pressed.remove(id); return }
        guard let command = commandMap[id], pressed.insert(id).inserted else { return }
        onCommand(command)
    }
}
