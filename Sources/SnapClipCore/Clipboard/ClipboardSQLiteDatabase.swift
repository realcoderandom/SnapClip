import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum ClipboardDatabaseError: Error, LocalizedError, Sendable {
    case openFailed(message: String)
    case prepareFailed(message: String)
    case executionFailed(message: String)

    // Keep the original SQLite diagnostic in the associated value, out of the UI.
    public var errorDescription: String? {
        switch self {
        case .openFailed:
            return L10n.text("error.databaseOpen", "无法打开历史数据库。")
        case .prepareFailed:
            return L10n.text("error.databasePrepare", "无法准备历史数据查询。")
        case .executionFailed:
            return L10n.text("error.databaseExecute", "无法执行历史数据库操作。")
        }
    }
}

/// Owns a separate read-only connection. SQLite runs synchronously on this actor
/// so the caller's cancellation state is available to its progress handler.
actor ClipboardSearchReader {
    private let fileURL: URL
    private var database: ClipboardSQLiteDatabase?

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    typealias ProgressHandler = @Sendable @convention(c) (UnsafeMutableRawPointer?) -> Int32

    func searchIDs(
        query: String, progress: @escaping ProgressHandler = { _ in Task.isCancelled ? 1 : 0 }
    ) throws -> [UUID] {
        try read { try $0.searchIDs(query: query, progress: progress) }
    }

    func fetchSummaries(ids: [UUID]) throws -> [ClipboardItem] {
        guard !ids.isEmpty else { return [] }
        return try read { try $0.fetchSummaries(ids: ids) }
    }

    func fetchPreview(id: UUID, ocr: Bool) throws -> (text: String, truncated: Bool)? {
        try read { try $0.fetchPreview(id: id, ocr: ocr) }
    }

    func fetchMatchSnippet(
        id: UUID, ocr: Bool, request: ClipboardSearchHighlighter.SnippetRequest
    ) throws -> ClipboardSearchSnippet? {
        try read { try $0.fetchMatchSnippet(id: id, ocr: ocr, request: request) }
    }

    func releaseMemory() {
        database?.releaseMemory()
    }

    private func read<T>(_ operation: (ClipboardSQLiteDatabase) throws -> T) throws -> T {
        try Task.checkCancellation()
        let reader = try database ?? ClipboardSQLiteDatabase(fileURL: fileURL, readOnly: true)
        database = reader
        do {
            return try operation(reader)
        } catch {
            // SQLite can report an interrupt during prepare as well as step.
            try Task.checkCancellation()
            throw error
        }
    }
}

final class ClipboardSQLiteDatabase {
    private static let currentSchemaVersion: Int32 = 4
    private static let visibleRow = "rowid NOT IN (SELECT item_rowid FROM clipboard_pending_deletions)"

    private var db: OpaquePointer?
    private let fileURL: URL

    // Cached prepared statements for hot-path operations.
    private var fetchTextContentStmt: OpaquePointer?
    private var fetchOCRTextStmt: OpaquePointer?
    private var touchTimestampStmt: OpaquePointer?
    private var touchWithAppStmt: OpaquePointer?
    private var setPinnedStmt: OpaquePointer?
    private var selectImageByIDStmt: OpaquePointer?
    private var deleteByIDStmt: OpaquePointer?

    convenience init(fileURL: URL) throws {
        try self.init(fileURL: fileURL, readOnly: false)
    }

    fileprivate init(fileURL: URL, readOnly: Bool) throws {
        self.fileURL = fileURL

        var handle: OpaquePointer?
        let access = readOnly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        let flags = access | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(fileURL.path, &handle, flags, nil)
        guard result == SQLITE_OK, let handle else {
            let message = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            if let handle {
                sqlite3_close_v2(handle)
            }
            throw ClipboardDatabaseError.openFailed(message: message)
        }

        self.db = handle

        if readOnly {
            // Leave WAL setup and migrations to the writer.
            sqlite3_busy_timeout(handle, 200)
            return
        }

        do {
            try configurePragmas()
            try migrateIfNeeded()
            try discardInterruptedDeletions()
        } catch {
            finalizeCachedStatements()
            sqlite3_close_v2(handle)
            self.db = nil
            throw error
        }
    }

    deinit {
        finalizeCachedStatements()
        if let db {
            sqlite3_close_v2(db)
        }
    }

    // MARK: - Reads

    func releaseMemory() {
        if let db { sqlite3_db_release_memory(db) }
    }

    func itemCount() throws -> Int {
        let sql = "SELECT COUNT(*) FROM clipboard_items WHERE \(Self.visibleRow);"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw lastExecutionError()
        }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    func fetchAllItems(inlineTextLimit: Int = ClipboardItem.inlineTextPreviewLimit) throws -> [ClipboardItem] {
        try search(query: "", kind: nil, inlineTextLimit: inlineTextLimit)
    }

    func fetchTextContent(id: UUID) throws -> String? {
        let stmt = try cachedStatement(
            &fetchTextContentStmt,
            sql: "SELECT text_content FROM clipboard_items WHERE id = ? AND \(Self.visibleRow) LIMIT 1;"
        )
        defer { resetStatement(stmt) }
        bindText(stmt, index: 1, value: id.uuidString)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return columnOptionalText(stmt, index: 0)
    }

