import AppKit
import Carbon
import Observation
import SnapClipCore
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case hotKeys
    case permissions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L10n.Settings.general
        case .hotKeys: return L10n.Settings.shortcuts
        case .permissions: return L10n.Settings.permissions
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .hotKeys: return "keyboard"
        case .permissions: return "lock.shield"
        }
    }

    var toolbarItemIdentifier: NSToolbarItem.Identifier {
        NSToolbarItem.Identifier("snapclip.settings.\(rawValue)")
    }

    init?(toolbarIdentifier: NSToolbarItem.Identifier) {
        guard let match = Self.allCases.first(where: { $0.toolbarItemIdentifier == toolbarIdentifier }) else {
            return nil
        }
        self = match
    }
}

struct HotKeyConflictNotice: Equatable {
    let action: HotKeyAction
    let message: String
}

@MainActor
@Observable
final class SettingsViewModel {
    var selectedTab: SettingsTab = .general
    var launchAtLogin = LaunchAtLoginManager.isEnabled
    private(set) var recordingAction: HotKeyAction?
    private(set) var conflictNotice: HotKeyConflictNotice?
    var liveModifiers: NSEvent.ModifierFlags = []
    private(set) var diskUsageBytes: Int64?

    private var diskUsageTask: Task<Void, Never>?

    func refreshStatus(coordinator: AppCoordinator) {
        coordinator.refreshPermissions()
        launchAtLogin = LaunchAtLoginManager.isEnabled
        refreshDiskUsage(store: coordinator.store)
    }

    func refreshDiskUsage(store: ClipboardStore, debounce: Bool = false) {
        diskUsageTask?.cancel()
        diskUsageTask = Task { @MainActor [weak self] in
            if debounce {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
            }
            let bytes = await store.diskUsageBytesAsync()
            guard !Task.isCancelled, let self else { return }
            if self.diskUsageBytes != bytes {
                self.diskUsageBytes = bytes
            }
            self.diskUsageTask = nil
        }
    }

    func cancelPendingTasks() {
        diskUsageTask?.cancel()
        diskUsageTask = nil
    }

    func beginRecording(action: HotKeyAction, coordinator: AppCoordinator) {
        if recordingAction == action {
            cancelRecording(coordinator: coordinator)
            return
        }
        if recordingAction == nil {
            coordinator.hotKeyManager.unregisterAll()
        }
        conflictNotice = nil
        liveModifiers = NSEvent.modifierFlags
        recordingAction = action
    }

    func cancelRecording(coordinator: AppCoordinator) {
        guard recordingAction != nil else { return }
        recordingAction = nil
        conflictNotice = nil
        coordinator.hotKeyManager.registerDefaults(from: coordinator.settings)
    }

    func record(_ key: UInt32, flags: NSEvent.ModifierFlags, coordinator: AppCoordinator) {
        guard let action = recordingAction, !HotKeyBinding.isModifierKeyCode(key) else { return }
        if Int(key) == kVK_Escape {
            cancelRecording(coordinator: coordinator)
            return
        }
        if flags.isEmpty && (Int(key) == kVK_Delete || Int(key) == kVK_ForwardDelete) {
            clearHotKey(for: action, coordinator: coordinator)
            return
        }
        guard let binding = HotKeyBinding.make(keyCode: key, cocoaModifiers: flags) else {
            let message = flags.intersection([.command, .control, .option]).isEmpty
                ? L10n.Settings.useModifier : L10n.Settings.invalidKey
            conflictNotice = HotKeyConflictNotice(action: action, message: message)
            return
        }
        if let other = coordinator.settings.conflictingAction(for: binding, excluding: action) {
            conflictNotice = HotKeyConflictNotice(action: action, message: L10n.Settings.conflict(other.title))
            return
        }
        let failure = coordinator.updateHotKey(binding, for: action)
        finishChange(failure, action: action, proposed: binding)
    }

