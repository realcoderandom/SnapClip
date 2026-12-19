import AppKit
import SnapClipCore
import SwiftUI
import VisionKit

struct SettingsView: View {
    let coordinator: AppCoordinator
    let viewModel: SettingsViewModel

    @State private var confirmedItems: Set<UUID> = []
    @State private var showClearConfirmation = false
    @State private var showResetConfirmation = false
    @State private var showExcludedApps = false
    @State private var launchFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            switch viewModel.selectedTab {
            case .general:
                ViewThatFits(in: .vertical) {
                    generalContent.fixedSize(horizontal: false, vertical: true)
                    ScrollView { generalContent }
                }
                .frame(maxHeight: SettingsWindowController.maxContentHeight - 35)
            case .hotKeys: hotKeysTab
            case .permissions: permissionsTab
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 15)
        .padding(.bottom, 20)
        .frame(width: SettingsWindowController.windowWidth, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .sheet(isPresented: $showExcludedApps) {
            ExcludedClipboardAppsView(settings: coordinator.settings, monitor: coordinator.monitor)
        }
        .onChange(of: coordinator.store.revision) { _, _ in
            viewModel.refreshDiskUsage(store: coordinator.store, debounce: true)
        }
        .onChange(of: coordinator.clipboardDeletionToken) { _, _ in
            // A clear keeps its images on disk until the undo period ends.
            viewModel.refreshDiskUsage(store: coordinator.store, debounce: true)
        }
        .alert(L10n.Settings.confirmClear(confirmedItems.count), isPresented: $showClearConfirmation) {
            Button(L10n.Settings.clear, role: .destructive) {
                coordinator.clearUnpinnedClipboardItems(among: confirmedItems)
                confirmedItems = []
            }
            Button(L10n.Common.cancel, role: .cancel) { confirmedItems = [] }
        }
        .alert(L10n.Settings.confirmReset, isPresented: $showResetConfirmation) {
            Button(L10n.Settings.reset) { viewModel.resetAllHotKeys(coordinator: coordinator) }
            Button(L10n.Common.cancel, role: .cancel) {}
        }
    }

    // MARK: - General

    private var generalContent: some View {
        VStack(alignment: .leading, spacing: 15) { generalTab }
    }

    @ViewBuilder
    private var generalTab: some View {
        @Bindable var settings = coordinator.settings
        @Bindable var updates = coordinator.updates
        let supportsLiveText = ImageAnalyzer.isSupported
        SettingsGroup {
            SettingsRow {
                SettingsToggle(title: L10n.Settings.launchAtLogin, isOn: Binding(
                    get: { viewModel.launchAtLogin },
                    set: { enabled in
                        launchFailed = !LaunchAtLoginManager.setEnabled(enabled)
                        viewModel.launchAtLogin = LaunchAtLoginManager.isEnabled
                    }
                ))
                .disabled(!LaunchAtLoginManager.isAvailable)
                .alert(L10n.Settings.loginChangeFailed, isPresented: $launchFailed) {
                    Button(L10n.Settings.openLoginSettings) { LaunchAtLoginManager.openSettings() }
                    Button(L10n.Common.cancel, role: .cancel) {}
                }
            }
            if updates.isAvailable {
                Divider()
                SettingsRow {
                    SettingsToggle(title: L10n.Settings.automaticUpdateChecks, isOn: $updates.automaticallyChecks)
                }
            }
            Divider()
            SettingsRow {
                SettingsToggle(title: L10n.Settings.pinLiveText, isOn: Binding(
                    get: { supportsLiveText && settings.pinLiveTextEnabled },
                    set: { coordinator.setPinLiveTextEnabled($0) }
                ))
                .disabled(!supportsLiveText)
                .help(supportsLiveText ? L10n.Settings.pinLiveTextHelp : L10n.Settings.pinLiveTextUnavailable)
            }
        }

        SettingsGroup(title: L10n.Settings.clipboardPanel) {
            SettingsRow(height: 54) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.Common.defaultAction)
                    if settings.clipboardReturnAction == .paste && !coordinator.permissions.accessibility {
                        HStack(spacing: 8) {
                            Text(L10n.Settings.copyOnlyForNow).foregroundStyle(.secondary)
                            Button(action: authorizePaste) {
                                HStack(spacing: 2) {
                                    Text(L10n.Settings.enableAccessibility)
                                    Image(systemName: "arrow.up.right").imageScale(.small)
                                }
                            }
                            .buttonStyle(.link)
                        }
                        .font(.callout)
                    }
                }
                Spacer()
                Picker(L10n.Common.defaultAction, selection: $settings.clipboardReturnAction) {
                    ForEach(ClipboardReturnAction.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 208, alignment: .trailing)
            }
            Divider()
            SettingsRow {
                Text(L10n.Common.panelPlacement)
                Spacer()
                Picker(L10n.Common.panelPlacement, selection: $settings.clipboardPanelPlacement) {
                    ForEach(ClipboardPanelPlacement.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 208, alignment: .trailing)
            }
            Divider()
            SettingsRow {
                Text(L10n.Settings.panelSize)
                Spacer()
                if let size = settings.clipboardPanelSize {
                    Text(verbatim: "\(Int(size.width)) × \(Int(size.height))")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button(L10n.Settings.reset) { settings.clipboardPanelSize = nil }
                } else {
                    Text(L10n.Settings.automatic).foregroundStyle(.secondary)
                }
            }
        }

