import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum ClipboardDatabaseError: Error, LocalizedError, Sendable {
    case openFailed(message: String)
    case prepareFailed(message: String)
    case executionFailed(message: String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let message):
            return "无法打开 SQLite 数据库：\(message)"
        case .prepareFailed(let message):
            return "无法编译 SQL 语句：\(message)"
        case .executionFailed(let message):
            return "执行 SQL 语句失败：\(message)"
        }
    }
}

final class ClipboardSQLiteDatabase {
    private static let currentSchemaVersion: Int32 = 2

    private var db: OpaquePointer?
    private let fileURL: URL

    init(fileURL: URL) throws {
        self.fileURL = fileURL

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(fileURL.path, &handle, flags, nil)
        guard result == SQLITE_OK, let handle else {
            let message = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            if let handle {
                sqlite3_close_v2(handle)
            }
            throw ClipboardDatabaseError.openFailed(message: message)
        }

        self.db = handle

        do {
            try configurePragmas()
            try migrateIfNeeded()
        } catch {
            sqlite3_close_v2(handle)
            self.db = nil
            throw error
        }
    }

    deinit {
        if let db {
            sqlite3_close_v2(db)
        }
    }

    // MARK: - Reads

    func itemCount() throws -> Int {
        let sql = "SELECT COUNT(*) FROM clipboard_items;"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw lastExecutionError()
        }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    func fetchAllItems() throws -> [ClipboardItem] {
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
        ORDER BY is_pinned DESC, updated_at DESC, rowid DESC;
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        return try readItems(from: stmt)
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
        WHERE content_hash = ?
        LIMIT 1;
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: contentHash)
        return try readItems(from: stmt).first
    }

    func search(query: String, kind: ClipboardContentKind?) throws -> [ClipboardItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty {
            guard let kind else {
                return try fetchAllItems()
            }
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
            WHERE kind = ?
            ORDER BY is_pinned DESC, updated_at DESC, rowid DESC;
            """
            let stmt = try prepare(sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: kind.rawValue)
            return try readItems(from: stmt)
        }

        // FTS5 trigram indexes sequences of >= 3 Unicode scalars.
        // Fall back to escaped LIKE for 1-2 character queries (e.g. "AI", "贴图").
        if trimmed.unicodeScalars.count >= 3 {
            return try searchWithFTS(query: trimmed, kind: kind)
        } else {
            return try searchWithLike(query: trimmed, kind: kind)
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
            let updateSQL = """
            UPDATE clipboard_items
            SET
                updated_at = ?,
                source_app_name = COALESCE(source_app_name, ?),
                source_app_bundle_id = COALESCE(source_app_bundle_id, ?)
            WHERE id = ?;
            """
            let stmt = try prepare(updateSQL)
            defer { sqlite3_finalize(stmt) }

            sqlite3_bind_double(stmt, 1, updatedAt.timeIntervalSince1970)
            bindOptionalText(stmt, index: 2, value: fillSourceAppName)
            bindOptionalText(stmt, index: 3, value: fillSourceAppBundleID)
            bindText(stmt, index: 4, value: id.uuidString)
            try stepDone(stmt)

            if fillSourceAppName != nil {
                try syncFTSRow(forItemID: id)
            }
        }
    }

    func updateVisionMetadata(id: UUID, ocrText: String?, qrCodes: [String]) throws {
        try inTransaction {
            let sql = """
            UPDATE clipboard_items
            SET ocr_text = ?, detected_qr_codes_json = ?
            WHERE id = ?;
            """
            let stmt = try prepare(sql)
            defer { sqlite3_finalize(stmt) }

            bindOptionalText(stmt, index: 1, value: ocrText)
            bindText(stmt, index: 2, value: encodeStringArray(qrCodes))
            bindText(stmt, index: 3, value: id.uuidString)
            try stepDone(stmt)

            try syncFTSRow(forItemID: id)
        }
    }

    func setPinned(id: UUID, isPinned: Bool) throws {
        try inTransaction {
            let sql = "UPDATE clipboard_items SET is_pinned = ? WHERE id = ?;"
            let stmt = try prepare(sql)
            defer { sqlite3_finalize(stmt) }

            sqlite3_bind_int(stmt, 1, isPinned ? 1 : 0)
            bindText(stmt, index: 2, value: id.uuidString)
            try stepDone(stmt)
        }
    }

    @discardableResult
    func delete(id: UUID) throws -> String? {
        try inTransaction {
            let selectSQL = "SELECT image_file_name FROM clipboard_items WHERE id = ? LIMIT 1;"
            let selectStmt = try prepare(selectSQL)
            defer { sqlite3_finalize(selectStmt) }

            bindText(selectStmt, index: 1, value: id.uuidString)
            var removedImageFileName: String?
            if sqlite3_step(selectStmt) == SQLITE_ROW {
                removedImageFileName = columnOptionalText(selectStmt, index: 0)
            }

            let deleteSQL = "DELETE FROM clipboard_items WHERE id = ?;"
            let deleteStmt = try prepare(deleteSQL)
            defer { sqlite3_finalize(deleteStmt) }

            bindText(deleteStmt, index: 1, value: id.uuidString)
            try stepDone(deleteStmt)
            return removedImageFileName
        }
    }

    @discardableResult
    func clearUnpinned() throws -> [String] {
        try inTransaction {
            let selectSQL = """
            SELECT image_file_name
            FROM clipboard_items
            WHERE is_pinned = 0 AND image_file_name IS NOT NULL;
            """
            let selectStmt = try prepare(selectSQL)
            defer { sqlite3_finalize(selectStmt) }

            var imageFiles: [String] = []
            while sqlite3_step(selectStmt) == SQLITE_ROW {
                if let fileName = columnOptionalText(selectStmt, index: 0) {
                    imageFiles.append(fileName)
                }
            }

            try execute("DELETE FROM clipboard_items WHERE is_pinned = 0;")
            return imageFiles
        }
    }

    /// Removes oldest unpinned items beyond `maxUnpinnedCount` and returns removed IDs and image file names.
    func pruneUnpinned(maxUnpinnedCount: Int) throws -> (removedIDs: [UUID], removedImageFileNames: [String]) {
        try inTransaction {
            let selectSQL = """
            SELECT id, image_file_name
            FROM clipboard_items
            WHERE is_pinned = 0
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

    // MARK: - Private Setup & Migration

    private func configurePragmas() throws {
        try execute("PRAGMA journal_mode = WAL;")
        try execute("PRAGMA synchronous = NORMAL;")
        try execute("PRAGMA busy_timeout = 5000;")
        try execute("PRAGMA temp_store = MEMORY;")
        try execute("PRAGMA foreign_keys = ON;")
    }

    private func migrateIfNeeded() throws {
        let version = try readUserVersion()
        guard version < Self.currentSchemaVersion else { return }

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
                    detected_qr_codes_json TEXT NOT NULL DEFAULT '[]'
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

                try execute("""
                CREATE VIRTUAL TABLE IF NOT EXISTS clipboard_items_fts USING fts5(
                    text_content,
                    ocr_text,
                    qr_codes_text,
                    file_paths_text,
                    source_app_name,
                    tokenize = 'trigram'
                );
                """)

                try execute("""
                CREATE TRIGGER IF NOT EXISTS trg_clipboard_items_ad
                AFTER DELETE ON clipboard_items
                BEGIN
                    DELETE FROM clipboard_items_fts WHERE rowid = old.rowid;
                END;
                """)
            }

            if version < 2 {
                // Remove legacy file-type entries; AFTER DELETE trigger cleans matching FTS rows.
                try execute("DELETE FROM clipboard_items WHERE kind = 'file';")
            }

            try execute("PRAGMA user_version = \(Self.currentSchemaVersion);")
        }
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

    private func searchWithFTS(query: String, kind: ClipboardContentKind?) throws -> [ClipboardItem] {
        let escapedPhrase = "\"" + query.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        let sql: String
        if kind != nil {
            sql = """
            SELECT
                i.id,
                i.kind,
                i.created_at,
                i.updated_at,
                i.text_content,
                i.image_file_name,
                i.image_width,
                i.image_height,
                i.file_paths_json,
                i.source_app_name,
                i.source_app_bundle_id,
                i.content_hash,
                i.is_pinned,
                i.ocr_text,
                i.detected_qr_codes_json
            FROM clipboard_items i
            JOIN clipboard_items_fts ON clipboard_items_fts.rowid = i.rowid
            WHERE clipboard_items_fts MATCH ?
              AND i.kind = ?
            ORDER BY i.is_pinned DESC, i.updated_at DESC, i.rowid DESC;
            """
        } else {
            sql = """
            SELECT
                i.id,
                i.kind,
                i.created_at,
                i.updated_at,
                i.text_content,
                i.image_file_name,
                i.image_width,
                i.image_height,
                i.file_paths_json,
                i.source_app_name,
                i.source_app_bundle_id,
                i.content_hash,
                i.is_pinned,
                i.ocr_text,
                i.detected_qr_codes_json
            FROM clipboard_items i
            JOIN clipboard_items_fts ON clipboard_items_fts.rowid = i.rowid
            WHERE clipboard_items_fts MATCH ?
            ORDER BY i.is_pinned DESC, i.updated_at DESC, i.rowid DESC;
            """
        }

        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: escapedPhrase)
        if let kind {
            bindText(stmt, index: 2, value: kind.rawValue)
        }
        return try readItems(from: stmt)
    }

    private func searchWithLike(query: String, kind: ClipboardContentKind?) throws -> [ClipboardItem] {
        let escaped = query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let pattern = "%\(escaped)%"

        let kindClause = kind != nil ? "AND i.kind = ?" : ""
        let sql = """
        SELECT
            i.id,
            i.kind,
            i.created_at,
            i.updated_at,
            i.text_content,
            i.image_file_name,
            i.image_width,
            i.image_height,
            i.file_paths_json,
            i.source_app_name,
            i.source_app_bundle_id,
            i.content_hash,
            i.is_pinned,
            i.ocr_text,
            i.detected_qr_codes_json
        FROM clipboard_items i
        JOIN clipboard_items_fts f ON f.rowid = i.rowid
        WHERE (
            f.text_content LIKE ? ESCAPE '\\'
            OR f.ocr_text LIKE ? ESCAPE '\\'
            OR f.qr_codes_text LIKE ? ESCAPE '\\'
            OR f.source_app_name LIKE ? ESCAPE '\\'
        )
        \(kindClause)
        ORDER BY i.is_pinned DESC, i.updated_at DESC, i.rowid DESC;
        """

        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        for index: Int32 in 1...4 {
            bindText(stmt, index: index, value: pattern)
        }
        if let kind {
            bindText(stmt, index: 5, value: kind.rawValue)
        }
        return try readItems(from: stmt)
    }

    // MARK: - Private Write & FTS Sync Helpers

    private func insertUnlocked(_ item: ClipboardItem, ignoreConflicts: Bool = false) throws {
        guard let db else {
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
            detected_qr_codes_json
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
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

        try stepDone(stmt)

        if sqlite3_changes(db) > 0 {
            let rowID = sqlite3_last_insert_rowid(db)
            try insertFTSRow(
                rowID: rowID,
                textContent: item.textContent,
                ocrText: item.ocrText,
                qrCodes: item.detectedQRCodes,
                sourceAppName: item.sourceAppName
            )
        }
    }

    private func insertFTSRow(
        rowID: Int64,
        textContent: String?,
        ocrText: String?,
        qrCodes: [String],
        sourceAppName: String?
    ) throws {
        let sql = """
        INSERT INTO clipboard_items_fts (
            rowid,
            text_content,
            ocr_text,
            qr_codes_text,
            file_paths_text,
            source_app_name
        ) VALUES (?, ?, ?, ?, ?, ?);
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_int64(stmt, 1, rowID)
        bindText(stmt, index: 2, value: textContent ?? "")
        bindText(stmt, index: 3, value: ocrText ?? "")
        bindText(stmt, index: 4, value: qrCodes.joined(separator: " "))
        bindText(stmt, index: 5, value: "")
        bindText(stmt, index: 6, value: sourceAppName ?? "")
        try stepDone(stmt)
    }

    private func syncFTSRow(forItemID id: UUID) throws {
        let selectSQL = """
        SELECT rowid, text_content, ocr_text, detected_qr_codes_json, source_app_name
        FROM clipboard_items
        WHERE id = ?
        LIMIT 1;
        """
        let stmt = try prepare(selectSQL)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: id.uuidString)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return }

        let rowID = sqlite3_column_int64(stmt, 0)
        let textContent = columnOptionalText(stmt, index: 1)
        let ocrText = columnOptionalText(stmt, index: 2)
        let qrCodes = decodeStringArray(columnOptionalText(stmt, index: 3)) ?? []
        let sourceAppName = columnOptionalText(stmt, index: 4)

        let deleteStmt = try prepare("DELETE FROM clipboard_items_fts WHERE rowid = ?;")
        defer { sqlite3_finalize(deleteStmt) }
        sqlite3_bind_int64(deleteStmt, 1, rowID)
        try stepDone(deleteStmt)

        try insertFTSRow(
            rowID: rowID,
            textContent: textContent,
            ocrText: ocrText,
            qrCodes: qrCodes,
            sourceAppName: sourceAppName
        )
    }

    // MARK: - Low-Level SQLite Helpers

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

    private func readItems(from stmt: OpaquePointer) throws -> [ClipboardItem] {
        var result: [ClipboardItem] = []
        while true {
            let stepResult = sqlite3_step(stmt)
            if stepResult == SQLITE_ROW {
                if let item = decodeItem(from: stmt) {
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

    private func decodeItem(from stmt: OpaquePointer) -> ClipboardItem? {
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

        return ClipboardItem(
            id: id,
            kind: kind,
            createdAt: createdAt,
            updatedAt: updatedAt,
            textContent: textContent,
            imageFileName: imageFileName,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            sourceAppName: sourceAppName,
            sourceAppBundleID: sourceAppBundleID,
            contentHash: contentHash,
            isPinned: isPinned,
            ocrText: ocrText,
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
