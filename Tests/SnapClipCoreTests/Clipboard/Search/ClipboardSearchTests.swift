import Foundation
import Testing
@testable import SnapClipCore

@Suite("ClipboardSearchReader")
struct ClipboardSearchTests {
    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapClipSearch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("Read-only search never creates a database and reflects committed changes in history order")
    func independentConnection() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite")
        let reader = ClipboardSearchReader(fileURL: url)
        do {
            _ = try await reader.searchIDs(query: "shared")
            Issue.record("Opening a missing database for reading should fail")
        } catch ClipboardDatabaseError.openFailed { }
        #expect(!FileManager.default.fileExists(atPath: url.path))

        let writer = try ClipboardSQLiteDatabase(fileURL: url)
        let date = Date(timeIntervalSince1970: 100)
        let first = ClipboardItem(kind: .text, updatedAt: date, textContent: "shared A", contentHash: "a")
        let second = ClipboardItem(kind: .text, updatedAt: date, textContent: "shared B", contentHash: "b")
        let third = ClipboardItem(
            kind: .text, updatedAt: date.addingTimeInterval(-1), textContent: "shared C", contentHash: "c"
        )
        try writer.insert(first)
        #expect(try await reader.searchIDs(query: "shared") == [first.id])
        try writer.importItems([second, third])
        #expect(try await reader.searchIDs(query: "shared") == [second.id, first.id, third.id])
        try writer.setPinned(id: third.id, isPinned: true)
        #expect(try await reader.searchIDs(query: "sh") == [third.id, second.id, first.id])
        try writer.delete(id: second.id)
        #expect(try await reader.searchIDs(query: "   ") == [third.id, first.id])
    }

    @Test("ID-only searches cover full text, OCR, barcodes and app names, with literal query syntax")
    func matching() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite")
        let writer = try ClipboardSQLiteDatabase(fileURL: url)
        let reader = ClipboardSearchReader(fileURL: url)
        let text = ClipboardItem(
            kind: .text,
            textContent: String(repeating: "x", count: ClipboardItem.inlineTextPreviewLimit) + "report_100%\\end",
            sourceAppName: "Notes", contentHash: "text"
        )
        let image = ClipboardItem(kind: .image, contentHash: "image")
        try writer.importItems([text, image])
        try writer.updateVisionMetadata(id: image.id, ocrText: "屏幕贴图 AI", qrCodes: ["tag=\"v1\""])

        for term in [" report_100% ", "0%", "_", "\\", "notes", "nd"] {
            #expect(try await reader.searchIDs(query: term) == [text.id])
        }
        for term in ["屏幕贴图", "贴图", "ai", "\"v1\"", "v1"] {
            #expect(try await reader.searchIDs(query: term) == [image.id])
        }
        #expect(try await reader.searchIDs(query: "missing").isEmpty)
        #expect(try writer.search(query: "0%", kind: .image).isEmpty)
        #expect(try writer.search(query: "", kind: .text).first?.isTextContentTruncated == true)
    }

    @Test("Single-line snippets retain the matched text even if the row is shorter than the query")
    func singleLineSnippets() throws {
        let source = String(repeating: "前", count: 5_000) + "关键目标词在这里"
        let short = try #require(ClipboardSearchHighlighter.snippet(in: source, query: "关键目标", maxLength: 2))
        #expect(short.text == "…关键…")
        #expect(short.matchRanges == [NSRange(location: 1, length: 2)])
        let phrase = try #require(ClipboardSearchHighlighter.snippet(in: "one\n  two", query: "one two"))
        #expect(phrase.text == "one two")
        #expect(phrase.matchRanges == [NSRange(location: 0, length: 7)])
        #expect(ClipboardSearchHighlighter.snippet(in: "word", query: "word", maxLength: 0) == nil)
    }

    @Test("Image result excerpts exclude neighboring OCR lines and rebase highlights")
    func recognitionLine() throws {
        let source = "上一段？\r\n  🚄  为什么复制按钮在这里？\n为什么复制按钮在这里？"
        let snippet = try #require(ClipboardSearchHighlighter.snippet(
            in: source, query: "复制按钮", preserveFormatting: true
        ))
        #expect(snippet.matchingLine.text == "🚄 为什么复制按钮在这里？")
        #expect(snippet.matchingLine.matchRanges == [NSRange(location: 6, length: 4)])
        let phrase = try #require(ClipboardSearchHighlighter.snippet(
            in: "first\nsecond\nthird\nlast", query: "second\nthird", preserveFormatting: true
        ))
        #expect(phrase.matchingLine.text == "second third")
        #expect(phrase.matchingLine.matchRanges == [NSRange(location: 0, length: 12)])
    }

    @Test("Visible snippets span UTF-8 read boundaries and leave paged summaries and full text intact")
    @MainActor
    func deepTextSnippets() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory, usePagedSummaries: true)
        // The first Chinese scalar in the match straddles the 64 KiB boundary.
        let head = String(repeating: "前", count: 21_845)
        let text = head + "秋月\n    Report_100% 👩‍💻" + String(repeating: "后", count: 30_000) + "页尾"
        store.enqueueText(text, sourceAppName: "Notes")
        await store.waitForPendingChanges()
        let item = try #require(store.items.first)
        let summaries = try await store.loadSummaries(ids: [item.id])
        let page = try #require(summaries.first)
        #expect(page.isTextContentTruncated)
        #expect(try await store.searchIDs(query: "秋月") == [item.id])
        let line = try #require(await store.loadMatchSnippet(for: page, query: " 秋月 "))
        #expect(line.text.hasPrefix("…前前前前前秋月 Report_100% 👩‍💻"))
        #expect(line.text.hasSuffix("…"))
        #expect(line.matchRanges == [NSRange(location: 6, length: 2)])
        #expect(!line.text.contains("\u{fffd}"))
        let detail = try #require(await store.loadMatchSnippet(
            for: item, query: "report_100%", maxLength: 1_000, leadingContext: 100, preserveFormatting: true
        ))
        #expect(detail.text.contains("秋月\n    Report_100% 👩‍💻"))
        #expect(detail.matchRanges.count == 1)
        #expect(detail.text.count == 1_002)
        let tail = try #require(await store.loadMatchSnippet(for: item, query: "页尾"))
        #expect(tail.text == "…后后后后后页尾")
        #expect(await store.loadMatchSnippet(for: item, query: "Notes") == nil)
        #expect(await store.loadMatchSnippet(for: item, query: " ") == nil)
        #expect(store.items.first?.textContent?.count == 128)
        #expect(await store.loadText(for: item) == text)
        store.delete(id: item.id)
        #expect(await store.loadMatchSnippet(for: item, query: "页尾") == nil)
    }

    @Test("An OCR snippet is distinct from a QR or app match, and cancellation leaves the reader usable")
    @MainActor
    func deepOCRSnippets() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory, usePagedSummaries: true)
        let image = try #require(store.addImage(pngData: Data([1]), width: 1, height: 1, sourceAppName: "Safari"))
        let text = String(repeating: "图", count: 30_000) + "🚄 Résumé"
        store.updateVisionMetadata(id: image.id, ocrText: text, qrCodes: ["二维码"])
        let item = try #require(store.items.first)
        #expect(item.isOCRTextTruncated)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await store.loadMatchSnippet(for: item, query: "Résumé")
        }
        #expect(await cancelled.value == nil)
        #expect(await store.loadMatchSnippet(for: item, query: "二维码") == nil)
        #expect(await store.loadMatchSnippet(for: item, query: "Safari") == nil)
        let hit = try #require(await store.loadMatchSnippet(for: item, query: "résumé"))
        #expect(hit.text == "…图图图🚄 Résumé")
        #expect(hit.matchRanges == [NSRange(location: 7, length: 6)])
        #expect(await store.loadOCRText(for: item) == text)
    }

    @Test("Cancellation before and during an SQLite scan leaves the connection usable", arguments: [false, true])
    func cancellation(duringScan: Bool) async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite")
        let writer = try ClipboardSQLiteDatabase(fileURL: url)
        let reader = ClipboardSearchReader(fileURL: url)
        let rows = (0..<256).map { ClipboardItem(kind: .text, textContent: "record \($0)", contentHash: "\($0)") }
        try writer.importItems(rows)
        let expected = try writer.search(query: "re", kind: nil).map(\.id)
        #expect(try await reader.searchIDs(query: "re") == expected)
        let cancelled = Task {
            if duringScan {
                // Only SQLite calls this handler, after the scan has actually started.
                return try await reader.searchIDs(query: "zz") { _ in
                    withUnsafeCurrentTask { $0?.cancel() }
                    return 1
                }
            }
            withUnsafeCurrentTask { $0?.cancel() }
            return try await reader.searchIDs(query: "re")
        }
        do {
            _ = try await cancelled.value
            Issue.record("Cancelled search returned results")
        } catch is CancellationError { }
        #expect(try await reader.searchIDs(query: "record") == expected)
    }
}
