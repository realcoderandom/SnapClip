import CryptoKit
import Foundation
import Observation

@MainActor
@Observable
public final class ClipboardStore {
    public private(set) var items: [ClipboardItem] = []
    public private(set) var revision: Int = 0
    public let databaseFileURL: URL

    private let storageDirectory: URL
    private let imagesDirectory: URL
    private let legacyJSONFileURL: URL
    private var database: ClipboardSQLiteDatabase?
    private var maxItems: Int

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

        let hash = sha256Hex(Data(text.utf8))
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

        let hash = sha256Hex(pngData)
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

    public func updateVisionMetadata(id: UUID, ocrText: String?, qrCodes: [String]) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].ocrText = ocrText
        items[idx].detectedQRCodes = qrCodes
        revision &+= 1
        try? database?.updateVisionMetadata(id: id, ocrText: ocrText, qrCodes: qrCodes)
    }

    public func togglePin(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isPinned.toggle()
        let isPinned = items[idx].isPinned
        sortItems()
        revision &+= 1
        try? database?.setPinned(id: id, isPinned: isPinned)
    }

    public func delete(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: idx)
        revision &+= 1
        let dbImageFileName = try? database?.delete(id: id)
        if let fileName = dbImageFileName ?? removed.imageFileName {
            removeImageFile(named: fileName)
        }
    }

    public func clearUnpinned() {
        let removed = items.filter { !$0.isPinned }
        items.removeAll { !$0.isPinned }
        revision &+= 1

        let dbImageFiles = (try? database?.clearUnpinned()) ?? []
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
        let removed = items.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return [] }
        items.removeAll { ids.contains($0.id) }
        revision &+= 1
        for item in removed {
            _ = try? database?.delete(id: item.id)
        }
        return removed
    }

    /// Removes every unpinned item while keeping image files for a possible undo.
    @discardableResult
    public func removeUnpinned() -> [ClipboardItem] {
        let removed = items.filter { !$0.isPinned }
        guard !removed.isEmpty else { return [] }
        items.removeAll { !$0.isPinned }
        revision &+= 1
        _ = try? database?.clearUnpinned()
        return removed
    }

    /// Re-inserts previously removed items. Items whose content was copied again in the
    /// meantime (same content hash) are skipped; their image files are discarded.
    public func restore(_ restoredItems: [ClipboardItem]) {
        guard !restoredItems.isEmpty else { return }
        let existingHashes = Set(items.map(\.contentHash))
        let existingIDs = Set(items.map(\.id))
        var accepted: [ClipboardItem] = []
        var rejected: [ClipboardItem] = []
        for item in restoredItems {
            if existingHashes.contains(item.contentHash) || existingIDs.contains(item.id) {
                rejected.append(item)
            } else {
                accepted.append(item)
            }
        }
        discardImageFiles(of: rejected)
        guard !accepted.isEmpty else { return }

        items.append(contentsOf: accepted)
        sortItems()
        revision &+= 1
        try? database?.importItems(accepted)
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
            removeOrphanedImageFiles()
        } catch {
            self.database = nil
            self.items = []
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
        guard let existingIndex = items.firstIndex(where: { $0.contentHash == contentHash }) else {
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

        items.insert(existing, at: 0)
        sortItems()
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
        items.insert(item, at: 0)
        sortItems()
        revision &+= 1
        try? database?.insert(item)
        pruneIfNeeded()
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
        let unpinnedCount = items.reduce(into: 0) { count, item in
            if !item.isPinned { count += 1 }
        }
        guard unpinnedCount > maxItems else { return }

        if let database,
           let (removedIDs, removedImages) = try? database.pruneUnpinned(maxUnpinnedCount: maxItems) {
            if !removedIDs.isEmpty {
                let idSet = Set(removedIDs)
                let removedInMemory = items.filter { idSet.contains($0.id) }
                items.removeAll { idSet.contains($0.id) }
                revision &+= 1
                let allImages = Set(removedImages + removedInMemory.compactMap(\.imageFileName))
                for fileName in allImages {
                    removeImageFile(named: fileName)
                }
            }
            return
        }

        let unpinned = items.filter { !$0.isPinned }
        let overflow = unpinned.count - maxItems
        let toRemoveIDs = Set(unpinned.suffix(overflow).map(\.id))
        let removed = items.filter { toRemoveIDs.contains($0.id) }
        items.removeAll { toRemoveIDs.contains($0.id) }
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

    private func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

private struct LossyDecodableClipboardItem: Decodable {
    let value: ClipboardItem?

    init(from decoder: Decoder) {
        self.value = try? ClipboardItem(from: decoder)
    }
}
