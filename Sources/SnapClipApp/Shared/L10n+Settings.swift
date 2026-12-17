import Foundation
import SnapClipCore

extension L10n {
    enum Settings {
        // MARK: - Tabs

        static let general = L10n.text("settings.general", "通用")
        static let shortcuts = L10n.text("settings.shortcuts", "快捷键")
        static let permissions = L10n.text("settings.permissions", "权限")

        // MARK: - General

        static let launchAtLogin = L10n.text("settings.launchAtLogin", "登录时启动")
        static let automaticUpdateChecks = L10n.text("settings.automaticUpdateChecks", "自动检查更新")
        static let pinLiveText = L10n.text("settings.pinLiveText", "贴图实况文本")
        static let pinLiveTextHelp = L10n.text("settings.pinLiveTextHelp", "悬停后可拖选文字。大图请右键开启。关闭后仍可手动识别文字。")
        static let pinLiveTextUnavailable = L10n.text("settings.pinLiveTextUnavailable", "此 Mac 不支持实况文本。仍可手动识别文字。")
        static let loginChangeFailed = L10n.text("settings.loginChangeFailed", "无法更改登录启动项")
        static let openLoginSettings = L10n.text("settings.openLoginSettings", "打开登录项设置")
        static let clipboardPanel = L10n.text("settings.clipboardPanel", "剪贴板面板")
        static let copyOnlyForNow = L10n.text("settings.copyOnlyForNow", "当前仅复制")
        static let enableAccessibility = L10n.text("settings.enableAccessibility", "授权辅助功能")
        static let panelSize = L10n.text("settings.panelSize", "面板大小")
        static let reset = L10n.text("settings.reset", "恢复默认")
        static let automatic = L10n.text("settings.automatic", "自动")

        // MARK: - History

        static let history = L10n.text("settings.history", "历史记录")
        static let recentInMenu = L10n.text("settings.recentInMenu", "菜单栏显示最近记录")
        static let off = L10n.text("settings.off", "关闭")
        static let recentHelp = L10n.text("settings.recentHelp", "关闭后，菜单仍会显示历史总数和快捷键。")
        static let recognizeImages = L10n.text("settings.recognizeImages", "自动识别新图片")
        static let skipSensitive = L10n.text("settings.skipSensitive", "跳过应用标记的敏感内容")
        static let skipSensitiveHelp = L10n.text("settings.skipSensitiveHelp", "也会跳过标记为临时或自动生成的内容")
        static let undoClear = L10n.text("settings.undoClear", "撤销清空")
        static let clearUnpinned = L10n.text("settings.clearUnpinned", "清空未置顶…")
        static let clear = L10n.text("settings.clear", "清空")

        static func confirmClear(_ count: Int) -> String {
            L10n.text("settings.confirmClear", "清空 \(Int64(count)) 条未置顶记录？")
        }

        static func storageSummary(unpinned: Int, pinned: Int) -> String {
            L10n.text("settings.storageSummary", "未置顶 \(Int64(unpinned)) 条　置顶 \(Int64(pinned)) 条")
        }

        static func recentCount(_ count: Int) -> String {
            L10n.text("settings.recentCount", "\(Int64(count)) 条")
        }

        // MARK: - History limit

        static let limit = L10n.text("settings.limit", "未置顶记录上限")
        static let custom = L10n.text("settings.custom", "自定…")
        static let limitField = L10n.text("settings.limitField", "记录上限")
        static let unit = L10n.text("settings.unit", "条")
        static let deleteAndChange = L10n.text("settings.deleteAndChange", "删除并更改")
        static let ok = L10n.text("settings.ok", "确定")

        static func itemCount(_ count: Int) -> String {
            L10n.text("settings.itemCount", "\(Int64(count)) 条")
        }

        static func confirmLimit(_ value: String) -> String {
            L10n.text("settings.confirmLimit", "将上限改为 \(value) 条？")
        }

        static func confirmDeletion(_ count: Int) -> String {
            L10n.text("settings.confirmDeletion", "将删除最早的 \(Int64(count)) 条未置顶记录。")
        }

