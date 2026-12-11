import AppKit
import SnapClipCore
import SwiftUI

struct SettingsView: View {
    let coordinator: AppCoordinator
    let viewModel: SettingsViewModel
    let onLayoutNeedsUpdate: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showClearConfirmation = false
    @State private var maxHistoryInput = ""
    @State private var suppressNextHistoryCommit = false
    @State private var isPresetButtonHovered = false
    @FocusState private var isMaxHistoryFocused: Bool

    private static let historyCountPresets = [100, 300, 500, 1000, 2000]

    var body: some View {
        Group {
            switch viewModel.selectedTab {
            case .general:
                generalTab
            case .hotKeys:
                hotKeysTab
            case .permissions:
                permissionsTab
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 22)
        .frame(width: SettingsWindowController.windowWidth, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .overlayPreferenceValue(HistoryComboAnchorKey.self) { anchor in
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    if viewModel.isHistoryPresetMenuOpen {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture {
                                setPresetDropdownOpen(false)
                            }
                    }

                    if viewModel.isHistoryPresetMenuOpen, let anchor {
                        let rect = proxy[anchor]
                        HistoryPresetDropdown(
                            presets: Self.historyCountPresets,
                            selectedValue: coordinator.settings.maxHistoryCount,
                            width: rect.width
                        ) { preset in
                            if isMaxHistoryFocused {
                                suppressNextHistoryCommit = true
                                isMaxHistoryFocused = false
                            }
                            applyMaxHistoryCount(preset)
                            setPresetDropdownOpen(false)
                        }
                        .offset(x: rect.minX, y: rect.maxY + 5)
                        .transition(dropdownTransition)
                    }
                }
                .animation(
                    reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.86),
                    value: viewModel.isHistoryPresetMenuOpen
                )
            }
        }
        .onChange(of: coordinator.settings.clipboardReturnAction) { _, _ in
            onLayoutNeedsUpdate()
        }
        .onChange(of: coordinator.settings.clipboardPanelSize != nil) { _, _ in
            onLayoutNeedsUpdate()
        }
        .onChange(of: coordinator.settings.hasCustomHotKeyBindings) { _, _ in
            onLayoutNeedsUpdate()
        }
        .onChange(of: viewModel.conflictNotice) { _, _ in
            onLayoutNeedsUpdate()
        }
        .onChange(of: coordinator.store.revision) { _, _ in
            viewModel.refreshDiskUsage(store: coordinator.store, debounce: true)
        }
        .onAppear {
            maxHistoryInput = "\(coordinator.settings.maxHistoryCount)"
        }
        .onChange(of: coordinator.settings.maxHistoryCount) { _, newValue in
            if !isMaxHistoryFocused {
                maxHistoryInput = "\(newValue)"
            }
        }
        .onDisappear {
            viewModel.isHistoryPresetMenuOpen = false
            if isMaxHistoryFocused {
                commitMaxHistoryInput()
            }
        }
        .alert("清空未置顶记录？", isPresented: $showClearConfirmation) {
            Button("清空", role: .destructive) {
                coordinator.clearUnpinnedClipboardItems()
                viewModel.refreshDiskUsage(store: coordinator.store)
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var dropdownTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .opacity
                .combined(with: .scale(scale: 0.96, anchor: .top))
                .combined(with: .offset(y: -4)),
            removal: .opacity
                .combined(with: .scale(scale: 0.97, anchor: .top))
                .combined(with: .offset(y: -2))
        )
    }