        SettingsGroup(title: L10n.Settings.history) {
            SettingsRow {
                Text(L10n.Settings.recentInMenu)
                Spacer()
                Picker(L10n.Settings.recentInMenu, selection: $settings.menuRecentCount) {
                    ForEach(AppSettings.menuRecentCountOptions, id: \.self) { count in
                        if count == 0 {
                            Text(L10n.Settings.off).tag(count)
                        } else {
                            Text(L10n.Settings.recentCount(count))
                                .accessibilityLabel(L10n.Settings.itemCount(count))
                                .tag(count)
                        }
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 208, alignment: .trailing)
                .help(L10n.Settings.recentHelp)
            }
            Divider()
            SettingsRow {
                SettingsToggle(title: L10n.Settings.recognizeImages, isOn: Binding(
                    get: { settings.clipboardImageOCRMode == .automaticBackground },
                    set: { coordinator.setClipboardImageOCRMode($0 ? .automaticBackground : .manual) }
                ))
            }
            Divider()
            SettingsRow {
                SettingsToggle(title: L10n.Settings.skipSensitive, isOn: $settings.ignoreConcealedPasteboard)
                    .help(L10n.Settings.skipSensitiveHelp)
            }
            Divider()
            SettingsRow {
                Text(L10n.Exclusions.title)
                Spacer()
                Text(L10n.Exclusions.count(settings.excludedClipboardApps.count))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Button(L10n.Exclusions.manage) { showExcludedApps = true }
                    .accessibilityLabel(L10n.Exclusions.manageLabel)
            }
            Divider()
            SettingsRow {
                Text(L10n.Settings.limit)
                Spacer()
                HistoryLimitControl(settings: settings, store: coordinator.store)
            }
            Divider()
            storageRow
        }
    }

