import Foundation
import SnapClipCore

extension L10n {
    enum Clipboard {
        // MARK: - Search and list

        static let searchPlaceholder = L10n.text("clipboard.searchPlaceholder", "搜索剪贴板")
        static let searchLabel = L10n.text("clipboard.searchLabel", "搜索剪贴板历史")
        static let clearSearch = L10n.text("clipboard.clearSearch", "清除搜索")
        static let clearSearchShortcut = L10n.text("clipboard.clearSearchShortcut", "清除搜索 (Esc)")
        static let all = L10n.text("clipboard.all", "全部")
        static let pinned = L10n.text("clipboard.pinned", "已置顶")
        static let today = L10n.text("clipboard.today", "今天")
        static let yesterday = L10n.text("clipboard.yesterday", "昨天")
        static let earlier = L10n.text("clipboard.earlier", "更早")
        static let searchFailed = L10n.text("clipboard.searchFailed", "搜索失败")
        static let noMatches = L10n.text("clipboard.noMatches", "无匹配记录")
        static let emptyHistory = L10n.text("clipboard.emptyHistory", "暂无剪贴板记录")
        static let emptyText = L10n.text("clipboard.emptyText", "暂无文本记录")
        static let emptyLinks = L10n.text("clipboard.emptyLinks", "暂无链接记录")
        static let emptyImages = L10n.text("clipboard.emptyImages", "暂无图片记录")
        static let restored = L10n.text("clipboard.restored", "已恢复")
        static let undo = L10n.text("clipboard.undo", "撤销")
        static let select = L10n.text("clipboard.select", "选择")
        static let selectAll = L10n.text("clipboard.selectAll", "全选")
        static let cancelSelection = L10n.text("clipboard.cancelSelection", "取消选取")
        static let copySelection = L10n.text("clipboard.copySelection", "复制所选")
        static let pasteSelection = L10n.text("clipboard.pasteSelection", "粘贴所选")
        static let expand = L10n.text("clipboard.expand", "展开")
        static let collapse = L10n.text("clipboard.collapse", "收起")
        static let inlineAction = L10n.text("clipboard.inlineAction", "展开或收起详情")
        static let doubleClickSubmits = L10n.text("clipboard.doubleClickSubmits", "双击执行回车操作")
        static let preview = L10n.text("clipboard.preview", "预览")
        static let previewImage = L10n.text("clipboard.previewImage", "预览图片")
        static let deleteItem = L10n.text("clipboard.deleteItem", "删除记录")
        static let pin = L10n.text("clipboard.pin", "置顶")
        static let unpin = L10n.text("clipboard.unpin", "取消置顶")
        static let pinShortcut = L10n.text("clipboard.pinShortcut", "置顶 (⌘P)")
        static let unpinShortcut = L10n.text("clipboard.unpinShortcut", "取消置顶 (⌘P)")

        // MARK: - Actions and menus

        static let allowPaste = L10n.text("clipboard.allowPaste", "授权粘贴…")
        static let moreOptions = L10n.text("clipboard.moreOptions", "更多选项")
        static let captureArea = L10n.text("clipboard.captureArea", "局部截屏")
        static let openInBrowser = L10n.text("clipboard.openInBrowser", "在浏览器中打开")
        static let showImageInFinder = L10n.text("clipboard.showImageInFinder", "在访达中显示原图")
        static let cannotReadLink = L10n.text("clipboard.cannotReadLink", "无法读取完整链接")
        static let sendEmail = L10n.text("clipboard.sendEmail", "发送邮件")
        static let emailAction = L10n.text("clipboard.emailAction", "发邮件")
        static let makeCall = L10n.text("clipboard.makeCall", "拨打电话")
        static let callAction = L10n.text("clipboard.callAction", "拨号")
        static let pasteAsText = L10n.text("clipboard.pasteAsText", "以纯文本粘贴")
        static let copyAsText = L10n.text("clipboard.copyAsText", "以纯文本复制")
        static let pasteImage = L10n.text("clipboard.pasteImage", "粘贴图片")
        static let copyImage = L10n.text("clipboard.copyImage", "复制图片")

        // MARK: - Detail and recognition

        static let expandText = L10n.text("clipboard.expandText", "展开全文")
        static let textUnavailable = L10n.text("clipboard.textUnavailable", "无法加载全文")
        static let email = L10n.text("clipboard.email", "邮箱")
        static let phone = L10n.text("clipboard.phone", "电话")
        static let path = L10n.text("clipboard.path", "路径")
        static let viewQR = L10n.text("clipboard.viewQR", "查看二维码内容")
        static let recognizedText = L10n.text("clipboard.recognizedText", "识别文字")
        static let copyText = L10n.text("clipboard.copyText", "复制文字")
        static let qrCodes = L10n.text("clipboard.qrCodes", "二维码")
        static let open = L10n.text("clipboard.open", "打开")
        static let copiedQR = L10n.text("clipboard.copiedQR", "已复制二维码内容")
        static let rescan = L10n.text("clipboard.rescan", "重新识别")
        static let recognitionOptions = L10n.text("clipboard.recognitionOptions", "更多识别操作")
        static let textUnreadable = L10n.text("clipboard.textUnreadable", "无法读取识别文字")
        static let pinText = L10n.text("clipboard.pinText", "将文字贴到屏幕")
        static let editResults = L10n.text("clipboard.editResults", "编辑识别结果")
        static let resultsCleared = L10n.text("clipboard.resultsCleared", "已清除识别结果")
        static let resultsUpdateFailed = L10n.text("clipboard.resultsUpdateFailed", "无法更新识别结果，请重试")
        static let clearResults = L10n.text("clipboard.clearResults", "清除识别结果")

