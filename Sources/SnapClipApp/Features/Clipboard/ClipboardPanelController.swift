import AppKit
import Carbon.HIToolbox
import Observation
import SnapClipCore
import SwiftUI

@MainActor
@Observable
final class ClipboardPanelState {
    enum Preview {
        case quickLook
        case reader(ClipboardReaderState)
    }

    enum Confirmation {
        case exclusion(ClipboardExclusionRequest)
        case clearUnpinned(Set<UUID>)
    }

    var presentationToken: Int = 0
    var isPresented: Bool = false
    var isDormant: Bool = true
    var preview: Preview?
    var isShowingQuickLook: Bool { preview != nil }
    var reader: ClipboardReaderState? {
        guard case .reader(let reader) = preview else { return nil }
        return reader
    }
    var isShowingShortcutsHelp: Bool = false
    var confirmation: Confirmation?
    var recognitionMode: VisionRecognitionMode?
    var pasteTarget: NSRunningApplication?
    var searchTask: Task<Void, Never>?
    var searchQuery = ""
    var isSearchFocused = false
    var isCommandHeld = false
    @ObservationIgnored weak var searchField: NSTextField?
    @ObservationIgnored var clickedRowID: UUID?

    func beginPresentation() {
        clickedRowID = nil
        searchQuery = ""
        isCommandHeld = false
        isDormant = false
        preview = nil
        isShowingShortcutsHelp = false
        confirmation = nil
        recognitionMode = nil
        isPresented = true
        presentationToken &+= 1
    }

    func focusSearch(selectAll: Bool = false) {
        guard confirmation == nil, recognitionMode == nil, preview == nil,
              let searchField, let window = searchField.window else { return }
        let entering = searchField.currentEditor() == nil
        if entering { window.makeFirstResponder(searchField) }
        guard let editor = searchField.currentEditor() else { return }
        isSearchFocused = true
        if selectAll {
            editor.selectAll(nil)
        } else if entering {
            editor.selectedRange = NSRange(location: editor.string.utf16.count, length: 0)
        }
    }

    func focusList() {
        if let field = searchField, field.currentEditor() != nil {
            field.window?.makeFirstResponder(nil)
        }
        isSearchFocused = false
    }

    @ObservationIgnored
    var onKeyCommand: ((ClipboardPanelCommand) -> Bool)?

    func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
    }
}

@MainActor
public final class ClipboardPanelController: NSObject, NSWindowDelegate {
    private static let idleCleanupDelay: Duration = .seconds(15)
    static let minPanelSize = NSSize(width: 640, height: 440)
    static let maxPanelSize = NSSize(width: 1200, height: 900)

    private unowned let coordinator: AppCoordinator
    private let panel: FloatingPanel
    private let effectView: FrostedPanelEffectView
    private let panelState = ClipboardPanelState()
    private nonisolated(unsafe) var globalMouseMonitor: Any?
    private nonisolated(unsafe) var localMouseMonitor: Any?
    private nonisolated(unsafe) var localKeyMonitor: Any?
    private nonisolated(unsafe) var idleCleanupTask: Task<Void, Never>?