    private var storageRow: some View {
        let pinned = coordinator.store.pinnedCount
        let unpinned = coordinator.store.items.count - pinned
        let canUndo = coordinator.pendingDeletion?.isClear == true
        return SettingsRow(height: 58) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.Settings.storageSummary(unpinned: unpinned, pinned: pinned))
                Text(viewModel.diskUsageBytes.map { $0.formatted(.byteCount(style: .file).locale(L10n.locale)) } ?? "—")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
            Spacer()
            Button {
                NSWorkspace.shared.open(coordinator.store.storageDirectoryURL)
            } label: {
                Label(L10n.Common.showInFinder, systemImage: "folder")
            }
            .labelStyle(.iconOnly)
            .help(L10n.Common.showInFinder)
            Button(canUndo ? L10n.Settings.undoClear : L10n.Settings.clearUnpinned) {
                if canUndo {
                    coordinator.undoLastClipboardDeletion()
                } else {
                    confirmedItems = coordinator.store.unpinnedIDsForClear()
                    showClearConfirmation = true
                }
            }
            .disabled(coordinator.pendingRemovalCount > 0 || (!canUndo && unpinned == 0))
        }
    }

    // MARK: - Shortcuts

    @ViewBuilder
    private var hotKeysTab: some View {
        VStack(spacing: 6) {
            HStack {
                Text(L10n.Settings.globalShortcuts).settingsHeading()
                Spacer()
                Button(L10n.Settings.resetAll) {
                    viewModel.cancelRecording(coordinator: coordinator)
                    showResetConfirmation = true
                }
                .buttonStyle(.link)
                .font(.callout)
                .disabled(!coordinator.settings.hasCustomHotKeyBindings)
            }
            .padding(.horizontal, 4)

            SettingsGroup {
                ForEach(HotKeyAction.allCases) { action in
                    if action != HotKeyAction.allCases.first { Divider() }
                    hotKeyRow(action)
                }
            }
        }

        SettingsGroup(title: L10n.Settings.duringCapture) {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                captureShortcut(L10n.Settings.clickOrDrag, L10n.Settings.selectRegion)
                captureShortcut(L10n.Settings.holdOption, L10n.Settings.selectWindow)
                captureShortcut("↵", L10n.Settings.confirmSelection)
                captureShortcut("⌘Z / ⇧⌘Z", L10n.Settings.undo)
                captureShortcut("Esc", L10n.Settings.escape)
                captureShortcut("1 / 2 / 3 / 4", L10n.Settings.annotationTools)
                captureShortcut("5 / 6 / 7 / 8 / 9", L10n.Settings.annotationMore)
                captureShortcut("V / ⌘D / ⌫", L10n.Settings.editMarks)
                captureShortcut("⌘↵", L10n.Settings.finishText)
                captureShortcut("Tab", L10n.Settings.toggleBar)
                captureShortcut("S / P / O / Q", L10n.Settings.captureActions)
                captureShortcut("G", L10n.GIF.record)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func captureShortcut(_ keys: String, _ action: String) -> some View {
        GridRow {
            Text(keys).font(.callout.weight(.medium)).fixedSize()
            Text(action)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func hotKeyRow(_ action: HotKeyAction) -> some View {
        let isRecording = viewModel.recordingAction == action
        let failed = coordinator.hotKeyManager.failedActions.contains(action)
        let notice = viewModel.conflictNotice
        let error = notice?.action == action
            ? notice?.message : (failed && !isRecording ? L10n.Settings.unavailable : nil)
        return SettingsRow(height: 54) {
            Image(systemName: action.symbolName)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(action.title)
                if let error {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            }
            Spacer()
            HotKeyRecorderControl(
                action: action,
                binding: coordinator.settings.binding(for: action),
                isRecording: isRecording,
                isCustom: coordinator.settings.isCustomBinding(for: action),
                hasError: error != nil,
                modifiers: isRecording ? viewModel.liveModifiers : [],
                onToggleRecording: { viewModel.beginRecording(action: action, coordinator: coordinator) },
                onClear: { viewModel.clearHotKey(for: action, coordinator: coordinator) },
                onReset: { viewModel.resetHotKey(for: action, coordinator: coordinator) }
            )
        }
    }

    // MARK: - Permissions

    private var permissionsTab: some View {
        let access = coordinator.screenAccess
        let openSettings = access.offersSettings
        let description = openSettings && coordinator.screenSettingsUnavailable
            ? L10n.Settings.recordingSettingsPath : L10n.Settings.screenRecording
        return SettingsGroup {
            permissionRow(
                HotKeyAction.captureRegion.title, permission: description, symbol: "viewfinder",
                granted: access.isGranted,
                actionTitle: openSettings ? L10n.Settings.openSystemSettings : L10n.Settings.requestPermission,
                opensSettings: openSettings
            ) {
                coordinator.resolveScreenAccess(openSettings ? .openSettings : .authorize)
            }
            .disabled(access.isChecking)
            Divider()
            permissionRow(
                ClipboardReturnAction.paste.title, permission: L10n.Settings.accessibility, symbol: "doc.on.clipboard",
                granted: coordinator.permissions.accessibility, action: authorizePaste
            )
        }
    }

    private func authorizePaste() {
        PermissionsManager.requestAccessibilityPrompt()
        PermissionsManager.openAccessibilitySettings()
    }

    private func permissionRow(
        _ feature: String, permission: String, symbol: String, granted: Bool,
        actionTitle: String = L10n.Settings.grantAccess, opensSettings: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        SettingsRow(height: 60) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 23)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(feature)
                Text(permission)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if granted {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle").foregroundStyle(.green)
                    Text(L10n.Settings.granted).foregroundStyle(.secondary)
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
            } else {
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(actionTitle)
                        if opensSettings { Image(systemName: "arrow.up.right").imageScale(.small) }
                    }
                }
                .fixedSize()
                .accessibilityLabel(L10n.Settings.permissionAction(feature, actionTitle))
            }
        }
    }
}