    // MARK: - General

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 15) {
            SettingsCard {
                SettingsRow("开机启动", symbol: "power") {
                    Toggle("", isOn: Binding(
                        get: { viewModel.launchAtLogin },
                        set: { enabled in
                            _ = LaunchAtLoginManager.setEnabled(enabled)
                            viewModel.launchAtLogin = LaunchAtLoginManager.isEnabled
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(!LaunchAtLoginManager.isAvailable)
                }
            }

            SettingsCard(title: "剪贴板") {
                SettingsRow("回车操作", symbol: "return") {
                    SettingsSegmentedControl(
                        options: ClipboardReturnAction.allCases,
                        selection: Binding(
                            get: { coordinator.settings.clipboardReturnAction },
                            set: { coordinator.settings.clipboardReturnAction = $0 }
                        ),
                        label: \.title
                    )
                    .frame(width: 172)
                }

                if coordinator.settings.clipboardReturnAction == .paste && !viewModel.permissions.accessibility {
                    SettingsDivider(inset: 42)
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                        Text("需辅助功能权限")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        SettingsCompactButton("前往授权", systemImage: "arrow.up.forward", kind: .standard) {
                            PermissionsManager.requestAccessibilityPrompt()
                            PermissionsManager.openAccessibilitySettings()
                        }
                    }
                    .padding(.leading, 42)
                    .padding(.trailing, 14)
                    .padding(.vertical, 8)
                    .background(Color.orange.opacity(colorScheme == .dark ? 0.07 : 0.045))
                }

                SettingsDivider(inset: 42)

                SettingsRow("弹出位置", symbol: "macwindow") {
                    SettingsSegmentedControl(
                        options: ClipboardPanelPlacement.allCases,
                        selection: Binding(
                            get: { coordinator.settings.clipboardPanelPlacement },
                            set: { coordinator.settings.clipboardPanelPlacement = $0 }
                        ),
                        label: \.title
                    )
                    .frame(width: 172)
                }

                SettingsDivider(inset: 42)

                SettingsRow("保留上限", symbol: "square.stack") {
                    historyLimitControl
                }

                SettingsDivider(inset: 42)

                SettingsRow("图片识别", symbol: "text.viewfinder") {
                    SettingsSegmentedControl(
                        options: ClipboardImageOCRMode.allCases,
                        selection: Binding(
                            get: { coordinator.settings.clipboardImageOCRMode },
                            set: { coordinator.setClipboardImageOCRMode($0) }
                        ),
                        label: \.title
                    )
                    .frame(width: 172)
                }

                SettingsDivider(inset: 42)

                SettingsRow("忽略敏感内容", symbol: "eye.slash") {
                    Toggle("", isOn: Binding(
                        get: { coordinator.settings.ignoreConcealedPasteboard },
                        set: { coordinator.settings.ignoreConcealedPasteboard = $0 }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                if let panelSize = coordinator.settings.clipboardPanelSize {
                    SettingsDivider(inset: 42)
                    SettingsRow("面板尺寸", symbol: "aspectratio") {
                        HStack(spacing: 8) {
                            SettingsMetaBadge("\(Int(panelSize.width)) × \(Int(panelSize.height))")
                            SettingsCompactButton("重置", systemImage: "arrow.uturn.backward") {
                                coordinator.settings.clipboardPanelSize = nil
                            }
                        }
                    }
                }
            }

            SettingsCard(title: "存储") {
                SettingsRow("历史数据", symbol: "internaldrive") {
                    HStack(spacing: 7) {
                        SettingsMetaBadge(storageSummary)

                        SettingsCompactButton("打开", systemImage: "folder") {
                            NSWorkspace.shared.open(coordinator.store.storageDirectoryURL)
                        }

                        SettingsCompactButton(
                            "清空",
                            systemImage: "trash",
                            kind: .destructiveOnHover,
                            isDisabled: unpinnedCount == 0
                        ) {
                            showClearConfirmation = true
                        }
                    }
                }
            }
        }
    }

    private var historyLimitControl: some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                TextField("", text: $maxHistoryInput)
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .padding(.horizontal, 8)
                    .frame(width: 74, height: 26)
                    .focused($isMaxHistoryFocused)
                    .onChange(of: maxHistoryInput) { _, newValue in
                        let digitsOnly = String(newValue.filter(\.isASCII).filter(\.isNumber).prefix(5))
                        if digitsOnly != newValue {
                            maxHistoryInput = digitsOnly
                        }
                    }
                    .onSubmit {
                        commitMaxHistoryInput()
                        if isMaxHistoryFocused {
                            suppressNextHistoryCommit = true
                            isMaxHistoryFocused = false
                        }
                    }
                    .onExitCommand {
                        maxHistoryInput = "\(coordinator.settings.maxHistoryCount)"
                        if isMaxHistoryFocused {
                            suppressNextHistoryCommit = true
                            isMaxHistoryFocused = false
                        }
                    }
                    .onChange(of: isMaxHistoryFocused) { wasFocused, isFocused in
                        if isFocused && viewModel.isHistoryPresetMenuOpen {
                            setPresetDropdownOpen(false)
                        }
                        guard wasFocused && !isFocused else { return }
                        if suppressNextHistoryCommit {
                            suppressNextHistoryCommit = false
                        } else {
                            commitMaxHistoryInput()
                        }
                    }

                Rectangle()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.09))
                    .frame(width: 0.5, height: 15)

                Button {
                    if isMaxHistoryFocused {
                        commitMaxHistoryInput()
                        suppressNextHistoryCommit = true
                        isMaxHistoryFocused = false
                    }
                    setPresetDropdownOpen(!viewModel.isHistoryPresetMenuOpen)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(
                            viewModel.isHistoryPresetMenuOpen || isPresetButtonHovered ? .primary : .secondary
                        )
                        .rotationEffect(.degrees(viewModel.isHistoryPresetMenuOpen ? 180 : 0))
                        .animation(
                            reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.82),
                            value: viewModel.isHistoryPresetMenuOpen
                        )
                        .frame(width: 26, height: 26)
                        .background(
                            viewModel.isHistoryPresetMenuOpen || isPresetButtonHovered
                                ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)
                                : Color.clear
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.12)) {
                        isPresetButtonHovered = hovering
                    }
                }
                .accessibilityLabel("预设上限")
            }
            .background(
                colorScheme == .dark
                    ? Color.white.opacity(0.055)
                    : Color(nsColor: .textBackgroundColor),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        isComboActive
                            ? Color.accentColor.opacity(0.85)
                            : Color.primary.opacity(colorScheme == .dark ? 0.13 : 0.13),
                        lineWidth: isComboActive ? 1.2 : 0.75
                    )
            )
            .shadow(
                color: isComboActive ? Color.accentColor.opacity(0.18) : .clear,
                radius: isComboActive ? 3 : 0
            )
            .animation(.easeOut(duration: 0.14), value: isComboActive)
            .anchorPreference(key: HistoryComboAnchorKey.self, value: .bounds) { $0 }

            Text("条")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private var isComboActive: Bool {
        isMaxHistoryFocused || viewModel.isHistoryPresetMenuOpen
    }

    // MARK: - HotKeys

    private var hotKeysTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsCard(title: "全局快捷键") {
                ForEach(Array(HotKeyAction.allCases.enumerated()), id: \.element.id) { index, action in
                    if index > 0 {
                        SettingsDivider(inset: 42)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            SettingsRowIcon(symbol: action.symbolName)

                            Text(action.title)
                                .font(.system(size: 13))
                                .foregroundStyle(.primary)

                            Spacer(minLength: 12)

                            HotKeyRecorderControl(
                                binding: coordinator.settings.binding(for: action),
                                isRecording: viewModel.recordingAction == action,
                                isCustom: coordinator.settings.isCustomBinding(for: action),
                                isRegistrationFailed: coordinator.hotKeyManager.failedActions.contains(action),
                                onToggleRecording: {
                                    viewModel.beginRecording(action: action, coordinator: coordinator)
                                },
                                onRecord: { binding in
                                    viewModel.commitRecording(binding, for: action, coordinator: coordinator)
                                },
                                onClear: {
                                    viewModel.clearHotKey(for: action, coordinator: coordinator)
                                },
                                onReset: {
                                    viewModel.resetHotKey(for: action, coordinator: coordinator)
                                },
                                onCancel: {
                                    viewModel.cancelRecording(coordinator: coordinator)
                                }
                            )
                        }

                        if let notice = viewModel.conflictNotice, notice.action == action {
                            HStack(spacing: 5) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 10.5))
                                Text(notice.message)
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .foregroundStyle(.orange)
                            .padding(.leading, 28)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }

            if coordinator.settings.hasCustomHotKeyBindings {
                HStack {
                    Spacer()
                    SettingsCompactButton("恢复默认", systemImage: "arrow.uturn.backward") {
                        viewModel.resetAllHotKeys(coordinator: coordinator)
                    }
                }
            }
        }
    }

    // MARK: - Permissions

    private var permissionsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsCard(title: "系统权限") {
                permissionRow(
                    title: "屏幕录制",
                    symbol: "display",
                    granted: viewModel.permissions.screenRecording,
                    prominent: true
                ) {
                    PermissionsManager.requestScreenRecording()
                    PermissionsManager.openScreenRecordingSettings()
                }

                SettingsDivider(inset: 42)

                permissionRow(
                    title: "辅助功能",
                    symbol: "hand.raised",
                    granted: viewModel.permissions.accessibility,
                    prominent: false
                ) {
                    PermissionsManager.requestAccessibilityPrompt()
                    PermissionsManager.openAccessibilitySettings()
                }
            }
        }
    }

    private func permissionRow(
        title: String,
        symbol: String,
        granted: Bool,
        prominent: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            SettingsRowIcon(symbol: symbol)

            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.primary)

            Spacer()

            if granted {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6.5, height: 6.5)
                    Text("已授权")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.trailing, 2)
            } else {
                SettingsCompactButton(
                    "前往授权",
                    systemImage: "arrow.up.forward",
                    kind: prominent ? .prominent : .standard,
                    action: action
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    // MARK: - Helpers

    private func setPresetDropdownOpen(_ open: Bool) {
        if reduceMotion {
            viewModel.isHistoryPresetMenuOpen = open
        } else {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                viewModel.isHistoryPresetMenuOpen = open
            }
        }
    }

    private func commitMaxHistoryInput() {
        guard let parsed = Int(maxHistoryInput) else {
            maxHistoryInput = "\(coordinator.settings.maxHistoryCount)"
            return
        }
        applyMaxHistoryCount(parsed)
    }

    private func applyMaxHistoryCount(_ rawValue: Int) {
        let clamped = AppSettings.clampMaxHistoryCount(rawValue)
        maxHistoryInput = "\(clamped)"
        guard clamped != coordinator.settings.maxHistoryCount else { return }
        coordinator.settings.maxHistoryCount = clamped
        coordinator.store.updateMaxItems(clamped)
        viewModel.refreshDiskUsage(store: coordinator.store)
    }

    private var unpinnedCount: Int {
        coordinator.store.items.reduce(into: 0) { count, item in
            if !item.isPinned { count += 1 }
        }
    }

    private var storageSummary: String {
        let count = coordinator.store.items.count
        let formattedSize = ByteCountFormatter.string(
            fromByteCount: viewModel.diskUsageBytes,
            countStyle: .file
        )
        return "\(count) 条 · \(formattedSize)"
    }
}

