import CryptoKit
import Foundation
import Observation

public enum HistoryLimitResult: Equatable, Sendable {
    case invalid
    case needsConfirmation(Int)
    case applied
}

/// The undo payload stays in SQLite. The UI only needs the batch handle and the affected count.
public struct ClipboardDeletionBatch: Sendable, Equatable {
    let id: UUID
    private let isSingle: Bool
    public let isClear: Bool
    public internal(set) var count = 0

    init(ids: Set<UUID>?, unpinnedOnly: Bool, extending previous: Self? = nil) {
        isSingle = !unpinnedOnly && ids?.count == 1
        isClear = unpinnedOnly
        if isSingle, let previous, previous.isSingle {
            id = previous.id
        } else {
            id = UUID()
        }
    }
}

/// Only compact, immutable snapshots cross from the serial writer to the UI.
private struct ClipboardSnapshot: Sendable {
    let items: [ClipboardItem]
    let pinnedCount: Int
    let revision: Int
    let orderRevision: Int
}

/// The queue is the sole owner of mutable storage and its prepared statements.
/// A synchronous caller may join the queue, but the writer never waits for the main actor.
private final class ClipboardWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "SnapClip.clipboard.writer", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let storage: ClipboardStorage
    private let publicationLock = NSLock()
    private var pendingSnapshot: ClipboardSnapshot?

    init(directory: URL, maxItems: Int, summaryLimit: Int) {
        storage = ClipboardStorage(directory: directory, maxItems: maxItems, summaryLimit: summaryLimit)
    }

    func sync<Value>(_ work: (ClipboardStorage) -> Value) -> (Value, ClipboardSnapshot) {
        queue.sync { (work(storage), storage.snapshot) }
    }

    func submit<Value: Sendable>(
        _ work: @escaping @Sendable (ClipboardStorage) -> Value,
        completion: @escaping @MainActor (Value, ClipboardSnapshot?) -> Void
    ) {
        queue.async { [self] in
            let value = work(storage)
            // A busy main thread must not retain an entire array per pending mutation.
            // Deliver every callback in FIFO order, sharing the newest available snapshot.
            var next: ClipboardSnapshot? = storage.snapshot
            publicationLock.withLock { swap(&pendingSnapshot, &next) }
            DispatchQueue.main.async { [self] in
                let next = publicationLock.withLock {
                    defer { pendingSnapshot = nil }
                    return pendingSnapshot
                }
                completion(value, next)
            }
        }
    }
}

@MainActor
@Observable
public final class ClipboardStore {
    // A single assignment publishes both revisions and the items without deep array comparisons.
    private var snapshot = ClipboardSnapshot(items: [], pinnedCount: 0, revision: -1, orderRevision: -1)
    public var items: [ClipboardItem] { snapshot.items }
    public var pinnedCount: Int { snapshot.pinnedCount }
    public var revision: Int { snapshot.revision }
    /// Metadata changes affect searches but leave unfiltered row positions intact.
    public var orderRevision: Int { snapshot.orderRevision }
    public let databaseFileURL: URL
    public let storageDirectoryURL: URL
    public let usesPagedSummaries: Bool
    private let writer: ClipboardWriter
    private let reader: ClipboardSearchReader

    // The menu, detail pane and Quick Look all use the same bounded preview length.
    // Only share reads in progress, never cache their contents across presentations.
    private struct PreviewKey: Hashable {
        let id: UUID
        let ocr: Bool
        let revision: Int
    }

    private struct PreviewRead {
        let task: Task<(text: String, truncated: Bool)?, Error>
        var subscribers: Set<UUID>
    }

    @ObservationIgnored private var previewReads: [PreviewKey: PreviewRead] = [:]

