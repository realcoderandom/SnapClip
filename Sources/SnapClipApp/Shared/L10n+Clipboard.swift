import Foundation
import SnapClipCore

extension L10n {
    enum Clipboard {
        // MARK: - Search and list

        static let searchPlaceholder = L10n.text("clipboard.searchPlaceholder", "搜索剪贴板历史")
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
        static let cancelSelection = L10n.text("clipboard.cancelSelection", "取消选取")
        static let copySelection = L10n.text("clipboard.copySelection", "复制所选")
        static let copyAndClose = L10n.text("clipboard.copyAndClose", "复制并关闭")
        static let copyAndKeepOpen = L10n.text("clipboard.copyAndKeepOpen", "复制并保留窗口")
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

        // MARK: - Actions and menus

        static let allowPaste = L10n.text("clipboard.allowPaste", "授权粘贴…")
        static let moreOptions = L10n.text("clipboard.moreOptions", "更多选项")
        static let clearUnpinned = L10n.text("clipboard.clearUnpinned", "清空未置顶记录…")
        static let clearUnpinnedScope = L10n.text("clipboard.clearUnpinnedScope", "包括当前未显示的记录。置顶记录会保留。")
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
        static let copyAll = L10n.text("clipboard.copyAll", "复制全部")
        static let editText = L10n.text("clipboard.editText", "编辑…")
        static let finishEditing = L10n.text("clipboard.finishEditing", "完成")
        static let temporaryEdit = L10n.text("clipboard.temporaryEdit", "编辑仅用于本次复制或贴到屏幕，关闭后还原")
        static let textDetected = L10n.text("clipboard.textDetected", "已识别文字")
        static let view = L10n.text("clipboard.view", "查看")
        static let viewText = L10n.text("clipboard.viewText", "查看识别文字")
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

        static let previewFullText = L10n.text("clipboard.previewFullText", "预览全文")
        static let backToHistory = L10n.text("clipboard.backToHistory", "返回历史记录")
        static let findInText = L10n.text("clipboard.findInText", "在正文中查找")
        static let previousHit = L10n.text("clipboard.previousHit", "上一处")
        static let nextHit = L10n.text("clipboard.nextHit", "下一处")
        static let endFind = L10n.text("clipboard.endFind", "结束查找")
        static let noHits = L10n.text("clipboard.noHits", "无结果")
        static let readerType = L10n.text("clipboard.readerType", "字体与行距")
        static let smallerText = L10n.text("clipboard.smallerText", "缩小字号")
        static let largerText = L10n.text("clipboard.largerText", "放大字号")
        static let readerSpacing = L10n.text("clipboard.readerSpacing", "行距")
        static let tightSpacing = L10n.text("clipboard.tightSpacing", "紧凑")
        static let looseSpacing = L10n.text("clipboard.looseSpacing", "舒展")
        static let readerFont = L10n.text("clipboard.readerFont", "字体")
        static let systemFont = L10n.text("clipboard.systemFont", "系统")
        static let serifFont = L10n.text("clipboard.serifFont", "宋体")
        static let copyFullText = L10n.text("clipboard.copyFullText", "复制全文")
        static let quickLook = L10n.text("clipboard.quickLook", "快速预览")
        static let closeQuickLook = L10n.text("clipboard.closeQuickLook", "关闭快速预览 (Esc)")
        static let imagePreview = L10n.text("clipboard.imagePreview", "图片预览")
        static let linkPreview = L10n.text("clipboard.linkPreview", "链接预览")
        static let codePreview = L10n.text("clipboard.codePreview", "代码预览")

        // MARK: - Keyboard shortcuts

        static let selectItem = L10n.text("clipboard.selectItem", "选择记录")
        static let copyByNumber = L10n.text("clipboard.copyByNumber", "复制对应记录")
        static let pasteByNumber = L10n.text("clipboard.pasteByNumber", "粘贴对应记录")
        static let insertSpace = L10n.text("clipboard.insertSpace", "在搜索框输入空格")
        static let backOrClose = L10n.text("clipboard.backOrClose", "返回或关闭面板")
        static let deleteInSearch = L10n.text("clipboard.deleteInSearch", "编辑搜索词时，⌘⌫ 优先删除文字。")
        static let switchFilter = L10n.text("clipboard.switchFilter", "切换分类")
        static let closeShortcuts = L10n.text("clipboard.closeShortcuts", "关闭快捷键帮助")

        // MARK: - Actions and formatted labels

        static func emptyState(for kind: ClipboardContentKind) -> String {
            switch kind {
            case .text: emptyText
            case .link: emptyLinks
            case .image: emptyImages
            }
        }

        static func submit(_ action: ClipboardReturnAction, kind: ClipboardContentKind) -> String {
            if kind == .image { return action == .paste ? pasteImage : copyImage }
            return action.shortLabel
        }

        static func plainText(_ action: ClipboardReturnAction) -> String {
            action == .paste ? pasteAsText : copyAsText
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

        static func recognizedCharacters(_ count: Int) -> String {
            L10n.text("clipboard.recognizedCharacters", "已识别 \(characterCount(count))")
        }

        static func qrCount(_ count: Int) -> String {
            L10n.text("clipboard.qrCount", "\(Int64(count)) 个二维码")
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