// MARK: - Preset Dropdown Anchor & Menu

private struct HistoryComboAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

private struct HistoryPresetDropdown: View {
    let presets: [Int]
    let selectedValue: Int
    let width: CGFloat
    let onSelect: (Int) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredPreset: Int?

    var body: some View {
        VStack(spacing: 2) {
            ForEach(presets, id: \.self) { preset in
                let isSelected = preset == selectedValue
                let isHovered = hoveredPreset == preset

                Button {
                    onSelect(preset)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.accentColor : .clear)
                            .frame(width: 12, alignment: .leading)

                        Spacer(minLength: 4)

                        Text("\(preset)")
                            .font(.system(size: 12, weight: isSelected ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(isSelected ? .primary : (isHovered ? .primary : Color.primary.opacity(0.84)))

                        Text("条")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(
                        rowFill(isSelected: isSelected, isHovered: isHovered),
                        in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.1)) {
                        hoveredPreset = hovering ? preset : (hoveredPreset == preset ? nil : hoveredPreset)
                    }
                }
            }
        }
        .padding(4)
        .frame(width: width)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        .background(menuTint, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .strokeBorder(menuBorder, lineWidth: 0.6)
        )
        .shadow(
            color: colorScheme == .dark
                ? Color.black.opacity(0.45)
                : Color.black.opacity(0.14),
            radius: colorScheme == .dark ? 14 : 10,
            x: 0,
            y: 5
        )
    }

