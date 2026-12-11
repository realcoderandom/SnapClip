import CryptoKit
import Foundation
import Observation

@MainActor
@Observable
public final class ClipboardStore {
    public private(set) var items: [ClipboardItem] = []
    public private(set) var revision: Int = 0
    public let databaseFileURL: URL
    public var storageDirectoryURL: URL { storageDirectory }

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
    private var itemIDByHash: [String: UUID] = [:]
    private var pinnedCount: Int = 0
    private let fullTextCache: NSCache<NSString, TextCacheBox> = {
        let cache = NSCache<NSString, TextCacheBox>()
        cache.totalCostLimit = 4 * 1024 * 1024 // 4 MB
        cache.countLimit = 32
        return cache
    }()

    public init(storageDirectory: URL? = nil, maxItems: Int = 300) {
        let baseDir: URL
        if let storageDirectory {
            baseDir = storageDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            baseDir = appSupport.appendingPathComponent("SnapClip", isDirectory: true)
        }

        self.storageDirectory = baseDir
        self.imagesDirectory = baseDir.appendingPathComponent("Images", isDirectory: true)
        self.databaseFileURL = baseDir.appendingPathComponent("history.sqlite")
        self.legacyJSONFileURL = baseDir.appendingPathComponent("history.json")
        self.maxItems = max(10, maxItems)

        ensureDirectories()
        openDatabaseAndLoad()
    }

    public func updateMaxItems(_ limit: Int) {
        maxItems = max(10, limit)
        pruneIfNeeded()
    }

    @discardableResult
    public func addText(
        _ text: String,
        sourceAppName: String? = nil,
        sourceAppBundleID: String? = nil
    ) -> ClipboardItem? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let hash = Self.sha256Hex(Data(text.utf8))
        let kind: ClipboardContentKind = isLikelyURL(trimmed) ? .link : .text

        if let existing = bumpExistingIfFound(
            contentHash: hash,
            sourceAppName: sourceAppName,
            sourceAppBundleID: sourceAppBundleID
        ) {
            return existing
        }

