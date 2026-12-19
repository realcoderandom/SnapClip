import Foundation
import Testing
@testable import SnapClipCore

@Suite("Clipboard history paging")
struct ClipboardHistoryIndexTests {
    @Test("Numbered actions use the filtered order across sections and pages")
    func quickSlots() {
        let pinned = ClipboardItem(kind: .text, contentHash: "pinned", isPinned: true)
        let link = ClipboardItem(kind: .link, contentHash: "link")
        let other = ClipboardItem(kind: .text, contentHash: "other")
        let rows = (0..<(ClipboardHistoryIndex.pageSize + 10)).map { ClipboardItem(kind: .text, contentHash: "\($0)") }
        let items = [pinned, link, other] + rows
        let matches = Set(items.map(\.id)).subtracting([other.id])
        var index = ClipboardHistoryIndex(items: items, query: "note", matches: matches, kind: .text)
        #expect(index.quickSlot(for: link.id) == nil)
        #expect(index.quickSlot(for: other.id) == nil)
        #expect(index.quickSlot(for: pinned.id) == 1)
        #expect(index.quickSlot(for: rows[7].id) == 9)
        #expect(index.quickSlot(for: rows[8].id) == nil)
        index.showBoundaryPage(atEnd: true)
        #expect(!index.loadedRange.contains(8))
        #expect(index.id(forQuickSlot: 1) == pinned.id)
        #expect(index.id(forQuickSlot: 9) == rows[7].id)
        #expect(index.id(forQuickSlot: 0) == nil)
        #expect(index.id(forQuickSlot: 10) == nil)
        #expect(ClipboardHistoryIndex(items: [link]).id(forQuickSlot: 2) == nil)
    }

    @Test("Deleting selects the next displayed row across pages, falling back at the end")
    func selectionAfterDeletion() {
        let size = ClipboardHistoryIndex.pageSize
        let items = (0...size).map { ClipboardItem(kind: .text, contentHash: "\($0)") }
        let index = ClipboardHistoryIndex(items: items)
        let edge = items[size - 1].id
        let last = items[size].id
        #expect(!index.loadedRange.contains(size))
        #expect(index.selection(afterDeleting: edge, selected: edge) == last)
        #expect(index.selection(afterDeleting: last, selected: last) == edge)
        #expect(index.selection(afterDeleting: edge, selected: items[0].id) == items[0].id)
    }

    @Test("Selection follows the search and category filter across the pinned section boundary")
    func filteredSelectionAfterDeletion() {
        let pinned = ClipboardItem(kind: .text, contentHash: "a", isPinned: true)
        let link = ClipboardItem(kind: .link, contentHash: "b")
        let unrelated = ClipboardItem(kind: .text, contentHash: "c")
        let next = ClipboardItem(kind: .text, contentHash: "d")
        let items = [pinned, link, unrelated, next]
        let index = ClipboardHistoryIndex(items: items, query: "abc", matches: [pinned.id, link.id, next.id], kind: .text)
        #expect(index.selection(afterDeleting: pinned.id, selected: pinned.id) == next.id)
        let only = ClipboardHistoryIndex(items: items, query: "abc", matches: [next.id])
        #expect(only.selection(afterDeleting: next.id, selected: next.id) == nil)
    }

    @Test("Scroll, page-down and jump-to-end expose rows without changing counts or selection positions")
    func scrollAndJump() {
        let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3_600)
        let items = (0..<205).map { i in
            ClipboardItem(kind: .text, updatedAt: now.addingTimeInterval(-Double(i)), contentHash: "\(i)", isPinned: i < 3)
        }
        var index = ClipboardHistoryIndex(items: items, now: now)
        #expect(index.totalMatchCount == items.count)
        #expect(index.unpinnedItemCount == 202)
        #expect(index.visibleSections.map(\.section) == [.pinned, .today])
        #expect(index.visibleSections.map(\.count) == [3, 202])
        #expect(index.visibleSections.flatMap(\.ids) == items.prefix(64).map(\.id))
        index.loadNextPage()
        #expect(index.visibleSections.flatMap(\.ids) == items.prefix(128).map(\.id))
        index.reveal(items[129].id)
        #expect(index.loadedCount == 192)
        index.reveal(items[204].id)
        #expect(index.visibleSections.flatMap(\.ids) == items.map(\.id))
        index.loadNextPage()
        #expect(index.loadedCount == items.count)
        for (i, item) in items.enumerated() {
            #expect(index.locations[item.id]?.source == i)
            #expect(index.locations[item.id]?.display == i)
        }
    }

    @Test("End and Home jump directly to one page, with backward paging and retained bounds")
    func boundaryPages() {
        let items = (0..<260).map { ClipboardItem(kind: .text, contentHash: "\($0)", isPinned: $0 < 200) }
        var index = ClipboardHistoryIndex(items: items)
        index.showBoundaryPage(atEnd: true)
        #expect(index.loadedRange == 196..<260)
        #expect(index.visibleSections.map(\.count) == [200, 60])
        #expect(index.visibleSections.flatMap(\.ids) == items.suffix(64).map(\.id))
        index.reveal(items[195].id)
        #expect(index.loadedRange == 132..<260)
        index.loadPreviousPage()
        #expect(index.loadedRange == 68..<260)
        let shorter = ClipboardHistoryIndex(items: Array(items.prefix(200)), retaining: index.loadedRange)
        #expect(shorter.loadedRange == 8..<200)
        index.showBoundaryPage(atEnd: false)
        #expect(index.loadedRange == 0..<64)
        index.reveal(items[250].id)
        #expect(index.loadedRange == 196..<260)
        index.reveal(items[0].id)
        #expect(index.loadedRange == 0..<64)
    }

    @Test("Filtering preserves source positions, day sections and counts across all categories")
    func filterMatches() {
        let calendar = Calendar.current
        let now = calendar.startOfDay(for: Date()).addingTimeInterval(3_600)
        let items = [ClipboardContentKind.image, .link, .text, .text, .image, .text].enumerated().map { i, kind in
            ClipboardItem(kind: kind, updatedAt: calendar.date(byAdding: .day, value: -i / 2, to: now)!,
                          contentHash: "\(i)", isPinned: i == 0)
        }
        let matches = Set([0, 1, 3, 5].map { items[$0].id } + [UUID()])
        let all = ClipboardHistoryIndex(items: items, query: "abc", matches: matches, now: now)
        #expect(all.visibleSections.map(\.section) == [.pinned, .today, .yesterday, .earlier])
        let filtered = ClipboardHistoryIndex(items: items, query: "abc", matches: matches, kind: .text, now: now)
        #expect(filtered.ids == [items[3].id, items[5].id])
        #expect(filtered.locations[items[5].id]?.source == 5)
        #expect(filtered.locations[items[5].id]?.display == 1)
        #expect(filtered.kindCounts == [.text: 2, .link: 1, .image: 1])
        #expect(filtered.totalMatchCount == 4)
        #expect(filtered.unpinnedItemCount == 5)
        let empty = ClipboardHistoryIndex(items: items, query: "missing", matches: [], now: now)
        #expect(empty.ids.isEmpty && empty.visibleSections.isEmpty)
    }
}