    private func rowFill(isSelected: Bool, isHovered: Bool) -> Color {
        if isHovered {
            return colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.06)
        }
        if isSelected {
            return colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.035)
        }
        return .clear
    }

    private var menuTint: Color {
        colorScheme == .dark
            ? Color(white: 0.14, opacity: 0.65)
            : Color.white.opacity(0.82)
    }

    private var menuBorder: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.14)
            : Color.black.opacity(0.10)
    }
}

// MARK: - Design System Primitives

private struct SettingsCard<Content: View>: View {
    var title: String? = nil
    @ViewBuilder let content: () -> Content

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 6)
            }

            VStack(spacing: 0) {
                content()
            }
            .background(cardFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(borderGradient, lineWidth: 0.6)
            )
            .shadow(
                color: colorScheme == .dark
                    ? Color.black.opacity(0.22)
                    : Color.black.opacity(0.04),
                radius: colorScheme == .dark ? 5 : 2.5,
                x: 0,
                y: colorScheme == .dark ? 2 : 1
            )
        }
    }

    private var cardFill: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.05)
            : Color.white.opacity(0.84)
    }

    private var borderGradient: LinearGradient {
        if colorScheme == .dark {
            return LinearGradient(
                colors: [Color.white.opacity(0.12), Color.white.opacity(0.055)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [Color.black.opacity(0.055), Color.black.opacity(0.085)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

private struct SettingsRow<Control: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let control: () -> Control

    init(_ title: String, symbol: String, @ViewBuilder control: @escaping () -> Control) {
        self.title = title
        self.symbol = symbol
        self.control = control
    }

    var body: some View {
        HStack(spacing: 10) {
            SettingsRowIcon(symbol: symbol)

            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.primary)

            Spacer(minLength: 12)

            control()
        }
        .frame(minHeight: 26)
        .padding(.horizontal, 14)
        .padding(.vertical, 9.5)
    }
}

private struct SettingsRowIcon: View {
    let symbol: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .regular))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.55) : Color.black.opacity(0.48))
            .frame(width: 18, height: 18, alignment: .center)
    }
}

