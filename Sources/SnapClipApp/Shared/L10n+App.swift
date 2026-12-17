import Foundation
import SnapClipCore

extension L10n {
    enum Common {
        static let copy = L10n.text("common.copy", "复制")
        static let cancel = L10n.text("common.cancel", "取消")
        static let retry = L10n.text("common.retry", "重试")
        static let loading = L10n.text("common.loading", "加载中…")
        static let pinToScreen = L10n.text("common.pinToScreen", "贴到屏幕")
        static let savePNG = L10n.text("common.savePNG", "保存为 PNG…")
        static let showInFinder = L10n.text("common.showInFinder", "在访达中显示")
        static let openLink = L10n.text("common.openLink", "打开链接")
        static let delete = L10n.text("common.delete", "删除")
        static let copied = L10n.text("common.copied", "已复制")
        static let copiedToClipboard = L10n.text("common.copiedToClipboard", "已复制到剪贴板")
        static let copyFailed = L10n.text("common.copyFailed", "复制失败，请重试")
        static let pinnedToScreen = L10n.text("common.pinnedToScreen", "已贴到屏幕")
        static let color = L10n.text("common.color", "颜色")
        static let code = L10n.text("common.code", "代码")
        static let recognizeText = L10n.text("common.recognizeText", "识别文字")
        static let recognizeQR = L10n.text("common.recognizeQR", "识别二维码")
        static let settings = L10n.text("common.settings", "设置…")
        static let keyboardShortcuts = L10n.text("common.keyboardShortcuts", "键盘快捷键")
        static let defaultAction = L10n.text("common.defaultAction", "默认操作")
        static let panelPlacement = L10n.text("common.panelPlacement", "弹出位置")
    }

    enum Menu {
        static let toolTip = L10n.text("menu.toolTip", "SnapClip — 剪贴板、截屏、贴图和端侧识别")
        static let capturing = L10n.text("menu.capturing", "正在截屏…")
        static let openScreenRecording = L10n.text("menu.openScreenRecording", "打开录屏权限设置…")
        static let closeAllPins = L10n.text("menu.closeAllPins", "关闭所有贴图")
        static let recent = L10n.text("menu.recent", "最近复制")
        static let preferences = L10n.text("menu.preferences", "偏好设置…")
        static let checkForUpdates = L10n.text("menu.checkForUpdates", "检查更新…")
        static let quit = L10n.text("menu.quit", "退出 SnapClip")
        static let itemUnavailable = L10n.text("menu.itemUnavailable", "记录已不可用")
        static let copyHint = L10n.text("menu.copyHint", "复制 ↵")
        static let previewUnavailable = L10n.text("menu.previewUnavailable", "预览不可用")

        static func updateAvailable(_ version: String) -> String {
            L10n.text("menu.updateAvailable", "SnapClip \(version) 已发布")
        }

        static func copyItem(kind: String, summary: String, age: String) -> String {
            L10n.text("menu.copyItem", "复制\(kind)，\(summary)，\(age)")
        }
    }

    enum Feedback {
        static let screenAccess = L10n.text("feedback.screenAccess", "请从 SnapClip 菜单打开录屏权限设置")
        static let displayChanged = L10n.text("feedback.displayChanged", "显示器已变化，请重新截屏")
        static let screenshotCopied = L10n.text("feedback.screenshotCopied", "截图已复制到剪贴板")
        static let clipboardChanged = L10n.text("feedback.clipboardChanged", "剪贴板已更改，未覆盖新内容")
        static let screenshotPin = L10n.text("feedback.screenshotPin", "截屏贴图")
        static let screenshotSaved = L10n.text("feedback.screenshotSaved", "截图已保存")
        static let imageNotSaved = L10n.text("feedback.imageNotSaved", "图片未保存到历史记录")
        static let emptyHistory = L10n.text("feedback.emptyHistory", "剪贴板历史为空")
        static let unreadableItem = L10n.text("feedback.unreadableItem", "无法读取记录")
        static let textCopied = L10n.text("feedback.textCopied", "文本已复制")
        static let recognizedTextCopied = L10n.text("feedback.recognizedTextCopied", "已复制识别文字")
        static let transferFailed = L10n.text("feedback.transferFailed", "剪贴板已更改或记录不可用")
        static let plainTextPasted = L10n.text("feedback.plainTextPasted", "已粘贴纯文本")
        static let pasted = L10n.text("feedback.pasted", "已粘贴")
        static let plainTextCopied = L10n.text("feedback.plainTextCopied", "已复制纯文本")
        static let missingImage = L10n.text("feedback.missingImage", "找不到图片文件，无法识别")
        static let clipboardWriteFailed = L10n.text("feedback.clipboardWriteFailed", "无法写入剪贴板")
        static let recognizedText = L10n.text("feedback.recognizedText", "识别文本")
        static let deleteFailed = L10n.text("feedback.deleteFailed", "删除失败，原记录已保留")
        static let undoFailed = L10n.text("feedback.undoFailed", "撤销失败")
        static let cleanup = L10n.text("feedback.cleanup", "历史记录将在下次启动时清理")
        static let pngFailed = L10n.text("feedback.pngFailed", "无法生成 PNG，请重试")
        static let cannotCapture = L10n.text("feedback.cannotCapture", "无法截屏")
        static let recapture = L10n.text("feedback.recapture", "重新截屏")

        static func saved(to name: String) -> String {
            L10n.text("feedback.saved", "已保存到 \(name)")
        }

        static func saveFailed(_ reason: String) -> String {
            L10n.text("feedback.saveFailed", "保存失败：\(reason)")
        }

        static func deletion(count: Int, isClear: Bool) -> String {
            isClear
                ? L10n.text("history.cleared", "已清空 \(Int64(count)) 条未置顶记录")
                : L10n.text("history.deleted", "已删除 \(Int64(count)) 条")
        }
    }
}
