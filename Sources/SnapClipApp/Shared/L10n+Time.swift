import Foundation
import SnapClipCore

extension L10n {
    static let shortDateTime = Date.FormatStyle().month(.twoDigits).day(.twoDigits).hour().minute().locale(locale)
    private static let shortTime = Date.FormatStyle().hour().minute().locale(locale)
    private static let justNow = L10n.text("time.justNow", "刚刚")

    @MainActor private static let relativeTime: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = L10n.locale
        return formatter
    }()

    @MainActor static func menuAge(_ date: Date, relativeTo now: Date) -> String {
        now.timeIntervalSince(date) < 60 ? justNow : relativeTime.localizedString(for: date, relativeTo: now)
    }

    @MainActor static func historyTime(
        _ date: Date, relativeTo now: Date, startOfToday: Date, startOfYesterday: Date
    ) -> String {
        let delta = now.timeIntervalSince(date)
        if delta < 60 { return justNow }
        if delta < 3600 {
            // Keep the list on whole elapsed minutes, even just before the hour.
            return relativeTime.localizedString(from: DateComponents(minute: -Int(delta / 60)))
        }
        if date >= startOfToday { return date.formatted(shortTime) }
        if date >= startOfYesterday {
            return L10n.text("time.yesterday", "昨天 \(date.formatted(shortTime))")
        }
        return date.formatted(shortDateTime)
    }
}