private struct SettingsDivider: View {
    var inset: CGFloat = 14
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(colorScheme == .dark ? 0.085 : 0.065))
            .frame(height: 0.5)
            .padding(.leading, inset)
    }
}

private struct SettingsMetaBadge: View {
    let text: String
    @Environment(\.colorScheme) private var colorScheme

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(
                Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.045),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
    }
}

private enum SettingsCompactButtonKind {
    case standard
    case prominent
    case destructiveOnHover
}

private struct SettingsCompactButton: View {
    let title: String
    var systemImage: String? = nil
    var kind: SettingsCompactButtonKind = .standard
    var isDisabled: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    init(
        _ title: String,
        systemImage: String? = nil,
        kind: SettingsCompactButtonKind = .standard,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.kind = kind
        self.isDisabled = isDisabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 10, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(backgroundColor, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 0.5)
            )
            .opacity(isDisabled ? 0.42 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }

    private var foregroundColor: Color {
        switch kind {
        case .standard:
            return isHovered ? .primary : Color.primary.opacity(0.84)
        case .prominent:
            return .white
        case .destructiveOnHover:
            return isHovered ? Color.red : Color.primary.opacity(0.84)
        }
    }

    private var backgroundColor: Color {
        switch kind {
        case .standard:
            if isHovered {
                return colorScheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.08)
            }
            return colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.045)
        case .prominent:
            return isHovered ? Color.accentColor.opacity(0.92) : Color.accentColor
        case .destructiveOnHover:
            if isHovered {
                return Color.red.opacity(colorScheme == .dark ? 0.16 : 0.10)
            }
            return colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.045)
        }
    }

    private var borderColor: Color {
        switch kind {
        case .standard:
            return colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.09)
        case .prominent:
            return Color.white.opacity(0.18)
        case .destructiveOnHover:
            if isHovered {
                return Color.red.opacity(0.28)
            }
            return colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.09)
        }
    }
}

private struct SettingsSegmentedControl<Option: Identifiable & Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var thumbNamespace
    @State private var hoveredOption: Option?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = option == selection
                let isHovered = hoveredOption == option

                Button {
                    if selection != option {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.84)) {
                            selection = option
                        }
                    }
                } label: {
                    Text(label(option))
                        .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? .primary : (isHovered ? Color.primary.opacity(0.82) : .secondary))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .fill(thumbFill)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                            .strokeBorder(thumbBorder, lineWidth: 0.5)
                                    )
                                    .shadow(
                                        color: colorScheme == .dark
                                            ? Color.black.opacity(0.28)
                                            : Color.black.opacity(0.08),
                                        radius: 1.5,
                                        x: 0,
                                        y: 0.5
                                    )
                                    .matchedGeometryEffect(
                                        id: "SettingsSegmentThumb",
                                        in: thumbNamespace,
                                        isSource: !reduceMotion
                                    )
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    hoveredOption = hovering ? option : (hoveredOption == option ? nil : hoveredOption)
                }
            }
        }
        .padding(2)
        .frame(height: 26)
        .background(trackFill, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                .strokeBorder(trackBorder, lineWidth: 0.5)
        )
    }

    private var trackFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.075) : Color.black.opacity(0.055)
    }

    private var trackBorder: Color {
        colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)
    }

    private var thumbFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.16) : Color.white
    }

    private var thumbBorder: Color {
        colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.06)
    }
}