    private static var defaultStorageDirectory: URL {
        (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())).appendingPathComponent("SnapClip", isDirectory: true)
    }

    /// Check before opening the store, which creates the database even on a fresh install.
    public static func hasStoredHistory(in storageDirectory: URL? = nil) -> Bool {
        let directory = storageDirectory ?? defaultStorageDirectory
        return ["history.sqlite", "history.json"].contains { name in
            FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path)
        }
    }

    /// Synchronous opening is retained for clients that require a populated store on return.
    /// The desktop app queues opening and migration before the first clipboard event.
    public init(
        storageDirectory: URL? = nil, maxItems: Int = 300,
        loadInBackground: Bool = false, usePagedSummaries: Bool = false
    ) {
        let baseDir = storageDirectory ?? Self.defaultStorageDirectory
        storageDirectoryURL = baseDir
        databaseFileURL = baseDir.appendingPathComponent("history.sqlite")
        usesPagedSummaries = usePagedSummaries
        writer = ClipboardWriter(
            directory: baseDir, maxItems: maxItems,
            summaryLimit: usePagedSummaries ? 128 : ClipboardItem.inlineTextPreviewLimit
        )
        reader = ClipboardSearchReader(fileURL: databaseFileURL)
        if loadInBackground {
            enqueue { $0.open() }
        } else {
            sync { $0.open() }
        }
    }

    private func publish(_ next: ClipboardSnapshot) {
        // A synchronous compatibility call may already have published a newer snapshot.
        if next.revision > snapshot.revision { snapshot = next }
    }

    private func sync<Value>(_ work: (ClipboardStorage) -> Value) -> Value {
        let (value, next) = writer.sync(work)
        publish(next)
        return value
    }

    private func enqueue<Value: Sendable>(
        _ work: @escaping @Sendable (ClipboardStorage) -> Value,
        completion: @escaping @MainActor (Value) -> Void
    ) {
        writer.submit(work) { [self] result, next in
            if let next { publish(next) }
            completion(result)
        }
    }

    private func enqueue(_ work: @escaping @Sendable (ClipboardStorage) -> Void) {
        enqueue(work, completion: { _ in })
    }

    private func perform<Value: Sendable>(_ work: @escaping @Sendable (ClipboardStorage) -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            enqueue(work) { continuation.resume(returning: $0) }
        }
    }

    /// A FIFO barrier for readers that need to observe all previously submitted changes.
    public func waitForPendingChanges() async {
        await perform { _ in () }
    }

    public func finishPendingChanges() async {
        await perform { $0.performDatabaseMaintenance(truncateWAL: true) }
    }

    // MARK: - Nonblocking desktop operations

    /// Freeze the scope when a clear is requested. The writer rechecks pin status at deletion.
    public func unpinnedIDsForClear() -> Set<UUID> {
        Set(items.lazy.filter { !$0.isPinned }.map(\.id))
    }

    /// Merge the two newest-first sections of the published snapshot, keeping store order on ties.
    public func recentItems(limit: Int) -> [ClipboardItem] {
        guard limit > 0, snapshot.revision >= 0 else { return [] }
        let items = snapshot.items
        let split = snapshot.pinnedCount
        let count = min(limit, items.count)
        var pinned = 0
        var unpinned = split
        var recent: [ClipboardItem] = []
        recent.reserveCapacity(count)
        while recent.count < count {
            if pinned < split && (unpinned == items.count || items[pinned].updatedAt >= items[unpinned].updatedAt) {
                recent.append(items[pinned])
                pinned += 1
            } else {
                recent.append(items[unpinned])
                unpinned += 1
            }
        }
        return recent
    }

    public func enqueueText(_ text: String, sourceAppName: String? = nil, sourceAppBundleID: String? = nil) {
        enqueue { storage in
            storage.addText(text, sourceAppName: sourceAppName, sourceAppBundleID: sourceAppBundleID)
        }
    }

    /// Enqueue preparation itself, so a later text snapshot cannot overtake a slow TIFF conversion.
    func enqueueImage(
        sourceAppName: String?, sourceAppBundleID: String?,
        prepare: @escaping @Sendable () -> (pngData: Data, width: Int, height: Int)?,
        completion: @escaping @MainActor (ClipboardItem?) -> Void
    ) {
        enqueue({ storage -> ClipboardItem? in
            guard let image = prepare() else { return nil }
            return storage.addImage(pngData: image.pngData, width: image.width, height: image.height,
                                    sourceAppName: sourceAppName, sourceAppBundleID: sourceAppBundleID)
        }, completion: completion)
    }

    @discardableResult
    public func addImageAsync(
        pngData: Data, width: Int, height: Int, precomputedHash: String? = nil,
        sourceAppName: String? = nil, sourceAppBundleID: String? = nil
    ) async -> ClipboardItem? {
        await perform {
            $0.addImage(pngData: pngData, width: width, height: height, precomputedHash: precomputedHash,
                        sourceAppName: sourceAppName, sourceAppBundleID: sourceAppBundleID)
        }
    }

    public func enqueueTogglePin(id: UUID) {
        enqueue { $0.togglePin(id: id) }
    }

    public func enqueueVisionMetadata(id: UUID, ocrText: String?, qrCodes: [String]) {
        enqueue { $0.updateVisionMetadata(id: id, ocrText: ocrText, qrCodes: qrCodes) }
    }

    /// Manual recognition can finish while an automatic index job is in flight.
    /// Check the latest values on the writer, including not-yet-published updates.
    public func enqueueMissingVisionMetadata(id: UUID, ocrText: String?, qrCodes: [String]) {
        enqueue { storage in
            guard let item = storage.items.first(where: { $0.id == id }) else { return }
            let needsText = !item.hasOCRText && ocrText != nil
            let needsCodes = !item.hasQRCodes && !qrCodes.isEmpty
            if needsText && needsCodes {
                storage.updateVisionMetadata(id: id, ocrText: ocrText, qrCodes: qrCodes)
            } else if needsText {
                _ = storage.updateOCRText(id: id, text: ocrText)
            } else if needsCodes {
                _ = storage.updateQRCodes(id: id, codes: qrCodes)
            }
        }
    }

    public func replaceOCRText(id: UUID, text: String?) async -> Bool {
        await perform { $0.updateOCRText(id: id, text: text) }
    }

    /// A QR scan must never write a truncated OCR summary back to storage.
    public func replaceQRCodes(id: UUID, codes: [String]) async -> Bool {
        await perform { $0.updateQRCodes(id: id, codes: codes) }
    }

    public func enqueueMaxItems(_ limit: Int) {
        enqueue { $0.updateMaxItems(limit) }
    }

    /// Check and apply on the same writer turn. Copies or pins made while the
    /// confirmation was visible can change how many records would be removed.
    public func applyHistoryLimit(_ limit: Int, confirmedRemovalCount: Int = 0) async -> HistoryLimitResult {
        let allowed = AppSettings.maxHistoryCountRange
        return await perform { storage in
            guard allowed.contains(limit) else { return .invalid }
            let removals = storage.unpinnedCount - limit
            if removals > 0 && removals != confirmedRemovalCount {
                return .needsConfirmation(removals)
            }
            storage.updateMaxItems(limit)
            return .applied
        }
    }

    /// For a clear operation, verify both the confirmed selection and current pin state
    /// on the writer. A direct delete may also remove a pinned item.
    public func enqueueDeletion(
        ids: Set<UUID>?, unpinnedOnly: Bool,
        completion: @escaping @MainActor (Result<ClipboardDeletionBatch?, Error>) -> Void
    ) {
        let batch = ClipboardDeletionBatch(ids: ids, unpinnedOnly: unpinnedOnly)
        enqueueDeletion(ids: ids, batch: batch, completion: completion)
    }

    func enqueueDeletion(
        ids: Set<UUID>?, batch: ClipboardDeletionBatch,
        completion: @escaping @MainActor (Result<ClipboardDeletionBatch?, Error>) -> Void
    ) {
        enqueue({ storage in
            Result { try storage.stageDeletion(ids: ids, batch: batch) }
        }, completion: completion)
    }

    public func enqueueUndo(
        _ batch: ClipboardDeletionBatch,
        completion: @escaping @MainActor (Result<[String], Error>) -> Void
    ) {
        enqueue({ storage in Result { try storage.undo(batch) } }, completion: completion)
    }

    public func enqueueFinalize(
        _ batch: ClipboardDeletionBatch,
        completion: @escaping @MainActor (Result<[String], Error>) -> Void
    ) {
        enqueue({ storage in Result { try storage.finalize(batch) } }, completion: completion)
    }

    // Compatibility for consumers that need the removed payloads themselves.
    public func enqueueRemoval(ids: Set<UUID>, completion: @escaping @MainActor ([ClipboardItem]) -> Void) {
        enqueue({ $0.remove(ids: ids) }, completion: completion)
    }

    public func enqueueRemoveUnpinned(
        among confirmedIDs: Set<UUID>? = nil,
        completion: @escaping @MainActor ([ClipboardItem]) -> Void
    ) {
        enqueue({ $0.removeUnpinned(among: confirmedIDs) }, completion: completion)
    }

    public func enqueueRestore(_ removed: [ClipboardItem]) {
        enqueue { $0.restore(removed) }
    }

    public func enqueueDiscardImageFiles(of removed: [ClipboardItem]) {
        enqueue { $0.discardImageFiles(of: removed) }
    }

    public func releaseFullTextCache() {
        enqueue { $0.releaseFullTextCache() }
        Task { [reader] in await reader.releaseMemory() }
    }

    /// Read one page by ID, without blocking writes or retaining the expanded summaries in the store.
    public func loadSummaries(ids: [UUID]) async throws -> [ClipboardItem] {
        guard !ids.isEmpty else { return [] }
        try Task.checkCancellation()
        if revision < 0 { await waitForPendingChanges() }
        return try await reader.fetchSummaries(ids: ids)
    }

    /// Request only for visible rows or the selected detail. App and QR matches
    /// are already available in the summary and are deliberately excluded here.
    public func loadMatchSnippet(
        for item: ClipboardItem, query: String, maxLength: Int = 120,
        leadingContext: Int = 5, preserveFormatting: Bool = false
    ) async -> ClipboardSearchSnippet? {
        guard !Task.isCancelled, let request = ClipboardSearchHighlighter.SnippetRequest(
            query: query, maxLength: min(maxLength, 16_000),
            leadingContext: leadingContext, preserveFormatting: preserveFormatting
        ) else { return nil }
        let ocr = item.kind == .image
        if !(ocr ? item.isOCRTextTruncated : item.isTextContentTruncated) {
            return (ocr ? item.ocrText : item.textContent).flatMap { request.snippet(in: $0) }
        }
        if revision < 0 { await waitForPendingChanges() }
        let result = try? await reader.fetchMatchSnippet(id: item.id, ocr: ocr, request: request)
        return Task.isCancelled ? nil : result
    }

    public func loadText(for item: ClipboardItem) async -> String? {
        guard item.isTextContentTruncated else { return item.textContent }
        guard !Task.isCancelled else { return nil }
        return await perform { $0.fullTextContent(for: item) }
    }

    public func loadOCRText(for item: ClipboardItem) async -> String? {
        guard item.isOCRTextTruncated else { return item.ocrText }
        guard !Task.isCancelled else { return nil }
        return await perform { $0.fullOCRText(for: item) }
    }

    public func loadPreview(for item: ClipboardItem) async -> (text: String, truncated: Bool)? {
        guard !Task.isCancelled else { return nil }
        let ocr = item.kind == .image
        if !(ocr ? item.isOCRTextTruncated : item.isTextContentTruncated) {
            return (ocr ? item.ocrText : item.textContent).map { ($0, false) }
        }
        // A preview can use the committed WAL snapshot while the writer prepares an image.
        if revision < 0 { await waitForPendingChanges() }
        guard !Task.isCancelled else { return nil }
        let key = PreviewKey(id: item.id, ocr: ocr, revision: revision)
        let preview: (text: String, truncated: Bool)?
        do {
            preview = try await readPreview(key)
        } catch {
            guard !Task.isCancelled else { return nil }
            // Only retry a database failure. A missing or pending-deletion row is final.
            preview = await perform { $0.preview(id: item.id, ocr: ocr) }
        }
        guard !Task.isCancelled else { return nil }
        if key.revision != revision {
            // Text is immutable per ID. OCR can change in place, and the detail view
            // requests a fresh preview for each new revision of a truncated OCR result.
            guard !ocr, items.contains(where: { $0.id == item.id }) else { return nil }
        }
        return preview
    }

    private func readPreview(_ key: PreviewKey) async throws -> (text: String, truncated: Bool)? {
        let token = UUID()
        let task: Task<(text: String, truncated: Bool)?, Error>
        if let pending = previewReads[key] {
            task = pending.task
            previewReads[key]?.subscribers.insert(token)
        } else {
            task = Task { [reader] in try await reader.fetchPreview(id: key.id, ocr: key.ocr) }
            previewReads[key] = PreviewRead(task: task, subscribers: [token])
        }
        defer { releasePreview(key, token: token) }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            Task { @MainActor in self.releasePreview(key, token: token) }
        }
    }

    private func releasePreview(_ key: PreviewKey, token: UUID) {
        guard previewReads[key]?.subscribers.remove(token) != nil,
              previewReads[key]?.subscribers.isEmpty == true else { return }
        previewReads.removeValue(forKey: key)?.task.cancel()
    }

    public func imageURL(for item: ClipboardItem) -> URL? {
        guard let name = item.imageFileName else { return nil }
        return storageDirectoryURL.appendingPathComponent("Images", isDirectory: true).appendingPathComponent(name)
    }

    public func loadImageData(for item: ClipboardItem) async -> Data? {
        guard let url = imageURL(for: item) else { return nil }
        return await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
    }

    /// Pins keep the full payload even if the history entry is subsequently removed.
    public func loadPin(for item: ClipboardItem) async -> PinItem? {
        let content: PinContent
        switch item.kind {
        case .image:
            guard let data = await loadImageData(for: item) else { return nil }
            let size = CGSize(width: item.imageWidth ?? 360, height: item.imageHeight ?? 240)
            content = .image(data: data, pixelSize: size)
        case .text, .link:
            guard let text = await loadText(for: item), !text.isEmpty else { return nil }
            content = .text(text)
        }
        return PinItem(content: content, title: item.previewTitle)
    }

    /// Read the last committed WAL snapshot independently of the writer. A new revision
    /// causes the panel to cancel the old query and refresh against the new snapshot.
    public func searchIDs(query: String) async throws -> [UUID] {
        try Task.checkCancellation()
        if revision < 0 { await waitForPendingChanges() }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return items.map(\.id) }
        do {
            return try await reader.searchIDs(query: trimmed)
        } catch {
            try Task.checkCancellation()
            let matches = await perform { storage in
                storage.items.compactMap { $0.matchesSearchQuery(trimmed) ? $0.id : nil }
            }
            try Task.checkCancellation()
            return matches
        }
    }

    public func diskUsageBytesAsync() async -> Int64 {
        let db = databaseFileURL
        let images = storageDirectoryURL.appendingPathComponent("Images", isDirectory: true)
        return await Task.detached(priority: .utility) {
            ClipboardStorage.calculateDiskUsageBytes(databaseFileURL: db, imagesDirectory: images)
        }.value
    }

    // MARK: - Synchronous core API

    public func updateMaxItems(_ limit: Int) { sync { $0.updateMaxItems(limit) } }

    @discardableResult
    public func addText(_ text: String, sourceAppName: String? = nil, sourceAppBundleID: String? = nil) -> ClipboardItem? {
        sync { $0.addText(text, sourceAppName: sourceAppName, sourceAppBundleID: sourceAppBundleID) }
    }

    @discardableResult
    public func addImage(
        pngData: Data, width: Int, height: Int,
        sourceAppName: String? = nil, sourceAppBundleID: String? = nil
    ) -> ClipboardItem? {
        sync { $0.addImage(pngData: pngData, width: width, height: height,
                           sourceAppName: sourceAppName, sourceAppBundleID: sourceAppBundleID) }
    }

    public func updateVisionMetadata(id: UUID, ocrText: String?, qrCodes: [String]) {
        sync { $0.updateVisionMetadata(id: id, ocrText: ocrText, qrCodes: qrCodes) }
    }

    public func togglePin(id: UUID) { sync { $0.togglePin(id: id) } }
    public func delete(id: UUID) { sync { $0.delete(id: id) } }
    public func clearUnpinned() { sync { $0.clearUnpinned() } }
    @discardableResult public func remove(ids: Set<UUID>) -> [ClipboardItem] { sync { $0.remove(ids: ids) } }
    @discardableResult public func removeUnpinned() -> [ClipboardItem] { sync { $0.removeUnpinned() } }
    public func restore(_ items: [ClipboardItem]) { sync { $0.restore(items) } }
    public func discardImageFiles(of items: [ClipboardItem]) { sync { $0.discardImageFiles(of: items) } }
    public func imageData(for item: ClipboardItem) -> Data? { sync { $0.imageData(for: item) } }
    public func fullTextContent(for item: ClipboardItem) -> String? { sync { $0.fullTextContent(for: item) } }
    public func fullOCRText(for item: ClipboardItem) -> String? { sync { $0.fullOCRText(for: item) } }
    public func hydratedItem(_ item: ClipboardItem) -> ClipboardItem { sync { $0.hydratedItem(item) } }
    public func performDatabaseMaintenance(truncateWAL: Bool = false) {
        sync { $0.performDatabaseMaintenance(truncateWAL: truncateWAL) }
    }
    public func diskUsageBytes() -> Int64 { sync { $0.diskUsageBytes() } }
    public func search(query: String, kind: ClipboardContentKind? = nil) -> [ClipboardItem] {
        sync { $0.search(query: query, kind: kind) }
    }
    public nonisolated static func sha256Hex(_ data: Data) -> String { ClipboardStorage.sha256Hex(data) }
}

