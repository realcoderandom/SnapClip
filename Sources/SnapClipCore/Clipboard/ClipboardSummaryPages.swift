import Foundation
import Observation

/// Expanded summaries are a view cache. The store keeps only small title prefixes.
/// A page can be shared by the detail pane and every visible row, including filtered results.
@Observable
@MainActor
public final class ClipboardSummaryPages {
    private struct Page {
        let ids: [UUID]
        let revision: Int
        var rows: [UUID: ClipboardItem] = [:]
        var task: Task<Void, Never>?
    }

    private var pages: [Page] = []
    private static let capacity = 3

    public init() {}

    public func summary(id: UUID, revision: Int) -> ClipboardItem? {
        for page in pages where page.revision == revision {
            if let row = page.rows[id] { return row }
        }
        return nil
    }

    public func request(containing id: UUID, history: ClipboardHistoryIndex, store: ClipboardStore) {
        guard store.usesPagedSummaries, let position = history.locations[id]?.display else { return }
        let revision = store.revision
        let start = position - position % ClipboardHistoryIndex.pageSize
        let slice = history.ids[start..<min(history.ids.count, start + ClipboardHistoryIndex.pageSize)]
        guard !pages.contains(where: { $0.revision == revision && slice.elementsEqual($0.ids) }) else { return }

        if pages.count == Self.capacity { pages.removeFirst().task?.cancel() }
        let ids = Array(slice)
        let task = Task { @MainActor [weak self] in
            let rows = try? await store.loadSummaries(ids: ids)
            guard !Task.isCancelled, let self,
                  let index = self.pages.firstIndex(where: { $0.ids == ids && $0.revision == revision }) else { return }
            guard let rows, store.revision == revision else {
                self.pages.remove(at: index)
                return
            }
            self.pages[index].rows = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
            self.pages[index].task = nil
        }
        pages.append(Page(ids: ids, revision: revision, task: task))
    }

    public func removeAll() {
        for page in pages { page.task?.cancel() }
        pages.removeAll()
    }
}
