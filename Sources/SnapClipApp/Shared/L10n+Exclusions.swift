import Foundation
import SnapClipCore

extension L10n {
    enum Exclusions {
        static let title = L10n.text("exclusions.title", "排除应用")
        static let none = L10n.text("exclusions.none", "无")
        static let manage = L10n.text("exclusions.manage", "管理…")
        static let manageLabel = L10n.text("exclusions.manageLabel", "管理排除应用")
        static let summary = L10n.text("exclusions.summary", "不记录从这些应用复制的内容")
        static let hint = L10n.text("exclusions.hint", "不影响复制粘贴和已有记录。快速切换应用或在后台复制时，可能误判来源。")
        static let empty = L10n.text("exclusions.empty", "暂未添加应用")
        static let addApps = L10n.text("exclusions.addApps", "添加应用…")
        static let add = L10n.text("exclusions.add", "添加")
        static let done = L10n.text("exclusions.done", "完成")
        static let missing = L10n.text("exclusions.missing", "未找到应用")
        static let ownApp = L10n.text("exclusions.ownApp", "无法排除 SnapClip 自身")
        static let resume = L10n.text("exclusions.resume", "恢复记录…")
        static let confirmResume = L10n.text("exclusions.confirmResume", "恢复记录")
        static let confirmExclude = L10n.text("exclusions.confirmExclude", "排除应用")
        static let resumeMessage = L10n.text("exclusions.resumeMessage", "仅记录新复制的内容。")

        static func count(_ count: Int) -> String {
            count == 0 ? none : L10n.text("exclusions.count", "\(Int64(count)) 个")
        }

        static func invalid(_ name: String) -> String {
            L10n.text("exclusions.invalid", "无法识别「\(name)」的应用标识")
        }

        static func alreadyExcluded(_ name: String) -> String {
            L10n.text("exclusions.alreadyExcluded", "已排除「\(name)」")
        }

        static func menu(_ name: String, excluding: Bool) -> String {
            excluding
                ? L10n.text("exclusions.menuExclude", "不再记录来自「\(name)」的内容…")
                : L10n.text("exclusions.menuResume", "允许记录从「\(name)」复制的内容…")
        }

        static func question(_ name: String, excluding: Bool) -> String {
            excluding
                ? L10n.text("exclusions.excludeQuestion", "排除「\(name)」？")
                : L10n.text("exclusions.resumeQuestion", "恢复记录来自「\(name)」的内容？")
        }

        static func excludeMessage(_ name: String) -> String {
            L10n.text("exclusions.excludeMessage", "以后从「\(name)」复制的内容不会加入历史。\n已有记录保留，复制粘贴照常。")
        }

        static func feedback(_ name: String, excluded: Bool) -> String {
            excluded
                ? L10n.text("exclusions.excluded", "已排除「\(name)」，已有记录保留")
                : L10n.text("exclusions.resumed", "已将「\(name)」移出排除列表")
        }
    }
}