        static func invalidLimit(_ range: ClosedRange<Int>) -> String {
            let lower = range.lowerBound.formatted(.number.locale(L10n.locale))
            let upper = range.upperBound.formatted(.number.locale(L10n.locale))
            return L10n.text("settings.invalidLimit", "请输入 \(lower) 到 \(upper) 之间的整数")
        }

        // MARK: - Shortcuts

        static let globalShortcuts = L10n.text("settings.globalShortcuts", "全局快捷键")
        static let resetAll = L10n.text("settings.resetAll", "全部恢复默认")
        static let confirmReset = L10n.text("settings.confirmReset", "恢复全部默认快捷键？")
        static let unavailable = L10n.text("settings.unavailable", "快捷键不可用")
        static let useModifier = L10n.text("settings.useModifier", "请搭配 ⌘、⌥ 或 ⌃")
        static let invalidKey = L10n.text("settings.invalidKey", "此按键不可用")
        static let pressShortcut = L10n.text("settings.pressShortcut", "按下快捷键")
        static let notSet = L10n.text("settings.notSet", "未设置")
        static let cancelRecording = L10n.text("settings.cancelRecording", "取消录制")
        static let cancelRecordingHelp = L10n.text("settings.cancelRecordingHelp", "取消录制 (Esc)")
        static let clearShortcut = L10n.text("settings.clearShortcut", "清除快捷键")

        static func shortcutLabel(_ action: String) -> String {
            L10n.text("settings.shortcutLabel", "\(action)快捷键")
        }

        static func shortcutOptions(_ action: String) -> String {
            L10n.text("settings.shortcutOptions", "\(action)的选项")
        }

        static func resetShortcut(_ shortcut: String) -> String {
            L10n.text("settings.resetShortcut", "恢复为 \(shortcut)")
        }

        static func conflict(_ action: String) -> String {
            L10n.text("settings.conflict", "已用于「\(action)」")
        }

        static func bindingUnavailable(_ shortcut: String) -> String {
            L10n.text("settings.bindingUnavailable", "\(shortcut) 不可用")
        }

        // MARK: - Capture shortcuts

        static let duringCapture = L10n.text("settings.duringCapture", "截屏时")
        static let clickOrDrag = L10n.text("settings.clickOrDrag", "单击 / 拖动")
        static let selectRegion = L10n.text("settings.selectRegion", "选中高亮区域或自行框选")
        static let holdOption = L10n.text("settings.holdOption", "按住 ⌥")
        static let selectWindow = L10n.text("settings.selectWindow", "悬停时选整窗，框选或调整大小时暂停吸附")
        static let confirmSelection = L10n.text("settings.confirmSelection", "选中高亮区域，已有选区时复制")
        static let undo = L10n.text("settings.undo", "撤销 / 重做")
        static let escape = L10n.text("settings.escape", "逐步退出")
        static let annotationMore = L10n.text("settings.annotationMore", "椭圆、直线、文字、序号、荧光笔")
        static let editMarks = L10n.text("settings.editMarks", "选择 / 复制一份 / 删除")
        static let toggleBar = L10n.text("settings.toggleBar", "显示或隐藏工具栏")
        static let finishText = L10n.text("settings.finishText", "完成文字编辑")
        static let annotationTools = L10n.text("settings.annotationTools", "矩形、箭头、画笔、打码")
        static let captureActions = L10n.text("settings.captureActions", "保存、贴图、识别文字、识别二维码")

        // MARK: - Permissions

        static let recordingSettingsPath = L10n.text("settings.recordingSettingsPath", "系统设置 → 隐私与安全性 → 录屏与系统录音")
        static let screenRecording = L10n.text("settings.screenRecording", "屏幕录制")
        static let openSystemSettings = L10n.text("settings.openSystemSettings", "打开系统设置")
        static let requestPermission = L10n.text("settings.requestPermission", "申请权限")
        static let accessibility = L10n.text("settings.accessibility", "辅助功能")
        static let grantAccess = L10n.text("settings.grantAccess", "前往授权")
        static let granted = L10n.text("settings.granted", "已授权")

        static func permissionAction(_ feature: String, _ action: String) -> String {
            L10n.text("settings.permissionAction", "\(feature)，\(action)")
        }
    }
}