// MARK: - History retention

private struct HistoryLimitControl: View {
    let settings: AppSettings
    let store: ClipboardStore

    @State private var showEditor = false
    @State private var draft = ""
    @State private var removalCount = 0
    @State private var invalid = false
    @State private var applying = false
    @FocusState private var inputFocused: Bool

    var body: some View {
        Menu {
            ForEach(AppSettings.maxHistoryCountOptions, id: \.self) { preset in
                Button {
                    propose(preset)
                } label: {
                    optionLabel(L10n.Settings.itemCount(preset), selected: preset == settings.maxHistoryCount)
                }
            }
            Divider()
            Button {
                draft = String(settings.maxHistoryCount)
                removalCount = 0
                invalid = false
                showEditor = true
            } label: {
                optionLabel(
                    L10n.Settings.custom,
                    selected: !AppSettings.maxHistoryCountOptions.contains(settings.maxHistoryCount)
                )
            }
        } label: {
            Text(L10n.Settings.itemCount(settings.maxHistoryCount)).monospacedDigit()
        }
        .frame(width: 132, alignment: .trailing)
        .accessibilityLabel(L10n.Settings.limit)
        .accessibilityValue(L10n.Settings.itemCount(settings.maxHistoryCount))
        .disabled(applying || store.revision < 0)
        .sheet(isPresented: $showEditor) {
            editor
        }
    }

    @ViewBuilder
    private func optionLabel(_ title: String, selected: Bool) -> some View {
        if selected {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            if removalCount > 0 {
                Text(L10n.Settings.confirmLimit(draft)).font(.headline)
                Text(L10n.Settings.confirmDeletion(removalCount))
            } else {
                Text(L10n.Settings.limit).font(.headline)
                HStack {
                    TextField(L10n.Settings.limitField, text: $draft)
                        .labelsHidden()
                        .focused($inputFocused)
                        .onSubmit { submitDraft() }
                        .onChange(of: draft) { _, _ in invalid = false }
                        .disabled(applying)
                    Text(L10n.Settings.unit)
                }
                if invalid {
                    Text(L10n.Settings.invalidLimit(AppSettings.maxHistoryCountRange))
                        .foregroundStyle(.red)
                        .font(.callout)
                }
            }
            HStack {
                Spacer()
                Button(L10n.Common.cancel) { showEditor = false }
                    .keyboardShortcut(.cancelAction)
                if removalCount > 0 {
                    Button(L10n.Settings.deleteAndChange, role: .destructive) { submitDraft() }
                } else {
                    Button(L10n.Settings.ok) { submitDraft() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .disabled(applying)
        }
        .padding(20)
        .frame(width: 324)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { inputFocused = removalCount == 0 }
        .interactiveDismissDisabled(applying)
    }

    private func submitDraft() {
        guard let value = Int(draft.trimmingCharacters(in: .whitespacesAndNewlines)),
              AppSettings.maxHistoryCountRange.contains(value) else {
            invalid = true
            inputFocused = true
            return
        }
        propose(value, confirmed: removalCount)
    }

    private func propose(_ limit: Int, confirmed: Int = 0) {
        guard !applying else { return }
        guard limit != settings.maxHistoryCount else {
            showEditor = false
            return
        }
        applying = true
        Task { @MainActor in
            defer { applying = false }
            switch await store.applyHistoryLimit(limit, confirmedRemovalCount: confirmed) {
            case .invalid:
                invalid = true
            case .needsConfirmation(let count):
                draft = String(limit)
                removalCount = count
                showEditor = true
            case .applied:
                settings.maxHistoryCount = limit
                showEditor = false
            }
        }
    }
}

// MARK: - Shared layout

private struct SettingsGroup<Content: View>: View {
    var title: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title).settingsHeading().padding(.leading, 4)
            }
            VStack(spacing: 0, content: content)
                .padding(.horizontal, 14)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.separator, lineWidth: 0.5))
                .controlSize(.regular)
        }
    }
}

private struct SettingsToggle: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }
}

private struct SettingsRow<Content: View>: View {
    var height: CGFloat = 40
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 9, content: content)
            .font(.body)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
    }
}

private extension Text {
    func settingsHeading() -> some View {
        self.font(.callout.weight(.medium))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}
