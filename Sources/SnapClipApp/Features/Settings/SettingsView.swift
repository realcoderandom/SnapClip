import AppKit
import SnapClipCore
import SwiftUI

struct SettingsView: View {
    let coordinator: AppCoordinator
    let viewModel: SettingsViewModel

    @State private var confirmedItems: Set<UUID> = []
    @State private var showClearConfirmation = false
    @State private var showResetConfirmation = false
    @State private var launchFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            switch viewModel.selectedTab {
            case .general: generalTab
            case .hotKeys: hotKeysTab
            case .permissions: permissionsTab
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 15)
        .padding(.bottom, 20)
        .frame(width: SettingsWindowController.windowWidth, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: coordinator.store.revision) { _, _ in
            viewModel.refreshDiskUsage(store: coordinator.store, debounce: true)
        }
        .onChange(of: coordinator.clipboardDeletionToken) { _, _ in
            // A clear keeps its images on disk until the undo period ends.
            viewModel.refreshDiskUsage(store: coordinator.store, debounce: true)
        }
        .alert("清空 \(confirmedItems.count) 条未置顶记录？", isPresented: $showClearConfirmation) {
            Button("清空", role: .destructive) {
                coordinator.clearUnpinnedClipboardItems(among: confirmedItems)
                confirmedItems = []
            }
            Button("取消", role: .cancel) { confirmedItems = [] }
        }
        .alert("恢复全部默认快捷键？", isPresented: $showResetConfirmation) {
            Button("恢复默认") { viewModel.resetAllHotKeys(coordinator: coordinator) }
            Button("取消", role: .cancel) {}
        }
    }

    // MARK: - General

    @ViewBuilder
    private var generalTab: some View {
        @Bindable var settings = coordinator.settings
        SettingsGroup {
            SettingsRow {
                SettingsToggle(title: "登录时启动", isOn: Binding(
                    get: { viewModel.launchAtLogin },
                    set: { enabled in
                        launchFailed = !LaunchAtLoginManager.setEnabled(enabled)
                        viewModel.launchAtLogin = LaunchAtLoginManager.isEnabled
                    }
                ))
                .disabled(!LaunchAtLoginManager.isAvailable)
                .alert("无法更改登录启动项", isPresented: $launchFailed) {
                    Button("打开登录项设置") { LaunchAtLoginManager.openSettings() }
                    Button("取消", role: .cancel) {}
                }
            }
        }

        SettingsGroup(title: "剪贴板面板") {
            SettingsRow(height: 54) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("默认操作")
                    if settings.clipboardReturnAction == .paste && !coordinator.permissions.accessibility {
                        HStack(spacing: 8) {
                            Text("当前仅复制").foregroundStyle(.secondary)
                            Button(action: authorizePaste) {
                                HStack(spacing: 2) {
                                    Text("授权辅助功能")
                                    Image(systemName: "arrow.up.right").imageScale(.small)
                                }
                            }
                            .buttonStyle(.link)
                        }
                        .font(.callout)
                    }
                }
                Spacer()
                Picker("默认操作", selection: $settings.clipboardReturnAction) {
                    ForEach(ClipboardReturnAction.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 172, alignment: .trailing)
            }
            Divider()
            SettingsRow {
                Text("弹出位置")
                Spacer()
                Picker("弹出位置", selection: $settings.clipboardPanelPlacement) {
                    ForEach(ClipboardPanelPlacement.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 172, alignment: .trailing)
            }
            Divider()
            SettingsRow {
                Text("面板大小")
                Spacer()
                if let size = settings.clipboardPanelSize {
                    Text("\(Int(size.width)) × \(Int(size.height))")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button("恢复默认") { settings.clipboardPanelSize = nil }
                } else {
                    Text("自动").foregroundStyle(.secondary)
                }
            }
        }

        SettingsGroup(title: "历史记录") {
            SettingsRow {
                Text("菜单栏显示最近记录")
                Spacer()
                Picker("菜单栏显示最近记录", selection: $settings.menuRecentCount) {
                    ForEach(AppSettings.menuRecentCountOptions, id: \.self) { count in
                        Text(count == 0 ? "关闭" : "\(count) 条").tag(count)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 208, alignment: .trailing)
                .help("关闭后，菜单仍会显示历史总数和快捷键。")
            }
            Divider()
            SettingsRow {
                SettingsToggle(title: "自动识别新图片", isOn: Binding(
                    get: { settings.clipboardImageOCRMode == .automaticBackground },
                    set: { coordinator.setClipboardImageOCRMode($0 ? .automaticBackground : .manual) }
                ))
            }
            Divider()
            SettingsRow {
                SettingsToggle(title: "跳过应用标记的敏感内容", isOn: $settings.ignoreConcealedPasteboard)
                    .help("也会跳过标记为临时或自动生成的内容")
            }
            Divider()
            SettingsRow {
                Text("未置顶记录上限")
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
                Text("未置顶 \(unpinned) 条　置顶 \(pinned) 条")
                Text(viewModel.diskUsageBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
            Spacer()
            Button {
                NSWorkspace.shared.open(coordinator.store.storageDirectoryURL)
            } label: {
                Label("在访达中显示", systemImage: "folder")
            }
            .labelStyle(.iconOnly)
            .help("在访达中显示")
            Button(canUndo ? "撤销清空" : "清空未置顶…") {
                if canUndo {
                    coordinator.undoLastClipboardDeletion()
                } else {
                    confirmedItems = Set(coordinator.store.items.lazy.filter { !$0.isPinned }.map(\.id))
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
                Text("全局快捷键").settingsHeading()
                Spacer()
                Button("全部恢复默认") {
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

        SettingsGroup(title: "截屏时") {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                captureShortcut("单击 / 拖动", "选中高亮区域或自行框选")
                captureShortcut("按住 ⌥", "悬停时选整窗，框选或调整大小时暂停吸附")
                captureShortcut("↵", "选中高亮区域，已有选区时复制")
                captureShortcut("⌘Z", "撤销标注、取消拖动或在重新框选前恢复原选区")
                captureShortcut("Esc", "取消当前操作、退出工具、返回框选或退出截屏")
                captureShortcut("1 / 2 / 3 / 4", "矩形、箭头、画笔、打码")
                captureShortcut("S / P / O", "保存、贴图、识别文字与二维码")
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func captureShortcut(_ keys: String, _ action: String) -> some View {
        GridRow {
            Text(keys).font(.callout.weight(.medium)).fixedSize()
            Text(action).font(.callout).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func hotKeyRow(_ action: HotKeyAction) -> some View {
        let isRecording = viewModel.recordingAction == action
        let failed = coordinator.hotKeyManager.failedActions.contains(action)
        let notice = viewModel.conflictNotice
        let error = notice?.action == action ? notice?.message : (failed && !isRecording ? "快捷键不可用" : nil)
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
            ? "系统设置 → 隐私与安全性 → 录屏与系统录音" : "屏幕录制"
        return SettingsGroup {
            permissionRow("截屏", permission: description, symbol: "viewfinder",
                          granted: access.isGranted, actionTitle: openSettings ? "打开系统设置" : "申请权限",
                          opensSettings: openSettings) {
                coordinator.resolveScreenAccess(openSettings ? .openSettings : .authorize)
            }
            .disabled(access.isChecking)
            Divider()
            permissionRow("直接粘贴", permission: "辅助功能", symbol: "doc.on.clipboard",
                          granted: coordinator.permissions.accessibility, action: authorizePaste)
        }
    }

    private func authorizePaste() {
        PermissionsManager.requestAccessibilityPrompt()
        PermissionsManager.openAccessibilitySettings()
    }

    private func permissionRow(
        _ feature: String, permission: String, symbol: String, granted: Bool,
        actionTitle: String = "前往授权", opensSettings: Bool = true,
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
                Text(permission).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle").foregroundStyle(.green)
                    Text("已授权").foregroundStyle(.secondary)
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
                .accessibilityLabel("\(feature)，\(actionTitle)")
            }
        }
    }
}

// MARK: - History retention

private struct HistoryLimitControl: View {
    let settings: AppSettings
    let store: ClipboardStore

    private static let presets = [100, 300, 500, 1_000, 2_000]
    @State private var showEditor = false
    @State private var draft = ""
    @State private var removalCount = 0
    @State private var invalid = false
    @State private var applying = false
    @FocusState private var inputFocused: Bool

    var body: some View {
        Menu {
            ForEach(Self.presets, id: \.self) { preset in
                Button {
                    propose(preset)
                } label: {
                    if preset == settings.maxHistoryCount {
                        Label("\(preset) 条", systemImage: "checkmark")
                    } else {
                        Text("\(preset) 条")
                    }
                }
            }
            Divider()
            Button("自定…") {
                draft = String(settings.maxHistoryCount)
                removalCount = 0
                invalid = false
                showEditor = true
            }
        } label: {
            Text("\(settings.maxHistoryCount) 条").monospacedDigit()
        }
        .frame(width: 108, alignment: .trailing)
        .accessibilityLabel("未置顶记录上限")
        .accessibilityValue("\(settings.maxHistoryCount) 条")
        .disabled(applying || store.revision < 0)
        .sheet(isPresented: $showEditor) {
            editor
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            if removalCount > 0 {
                Text("将上限改为 \(draft) 条？").font(.headline)
                Text("将删除最早的 \(removalCount) 条未置顶记录。")
            } else {
                Text("未置顶记录上限").font(.headline)
                HStack {
                    TextField("记录上限", text: $draft)
                        .labelsHidden()
                        .focused($inputFocused)
                        .onSubmit { submitDraft() }
                        .onChange(of: draft) { _, _ in invalid = false }
                        .disabled(applying)
                    Text("条")
                }
                if invalid {
                    Text("请输入 10 到 10,000 之间的整数").foregroundStyle(.red).font(.callout)
                }
            }
            HStack {
                Spacer()
                Button("取消") { showEditor = false }
                    .keyboardShortcut(.cancelAction)
                if removalCount > 0 {
                    Button("删除并更改", role: .destructive) { submitDraft() }
                } else {
                    Button("确定") { submitDraft() }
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
    var height: CGFloat = 43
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