    func fetchOCRText(id: UUID) throws -> String? {
        let stmt = try cachedStatement(
            &fetchOCRTextStmt,
            sql: "SELECT ocr_text FROM clipboard_items WHERE id = ? AND \(Self.visibleRow) LIMIT 1;"
        )
        defer { resetStatement(stmt) }
        bindText(stmt, index: 1, value: id.uuidString)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return columnOptionalText(stmt, index: 0)
    }

    /// Bound the result before bridging it to Swift. One extra scalar distinguishes
    /// an exact-length text from an excerpt without scanning the entire value for length.
    func fetchPreview(id: UUID, ocr: Bool, limit: Int = 16_000) throws -> (text: String, truncated: Bool)? {
        let column = ocr ? "ocr_text" : "text_content"
        let stmt = try prepare("SELECT substr(\(column), 1, ?) FROM clipboard_items WHERE id = ? AND \(Self.visibleRow);")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, Int64(limit + 1))
        bindText(stmt, index: 2, value: id.uuidString)
        let result = sqlite3_step(stmt)
        if result == SQLITE_DONE { return nil }
        guard result == SQLITE_ROW else { throw lastExecutionError() }
        guard let text = columnOptionalText(stmt, index: 0) else { return nil }
        guard text.unicodeScalars.count > limit else { return (text, false) }
        // The final grapheme may be incomplete when SQLite cuts a sequence of scalars.
        return (String(text.dropLast()), true)
    }

    func fetchItem(contentHash: String) throws -> ClipboardItem? {
        let sql = """
        SELECT
            id,
            kind,
            created_at,
            updated_at,
            text_content,
            image_file_name,
            image_width,
            image_height,
            file_paths_json,
            source_app_name,
            source_app_bundle_id,
            content_hash,
            is_pinned,
            ocr_text,
            detected_qr_codes_json
        FROM clipboard_items
        WHERE content_hash = ? AND \(Self.visibleRow)
        LIMIT 1;
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: contentHash)
        return try readItems(from: stmt).first
    }

    func search(
        query: String,
        kind: ClipboardContentKind?,
        inlineTextLimit: Int = ClipboardItem.inlineTextPreviewLimit
    ) throws -> [ClipboardItem] {
        let stmt = try prepareSearch(query: query, kind: kind, columns: .summary(limit: inlineTextLimit))
        defer { sqlite3_finalize(stmt) }
        return try readItems(from: stmt, includesTruncationColumns: true)
    }

    fileprivate func fetchSummaries(ids: [UUID]) throws -> [ClipboardItem] {
        guard !ids.isEmpty else { return [] }
        let stmt = try prepareSearch(
            query: "", kind: nil, columns: .summary(limit: ClipboardItem.inlineTextPreviewLimit), scope: .page(ids)
        )
        defer { sqlite3_finalize(stmt) }
        let summaries = try readItems(from: stmt, includesTruncationColumns: true, cancellable: true)
        try Task.checkCancellation()
        return summaries
    }

    /// A visible search result can match well beyond its preview. Incremental reads
    /// avoid materializing the entire TEXT value or putting it into the full-text cache.
    fileprivate func fetchMatchSnippet(
        id: UUID, ocr: Bool, request: ClipboardSearchHighlighter.SnippetRequest
    ) throws -> ClipboardSearchSnippet? {
        let stmt = try prepare("SELECT rowid FROM clipboard_items WHERE id = ? AND \(Self.visibleRow);")
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: id.uuidString)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        let row = sqlite3_column_int64(stmt, 0)
        let column = ocr ? "ocr_text" : "text_content"
        var handle: OpaquePointer?
        guard sqlite3_blob_open(db, "main", "clipboard_items", column, row, 0, &handle) == SQLITE_OK,
              let handle else { throw lastExecutionError() }
        defer { sqlite3_blob_close(handle) }

        let total = Int(sqlite3_blob_bytes(handle))
        // Overlap both sides so a match and its surrounding text can cross a
        // boundary. The clipboard database is UTF-8, with up to four bytes per scalar.
        let margin = 4 * (request.maxLength + request.needle.utf8.count) + 4
        let step = max(64 * 1024, margin)
        var buffer = [UInt8](repeating: 0, count: min(total, step + 2 * margin + 1))
        for offset in stride(from: 0, to: total, by: step) {
            try Task.checkCancellation()
            let start = max(0, offset - margin)
            let count = min(total, offset + step + margin + 1) - start
            guard sqlite3_blob_read(handle, &buffer, Int32(count), Int32(start)) == SQLITE_OK else {
                throw lastExecutionError()
            }
            var lower = 0
            var upper = count
            while lower < upper, buffer[lower] & 0xc0 == 0x80 { lower += 1 }
            if start + count < total {
                upper -= 1
                while upper > lower, buffer[upper] & 0xc0 == 0x80 { upper -= 1 }
            }
            let window = String(decoding: buffer[lower..<upper], as: UTF8.self)
            if let snippet = request.snippet(in: window, beforeByte: offset + step - start - lower) {
                return snippet
            }
        }
        return nil
    }

    fileprivate func searchIDs(
        query: String, progress: @escaping ClipboardSearchReader.ProgressHandler
    ) throws -> [UUID] {
        guard let db else {
            throw ClipboardDatabaseError.executionFailed(message: "Database connection is closed")
        }

        // A LIKE scan can run for a long time without producing even one row.
        sqlite3_progress_handler(db, 1_000, progress, nil)
        defer { sqlite3_progress_handler(db, 0, nil, nil) }

        let stmt = try prepareSearch(query: query, kind: nil, columns: .ids)
        defer { sqlite3_finalize(stmt) }
        var ids: [UUID] = []
        while true {
            try Task.checkCancellation()
            switch sqlite3_step(stmt) {
            case SQLITE_ROW:
                guard let value = columnOptionalText(stmt, index: 0), let id = UUID(uuidString: value) else {
                    throw ClipboardDatabaseError.executionFailed(message: "Invalid clipboard item ID")
                }
                ids.append(id)
            case SQLITE_DONE:
                try Task.checkCancellation()
                return ids
            default:
                throw lastExecutionError()
            }
        }
    }

    // MARK: - Writes

    func insert(_ item: ClipboardItem) throws {
        try inTransaction {
            try insertUnlocked(item)
        }
    }

    func importItems(_ items: [ClipboardItem]) throws {
        guard !items.isEmpty else { return }
        try inTransaction {
            var seenHashes = Set<String>()
            for item in items {
                guard seenHashes.insert(item.contentHash).inserted else { continue }
                try insertUnlocked(item, ignoreConflicts: true)
            }
        }
    }

    func touchExisting(
        id: UUID,
        updatedAt: Date,
        fillSourceAppName: String? = nil,
        fillSourceAppBundleID: String? = nil
    ) throws {
        try inTransaction {
            if fillSourceAppName == nil && fillSourceAppBundleID == nil {
                let stmt = try cachedStatement(
                    &touchTimestampStmt,
                    sql: "UPDATE clipboard_items SET updated_at = ? WHERE id = ? AND \(Self.visibleRow);"
                )
                defer { resetStatement(stmt) }
                sqlite3_bind_double(stmt, 1, updatedAt.timeIntervalSince1970)
                bindText(stmt, index: 2, value: id.uuidString)
                try stepDone(stmt)
            } else {
                let stmt = try cachedStatement(
                    &touchWithAppStmt,
                    sql: """
                    UPDATE clipboard_items
                    SET
                        updated_at = ?,
                        source_app_name = COALESCE(source_app_name, ?),
                        source_app_bundle_id = COALESCE(source_app_bundle_id, ?)
                    WHERE id = ? AND \(Self.visibleRow);
                    """
                )
                defer { resetStatement(stmt) }
                sqlite3_bind_double(stmt, 1, updatedAt.timeIntervalSince1970)
                bindOptionalText(stmt, index: 2, value: fillSourceAppName)
                bindOptionalText(stmt, index: 3, value: fillSourceAppBundleID)
                bindText(stmt, index: 4, value: id.uuidString)
                try stepDone(stmt)
            }
        }
    }

    func updateVisionMetadata(id: UUID, ocrText: String?, qrCodes: [String]) throws {
        try inTransaction {
            let sql = """
            UPDATE clipboard_items
            SET ocr_text = ?, detected_qr_codes_json = ?, qr_codes_text = ?
            WHERE id = ? AND \(Self.visibleRow);
            """
            let stmt = try prepare(sql)
            defer { sqlite3_finalize(stmt) }

            bindOptionalText(stmt, index: 1, value: ocrText)
            bindText(stmt, index: 2, value: encodeStringArray(qrCodes))
            bindText(stmt, index: 3, value: qrCodes.joined(separator: " "))
            bindText(stmt, index: 4, value: id.uuidString)
            try stepDone(stmt)
        }
    }

    func updateOCRText(id: UUID, text: String?) throws -> Bool {
        let stmt = try prepare("UPDATE clipboard_items SET ocr_text = ? WHERE id = ? AND \(Self.visibleRow);")
        defer { sqlite3_finalize(stmt) }
        bindOptionalText(stmt, index: 1, value: text)
        bindText(stmt, index: 2, value: id.uuidString)
        try stepDone(stmt)
        return sqlite3_changes(db) == 1
    }

    func updateQRCodes(id: UUID, codes: [String]) throws -> Bool {
        let stmt = try prepare("""
        UPDATE clipboard_items SET detected_qr_codes_json = ?, qr_codes_text = ?
        WHERE id = ? AND \(Self.visibleRow);
        """)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: encodeStringArray(codes))
        bindText(stmt, index: 2, value: codes.joined(separator: " "))
        bindText(stmt, index: 3, value: id.uuidString)
        try stepDone(stmt)
        return sqlite3_changes(db) == 1
    }

    func setPinned(id: UUID, isPinned: Bool) throws {
        try inTransaction {
            let stmt = try cachedStatement(
                &setPinnedStmt,
                sql: "UPDATE clipboard_items SET is_pinned = ? WHERE id = ? AND \(Self.visibleRow);"
            )
            defer { resetStatement(stmt) }

            sqlite3_bind_int(stmt, 1, isPinned ? 1 : 0)
            bindText(stmt, index: 2, value: id.uuidString)
            try stepDone(stmt)
        }
    }

    @discardableResult
    func delete(id: UUID) throws -> String? {
        try delete(ids: [id]).first
    }

    /// Deletes multiple items in a single SQLite transaction and returns any associated image file names.
    @discardableResult
    func delete(ids: [UUID]) throws -> [String] {
        guard !ids.isEmpty else { return [] }
        return try inTransaction {
            let selectStmt = try cachedStatement(
                &selectImageByIDStmt,
                sql: "SELECT image_file_name FROM clipboard_items WHERE id = ? AND \(Self.visibleRow) LIMIT 1;"
            )
            let deleteStmt = try cachedStatement(
                &deleteByIDStmt,
                sql: "DELETE FROM clipboard_items WHERE id = ? AND \(Self.visibleRow);"
            )
            defer {
                resetStatement(selectStmt)
                resetStatement(deleteStmt)
            }

            var removedImageFileNames: [String] = []
            for id in ids {
                let idString = id.uuidString

                resetStatement(selectStmt)
                bindText(selectStmt, index: 1, value: idString)
                if sqlite3_step(selectStmt) == SQLITE_ROW,
                   let fileName = columnOptionalText(selectStmt, index: 0) {
                    removedImageFileNames.append(fileName)
                }

                resetStatement(deleteStmt)
                bindText(deleteStmt, index: 1, value: idString)
                try stepDone(deleteStmt)
            }
            return removedImageFileNames
        }
    }

    /// Reclaims freed pages incrementally and checkpoints the WAL without blocking readers.
    func performMaintenance(vacuumPages: Int = 200, truncateWAL: Bool = false) {
        if vacuumPages > 0 {
            try? execute("PRAGMA incremental_vacuum(\(vacuumPages));")
        }
        let checkpointMode = truncateWAL ? "TRUNCATE" : "PASSIVE"
        try? execute("PRAGMA wal_checkpoint(\(checkpointMode));")
    }

    @discardableResult
    func clearUnpinned() throws -> [String] {
        try inTransaction {
            let selectSQL = """
            SELECT image_file_name
            FROM clipboard_items
            WHERE is_pinned = 0 AND image_file_name IS NOT NULL AND \(Self.visibleRow);
            """
            let selectStmt = try prepare(selectSQL)
            defer { sqlite3_finalize(selectStmt) }

            var imageFiles: [String] = []
            while sqlite3_step(selectStmt) == SQLITE_ROW {
                if let fileName = columnOptionalText(selectStmt, index: 0) {
                    imageFiles.append(fileName)
                }
            }

            try execute("DELETE FROM clipboard_items WHERE is_pinned = 0 AND \(Self.visibleRow);")
            return imageFiles
        }
    }

    /// Removes oldest unpinned items beyond `maxUnpinnedCount` and returns removed IDs and image file names.
    func pruneUnpinned(maxUnpinnedCount: Int) throws -> (removedIDs: [UUID], removedImageFileNames: [String]) {
        try inTransaction {
            let selectSQL = """
            SELECT id, image_file_name
            FROM clipboard_items
            WHERE is_pinned = 0 AND \(Self.visibleRow)
            ORDER BY updated_at DESC, rowid DESC
            LIMIT -1 OFFSET ?;
            """
            let selectStmt = try prepare(selectSQL)
            defer { sqlite3_finalize(selectStmt) }

            sqlite3_bind_int64(selectStmt, 1, Int64(max(0, maxUnpinnedCount)))

            var removedIDStrings: [String] = []
            var removedIDs: [UUID] = []
            var removedImages: [String] = []

            while sqlite3_step(selectStmt) == SQLITE_ROW {
                if let idString = columnOptionalText(selectStmt, index: 0) {
                    removedIDStrings.append(idString)
                    if let uuid = UUID(uuidString: idString) {
                        removedIDs.append(uuid)
                    }
                }
                if let imageFileName = columnOptionalText(selectStmt, index: 1) {
                    removedImages.append(imageFileName)
                }
            }

            guard !removedIDStrings.isEmpty else {
                return ([], [])
            }

            let deleteSQL = "DELETE FROM clipboard_items WHERE id = ?;"
            let deleteStmt = try prepare(deleteSQL)
            defer { sqlite3_finalize(deleteStmt) }

            for idString in removedIDStrings {
                sqlite3_reset(deleteStmt)
                sqlite3_clear_bindings(deleteStmt)
                bindText(deleteStmt, index: 1, value: idString)
                try stepDone(deleteStmt)
            }

            return (removedIDs, removedImages)
        }
    }

    // MARK: - Undoable deletion

    /// Keep payloads and the FTS index in place. An invalid or already staged ID
    /// aborts the entire batch so the in-memory snapshot can remain unchanged.
    func stageDeletion(ids: [UUID], batchID: UUID) throws {
        guard !ids.isEmpty else { return }
        try inTransaction {
            let stmt = try prepare("""
                INSERT INTO clipboard_pending_deletions(item_rowid, batch_id, image_file_name)
                SELECT rowid, ?, image_file_name FROM clipboard_items WHERE id = ?;
                """)
            defer { sqlite3_finalize(stmt) }
            let batch = batchID.uuidString
            for id in ids {
                resetStatement(stmt)
                bindText(stmt, index: 1, value: batch)
                bindText(stmt, index: 2, value: id.uuidString)
                try stepDone(stmt)
                guard sqlite3_changes(db) == 1 else {
                    throw ClipboardDatabaseError.executionFailed(message: "Missing clipboard item during deletion")
                }
            }
        }
    }

    func undoDeletion(
        batchID: UUID,
        inlineTextLimit: Int = ClipboardItem.inlineTextPreviewLimit
    ) throws -> (restored: [ClipboardItem], discardedImages: [String]) {
        try inTransaction {
            let stmt = try prepareSearch(
                query: "", kind: nil, columns: .summary(limit: inlineTextLimit), scope: .pending(batchID)
            )
            defer { sqlite3_finalize(stmt) }
            let restored = try readItems(from: stmt, includesTruncationColumns: true)
            return (restored, try removeDeletionMarkers(batchID: batchID))
        }
    }

    @discardableResult
    func finalizeDeletion(batchID: UUID) throws -> [String] {
        try inTransaction {
            let stmt = try prepare("""
                DELETE FROM clipboard_items WHERE rowid IN (
                    SELECT item_rowid FROM clipboard_pending_deletions WHERE batch_id = ?
                );
                """)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: batchID.uuidString)
            try stepDone(stmt)
            return try removeDeletionMarkers(batchID: batchID)
        }
    }

    /// Missing rows were either finalized above or replaced by a more recent copy.
    /// Only hand their filenames to the caller after the transaction commits.
    private func removeDeletionMarkers(batchID: UUID) throws -> [String] {
        let images = try prepare("""
            SELECT p.image_file_name FROM clipboard_pending_deletions p
            WHERE p.batch_id = ? AND p.image_file_name IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM clipboard_items i WHERE i.rowid = p.item_rowid);
            """)
        defer { sqlite3_finalize(images) }
        bindText(images, index: 1, value: batchID.uuidString)
        var names: [String] = []
        var result = sqlite3_step(images)
        while result == SQLITE_ROW {
            if let name = columnOptionalText(images, index: 0) { names.append(name) }
            result = sqlite3_step(images)
        }
        guard result == SQLITE_DONE else { throw lastExecutionError() }

        let clear = try prepare("DELETE FROM clipboard_pending_deletions WHERE batch_id = ?;")
        defer { sqlite3_finalize(clear) }
        bindText(clear, index: 1, value: batchID.uuidString)
        try stepDone(clear)
        return names
    }

    /// A new writer has no undo UI for a previous process. The store's normal
    /// startup orphan sweep removes the files after the database is consistent.
    private func discardInterruptedDeletions() throws {
        try inTransaction {
            try execute("""
                DELETE FROM clipboard_items WHERE rowid IN (SELECT item_rowid FROM clipboard_pending_deletions);
                DELETE FROM clipboard_pending_deletions;
                """)
        }
    }

    // MARK: - Private Setup & Migration

    private func configurePragmas() throws {
        try execute("PRAGMA journal_mode = WAL;")
        try execute("PRAGMA synchronous = NORMAL;")
        try execute("PRAGMA busy_timeout = 5000;")
        try execute("PRAGMA temp_store = MEMORY;")
        try execute("PRAGMA foreign_keys = ON;")
        try execute("PRAGMA cache_size = -4000;")
        try execute("PRAGMA wal_autocheckpoint = 1000;")
    }

    private func migrateIfNeeded() throws {
        let version = try readUserVersion()
        guard version < Self.currentSchemaVersion else { return }

        if version == 0 {
            // Must be set before creating any tables on a brand-new database.
            try execute("PRAGMA auto_vacuum = INCREMENTAL;")
        }

        try inTransaction {
            if version < 1 {
                try execute("""
                CREATE TABLE IF NOT EXISTS clipboard_items (
                    rowid INTEGER PRIMARY KEY AUTOINCREMENT,
                    id TEXT NOT NULL UNIQUE,
                    kind TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    text_content TEXT,
                    image_file_name TEXT,
                    image_width INTEGER,
                    image_height INTEGER,
                    file_paths_json TEXT,
                    source_app_name TEXT,
                    source_app_bundle_id TEXT,
                    content_hash TEXT NOT NULL UNIQUE,
                    is_pinned INTEGER NOT NULL DEFAULT 0,
                    ocr_text TEXT,
                    detected_qr_codes_json TEXT NOT NULL DEFAULT '[]',
                    qr_codes_text TEXT NOT NULL DEFAULT ''
                );
                """)

                try execute("""
                CREATE INDEX IF NOT EXISTS idx_clipboard_items_sort
                    ON clipboard_items (is_pinned DESC, updated_at DESC);
                """)

                try execute("""
                CREATE INDEX IF NOT EXISTS idx_clipboard_items_kind_sort
                    ON clipboard_items (kind, is_pinned DESC, updated_at DESC);
                """)
            }

            if version < 2 {
                // Remove legacy file-type entries.
                try execute("DELETE FROM clipboard_items WHERE kind = 'file';")
            }

            if version < 3 {
                if try !hasColumn("qr_codes_text", inTable: "clipboard_items") {
                    try execute("ALTER TABLE clipboard_items ADD COLUMN qr_codes_text TEXT NOT NULL DEFAULT '';")
                }
                try backfillQRCodesText()

                // Migrate from duplicated standalone FTS5 to External Content FTS5 (eliminates duplicate text storage).
                try execute("DROP TRIGGER IF EXISTS trg_clipboard_items_ai;")
                try execute("DROP TRIGGER IF EXISTS trg_clipboard_items_ad;")
                try execute("DROP TRIGGER IF EXISTS trg_clipboard_items_au;")
                try execute("DROP TABLE IF EXISTS clipboard_items_fts;")

                try execute("""
                CREATE VIRTUAL TABLE clipboard_items_fts USING fts5(
                    text_content,
                    ocr_text,
                    qr_codes_text,
                    source_app_name,
                    content='clipboard_items',
                    content_rowid='rowid',
                    tokenize='trigram'
                );
                """)

                try execute("""
                CREATE TRIGGER trg_clipboard_items_ai
                AFTER INSERT ON clipboard_items
                BEGIN
                    INSERT INTO clipboard_items_fts(rowid, text_content, ocr_text, qr_codes_text, source_app_name)
                    VALUES (new.rowid, new.text_content, new.ocr_text, new.qr_codes_text, new.source_app_name);
                END;
                """)

                try execute("""
                CREATE TRIGGER trg_clipboard_items_ad
                AFTER DELETE ON clipboard_items
                BEGIN
                    INSERT INTO clipboard_items_fts(clipboard_items_fts, rowid, text_content, ocr_text, qr_codes_text, source_app_name)
                    VALUES ('delete', old.rowid, old.text_content, old.ocr_text, old.qr_codes_text, old.source_app_name);
                END;
                """)

                try execute("""
                CREATE TRIGGER trg_clipboard_items_au
                AFTER UPDATE OF text_content, ocr_text, qr_codes_text, source_app_name ON clipboard_items
                BEGIN
                    INSERT INTO clipboard_items_fts(clipboard_items_fts, rowid, text_content, ocr_text, qr_codes_text, source_app_name)
                    VALUES ('delete', old.rowid, old.text_content, old.ocr_text, old.qr_codes_text, old.source_app_name);
                    INSERT INTO clipboard_items_fts(rowid, text_content, ocr_text, qr_codes_text, source_app_name)
                    VALUES (new.rowid, new.text_content, new.ocr_text, new.qr_codes_text, new.source_app_name);
                END;
                """)

                try execute("INSERT INTO clipboard_items_fts(clipboard_items_fts) VALUES('rebuild');")
            }

            if version < 4 {
                // AUTOINCREMENT prevents a replacement from reusing the staged rowid.
                // The marker deliberately outlives its row to retain the old filename.
                try execute("""
                    CREATE TABLE IF NOT EXISTS clipboard_pending_deletions (
                        item_rowid INTEGER PRIMARY KEY,
                        batch_id TEXT NOT NULL,
                        image_file_name TEXT
                    );
                    CREATE INDEX IF NOT EXISTS idx_clipboard_pending_batch
                        ON clipboard_pending_deletions(batch_id);
                    CREATE TRIGGER IF NOT EXISTS trg_clipboard_replace_pending
                    BEFORE INSERT ON clipboard_items
                    WHEN EXISTS (SELECT 1 FROM clipboard_pending_deletions)
                    BEGIN
                        DELETE FROM clipboard_items
                        WHERE content_hash = new.content_hash
                          AND rowid IN (SELECT item_rowid FROM clipboard_pending_deletions);
                    END;
                    """)
            }

            try execute("PRAGMA user_version = \(Self.currentSchemaVersion);")
        }

        // For databases upgraded from v1/v2, enable incremental auto_vacuum and reclaim duplicated FTS space once.
        if version > 0 && version < 3 && (try? readAutoVacuumMode()) == 0 {
            try? execute("PRAGMA auto_vacuum = INCREMENTAL;")
            try? execute("VACUUM;")
        }
    }

    private func hasColumn(_ columnName: String, inTable tableName: String) throws -> Bool {
        let stmt = try prepare("PRAGMA table_info(\(tableName));")
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if columnOptionalText(stmt, index: 1) == columnName {
                return true
            }
        }
        return false
    }

    private func backfillQRCodesText() throws {
        let selectSQL = """
        SELECT rowid, detected_qr_codes_json
        FROM clipboard_items
        WHERE detected_qr_codes_json IS NOT NULL
          AND detected_qr_codes_json != '[]'
          AND qr_codes_text = '';
        """
        let selectStmt = try prepare(selectSQL)
        defer { sqlite3_finalize(selectStmt) }

        var updates: [(rowID: Int64, text: String)] = []
        while sqlite3_step(selectStmt) == SQLITE_ROW {
            let rowID = sqlite3_column_int64(selectStmt, 0)
            if let codes = decodeStringArray(columnOptionalText(selectStmt, index: 1)), !codes.isEmpty {
                updates.append((rowID, codes.joined(separator: " ")))
            }
        }
        guard !updates.isEmpty else { return }

        let updateStmt = try prepare("UPDATE clipboard_items SET qr_codes_text = ? WHERE rowid = ?;")
        defer { sqlite3_finalize(updateStmt) }
        for entry in updates {
            resetStatement(updateStmt)
            bindText(updateStmt, index: 1, value: entry.text)
            sqlite3_bind_int64(updateStmt, 2, entry.rowID)
            try stepDone(updateStmt)
        }
    }

    private func readAutoVacuumMode() throws -> Int32 {
        let stmt = try prepare("PRAGMA auto_vacuum;")
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw lastExecutionError()
        }
        return sqlite3_column_int(stmt, 0)
    }

    private func readUserVersion() throws -> Int32 {
        let stmt = try prepare("PRAGMA user_version;")
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw lastExecutionError()
        }
        return sqlite3_column_int(stmt, 0)
    }

    // MARK: - Private Search Helpers

    private enum SearchColumns {
        case ids
        case summary(limit: Int)
    }

    private enum SearchScope {
        case visible
        case page([UUID])
        case pending(UUID)
    }

    private func prepareSearch(
        query: String,
        kind: ClipboardContentKind?,
        columns: SearchColumns,
        scope: SearchScope = .visible
    ) throws -> OpaquePointer {
        let projection: String
        switch columns {
        case .ids:
            projection = "i.id"
        case .summary:
            projection = """
                i.id, i.kind, i.created_at, i.updated_at,
                substr(i.text_content, 1, :limit),
                i.image_file_name, i.image_width, i.image_height, i.file_paths_json,
                i.source_app_name, i.source_app_bundle_id, i.content_hash, i.is_pinned,
                substr(i.ocr_text, 1, :limit),
                i.detected_qr_codes_json,
                CASE WHEN length(i.text_content) > :limit THEN 1 ELSE 0 END,
                length(i.text_content),
                CASE WHEN length(i.ocr_text) > :limit THEN 1 ELSE 0 END
                """
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var sql = "SELECT \(projection) FROM clipboard_items i"
        var predicates = ["i.\(Self.visibleRow)"]
        switch scope {
        case .visible:
            break
        case .page(let ids):
            let placeholders = ids.indices.map { ":id\($0)" }.joined(separator: ",")
            predicates.append("i.id IN (\(placeholders))")
        case .pending:
            predicates = ["i.rowid IN (SELECT item_rowid FROM clipboard_pending_deletions WHERE batch_id = :batch)"]
        }
        var term: String?
        if trimmed.unicodeScalars.count >= 3 {
            sql += " JOIN clipboard_items_fts ON clipboard_items_fts.rowid = i.rowid"
            predicates.append("clipboard_items_fts MATCH :query")
            term = "\"" + trimmed.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        } else if !trimmed.isEmpty {
            // Trigrams cannot match one or two scalars. Treat LIKE wildcards literally.
            predicates.append("""
                (i.text_content LIKE :query ESCAPE '\\'
                 OR i.ocr_text LIKE :query ESCAPE '\\'
                 OR i.qr_codes_text LIKE :query ESCAPE '\\'
                 OR i.source_app_name LIKE :query ESCAPE '\\')
                """)
            let escaped = trimmed
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "%", with: "\\%")
                .replacingOccurrences(of: "_", with: "\\_")
            term = "%\(escaped)%"
        }
        if kind != nil {
            predicates.append("i.kind = :kind")
        }
        sql += " WHERE " + predicates.joined(separator: " AND ")
        sql += " ORDER BY i.is_pinned DESC, i.updated_at DESC, i.rowid DESC;"

        let stmt = try prepare(sql)
        if case .summary(let limit) = columns {
            sqlite3_bind_int64(stmt, sqlite3_bind_parameter_index(stmt, ":limit"), Int64(max(1, limit)))
        }
        if let term {
            bindText(stmt, index: sqlite3_bind_parameter_index(stmt, ":query"), value: term)
        }
        if let kind {
            bindText(stmt, index: sqlite3_bind_parameter_index(stmt, ":kind"), value: kind.rawValue)
        }
        switch scope {
        case .visible:
            break
        case .page(let ids):
            for (index, id) in ids.enumerated() {
                bindText(stmt, index: sqlite3_bind_parameter_index(stmt, ":id\(index)"), value: id.uuidString)
            }
        case .pending(let batchID):
            bindText(stmt, index: sqlite3_bind_parameter_index(stmt, ":batch"), value: batchID.uuidString)
        }
        return stmt
    }

    // MARK: - Private Write Helpers

    private func insertUnlocked(_ item: ClipboardItem, ignoreConflicts: Bool = false) throws {
        guard db != nil else {
            throw ClipboardDatabaseError.executionFailed(message: "Database connection is closed")
        }

        let verb = ignoreConflicts ? "INSERT OR IGNORE" : "INSERT"
        let sql = """
        \(verb) INTO clipboard_items (
            id,
            kind,
            created_at,
            updated_at,
            text_content,
            image_file_name,
            image_width,
            image_height,
            file_paths_json,
            source_app_name,
            source_app_bundle_id,
            content_hash,
            is_pinned,
            ocr_text,
            detected_qr_codes_json,
            qr_codes_text
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """

        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: item.id.uuidString)
        bindText(stmt, index: 2, value: item.kind.rawValue)
        sqlite3_bind_double(stmt, 3, item.createdAt.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 4, item.updatedAt.timeIntervalSince1970)
        bindOptionalText(stmt, index: 5, value: item.textContent)
        bindOptionalText(stmt, index: 6, value: item.imageFileName)
        bindOptionalInt(stmt, index: 7, value: item.imageWidth)
        bindOptionalInt(stmt, index: 8, value: item.imageHeight)
        bindOptionalText(stmt, index: 9, value: nil)
        bindOptionalText(stmt, index: 10, value: item.sourceAppName)
        bindOptionalText(stmt, index: 11, value: item.sourceAppBundleID)
        bindText(stmt, index: 12, value: item.contentHash)
        sqlite3_bind_int(stmt, 13, item.isPinned ? 1 : 0)
        bindOptionalText(stmt, index: 14, value: item.ocrText)
        bindText(stmt, index: 15, value: encodeStringArray(item.detectedQRCodes))
        bindText(stmt, index: 16, value: item.detectedQRCodes.joined(separator: " "))

        try stepDone(stmt)
    }

    // MARK: - Low-Level SQLite Helpers

    private func cachedStatement(_ slot: inout OpaquePointer?, sql: String) throws -> OpaquePointer {
        if let existing = slot {
            resetStatement(existing)
            return existing
        }
        let prepared = try prepare(sql)
        slot = prepared
        return prepared
    }

    private func resetStatement(_ stmt: OpaquePointer) {
        sqlite3_reset(stmt)
        sqlite3_clear_bindings(stmt)
    }

    private func finalizeCachedStatements() {
        let slots: [OpaquePointer?] = [
            fetchTextContentStmt,
            fetchOCRTextStmt,
            touchTimestampStmt,
            touchWithAppStmt,
            setPinnedStmt,
            selectImageByIDStmt,
            deleteByIDStmt
        ]
        for stmt in slots {
            if let stmt {
                sqlite3_finalize(stmt)
            }
        }
        fetchTextContentStmt = nil
        fetchOCRTextStmt = nil
        touchTimestampStmt = nil
        touchWithAppStmt = nil
        setPinnedStmt = nil
        selectImageByIDStmt = nil
        deleteByIDStmt = nil
    }

    private func inTransaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE;")
        do {
            let result = try body()
            try execute("COMMIT;")
            return result
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    private func execute(_ sql: String) throws {
        guard let db else {
            throw ClipboardDatabaseError.executionFailed(message: "Database connection is closed")
        }
        var errMsg: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if result != SQLITE_OK {
            let message = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(errMsg)
            throw ClipboardDatabaseError.executionFailed(message: message)
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        guard let db else {
            throw ClipboardDatabaseError.prepareFailed(message: "Database connection is closed")
        }
        var stmt: OpaquePointer?
        let result = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard result == SQLITE_OK, let stmt else {
            throw ClipboardDatabaseError.prepareFailed(message: String(cString: sqlite3_errmsg(db)))
        }
        return stmt
    }

    private func stepDone(_ stmt: OpaquePointer) throws {
        let result = sqlite3_step(stmt)
        guard result == SQLITE_DONE else {
            throw lastExecutionError()
        }
    }

    private func lastExecutionError() -> ClipboardDatabaseError {
        let message = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
        return ClipboardDatabaseError.executionFailed(message: message)
    }

    private func readItems(
        from stmt: OpaquePointer,
        includesTruncationColumns: Bool = false,
        cancellable: Bool = false
    ) throws -> [ClipboardItem] {
        var result: [ClipboardItem] = []
        while true {
            if cancellable { try Task.checkCancellation() }
            let stepResult = sqlite3_step(stmt)
            if stepResult == SQLITE_ROW {
                if let item = decodeItem(from: stmt, includesTruncationColumns: includesTruncationColumns) {
                    result.append(item)
                }
            } else if stepResult == SQLITE_DONE {
                break
            } else {
                throw lastExecutionError()
            }
        }
        return result
    }

    private func decodeItem(
        from stmt: OpaquePointer,
        includesTruncationColumns: Bool = false
    ) -> ClipboardItem? {
        guard let idString = columnOptionalText(stmt, index: 0),
              let id = UUID(uuidString: idString),
              let kindRaw = columnOptionalText(stmt, index: 1),
              let kind = ClipboardContentKind(rawValue: kindRaw),
              let contentHash = columnOptionalText(stmt, index: 11) else {
            return nil
        }

        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
        let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3))
        let textContent = columnOptionalText(stmt, index: 4)
        let imageFileName = columnOptionalText(stmt, index: 5)
        let imageWidth = columnOptionalInt(stmt, index: 6)
        let imageHeight = columnOptionalInt(stmt, index: 7)
        let sourceAppName = columnOptionalText(stmt, index: 9)
        let sourceAppBundleID = columnOptionalText(stmt, index: 10)
        let isPinned = sqlite3_column_int(stmt, 12) != 0
        let ocrText = columnOptionalText(stmt, index: 13)
        let detectedQRCodes = decodeStringArray(columnOptionalText(stmt, index: 14)) ?? []
        let isTextTruncated = includesTruncationColumns ? (sqlite3_column_int(stmt, 15) != 0) : false
        let fullTextLength = includesTruncationColumns ? columnOptionalInt(stmt, index: 16) : nil
        let isOCRTruncated = includesTruncationColumns ? (sqlite3_column_int(stmt, 17) != 0) : false

        return ClipboardItem(
            id: id,
            kind: kind,
            createdAt: createdAt,
            updatedAt: updatedAt,
            textContent: textContent,
            isTextContentTruncated: isTextTruncated,
            fullTextCharacterCount: fullTextLength,
            imageFileName: imageFileName,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            sourceAppName: sourceAppName,
            sourceAppBundleID: sourceAppBundleID,
            contentHash: contentHash,
            isPinned: isPinned,
            ocrText: ocrText,
            isOCRTextTruncated: isOCRTruncated,
            detectedQRCodes: detectedQRCodes
        )
    }

    private func bindText(_ stmt: OpaquePointer, index: Int32, value: String) {
        sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
    }

    private func bindOptionalText(_ stmt: OpaquePointer, index: Int32, value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindOptionalInt(_ stmt: OpaquePointer, index: Int32, value: Int?) {
        if let value {
            sqlite3_bind_int64(stmt, index, Int64(value))
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func columnOptionalText(_ stmt: OpaquePointer, index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let cString = sqlite3_column_text(stmt, index) else {
            return nil
        }
        return String(cString: cString)
    }

    private func columnOptionalInt(_ stmt: OpaquePointer, index: Int32) -> Int? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else {
            return nil
        }
        return Int(sqlite3_column_int64(stmt, index))
    }

    private func encodeStringArray(_ values: [String]) -> String {
        guard let data = try? JSONEncoder().encode(values),
              let string = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return string
    }

    private func decodeStringArray(_ json: String?) -> [String]? {
        guard let json, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode([String].self, from: data)
    }
}