private final class ClipboardStorage {
    private(set) var items: [ClipboardItem] = []
    private var revision = 0
    private var orderRevision = 0
    var snapshot: ClipboardSnapshot {
        ClipboardSnapshot(items: items, pinnedCount: pinnedCount, revision: revision, orderRevision: orderRevision)
    }

    private func recordOrderChange() {
        revision &+= 1
        orderRevision = revision
    }

    private let databaseFileURL: URL

    private final class TextCacheBox: NSObject {
        let value: String
        init(_ value: String) { self.value = value }
    }

    private static let maxCachedTextBytes = 1024 * 1024 // Do not let a single >1 MB paste evict the whole cache

    private let storageDirectory: URL
    private let imagesDirectory: URL
    private let legacyJSONFileURL: URL
    private var database: ClipboardSQLiteDatabase?
    private var maxItems: Int
    private let summaryLimit: Int
    private var itemIDByHash: [String: UUID] = [:]
    private var pinnedCount: Int = 0
    var unpinnedCount: Int { max(0, items.count - pinnedCount) }
    private let fullTextCache: NSCache<NSString, TextCacheBox> = {
        let cache = NSCache<NSString, TextCacheBox>()
        cache.totalCostLimit = 4 * 1024 * 1024 // 4 MB
        cache.countLimit = 32
        return cache
    }()

