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
        case .general: return "通用"
        case .hotKeys: return "快捷键"
        case .permissions: return "权限"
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
    var permissions: PermissionStatus = PermissionsManager.currentStatus()
    var launchAtLogin: Bool = LaunchAtLoginManager.isEnabled
    var recordingAction: HotKeyAction?
    var conflictNotice: HotKeyConflictNotice?
    var diskUsageBytes: Int64 = 0
    var isHistoryPresetMenuOpen = false

    private var conflictClearTask: Task<Void, Never>?
    private var diskUsageTask: Task<Void, Never>?

    var isRecordingHotKey: Bool {
        recordingAction != nil
    }

    var hasMissingPermissions: Bool {
        !permissions.screenRecording || !permissions.accessibility
    }

    func refreshStatus(store: ClipboardStore) {
        permissions = PermissionsManager.currentStatus()
        launchAtLogin = LaunchAtLoginManager.isEnabled
        refreshDiskUsage(store: store, debounce: false)
    }

    func refreshPermissions() {
        let latest = PermissionsManager.currentStatus()
        if latest.screenRecording != permissions.screenRecording ||
            latest.accessibility != permissions.accessibility {
            permissions = latest
        }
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
        conflictClearTask?.cancel()
        conflictClearTask = nil
        diskUsageTask?.cancel()
        diskUsageTask = nil
    }

    func beginRecording(action: HotKeyAction, coordinator: AppCoordinator) {
        if recordingAction == action {
            cancelRecording(coordinator: coordinator)
            return
        }
        clearConflictNotice()
        if recordingAction == nil {
            coordinator.hotKeyManager.unregisterAll()
        }
        recordingAction = action
    }

    func cancelRecording(coordinator: AppCoordinator) {
        guard recordingAction != nil else { return }
        recordingAction = nil
        clearConflictNotice()
        coordinator.hotKeyManager.registerDefaults(from: coordinator.settings)
    }

    func commitRecording(_ binding: HotKeyBinding, for action: HotKeyAction, coordinator: AppCoordinator) {
        if let conflict = coordinator.settings.conflictingAction(for: binding, excluding: action) {
            showConflictNotice(action: action, message: "与「\(conflict.title)」冲突")
            NSSound.beep()
            return
        }

        recordingAction = nil
        clearConflictNotice()
        coordinator.updateHotKey(binding, for: action)
    }

    func clearHotKey(for action: HotKeyAction, coordinator: AppCoordinator) {
        let wasRecording = recordingAction != nil
        if recordingAction == action {
            recordingAction = nil
        }
        clearConflictNotice()
        coordinator.updateHotKey(nil, for: action)
        if wasRecording && recordingAction != nil {
            coordinator.hotKeyManager.unregisterAll()
        }
    }

    func resetHotKey(for action: HotKeyAction, coordinator: AppCoordinator) {
        if recordingAction == action {
            recordingAction = nil
        }
        clearConflictNotice()
        coordinator.resetHotKey(for: action)
    }

    func resetAllHotKeys(coordinator: AppCoordinator) {
        recordingAction = nil
        clearConflictNotice()
        coordinator.resetAllHotKeys()
    }

    func showConflictNotice(action: HotKeyAction, message: String) {
        conflictClearTask?.cancel()
        conflictNotice = HotKeyConflictNotice(action: action, message: message)
        conflictClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            self?.conflictNotice = nil
        }
    }

    func clearConflictNotice() {
        conflictClearTask?.cancel()
        conflictClearTask = nil
        conflictNotice = nil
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
        self.viewModel.refreshStatus(store: coordinator.store)

        let rootView = SettingsView(
            coordinator: coordinator,
            viewModel: viewModel,
            onLayoutNeedsUpdate: {}
        )
        self.hostingController = NSHostingController(rootView: rootView)
        self.hostingController.sizingOptions = []

        self.window = NSWindow(contentViewController: hostingController)
        self.toolbar = NSToolbar(identifier: NSToolbar.Identifier("SnapClipSettingsToolbar"))

        super.init()

        self.hostingController.rootView = SettingsView(
            coordinator: coordinator,
            viewModel: viewModel,
            onLayoutNeedsUpdate: { [weak self] in
                self?.scheduleResize(animated: true)
            }
        )

        configureWindow()
        configureToolbar()
        installObservers()
        updateWindowSize(animated: false)
    }

    func show(tab: SettingsTab? = nil) {
        if let tab, tab != viewModel.selectedTab {
            selectTab(tab, animated: window.isVisible)
        }
        viewModel.refreshStatus(store: coordinator.store)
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
        viewModel.isHistoryPresetMenuOpen = false
        if viewModel.isRecordingHotKey {
            viewModel.cancelRecording(coordinator: coordinator)
        }
        viewModel.selectedTab = tab
        toolbar.selectedItemIdentifier = tab.toolbarItemIdentifier
        window.title = tab.title
        viewModel.refreshStatus(store: coordinator.store)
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
                self.viewModel.refreshStatus(store: self.coordinator.store)
                self.scheduleResize(animated: true)
                self.startPermissionPollingIfNeeded()
            }
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self, self.window.isKeyWindow else { return false }
                if self.viewModel.isRecordingHotKey {
                    return false
                }
                return self.handleWindowKeyEvent(event)
            }
            return handled ? nil : event
        }
    }

    private func handleWindowKeyEvent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if flags == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "1":
                selectTab(.general)
                return true
            case "2":
                selectTab(.hotKeys)
                return true
            case "3":
                selectTab(.permissions)
                return true
            case "w":
                close()
                return true
            default:
                break
            }
        }

        if flags.isEmpty && Int(event.keyCode) == kVK_Escape {
            if viewModel.isHistoryPresetMenuOpen {
                withAnimation(.easeOut(duration: 0.16)) {
                    viewModel.isHistoryPresetMenuOpen = false
                }
                return true
            }
            if window.firstResponder is NSTextView {
                return false
            }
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
        window.setFrame(newFrame, display: true, animate: animated)
    }

    // MARK: - Permission Polling

    private func startPermissionPollingIfNeeded() {
        permissionPollTask?.cancel()
        guard window.isVisible, viewModel.hasMissingPermissions else {
            permissionPollTask = nil
            return
        }
        permissionPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1200))
                guard !Task.isCancelled, let self, self.window.isVisible else { break }
                let hadMissing = self.viewModel.hasMissingPermissions
                self.viewModel.refreshPermissions()
                if hadMissing != self.viewModel.hasMissingPermissions {
                    self.scheduleResize(animated: true)
                }
                if !self.viewModel.hasMissingPermissions {
                    break
                }
            }
        }
    }

    // MARK: - NSWindowDelegate

    func windowDidBecomeKey(_ notification: Notification) {
        viewModel.refreshStatus(store: coordinator.store)
        startPermissionPollingIfNeeded()
    }

    func windowDidResignKey(_ notification: Notification) {
        if viewModel.isHistoryPresetMenuOpen {
            viewModel.isHistoryPresetMenuOpen = false
        }
        if viewModel.isRecordingHotKey {
            viewModel.cancelRecording(coordinator: coordinator)
        }
    }

    func windowWillClose(_ notification: Notification) {
        if viewModel.isRecordingHotKey {
            viewModel.cancelRecording(coordinator: coordinator)
        }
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