        let item = ClipboardItem(
            kind: kind,
            textContent: text,
            sourceAppName: sourceAppName,
            sourceAppBundleID: sourceAppBundleID,
            contentHash: hash
        )
        insertNewItem(item)
        return item
    }

    @discardableResult
    public func addImage(
        pngData: Data,
        width: Int,
        height: Int,
        sourceAppName: String? = nil,
        sourceAppBundleID: String? = nil
    ) -> ClipboardItem? {
        guard !pngData.isEmpty else { return nil }

        let hash = Self.sha256Hex(pngData)
        if let existing = bumpExistingIfFound(
            contentHash: hash,
            sourceAppName: sourceAppName,
            sourceAppBundleID: sourceAppBundleID
        ) {
            return existing
        }

        ensureDirectories()
        let fileName = "\(UUID().uuidString).png"
        let fileURL = imagesDirectory.appendingPathComponent(fileName)
        do {
            try pngData.write(to: fileURL, options: .atomic)
        } catch {
            return nil
        }

        let item = ClipboardItem(
            kind: .image,
            imageFileName: fileName,
            imageWidth: width,
            imageHeight: height,
            sourceAppName: sourceAppName,
            sourceAppBundleID: sourceAppBundleID,
            contentHash: hash
        )
        insertNewItem(item)
        return item
    }

    /// Offloads SHA-256 hashing and atomic PNG disk write off the main actor, then commits
    /// metadata on `@MainActor`. Deduplicates before writing to disk.
    @discardableResult
    public func addImageAsync(
        pngData: Data,
        width: Int,
        height: Int,
        precomputedHash: String? = nil,
        sourceAppName: String? = nil,
        sourceAppBundleID: String? = nil
    ) async -> ClipboardItem? {
        guard !pngData.isEmpty else { return nil }

        let hash: String
        if let precomputedHash {
            hash = precomputedHash
        } else {
            hash = await Task.detached(priority: .userInitiated) {
                Self.sha256Hex(pngData)
            }.value
        }

        if let existing = bumpExistingIfFound(
            contentHash: hash,
            sourceAppName: sourceAppName,
            sourceAppBundleID: sourceAppBundleID
        ) {
            return existing
        }

        ensureDirectories()
        let fileName = "\(UUID().uuidString).png"
        let fileURL = imagesDirectory.appendingPathComponent(fileName)

        let writeSucceeded = await Task.detached(priority: .userInitiated) {
            do {
                try pngData.write(to: fileURL, options: .atomic)
                return true
            } catch {
                return false
            }
        }.value
        guard writeSucceeded else { return nil }

        if let existing = bumpExistingIfFound(
            contentHash: hash,
            sourceAppName: sourceAppName,
            sourceAppBundleID: sourceAppBundleID
        ) {
            removeImageFile(named: fileName)
            return existing
        }

        let item = ClipboardItem(
            kind: .image,
            imageFileName: fileName,
            imageWidth: width,
            imageHeight: height,
            sourceAppName: sourceAppName,
            sourceAppBundleID: sourceAppBundleID,
            contentHash: hash
        )
        insertNewItem(item)
        return item
    }

    public func updateVisionMetadata(id: UUID, ocrText: String?, qrCodes: [String]) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        if let ocrText, ocrText.utf8.count > ClipboardItem.inlineTextPreviewLimit,
           ocrText.count > ClipboardItem.inlineTextPreviewLimit {
            items[idx].ocrText = String(ocrText.prefix(ClipboardItem.inlineTextPreviewLimit))
            items[idx].isOCRTextTruncated = true
            cacheFullString(ocrText, key: Self.ocrCacheKey(for: id))
        } else {
            items[idx].ocrText = ocrText
            items[idx].isOCRTextTruncated = false
            fullTextCache.removeObject(forKey: Self.ocrCacheKey(for: id))
        }
        items[idx].detectedQRCodes = qrCodes
        revision &+= 1
        try? database?.updateVisionMetadata(id: id, ocrText: ocrText, qrCodes: qrCodes)
    }

    public func togglePin(id: UUID) {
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
        revision &+= 1
        try? database?.setPinned(id: id, isPinned: isPinned)
    }

    public func delete(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: idx)
        if removed.isPinned {
            pinnedCount = max(0, pinnedCount - 1)
        }
        itemIDByHash.removeValue(forKey: removed.contentHash)
        evictCachedText(for: id)
        revision &+= 1
        let dbImageFileName = try? database?.delete(id: id)
        if let fileName = dbImageFileName ?? removed.imageFileName {
            removeImageFile(named: fileName)
        }
    }

    public func clearUnpinned() {
        let removed = items.filter { !$0.isPinned }
        items.removeAll { !$0.isPinned }
        for item in removed {
            evictCachedText(for: item.id)
        }
        rebuildIndexes()
        revision &+= 1

        let dbImageFiles = (try? database?.clearUnpinned()) ?? []
        database?.performMaintenance(vacuumPages: 400, truncateWAL: true)
        let allImageFiles = Set(dbImageFiles + removed.compactMap(\.imageFileName))
        for fileName in allImageFiles {
            removeImageFile(named: fileName)
        }
    }

    // MARK: - Undoable Removal

    /// Removes items from memory and the database but keeps their image files on disk,
    /// so the removal can be undone with `restore(_:)`. Call `discardImageFiles(of:)`
    /// once the undo window has elapsed.
    @discardableResult
    public func remove(ids: Set<UUID>) -> [ClipboardItem] {
        guard !ids.isEmpty else { return [] }
        let matching = items.filter { ids.contains($0.id) }
        guard !matching.isEmpty else { return [] }
        // Hydrate any truncated payloads before removing their SQLite rows so undo restores full content.
        let removed = matching.map { hydratedItem($0) }
        items.removeAll { ids.contains($0.id) }
        for item in removed {
            evictCachedText(for: item.id)
        }
        rebuildIndexes()
        revision &+= 1
        _ = try? database?.delete(ids: removed.map(\.id))
        return removed
    }

    /// Removes every unpinned item while keeping image files for a possible undo.
    @discardableResult
    public func removeUnpinned() -> [ClipboardItem] {
        let matching = items.filter { !$0.isPinned }
        guard !matching.isEmpty else { return [] }
        let removed = matching.map { hydratedItem($0) }
        items.removeAll { !$0.isPinned }
        for item in removed {
            evictCachedText(for: item.id)
        }
        rebuildIndexes()
        revision &+= 1
        _ = try? database?.clearUnpinned()
        database?.performMaintenance(vacuumPages: 400, truncateWAL: true)
        return removed
    }

    /// Re-inserts previously removed items. Items whose content was copied again in the
    /// meantime (same content hash) are skipped; their image files are discarded.
    public func restore(_ restoredItems: [ClipboardItem]) {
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
        items.append(contentsOf: accepted.map { $0.compactedForMemory() })
        sortItems()
        rebuildIndexes()
        revision &+= 1
        pruneIfNeeded()
    }

    /// Permanently deletes the image files belonging to removed items.
    public func discardImageFiles(of removedItems: [ClipboardItem]) {
        let liveFiles = Set(items.compactMap(\.imageFileName))
        for fileName in Set(removedItems.compactMap(\.imageFileName)) where !liveFiles.contains(fileName) {
            removeImageFile(named: fileName)
        }
    }

    public func imageData(for item: ClipboardItem) -> Data? {
        guard let fileName = item.imageFileName else { return nil }
        let fileURL = imagesDirectory.appendingPathComponent(fileName)
        return try? Data(contentsOf: fileURL)
    }

    public func imageURL(for item: ClipboardItem) -> URL? {
        guard let fileName = item.imageFileName else { return nil }
        return imagesDirectory.appendingPathComponent(fileName)
    }

    /// Returns the complete text payload for `item`, lazily fetching from SQLite when the
    /// in-memory resident summary was compacted.
    public func fullTextContent(for item: ClipboardItem) -> String? {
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
        return item.textContent
    }

    /// Returns the complete OCR text payload for `item`, lazily fetching from SQLite when needed.
    public func fullOCRText(for item: ClipboardItem) -> String? {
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
        return item.ocrText
    }

    /// Returns a copy of `item` with full `textContent` and `ocrText` loaded.
    public func hydratedItem(_ item: ClipboardItem) -> ClipboardItem {
        guard item.isTextContentTruncated || item.isOCRTextTruncated else {
            return item
        }
        var copy = item
        if copy.isTextContentTruncated {
            copy.textContent = fullTextContent(for: item)
            copy.isTextContentTruncated = false
        }
        if copy.isOCRTextTruncated {
            copy.ocrText = fullOCRText(for: item)
            copy.isOCRTextTruncated = false
        }
        return copy
    }

    /// Drops cached lazily-loaded full texts (e.g., when the clipboard panel goes dormant).
    public func releaseFullTextCache() {
        fullTextCache.removeAllObjects()
    }

    /// Reclaims freed SQLite pages incrementally and checkpoints the WAL file.
    public func performDatabaseMaintenance(truncateWAL: Bool = false) {
        database?.performMaintenance(vacuumPages: 200, truncateWAL: truncateWAL)
    }

    public func diskUsageBytes() -> Int64 {
        Self.calculateDiskUsageBytes(databaseFileURL: databaseFileURL, imagesDirectory: imagesDirectory)
    }

    /// Computes total SQLite + Images directory disk usage off the main actor.
    public func diskUsageBytesAsync() async -> Int64 {
        let dbURL = databaseFileURL
        let imagesDir = imagesDirectory
        return await Task.detached(priority: .utility) {
            Self.calculateDiskUsageBytes(databaseFileURL: dbURL, imagesDirectory: imagesDir)
        }.value
    }

    private nonisolated static func calculateDiskUsageBytes(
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

    public func search(query: String, kind: ClipboardContentKind? = nil) -> [ClipboardItem] {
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
            self.items = try db.fetchAllItems()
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

    private func bumpExistingIfFound(
        contentHash: String,
        sourceAppName: String?,
        sourceAppBundleID: String?
    ) -> ClipboardItem? {
        guard let existingID = itemIDByHash[contentHash],
              let existingIndex = items.firstIndex(where: { $0.id == existingID }) else {
            return nil
        }

        var existing = items.remove(at: existingIndex)
        let now = Date()
        existing.updatedAt = now
        let fillAppName = existing.sourceAppName == nil ? sourceAppName : nil
        let fillBundleID = existing.sourceAppBundleID == nil ? sourceAppBundleID : nil
        if let fillAppName {
            existing.sourceAppName = fillAppName
        }
        if let fillBundleID {
            existing.sourceAppBundleID = fillBundleID
        }

        let targetIndex = existing.isPinned ? 0 : min(pinnedCount, items.count)
        items.insert(existing, at: targetIndex)
        revision &+= 1

        try? database?.touchExisting(
            id: existing.id,
            updatedAt: now,
            fillSourceAppName: fillAppName,
            fillSourceAppBundleID: fillBundleID
        )
        return existing
    }

    private func insertNewItem(_ item: ClipboardItem) {
        try? database?.insert(item)

        let resident = item.compactedForMemory()
        if resident.isTextContentTruncated, let fullText = item.textContent {
            cacheFullString(fullText, key: Self.textCacheKey(for: item.id))
        }
        if resident.isOCRTextTruncated, let fullOCR = item.ocrText {
            cacheFullString(fullOCR, key: Self.ocrCacheKey(for: item.id))
        }

        let targetIndex = resident.isPinned ? 0 : min(pinnedCount, items.count)
        items.insert(resident, at: targetIndex)
        if resident.isPinned {
            pinnedCount += 1
        }
        itemIDByHash[resident.contentHash] = resident.id
        revision &+= 1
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
        guard cost <= Self.maxCachedTextBytes else { return }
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
        let unpinnedCount = max(0, items.count - pinnedCount)
        guard unpinnedCount > maxItems else { return }

        if let database,
           let (removedIDs, removedImages) = try? database.pruneUnpinned(maxUnpinnedCount: maxItems) {
            if !removedIDs.isEmpty {
                let idSet = Set(removedIDs)
                let removedInMemory = items.filter { idSet.contains($0.id) }
                items.removeAll { idSet.contains($0.id) }
                for id in idSet {
                    evictCachedText(for: id)
                }
                rebuildIndexes()
                revision &+= 1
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
        revision &+= 1
        for item in removed {
            if let fileName = item.imageFileName {
                removeImageFile(named: fileName)
            }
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

    public nonisolated static func sha256Hex(_ data: Data) -> String {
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