    init(directory baseDir: URL, maxItems: Int, summaryLimit: Int) {
        self.storageDirectory = baseDir
        self.imagesDirectory = baseDir.appendingPathComponent("Images", isDirectory: true)
        self.databaseFileURL = baseDir.appendingPathComponent("history.sqlite")
        self.legacyJSONFileURL = baseDir.appendingPathComponent("history.json")
        self.maxItems = max(10, maxItems)
        self.summaryLimit = summaryLimit
    }

    func open() {
        ensureDirectories()
        openDatabaseAndLoad()
    }

    func updateMaxItems(_ limit: Int) {
        maxItems = max(10, limit)
        pruneIfNeeded()
    }

    @discardableResult
    func addText(
        _ text: String,
        sourceAppName: String? = nil,
        sourceAppBundleID: String? = nil
    ) -> ClipboardItem? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let hash = Self.sha256Hex(Data(text.utf8))
        let kind: ClipboardContentKind = isLikelyURL(trimmed) ? .link : .text

        if let index = existingIndex(for: hash) {
            return bumpExisting(at: index, sourceAppName: sourceAppName, sourceAppBundleID: sourceAppBundleID)
        }

        let item = ClipboardItem(
            kind: kind,
            textContent: text,
            sourceAppName: sourceAppName,
            sourceAppBundleID: sourceAppBundleID,
            contentHash: hash
        )
        // Text remains available in memory even if the database is temporarily unavailable.
        let saved = (try? database?.insert(item)) != nil
        let resident = item.compactedForMemory(limit: summaryLimit)
        if !saved, resident.isTextContentTruncated {
            cacheFullString(text, key: Self.textCacheKey(for: item.id))
        }
        publishNewItem(resident)
        return item
    }

    @discardableResult
    func addImage(
        pngData: Data,
        width: Int,
        height: Int,
        precomputedHash: String? = nil,
        sourceAppName: String? = nil,
        sourceAppBundleID: String? = nil
    ) -> ClipboardItem? {
        guard !pngData.isEmpty else { return nil }

        let hash = precomputedHash ?? Self.sha256Hex(pngData)
        if let index = existingIndex(for: hash) {
            // A duplicate can outlive its backing PNG. Repair it in place so the pin,
            // OCR and pasteboard provider still refer to one usable history entry.
            guard let fileName = items[index].imageFileName, fileName.hasSuffix(".png"),
                  fileName == (fileName as NSString).lastPathComponent else { return nil }
            let url = imagesDirectory.appendingPathComponent(fileName)
            let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard info?.isRegularFile != false else { return nil }
            if info?.fileSize != pngData.count {
                guard writeImageFile(pngData, to: url) else { return nil }
            }
            return bumpExisting(at: index, sourceAppName: sourceAppName, sourceAppBundleID: sourceAppBundleID)
        }

        let fileName = "\(UUID().uuidString).png"
        guard writeImageFile(pngData, to: imagesDirectory.appendingPathComponent(fileName)) else { return nil }

        let item = ClipboardItem(
            kind: .image,
            imageFileName: fileName,
            imageWidth: width,
            imageHeight: height,
            sourceAppName: sourceAppName,
            sourceAppBundleID: sourceAppBundleID,
            contentHash: hash
        )
        // A returned image is also a persistence receipt for the pasteboard provider.
        // Keep the provider in memory and discard only our new file on rollback.
        do {
            try openDatabase().insert(item)
        } catch {
            removeImageFile(named: fileName)
            return nil
        }
        publishNewItem(item)
        return item
    }

    func updateVisionMetadata(id: UUID, ocrText: String?, qrCodes: [String]) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let saved = (try? database?.updateVisionMetadata(id: id, ocrText: ocrText, qrCodes: qrCodes)) != nil
        setOCRSummary(at: idx, text: ocrText, saved: saved)
        items[idx].detectedQRCodes = qrCodes
        revision &+= 1
    }

    func updateOCRText(id: UUID, text: String?) -> Bool {
        guard let idx = items.firstIndex(where: { $0.id == id }), let database,
              (try? database.updateOCRText(id: id, text: text)) == true else { return false }
        setOCRSummary(at: idx, text: text, saved: true)
        revision &+= 1
        return true
    }

    func updateQRCodes(id: UUID, codes: [String]) -> Bool {
        guard let idx = items.firstIndex(where: { $0.id == id }), let database,
              (try? database.updateQRCodes(id: id, codes: codes)) == true else { return false }
        items[idx].detectedQRCodes = codes
        revision &+= 1
        return true
    }

    private func setOCRSummary(at idx: Int, text ocrText: String?, saved: Bool) {
        let key = Self.ocrCacheKey(for: items[idx].id)
        fullTextCache.removeObject(forKey: key)
        if let ocrText, ocrText.utf8.count > summaryLimit, ocrText.count > summaryLimit {
            items[idx].ocrText = String(ocrText.prefix(summaryLimit))
            items[idx].isOCRTextTruncated = true
            if !saved { cacheFullString(ocrText, key: key) }
        } else {
            items[idx].ocrText = ocrText
            items[idx].isOCRTextTruncated = false
        }
    }

    func togglePin(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items.remove(at: idx)
        if item.isPinned {
            pinnedCount = max(0, pinnedCount - 1)
            item.isPinned = false
            let insertIndex = insertionIndex(for: item, in: pinnedCount..<items.count)
            items.insert(item, at: insertIndex)
        } else {
            item.isPinned = true
            let insertIndex = insertionIndex(for: item, in: 0..<pinnedCount)
            items.insert(item, at: insertIndex)
            pinnedCount += 1
        }
        let isPinned = item.isPinned
        recordOrderChange()
        try? database?.setPinned(id: id, isPinned: isPinned)
    }

    func delete(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: idx)
        if removed.isPinned {
            pinnedCount = max(0, pinnedCount - 1)
        }
        itemIDByHash.removeValue(forKey: removed.contentHash)
        evictCachedText(for: id)
        recordOrderChange()
        let dbImageFileName = try? database?.delete(id: id)
        if let fileName = dbImageFileName ?? removed.imageFileName {
            removeImageFile(named: fileName)
        }
    }

    func clearUnpinned() {
        let removed = items.filter { !$0.isPinned }
        items.removeAll { !$0.isPinned }
        for item in removed {
            evictCachedText(for: item.id)
        }
        rebuildIndexes()
        recordOrderChange()

        let dbImageFiles = (try? database?.clearUnpinned()) ?? []
        database?.performMaintenance(vacuumPages: 400, truncateWAL: true)
        let allImageFiles = Set(dbImageFiles + removed.compactMap(\.imageFileName))
        for fileName in allImageFiles {
            removeImageFile(named: fileName)
        }
    }

    // MARK: - Undoable Removal

    private func openDatabase() throws -> ClipboardSQLiteDatabase {
        guard let database else { throw ClipboardDatabaseError.executionFailed(message: "History database unavailable") }
        return database
    }

    func stageDeletion(ids: Set<UUID>?, batch: ClipboardDeletionBatch) throws -> ClipboardDeletionBatch? {
        let unpinnedOnly = batch.isClear
        guard unpinnedOnly || ids != nil else { return nil }
        let selected = items.compactMap { item -> UUID? in
            if unpinnedOnly && item.isPinned { return nil }
            if let ids, !ids.contains(item.id) { return nil }
            return item.id
        }
        guard !selected.isEmpty else { return nil }
        var batch = batch
        batch.count = selected.count
        try openDatabase().stageDeletion(ids: selected, batchID: batch.id)
        for id in selected { evictCachedText(for: id) }
        if unpinnedOnly, selected.count == unpinnedCount {
            items = Array(items.prefix(pinnedCount))
        } else if let ids {
            items.removeAll { ids.contains($0.id) && (!unpinnedOnly || !$0.isPinned) }
        }
        rebuildIndexes()
        recordOrderChange()
        return batch
    }

    func undo(_ batch: ClipboardDeletionBatch) throws -> [String] {
        let result = try openDatabase().undoDeletion(batchID: batch.id, inlineTextLimit: summaryLimit)
        if !result.restored.isEmpty {
            items.append(contentsOf: result.restored)
            sortItems()
            rebuildIndexes()
            recordOrderChange()
            pruneIfNeeded()
        }
        return discardUnreferencedImages(result.discardedImages)
    }

    func finalize(_ batch: ClipboardDeletionBatch) throws -> [String] {
        let db = try openDatabase()
        let files = try db.finalizeDeletion(batchID: batch.id)
        if batch.count >= 20 {
            db.performMaintenance(vacuumPages: 400, truncateWAL: true)
        }
        return discardUnreferencedImages(files)
    }

    /// Removes items from memory and the database but keeps their image files on disk,
    /// so the removal can be undone with `restore(_:)`. Call `discardImageFiles(of:)`
    /// once the undo window has elapsed.
    @discardableResult
    func remove(ids: Set<UUID>) -> [ClipboardItem] {
        guard !ids.isEmpty else { return [] }
        let matching = items.filter { ids.contains($0.id) }
        guard !matching.isEmpty else { return [] }
        // Hydrate any truncated payloads before removing their SQLite rows so undo restores full content.
        guard let removed = hydratedForUndo(matching) else { return [] }
        items.removeAll { ids.contains($0.id) }
        for item in removed {
            evictCachedText(for: item.id)
        }
        rebuildIndexes()
        recordOrderChange()
        _ = try? database?.delete(ids: removed.map(\.id))
        return removed
    }

    /// Recheck pins at execution and avoid clearing new records outside the confirmed set.
    @discardableResult
    func removeUnpinned(among confirmedIDs: Set<UUID>? = nil) -> [ClipboardItem] {
        let matching = items.filter { !$0.isPinned }
        guard !matching.isEmpty else { return [] }
        if let confirmedIDs, !matching.allSatisfy({ confirmedIDs.contains($0.id) }) {
            return remove(ids: confirmedIDs.intersection(matching.lazy.map(\.id)))
        }
        guard let removed = hydratedForUndo(matching) else { return [] }
        items.removeAll { !$0.isPinned }
        for item in removed {
            evictCachedText(for: item.id)
        }
        rebuildIndexes()
        recordOrderChange()
        _ = try? database?.clearUnpinned()
        database?.performMaintenance(vacuumPages: 400, truncateWAL: true)
        return removed
    }

    /// Re-inserts previously removed items. Items whose content was copied again in the
    /// meantime (same content hash) are skipped; their image files are discarded.
    func restore(_ restoredItems: [ClipboardItem]) {
        guard !restoredItems.isEmpty else { return }
        let existingIDs = Set(items.map(\.id))
        var accepted: [ClipboardItem] = []
        var rejected: [ClipboardItem] = []
        for item in restoredItems {
            if itemIDByHash[item.contentHash] != nil || existingIDs.contains(item.id) {
                rejected.append(item)
            } else {
                accepted.append(item)
            }
        }
        discardImageFiles(of: rejected)
        guard !accepted.isEmpty else { return }

        try? database?.importItems(accepted)
        items.append(contentsOf: accepted.map { $0.compactedForMemory(limit: summaryLimit) })
        sortItems()
        rebuildIndexes()
        recordOrderChange()
        pruneIfNeeded()
    }

    /// Permanently deletes the image files belonging to removed items.
    func discardImageFiles(of removedItems: [ClipboardItem]) {
        _ = discardUnreferencedImages(removedItems.compactMap(\.imageFileName))
    }

    private func discardUnreferencedImages(_ candidates: [String]) -> [String] {
        guard !candidates.isEmpty else { return [] }
        let liveFiles = Set(items.compactMap(\.imageFileName))
        let files = Set(candidates).subtracting(liveFiles)
        for fileName in files { removeImageFile(named: fileName) }
        return Array(files)
    }

    func imageData(for item: ClipboardItem) -> Data? {
        guard let fileName = item.imageFileName else { return nil }
        let fileURL = imagesDirectory.appendingPathComponent(fileName)
        return try? Data(contentsOf: fileURL)
    }

    func preview(id: UUID, ocr: Bool) -> (text: String, truncated: Bool)? {
        try? database?.fetchPreview(id: id, ocr: ocr)
    }

    /// Returns the complete text payload for `item`, lazily fetching from SQLite when the
    /// in-memory resident summary was compacted.
    func fullTextContent(for item: ClipboardItem) -> String? {
        guard item.isTextContentTruncated else {
            return item.textContent
        }
        let key = Self.textCacheKey(for: item.id)
        if let cached = fullTextCache.object(forKey: key) {
            return cached.value
        }
        if let loaded = try? database?.fetchTextContent(id: item.id) {
            cacheFullString(loaded, key: key)
            return loaded
        }
        return nil
    }

    /// Returns the complete OCR text payload for `item`, lazily fetching from SQLite when needed.
    func fullOCRText(for item: ClipboardItem) -> String? {
        guard item.isOCRTextTruncated else {
            return item.ocrText
        }
        let key = Self.ocrCacheKey(for: item.id)
        if let cached = fullTextCache.object(forKey: key) {
            return cached.value
        }
        if let loaded = try? database?.fetchOCRText(id: item.id) {
            cacheFullString(loaded, key: key)
            return loaded
        }
        return nil
    }

    /// Leave a failed read marked as truncated. A preview must never become an undo payload.
    func hydratedItem(_ item: ClipboardItem) -> ClipboardItem {
        guard item.isTextContentTruncated || item.isOCRTextTruncated else {
            return item
        }
        var copy = item
        if copy.isTextContentTruncated, let text = fullTextContent(for: item) {
            copy.textContent = text
            copy.isTextContentTruncated = false
        }
        if copy.isOCRTextTruncated, let text = fullOCRText(for: item) {
            copy.ocrText = text
            copy.isOCRTextTruncated = false
        }
        return copy
    }

    private func hydratedForUndo(_ items: [ClipboardItem]) -> [ClipboardItem]? {
        var result: [ClipboardItem] = []
        result.reserveCapacity(items.count)
        for item in items {
            let copy = hydratedItem(item)
            guard !copy.isTextContentTruncated, !copy.isOCRTextTruncated else { return nil }
            result.append(copy)
        }
        return result
    }

    /// Drops cached lazily-loaded full texts (e.g., when the clipboard panel goes dormant).
    func releaseFullTextCache() {
        fullTextCache.removeAllObjects()
        database?.releaseMemory()
    }

    /// Reclaims freed SQLite pages incrementally and checkpoints the WAL file.
    func performDatabaseMaintenance(truncateWAL: Bool = false) {
        database?.performMaintenance(vacuumPages: 200, truncateWAL: truncateWAL)
    }

    func diskUsageBytes() -> Int64 {
        Self.calculateDiskUsageBytes(databaseFileURL: databaseFileURL, imagesDirectory: imagesDirectory)
    }

    static func calculateDiskUsageBytes(
        databaseFileURL: URL,
        imagesDirectory: URL
    ) -> Int64 {
        let fm = FileManager.default
        var total: Int64 = 0

        let dbPaths = [
            databaseFileURL.path,
            databaseFileURL.path + "-wal",
            databaseFileURL.path + "-shm"
        ]
        for path in dbPaths {
            if let attrs = try? fm.attributesOfItem(atPath: path),
               let size = attrs[.size] as? NSNumber {
                total += size.int64Value
            }
        }

        if let files = try? fm.contentsOfDirectory(
            at: imagesDirectory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in files {
                if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    total += Int64(size)
                }
            }
        }
        return total
    }

    func search(query: String, kind: ClipboardContentKind? = nil) -> [ClipboardItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty && kind == nil {
            return items
        }
        if trimmed.isEmpty, let kind {
            return items.filter { $0.kind == kind }
        }

        if let database, let results = try? database.search(query: trimmed, kind: kind) {
            return results
        }

        return items.filter { item in
            if let kind, item.kind != kind {
                return false
            }
            return item.matchesSearchQuery(trimmed)
        }
    }

    // MARK: - Private Database Lifecycle & Migration

    private func openDatabaseAndLoad() {
        do {
            let db = try ClipboardSQLiteDatabase(fileURL: databaseFileURL)
            self.database = db
            migrateLegacyJSONIfNeeded(into: db)
            self.items = try db.fetchAllItems(inlineTextLimit: summaryLimit)
            rebuildIndexes()
            removeOrphanedImageFiles()
        } catch {
            self.database = nil
            self.items = []
            rebuildIndexes()
        }
    }

    private func migrateLegacyJSONIfNeeded(into db: ClipboardSQLiteDatabase) {
        guard FileManager.default.fileExists(atPath: legacyJSONFileURL.path) else {
            return
        }
        guard (try? db.itemCount()) == 0 else {
            return
        }

        do {
            let data = try Data(contentsOf: legacyJSONFileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var legacyItems = try decoder.decode([LossyDecodableClipboardItem].self, from: data)
                .compactMap(\.value)
            legacyItems.sort { lhs, rhs in
                if lhs.isPinned != rhs.isPinned {
                    return lhs.isPinned && !rhs.isPinned
                }
                return lhs.updatedAt > rhs.updatedAt
            }

            try db.importItems(legacyItems)
            archiveLegacyJSONFile()
        } catch {
            // Keep legacy JSON untouched so no user data is lost on transient failure.
        }
    }

    private func archiveLegacyJSONFile() {
        let baseBackupURL = storageDirectory.appendingPathComponent("history.json.migrated")
        let destinationURL: URL
        if FileManager.default.fileExists(atPath: baseBackupURL.path) {
            let timestamp = Int(Date().timeIntervalSince1970)
            destinationURL = storageDirectory.appendingPathComponent("history.json.migrated.\(timestamp)")
        } else {
            destinationURL = baseBackupURL
        }
        try? FileManager.default.moveItem(at: legacyJSONFileURL, to: destinationURL)
    }

    // MARK: - Private Mutation Helpers

    private func existingIndex(for contentHash: String) -> Int? {
        guard let id = itemIDByHash[contentHash] else { return nil }
        return items.firstIndex { $0.id == id }
    }

    private func bumpExisting(
        at existingIndex: Int, sourceAppName: String?, sourceAppBundleID: String?
    ) -> ClipboardItem {
        var existing = items.remove(at: existingIndex)
        let now = Date()
        existing.updatedAt = now
        // A rule created from a row must not combine one app's name with a
        // different app's bundle ID when the same content is copied again.
        let sameID = existing.sourceAppBundleID == nil
            || existing.sourceAppBundleID?.lowercased() == sourceAppBundleID?.lowercased()
        let sameName = existing.sourceAppName == nil || existing.sourceAppName == sourceAppName
        let fillAppName = existing.sourceAppName == nil && sameID ? sourceAppName : nil
        let fillBundleID = existing.sourceAppBundleID == nil && sameName ? sourceAppBundleID : nil
        if let fillAppName {
            existing.sourceAppName = fillAppName
        }
        if let fillBundleID {
            existing.sourceAppBundleID = fillBundleID
        }

        let targetIndex = existing.isPinned ? 0 : min(pinnedCount, items.count)
        items.insert(existing, at: targetIndex)
        recordOrderChange()

        try? database?.touchExisting(
            id: existing.id,
            updatedAt: now,
            fillSourceAppName: fillAppName,
            fillSourceAppBundleID: fillBundleID
        )
        return existing
    }

    private func publishNewItem(_ resident: ClipboardItem) {
        let targetIndex = resident.isPinned ? 0 : min(pinnedCount, items.count)
        items.insert(resident, at: targetIndex)
        if resident.isPinned {
            pinnedCount += 1
        }
        itemIDByHash[resident.contentHash] = resident.id
        recordOrderChange()
        pruneIfNeeded()
    }

    private func rebuildIndexes() {
        var map: [String: UUID] = [:]
        map.reserveCapacity(items.count)
        var pinned = 0
        for item in items {
            map[item.contentHash] = item.id
            if item.isPinned {
                pinned += 1
            }
        }
        itemIDByHash = map
        pinnedCount = pinned
    }

    private func insertionIndex(for item: ClipboardItem, in range: Range<Int>) -> Int {
        var low = range.lowerBound
        var high = range.upperBound
        while low < high {
            let mid = (low + high) / 2
            if items[mid].updatedAt > item.updatedAt {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    private static func textCacheKey(for id: UUID) -> NSString {
        "text:\(id.uuidString)" as NSString
    }

    private static func ocrCacheKey(for id: UUID) -> NSString {
        "ocr:\(id.uuidString)" as NSString
    }

    private func cacheFullString(_ value: String, key: NSString) {
        let cost = value.utf8.count
        guard cost <= Self.maxCachedTextBytes else {
            // A re-recognition can replace a cached OCR result with a larger one.
            fullTextCache.removeObject(forKey: key)
            return
        }
        fullTextCache.setObject(TextCacheBox(value), forKey: key, cost: max(1, cost))
    }

    private func evictCachedText(for id: UUID) {
        fullTextCache.removeObject(forKey: Self.textCacheKey(for: id))
        fullTextCache.removeObject(forKey: Self.ocrCacheKey(for: id))
    }

    private func ensureDirectories() {
        try? FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
    }

    private func sortItems() {
        items.sort { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    private func pruneIfNeeded() {
        guard unpinnedCount > maxItems else { return }

        if let database,
           let (removedIDs, removedImages) = try? database.pruneUnpinned(maxUnpinnedCount: maxItems) {
            if !removedIDs.isEmpty {
                // The common at-capacity case removes just the tail. Avoid rescanning
                // and rebuilding the entire hash table on every copy.
                let removedInMemory: [ClipboardItem]
                if removedIDs.count == 1, let tail = items.last, tail.id == removedIDs[0] {
                    removedInMemory = [items.removeLast()]
                    itemIDByHash.removeValue(forKey: tail.contentHash)
                } else {
                    let idSet = Set(removedIDs)
                    removedInMemory = items.filter { idSet.contains($0.id) }
                    items.removeAll { idSet.contains($0.id) }
                    rebuildIndexes()
                }
                for id in removedIDs { evictCachedText(for: id) }
                recordOrderChange()
                let allImages = Set(removedImages + removedInMemory.compactMap(\.imageFileName))
                for fileName in allImages {
                    removeImageFile(named: fileName)
                }
                if removedIDs.count >= 20 {
                    database.performMaintenance(vacuumPages: 200, truncateWAL: false)
                }
            }
            return
        }

        let unpinned = items.filter { !$0.isPinned }
        let overflow = unpinned.count - maxItems
        let toRemoveIDs = Set(unpinned.suffix(overflow).map(\.id))
        let removed = items.filter { toRemoveIDs.contains($0.id) }
        items.removeAll { toRemoveIDs.contains($0.id) }
        for id in toRemoveIDs {
            evictCachedText(for: id)
        }
        rebuildIndexes()
        recordOrderChange()
        for item in removed {
            if let fileName = item.imageFileName {
                removeImageFile(named: fileName)
            }
        }
    }

    private func writeImageFile(_ data: Data, to url: URL) -> Bool {
        ensureDirectories()
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func removeImageFile(named fileName: String) {
        let fileURL = imagesDirectory.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Deletes image files that are no longer referenced (e.g. an undo window that never
    /// completed because the app quit or crashed).
    private func removeOrphanedImageFiles() {
        guard let fileNames = try? FileManager.default.contentsOfDirectory(atPath: imagesDirectory.path) else {
            return
        }
        let referenced = Set(items.compactMap(\.imageFileName))
        for fileName in fileNames where fileName.hasSuffix(".png") && !referenced.contains(fileName) {
            removeImageFile(named: fileName)
        }
    }

    private func isLikelyURL(_ string: String) -> Bool {
        guard !string.contains(where: { $0.isWhitespace || $0.isNewline }),
              let url = URL(string: string),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host != nil else {
            return false
        }
        return true
    }

    static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)
        var output = [UInt8]()
        output.reserveCapacity(64)
        for byte in digest {
            output.append(hexDigits[Int(byte >> 4)])
            output.append(hexDigits[Int(byte & 0x0F)])
        }
        return String(decoding: output, as: UTF8.self)
    }
}

private struct LossyDecodableClipboardItem: Decodable {
    let value: ClipboardItem?

    init(from decoder: Decoder) {
        self.value = try? ClipboardItem(from: decoder)
    }
}