    /// The application that was frontmost right before the clipboard panel appeared.
    public var previousFrontmostApp: NSRunningApplication? { panelState.pasteTarget }

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        let initialRect = NSRect(origin: .zero, size: ClipboardHistoryView.defaultPanelSize)
        self.panel = FloatingPanel(
            contentRect: initialRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView, .resizable]
        )
        let effectView = FrostedPanelEffectView(cornerRadius: ClipboardHistoryView.panelCornerRadius)
        effectView.setActive(false)
        self.effectView = effectView
        super.init()

        panel.minSize = Self.minPanelSize
        panel.maxSize = Self.maxPanelSize
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.onEscape = { [weak self] in
            guard let self else { return }
            if self.panelState.onKeyCommand?(.escape) != true {
                self.hide()
            }
        }

        effectView.frame = NSRect(origin: .zero, size: ClipboardHistoryView.defaultPanelSize)
        effectView.autoresizingMask = [.width, .height]

        let rootView = ClipboardHistoryView(
            coordinator: coordinator,
            panelState: panelState,
            onDismiss: { [weak self] in self?.hide() }
        )
        let hostingView = NSHostingView(rootView: rootView.environment(panelState))
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        effectView.addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: effectView.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: effectView.bottomAnchor)
        ])

        panel.contentView = effectView
        panel.invalidateShadow()
        ClipboardImageCache.shared.onMemoryPressure = { [weak self] in
            guard let self else { return }
            if self.panelState.isPresented {
                self.coordinator.store.releaseFullTextCache()
            } else {
                self.releaseCachedResourcesImmediately()
            }
        }
    }

    deinit {
        idleCleanupTask?.cancel()
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
        }
    }

    public var isVisible: Bool {
        panel.isVisible
    }

    public func toggle() {
        if panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    public func show() {
        idleCleanupTask?.cancel()
        idleCleanupTask = nil
        coordinator.cancelClipboardTransfer()
        coordinator.refreshPastePermission()

        // A panel opened from our own settings has no external paste destination.
        panelState.pasteTarget = NSWorkspace.shared.frontmostApplication.flatMap { app in
            guard app != .current, !app.isTerminated, app.processIdentifier > 0 else { return nil }
            return app
        }

        panelState.beginPresentation()
        effectView.setActive(true)

        applyFrameForPresentation()
        // Keep the previous app active: our FloatingPanel is a .nonactivatingPanel with
        // canBecomeKey = true, so makeKeyAndOrderFront gives us keyboard focus without
        // stealing app activation.
        panel.makeKeyAndOrderFront(nil)
        // The opening hotkey may already have delivered its modifier press.
        if panel.isKeyWindow { updateCommandState(NSEvent.modifierFlags) }
        panelState.focusSearch()
        panel.invalidateShadow()
        startEventMonitors()
    }

    public func hide(restoreFocus: Bool = true) {
        coordinator.cancelClipboardTransfer()
        dismiss(restoreFocus: restoreFocus)
    }

    /// A successful copy dismisses the panel but keeps its cancellable paste alive.
    func dismissAfterTransfer() {
        dismiss(restoreFocus: true)
    }

    private func dismiss(restoreFocus: Bool) {
        let target = panelState.pasteTarget
        panelState.pasteTarget = nil
        stopEventMonitors()
        panelState.focusList()
        panelState.cancelSearch()
        panelState.onKeyCommand = nil
        panelState.isCommandHeld = false
        panelState.preview = nil
        panelState.isShowingShortcutsHelp = false
        panelState.confirmation = nil
        panelState.recognitionMode = nil
        panelState.isPresented = false
        ClipboardImageCache.shared.panelDidHide()
        effectView.setActive(false)
        if panel.isVisible {
            panel.orderOut(nil)
        }
        if restoreFocus {
            PasteService.shared.restoreFocus(to: target)
        }
        scheduleIdleCleanup()
    }

    public func releaseCachedResourcesImmediately() {
        idleCleanupTask?.cancel()
        idleCleanupTask = nil
        if !panelState.isPresented {
            panelState.isDormant = true
        }
        ClipboardImageCache.shared.removeAll()
        coordinator.store.releaseFullTextCache()
    }

    private func scheduleIdleCleanup() {
        idleCleanupTask?.cancel()
        idleCleanupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.idleCleanupDelay)
            guard !Task.isCancelled, let self, !self.panelState.isPresented else { return }
            self.panelState.isDormant = true
            ClipboardImageCache.shared.removeAll()
            self.coordinator.store.releaseFullTextCache()
            self.idleCleanupTask = nil
        }
    }

    // MARK: - NSWindowDelegate

    public func windowDidBecomeKey(_ notification: Notification) {
        guard panelState.isPresented else { return }
        updateCommandState(NSEvent.modifierFlags)
    }

    public func windowDidResignKey(_ notification: Notification) {
        panelState.isCommandHeld = false
        guard panelState.isPresented, panel.isVisible else { return }
        if let keyWindow = NSApp.keyWindow, isOwnedAuxiliaryWindow(keyWindow) {
            return
        }
        hide(restoreFocus: false)
    }

    public func windowDidEndLiveResize(_ notification: Notification) {
        guard panel.isVisible else { return }
        coordinator.settings.clipboardPanelSize = panel.frame.size
        panel.invalidateShadow()
    }

    // MARK: - Event Monitors

    private func startEventMonitors() {
        if globalMouseMonitor == nil {
            globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.panel.isVisible else { return }
                    if !self.panel.frame.contains(NSEvent.mouseLocation) {
                        self.hide(restoreFocus: false)
                    }
                }
            }
        }

        if localMouseMonitor == nil {
            localMouseMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            ) { [weak self] event in
                let handled = MainActor.assumeIsolated {
                    guard let self, self.panel.isVisible else { return false }
                    // Expanding a row moves other targets under the pointer. Use
                    // AppKit's click count and the *first* tap's record, before
                    // the second mouse-down can reach a new row or thumbnail.
                    let clicked = self.panelState.clickedRowID
                    self.panelState.clickedRowID = nil
                    if event.window === self.panel, event.type == .leftMouseDown,
                       event.clickCount == 2, let clicked {
                        return self.panelState.onKeyCommand?(.submitDoubleClick(clicked)) == true
                    }
                    if !self.shouldKeepOpen(forLocalEvent: event) {
                        self.hide(restoreFocus: false)
                    }
                    return false
                }
                return handled ? nil : event
            }
        }

        if localKeyMonitor == nil {
            localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
                let handled = MainActor.assumeIsolated {
                    guard let self, self.panel.isVisible, self.panel.isKeyWindow else {
                        return false
                    }
                    self.updateCommandState(event.modifierFlags)
                    guard event.type == .keyDown else { return false }
                    return self.handleLocalKeyDown(event)
                }
                return handled ? nil : event
            }
        }
    }

    private func stopEventMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    private static let shortcutModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    private func updateCommandState(_ flags: NSEvent.ModifierFlags) {
        let held = flags.intersection(Self.shortcutModifiers) == .command
        if panelState.isCommandHeld != held { panelState.isCommandHeld = held }
    }

    private func handleLocalKeyDown(_ event: NSEvent) -> Bool {
        if panelState.confirmation != nil {
            // Keep Tab and Space available to the dialog's buttons. Never send
            // the dialog's Return to the selected history item.
            guard let command = Self.mapKeyEventToCommand(event),
                  command == .escape || command == .submitPrimary else { return false }
            return panelState.onKeyCommand?(command) ?? false
        }
        // Never steal keys while a Chinese/Japanese/Korean IME is composing text.
        if let textView = panel.firstResponder as? NSTextView, textView.hasMarkedText() {
            return false
        }

        if panelState.recognitionMode != nil {
            // The popover owns its editor, navigation and Return. Escape closes only this layer.
            if Self.mapKeyEventToCommand(event) == .escape {
                panelState.recognitionMode = nil
                return true
            }
            guard let editor = panel.firstResponder as? NSTextView else { return false }
            return ClipboardSearchField.handleEditingKey(event, editor: editor)
        }

        if let reader = panelState.reader {
            let modifiers = event.modifierFlags.intersection(Self.shortcutModifiers)
            if reader.isFinding, modifiers == .command || modifiers == [.command, .shift],
               event.charactersIgnoringModifiers?.lowercased() == "g" {
                reader.step(by: modifiers.contains(.shift) ? -1 : 1)
                return true
            }
            if let editor = reader.findField?.currentEditor() as? NSTextView {
                if ClipboardSearchField.handleEditingKey(event, editor: editor) {
                    reader.updateQuery(editor.string)
                    return true
                }
                switch Self.mapKeyEventToCommand(event) {
                case .escape, .focusSearch, .toggleQuickLook:
                    break
                case .submitPrimary, .submitPlainText:
                    reader.step(by: modifiers.contains(.shift) ? -1 : 1)
                    return true
                default:
                    // Space, editing shortcuts and IME input belong to the local find field.
                    return false
                }
            }
        }

        let overlay = panelState.isShowingQuickLook || panelState.isShowingShortcutsHelp
        if !overlay, ClipboardSearchField.handleEditingKey(event, state: panelState) { return true }
        guard let command = Self.mapKeyEventToCommand(event) else {
            // Let AppKit send the first keystroke (including IME input) to the editor.
            if !overlay, panelState.searchField?.currentEditor() == nil,
               event.modifierFlags.intersection([.command, .control, .function]).isEmpty,
               let character = event.charactersIgnoringModifiers?.unicodeScalars.first,
               !CharacterSet.controlCharacters.contains(character) {
                panelState.focusSearch()
            }
            return false
        }
        // The search field starts focused. Let ⌘⌫ act on history only when
        // there is no search text to edit, and preserve the editor's undo.
        if !overlay, let editor = panelState.searchField?.currentEditor(),
           command == .undo || (command == .deleteSelected && !editor.string.isEmpty) {
            return false
        }
        if event.isARepeat {
            switch command {
            case .toggleDetail, .toggleQuickLook, .pinToScreen, .toggleShortcutsHelp, .deleteSelected,
                 .submitPrimary, .submitAlternate, .submitPlainText, .selectQuickSlot:
                // In particular, holding ⌘⌫ to clear the query must not start deleting rows.
                return true
            default:
                break
            }
        }
        return panelState.onKeyCommand?(command) ?? false
    }

    private static func mapKeyEventToCommand(_ event: NSEvent) -> ClipboardPanelCommand? {
        let modifiers = event.modifierFlags.intersection(shortcutModifiers)
        let keyCode = Int(event.keyCode)

        switch keyCode {
        case kVK_Escape where modifiers.isEmpty:
            return .escape

        case kVK_UpArrow:
            if modifiers == .command { return .jumpTop }
            if modifiers.isEmpty { return .moveUp }

        case kVK_DownArrow:
            if modifiers == .command { return .jumpBottom }
            if modifiers.isEmpty { return .moveDown }

        case kVK_Home where modifiers.isEmpty:
            return .jumpTop

        case kVK_End where modifiers.isEmpty:
            return .jumpBottom

        case kVK_Return, kVK_ANSI_KeypadEnter:
            if modifiers.isEmpty { return .submitPrimary }
            if modifiers == .command { return .submitAlternate }
            if modifiers == .shift { return .submitPlainText }

        case kVK_Tab:
            if modifiers.isEmpty { return .nextTab }
            if modifiers == .shift { return .previousTab }

        case kVK_Space where modifiers.isEmpty:
            // Shift-Space still goes through AppKit for a literal space in search.
            return .toggleDetail

        case kVK_Delete, kVK_ForwardDelete:
            if modifiers == .command { return .deleteSelected }

        default:
            break
        }

        // Command-letter & Command-number shortcuts
        if modifiers == .command, let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "a": return .selectInlineText
            case "c": return .copyInlineText
            case "1": return .selectQuickSlot(1)
            case "2": return .selectQuickSlot(2)
            case "3": return .selectQuickSlot(3)
            case "4": return .selectQuickSlot(4)
            case "5": return .selectQuickSlot(5)
            case "6": return .selectQuickSlot(6)
            case "7": return .selectQuickSlot(7)
            case "8": return .selectQuickSlot(8)
            case "9": return .selectQuickSlot(9)
            case "z": return .undo
            case "f": return .focusSearch
            case "p": return .pinToScreen
            case "y": return .toggleQuickLook
            case "/": return .toggleShortcutsHelp
            default: break
            }
        }

        return nil
    }

    private func shouldKeepOpen(forLocalEvent event: NSEvent) -> Bool {
        guard let eventWindow = event.window else {
            return false
        }
        return isOwnedAuxiliaryWindow(eventWindow)
    }

    private func isOwnedAuxiliaryWindow(_ window: NSWindow) -> Bool {
        if window === panel {
            return true
        }
        if panel.childWindows?.contains(where: { $0 === window }) == true {
            return true
        }
        if window.sheetParent === panel || window.parent === panel {
            return true
        }
        if window.level == .popUpMenu {
            return true
        }
        return false
    }

    // MARK: - Sizing & Placement

    private func applyFrameForPresentation() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }

        let size = preferredPanelSize(for: visible)
        let origin = preferredOrigin(for: size, mouse: mouse, visibleFrame: visible)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func preferredPanelSize(for visible: NSRect) -> NSSize {
        let maxW = min(Self.maxPanelSize.width, max(Self.minPanelSize.width, visible.width - 32))
        let maxH = min(Self.maxPanelSize.height, max(Self.minPanelSize.height, visible.height - 32))

        if let saved = coordinator.settings.clipboardPanelSize {
            return NSSize(
                width: min(max(saved.width, Self.minPanelSize.width), maxW),
                height: min(max(saved.height, Self.minPanelSize.height), maxH)
            )
        }

        let size = ClipboardHistoryView.defaultPanelSize
        return NSSize(
            width: min(size.width, maxW),
            height: min(size.height, maxH)
        )
    }

    private func preferredOrigin(for size: NSSize, mouse: NSPoint, visibleFrame visible: NSRect) -> NSPoint {
        let margin: CGFloat = 16
        let rawX: CGFloat
        let rawY: CGFloat

        switch coordinator.settings.clipboardPanelPlacement {
        case .screenCenter:
            rawX = visible.midX - size.width / 2
            rawY = visible.midY - size.height / 2 + 36
        case .nearMouse:
            rawX = mouse.x - size.width * 0.35
            rawY = mouse.y - size.height + 48
        }

        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - size.width - margin)
        let minY = visible.minY + margin
        let maxY = max(minY, visible.maxY - size.height - margin)

        return NSPoint(
            x: min(max(rawX, minX), maxX),
            y: min(max(rawY, minY), maxY)
        )
    }
}
