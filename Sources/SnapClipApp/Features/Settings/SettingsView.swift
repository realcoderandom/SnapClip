import SnapClipCore
import SwiftUI

struct SettingsView: View {
    let coordinator: AppCoordinator
    @State private var permissions = PermissionsManager.currentStatus()

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("通用", systemImage: "gearshape")
                }

            hotKeysTab
                .tabItem {
                    Label("快捷键", systemImage: "keyboard")
                }

            permissionsTab
                .tabItem {
                    Label("权限", systemImage: "lock.shield")
                }
        }
        .padding(18)
        .frame(width: 520, height: 480)
        .onAppear {
            permissions = PermissionsManager.currentStatus()
        }
    }

    private var generalTab: some View {
        Form {
            Section("剪贴板历史") {
                Stepper(
                    value: Binding(
                        get: { coordinator.settings.maxHistoryCount },
                        set: { newValue in
                            coordinator.settings.maxHistoryCount = newValue
                            coordinator.store.updateMaxItems(newValue)
                        }
                    ),
                    in: 50...2000,
                    step: 50
                ) {
                    Text("最大保留条数：\(coordinator.settings.maxHistoryCount)")
                }

                Toggle(
                    "忽略密码管理器的敏感剪贴板内容",
                    isOn: Binding(
                        get: { coordinator.settings.ignoreConcealedPasteboard },
                        set: { coordinator.settings.ignoreConcealedPasteboard = $0 }
                    )
                )

                Picker(
                    "回车键默认操作",
                    selection: Binding(
                        get: { coordinator.settings.clipboardReturnAction },
                        set: { coordinator.settings.clipboardReturnAction = $0 }
                    )
                ) {
                    ForEach(ClipboardReturnAction.allCases) { action in
                        Text(action.title).tag(action)
                    }
                }

                if coordinator.settings.clipboardReturnAction == .paste && !permissions.accessibility {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("直接粘贴需要「辅助功能」权限，未授权时会自动降级为仅复制。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("前往授权") {
                            PermissionsManager.requestAccessibilityPrompt()
                            PermissionsManager.openAccessibilitySettings()
                        }
                        .controlSize(.small)
                    }
                }

                Picker(
                    "面板弹出位置",
                    selection: Binding(
                        get: { coordinator.settings.clipboardPanelPlacement },
                        set: { coordinator.settings.clipboardPanelPlacement = $0 }
                    )
                ) {
                    ForEach(ClipboardPanelPlacement.allCases) { placement in
                        Text(placement.title).tag(placement)
                    }
                }

                if coordinator.settings.clipboardPanelSize != nil {
                    HStack {
                        Text("面板尺寸已自定义")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("恢复默认尺寸") {
                            coordinator.settings.clipboardPanelSize = nil
                        }
                        .controlSize(.small)
                    }
                }
            }

            Section("端侧 AI 识别 (Apple Vision)") {
                Picker(
                    "剪贴板图片识别",
                    selection: Binding(
                        get: { coordinator.settings.clipboardImageOCRMode },
                        set: { coordinator.setClipboardImageOCRMode($0) }
                    )
                ) {
                    ForEach(ClipboardImageOCRMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Text(coordinator.settings.clipboardImageOCRMode.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("所有文本与二维码识别完全在本地设备执行，不上传云端。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var hotKeysTab: some View {
        Form {
            Section("全局快捷键") {
                ForEach(HotKeyAction.allCases) { action in
                    HStack {
                        Text(action.title)
                        Spacer()
                        Text(coordinator.settings.binding(for: action).displayLabel)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var permissionsTab: some View {
        Form {
            Section("系统权限状态") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("屏幕录制权限")
                            .fontWeight(.medium)
                        Text("用于局部截屏、屏幕贴图与端侧识别")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if permissions.screenRecording {
                        Label("已授权", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("前往授权") {
                            PermissionsManager.requestScreenRecording()
                            PermissionsManager.openScreenRecordingSettings()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("辅助功能权限")
                            .fontWeight(.medium)
                        Text("用于剪贴板历史回车直接粘贴到前台窗口")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if permissions.accessibility {
                        Label("已授权", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("前往授权") {
                            PermissionsManager.requestAccessibilityPrompt()
                            PermissionsManager.openAccessibilitySettings()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                Button("刷新权限状态") {
                    permissions = PermissionsManager.currentStatus()
                }
            }
        }
        .formStyle(.grouped)
    }
}