        // MARK: - Quick Look

        static let quickLook = L10n.text("clipboard.quickLook", "快速预览")
        static let closeQuickLook = L10n.text("clipboard.closeQuickLook", "关闭快速预览 (Esc)")
        static let imagePreview = L10n.text("clipboard.imagePreview", "图片预览")
        static let linkPreview = L10n.text("clipboard.linkPreview", "链接预览")
        static let codePreview = L10n.text("clipboard.codePreview", "代码预览")
        static let or = L10n.text("clipboard.or", "或")
        static let back = L10n.text("clipboard.back", "返回")

        // MARK: - Keyboard shortcuts

        static let selectItem = L10n.text("clipboard.selectItem", "上下选择条目")
        static let jump = L10n.text("clipboard.jump", "跳到顶部 / 底部")
        static let page = L10n.text("clipboard.page", "快速翻页")
        static let switchFilter = L10n.text("clipboard.switchFilter", "切换分类筛选")
        static let switchListFilter = L10n.text("clipboard.switchListFilter", "列表中切换分类")
        static let focusSearch = L10n.text("clipboard.focusSearch", "聚焦搜索框")
        static let clearOrClose = L10n.text("clipboard.clearOrClose", "取消选取、收起或关闭")
        static let pasteByNumber = L10n.text("clipboard.pasteByNumber", "按序号粘贴")
        static let copyByNumber = L10n.text("clipboard.copyByNumber", "按序号复制")
        static let togglePin = L10n.text("clipboard.togglePin", "置顶 / 取消置顶")
        static let openItem = L10n.text("clipboard.openItem", "打开链接 / 邮箱 / 路径")
        static let deleteSelected = L10n.text("clipboard.deleteSelected", "列表中删除选中项")
        static let undoDelete = L10n.text("clipboard.undoDelete", "列表中撤销删除")
        static let closeShortcuts = L10n.text("clipboard.closeShortcuts", "关闭快捷键帮助")
        static let navigation = L10n.text("clipboard.navigation", "导航与筛选")
        static let actions = L10n.text("clipboard.actions", "常用操作")

        // MARK: - Actions and formatted labels

        static func emptyState(for kind: ClipboardContentKind) -> String {
            switch kind {
            case .text: emptyText
            case .link: emptyLinks
            case .image: emptyImages
            }
        }

        static func submit(_ action: ClipboardReturnAction, kind: ClipboardContentKind) -> String {
            guard kind == .image else { return action.shortLabel }
            return action == .paste ? pasteImage : copyImage
        }

        static func plainText(_ action: ClipboardReturnAction) -> String {
            action == .paste ? pasteAsText : copyAsText
        }

        static func byNumber(_ action: ClipboardReturnAction) -> String {
            action == .paste ? pasteByNumber : copyByNumber
        }

        static func showAll(_ count: Int) -> String {
            L10n.text("clipboard.showAll", "查看全部 \(Int64(count)) 条")
        }

        static func requiresPermission(_ action: String) -> String {
            L10n.text("clipboard.requiresPermission", "\(action)（需授权）")
        }

        static func itemCount(_ count: Int) -> String {
            L10n.text("clipboard.itemCount", "\(Int64(count)) 项")
        }

        static func filterSummary(_ title: String, count: Int) -> String {
            L10n.text("clipboard.filterSummary", "\(title)，\(itemCount(count))")
        }

        static func sourceTime(_ app: String?, time: String) -> String {
            guard let app, !app.isEmpty else { return time }
            // The list uses the source name's UTF-16 ranges to highlight search matches.
            return L10n.text("clipboard.sourceTime", "\(app)　\(time)")
        }

        static func kindFrom(_ kind: String, app: String) -> String {
            L10n.text("clipboard.kindFrom", "\(kind)，来自 \(app)")
        }

        static func rowSummary(_ source: String, time: String, title: String) -> String {
            L10n.text("clipboard.rowSummary", "\(source)，\(time)，\(title)")
        }

        static func pinnedRowSummary(_ source: String, time: String, title: String) -> String {
            L10n.text("clipboard.pinnedRowSummary", "\(source)，\(time)，已置顶，\(title)")
        }

        static func lineCount(_ count: Int) -> String {
            L10n.text("clipboard.lineCount", "\(Int64(count)) 行")
        }

        static func characterCount(_ count: Int) -> String {
            L10n.text("clipboard.characterCount", "\(Int64(count)) 字")
        }

        static func textSize(lines: Int, characters: Int) -> String {
            L10n.text("clipboard.textSize", "\(lineCount(lines))　\(characterCount(characters))")
        }

        static func copyColor(_ label: String) -> String {
            L10n.text("clipboard.copyColor", "复制 \(label) 色值")
        }

        static func copiedColor(_ label: String) -> String {
            L10n.text("clipboard.copiedColor", "已复制 \(label) 色值")
        }

        static func imagePreviewSize(width: Int, height: Int) -> String {
            L10n.text("clipboard.imagePreviewSize", "图片预览　\(String(width)) × \(String(height))")
        }

        static func colorPreview(_ hex: String) -> String {
            L10n.text("clipboard.colorPreview", "颜色预览　\(hex)")
        }

        static func textPreview(_ count: Int) -> String {
            L10n.text("clipboard.textPreview", "全文预览　\(characterCount(count))")
        }
    }
}