    func clearHotKey(for action: HotKeyAction, coordinator: AppCoordinator) {
        finishChange(coordinator.updateHotKey(nil, for: action), action: action)
    }

    func resetHotKey(for action: HotKeyAction, coordinator: AppCoordinator) {
        finishChange(coordinator.resetHotKey(for: action), action: action, proposed: action.defaultBinding)
    }

    func resetAllHotKeys(coordinator: AppCoordinator) {
        finishChange(coordinator.resetAllHotKeys())
    }

    private func finishChange(_ failure: HotKeyChangeFailure?, action: HotKeyAction? = nil, proposed: HotKeyBinding? = nil) {
        recordingAction = nil
        switch failure {
        case .conflict(let other):
            conflictNotice = HotKeyConflictNotice(action: action ?? other, message: L10n.Settings.conflict(other.title))
        case .unavailable(let failed):
            let key = proposed ?? failed.defaultBinding
            conflictNotice = HotKeyConflictNotice(action: failed, message: L10n.Settings.bindingUnavailable(key.displayLabel))
        case nil:
            conflictNotice = nil
        }
    }
}

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {
    static let windowWidth: CGFloat = 500
    private static let minContentHeight: CGFloat = 156
    private static let maxContentHeight: CGFloat = 640

    private unowned let coordinator: AppCoordinator
    private let viewModel: SettingsViewModel
    private let hostingController: NSHostingController<SettingsView>
    private let window: NSWindow
    private let toolbar: NSToolbar

    private var keyMonitor: Any?
    private var appActiveObserver: Any?
    private var permissionPollTask: Task<Void, Never>?
    var onClose: (() -> Void)?

    init(coordinator: AppCoordinator, initialTab: SettingsTab = .general) {
        self.coordinator = coordinator
        self.viewModel = SettingsViewModel()
        self.viewModel.selectedTab = initialTab
        self.viewModel.refreshStatus(coordinator: coordinator)

        let rootView = SettingsView(coordinator: coordinator, viewModel: viewModel)
        self.hostingController = NSHostingController(rootView: rootView)
        self.hostingController.sizingOptions = []

        self.window = NSWindow(contentViewController: hostingController)
        self.toolbar = NSToolbar(identifier: NSToolbar.Identifier("SnapClipSettingsToolbar"))

        super.init()

        configureWindow()
        configureToolbar()
        installObservers()
        updateWindowSize(animated: false)
    }

    func show(tab: SettingsTab? = nil) {
        if let tab, tab != viewModel.selectedTab {
            selectTab(tab, animated: window.isVisible)
        }
        viewModel.refreshStatus(coordinator: coordinator)
        if !window.isVisible {
            updateWindowSize(animated: false)
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        startPermissionPollingIfNeeded()
    }

    func close() {
        window.makeFirstResponder(nil)
        window.close()
    }

    func selectTab(_ tab: SettingsTab, animated: Bool = true) {
        guard viewModel.selectedTab != tab else { return }
        window.makeFirstResponder(nil)
        viewModel.cancelRecording(coordinator: coordinator)
        viewModel.selectedTab = tab
        toolbar.selectedItemIdentifier = tab.toolbarItemIdentifier
        window.title = tab.title
        viewModel.refreshStatus(coordinator: coordinator)
        scheduleResize(animated: animated)
        startPermissionPollingIfNeeded()
    }

    // MARK: - Setup

    private func configureWindow() {
        window.delegate = self
        window.title = viewModel.selectedTab.title
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.setContentSize(NSSize(width: Self.windowWidth, height: 340))
    }

    private func configureToolbar() {
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        toolbar.selectedItemIdentifier = viewModel.selectedTab.toolbarItemIdentifier
        window.toolbar = toolbar
    }

    private func installObservers() {
        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.window.isVisible else { return }
                self.viewModel.refreshStatus(coordinator: self.coordinator)
                self.startPermissionPollingIfNeeded()
            }
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self, self.window.isKeyWindow, self.window.attachedSheet == nil,
                      event.window == self.window else { return false }
                return self.handleWindowKeyEvent(event)
            }
            return handled ? nil : event
        }
    }

    private func handleWindowKeyEvent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        if event.type == .flagsChanged {
            if viewModel.recordingAction != nil { viewModel.liveModifiers = flags }
            return false
        }
        // Closing the window always wins over recording a global shortcut.
        if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "w" {
            close()
            return true
        }
        if viewModel.recordingAction != nil {
            if !event.isARepeat {
                viewModel.record(UInt32(event.keyCode), flags: flags, coordinator: coordinator)
            }
            return true
        }
        if flags == .command {
            switch event.charactersIgnoringModifiers {
            case "1": selectTab(.general)
            case "2": selectTab(.hotKeys)
            case "3": selectTab(.permissions)
            default: return false
            }
            return true
        }
        if flags.isEmpty && Int(event.keyCode) == kVK_Escape {
            close()
            return true
        }
        return false
    }

    // MARK: - Sizing

    private func scheduleResize(animated: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.updateWindowSize(animated: animated)
        }
    }

    private func updateWindowSize(animated: Bool) {
        hostingController.view.layoutSubtreeIfNeeded()
        let fitted = hostingController.sizeThatFits(
            in: CGSize(width: Self.windowWidth, height: Self.maxContentHeight)
        )
        let targetHeight = min(
            max(ceil(fitted.height), Self.minContentHeight),
            Self.maxContentHeight
        )
        let targetContentSize = NSSize(width: Self.windowWidth, height: targetHeight)
        let targetFrameSize = window.frameRect(
            forContentRect: NSRect(origin: .zero, size: targetContentSize)
        ).size

        let currentFrame = window.frame
        if abs(currentFrame.width - targetFrameSize.width) < 1 &&
            abs(currentFrame.height - targetFrameSize.height) < 1 {
            return
        }

        let newOrigin = NSPoint(
            x: currentFrame.origin.x,
            y: currentFrame.maxY - targetFrameSize.height
        )
        let newFrame = NSRect(origin: newOrigin, size: targetFrameSize)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.setFrame(newFrame, display: true, animate: animated && !reduceMotion)
    }

    // MARK: - Permission Polling

    private var hasMissingPermissions: Bool {
        !coordinator.permissions.screenRecording || !coordinator.permissions.accessibility
    }

    private func startPermissionPollingIfNeeded() {
        permissionPollTask?.cancel()
        guard window.isVisible, hasMissingPermissions else { return }
        permissionPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1200))
                guard !Task.isCancelled, let self, self.window.isVisible else { break }
                self.coordinator.refreshPermissions()
                if !self.hasMissingPermissions { break }
            }
        }
    }

    // MARK: - NSWindowDelegate

    func windowDidBecomeKey(_ notification: Notification) {
        viewModel.refreshStatus(coordinator: coordinator)
        startPermissionPollingIfNeeded()
    }

    func windowDidResignKey(_ notification: Notification) {
        viewModel.cancelRecording(coordinator: coordinator)
    }

    func windowWillClose(_ notification: Notification) {
        viewModel.cancelRecording(coordinator: coordinator)
        viewModel.cancelPendingTasks()
        permissionPollTask?.cancel()
        permissionPollTask = nil
        if let observer = appActiveObserver {
            NotificationCenter.default.removeObserver(observer)
            appActiveObserver = nil
        }
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        onClose?()
    }

    // MARK: - NSToolbarDelegate

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.toolbarItemIdentifier)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.toolbarItemIdentifier)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.toolbarItemIdentifier)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard let tab = SettingsTab(toolbarIdentifier: itemIdentifier) else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = tab.title
        item.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: tab.title)
        item.target = self
        item.action = #selector(handleToolbarItemSelected(_:))
        return item
    }

    @objc private func handleToolbarItemSelected(_ sender: NSToolbarItem) {
        guard let tab = SettingsTab(toolbarIdentifier: sender.itemIdentifier) else { return }
        selectTab(tab, animated: true)
    }
}
