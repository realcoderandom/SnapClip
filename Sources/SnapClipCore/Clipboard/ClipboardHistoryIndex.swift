import Foundation

public enum ClipboardRowSection: String, CaseIterable, Sendable {
    case pinned
    case today
    case yesterday
    case earlier

    static func classify(
        item: ClipboardItem,
        startOfToday: Date,
        startOfYesterday: Date
    ) -> ClipboardRowSection {
        if item.isPinned { return .pinned }
        if item.updatedAt >= startOfToday { return .today }
        if item.updatedAt >= startOfYesterday { return .yesterday }
        return .earlier
    }
}

/// Lightweight positions in an already sorted store snapshot. Search retains all matching
/// IDs for accurate tabs and keyboard jumps. Only loaded pages are handed to SwiftUI.
public struct ClipboardHistoryIndex: Sendable {
    public static let pageSize = 64
    public private(set) var loadedRange = 0..<0
    public var loadedCount: Int { loadedRange.count }

    public struct Section: Identifiable, Sendable {
        public let section: ClipboardRowSection
        public let ids: ArraySlice<UUID>
        public let count: Int

        public var id: ClipboardRowSection { section }
    }

    public let revision: Int
    public let query: String
    public let matches: Set<UUID>?
    public let kind: ClipboardContentKind?
    public let startOfToday: Date
    public let startOfYesterday: Date
    public private(set) var ids: [UUID] = []
    public private(set) var locations: [UUID: (source: Int, display: Int)] = [:]
    private var sections: [Section] = []
    public private(set) var totalMatchCount = 0
    public private(set) var kindCounts: [ClipboardContentKind: Int] = [:]
    public private(set) var unpinnedItemCount = 0

    public init(
        items: [ClipboardItem] = [],
        revision: Int = -1,
        query: String = "",
        matches: Set<UUID>? = nil,
        kind: ClipboardContentKind? = nil,
        now: Date = Date(),
        retaining range: Range<Int> = 0..<0
    ) {
        self.revision = revision
        self.query = query
        self.matches = matches
        self.kind = kind
        let calendar = Calendar.current
        startOfToday = calendar.startOfDay(for: now)
        startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday)
            ?? startOfToday.addingTimeInterval(-86_400)

        let capacity = matches?.count ?? items.count
        ids.reserveCapacity(capacity)
        locations.reserveCapacity(capacity)
        var sectionSizes: [ClipboardRowSection: Int] = [:]
        for (source, item) in items.enumerated() {
            if !item.isPinned { unpinnedItemCount += 1 }
            if let matches, !matches.contains(item.id) { continue }
            totalMatchCount += 1
            kindCounts[item.kind, default: 0] += 1
            if let kind, item.kind != kind { continue }
            let section = ClipboardRowSection.classify(
                item: item, startOfToday: startOfToday, startOfYesterday: startOfYesterday
            )
            sectionSizes[section, default: 0] += 1
            locations[item.id] = (source: source, display: ids.count)
            ids.append(item.id)
        }
        // Store order is pinned first, then newest first. Slices share the same ID storage.
        var offset = 0
        for section in ClipboardRowSection.allCases {
            guard let count = sectionSizes[section] else { continue }
            sections.append(Section(section: section, ids: ids[offset..<(offset + count)], count: count))
            offset += count
        }
        let size = min(ids.count, max(Self.pageSize, range.count))
        let lower = min(max(0, range.lowerBound), ids.count - size)
        loadedRange = lower..<(lower + size)
    }

    public var visibleSections: [Section] {
        sections.compactMap { group in
            let range = group.ids.indices.clamped(to: loadedRange)
            guard !range.isEmpty else { return nil }
            return Section(section: group.section, ids: group.ids[range], count: group.count)
        }
    }

    public mutating func loadNextPage() {
        loadedRange = loadedRange.lowerBound..<min(ids.count, loadedRange.upperBound + Self.pageSize)
    }

    /// Row labels, clicks and Command-number all use the same filtered order,
    /// even after scrolling to a page that no longer contains the first nine items.
    private static let quickSlots = 1...9

    public func quickSlot(for id: UUID) -> Int? {
        guard let position = locations[id]?.display, Self.quickSlots.contains(position + 1) else { return nil }
        return position + 1
    }

    public func id(forQuickSlot slot: Int) -> UUID? {
        guard Self.quickSlots.contains(slot), ids.indices.contains(slot - 1) else { return nil }
        return ids[slot - 1]
    }

    /// Choose a neighbor in the current filtered order, even across page boundaries.
    public func selection(afterDeleting id: UUID, selected: UUID?) -> UUID? {
        guard selected == id, let position = locations[id]?.display else { return selected }
        if position + 1 < ids.count { return ids[position + 1] }
        return position > 0 ? ids[position - 1] : nil
    }

    public mutating func loadPreviousPage() {
        loadedRange = max(0, loadedRange.lowerBound - Self.pageSize)..<loadedRange.upperBound
    }

    /// A long scrollTo in a variable-height LazyVStack can measure every intervening row.
    public mutating func showBoundaryPage(atEnd: Bool) {
        let size = min(Self.pageSize, ids.count)
        loadedRange = atEnd ? (ids.count - size)..<ids.count : 0..<size
    }

    public mutating func reveal(_ id: UUID) {
        guard let position = locations[id]?.display, !loadedRange.contains(position) else { return }
        if position < loadedRange.lowerBound && position >= loadedRange.lowerBound - Self.pageSize {
            loadPreviousPage()
        } else if position >= loadedRange.upperBound && position < loadedRange.upperBound + Self.pageSize {
            loadNextPage()
        } else {
            // A pin or re-copy can move the selected item several pages.
            let lower = min(position, max(0, ids.count - Self.pageSize))
            loadedRange = lower..<min(ids.count, lower + Self.pageSize)
        }
    }
}
