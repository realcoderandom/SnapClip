import AppKit
import SQLite3
import Testing
@testable import SnapClipCore

@Suite("Clipboard transfers and screenshot history")
@MainActor
struct ClipboardCopyTicketTests {
    enum HistoryWrite: CaseIterable {
        case normal, imagesUnavailable, databaseUnavailable, insertRejected
    }

    private func withMonitor(
        history: HistoryWrite = .normal,
        _ body: @MainActor (ClipboardMonitor, ClipboardStore, NSPasteboard) async throws -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        if history == .imagesUnavailable {
            try Data().write(to: directory.appendingPathComponent("Images"))
        } else if history == .databaseUnavailable {
            try FileManager.default.createDirectory(
                at: directory.appendingPathComponent("history.sqlite"), withIntermediateDirectories: false
            )
        }
        let store = ClipboardStore(storageDirectory: directory)
        if history == .insertRejected {
            try execute("""
                CREATE TRIGGER reject_image BEFORE INSERT ON clipboard_items WHEN NEW.kind = 'image'
                BEGIN SELECT RAISE(ABORT, 'simulated write failure'); END;
                """, in: store)
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let monitor = ClipboardMonitor(store: store, settings: settings, pasteboard: board)
        try await body(monitor, store, board)
    }

    private func execute(_ sql: String, in store: ClipboardStore) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        try #require(sqlite3_open(store.databaseFileURL.path, &db) == SQLITE_OK)
        try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    }

    private func samplePNG() throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let image = try #require(context.makeImage())
        return try #require(ScreenCaptureService().pngData(from: image))
    }

    @Test("Publishing is independent of durable history storage", arguments: HistoryWrite.allCases)
    func independentResults(history: HistoryWrite) async throws {
        try await withMonitor(history: history) { monitor, store, board in
            let png = try samplePNG()
            let writable = canWriteTestPasteboard()
            let revision = store.revision
            let ticket = monitor.beginCopy()
            var saved: [UUID?] = []
            let result = monitor.enqueueImagePNG(png, width: 8, height: 8, ticket: ticket) {
                saved.append($0?.id)
            }
            // Some test sandboxes deny named pasteboard writes. The result must match the actual board.
            let published = board.data(forType: .png) == png
            #expect(result == (published ? .written : .failed))
            #expect(!monitor.isCurrent(ticket))
            #expect(monitor.enqueueImagePNG(png, width: 8, height: 8, ticket: ticket) == .superseded)
            await store.waitForPendingChanges()
            #expect(saved.count == 1)
            if history == .normal {
                let id = try #require(store.items.first?.id)
                #expect(saved == [id])
                let reopened = ClipboardStore(storageDirectory: store.storageDirectoryURL)
                let item = try #require(reopened.items.first)
                #expect(item.id == id)
                #expect(await reopened.loadImageData(for: item) == png)
            } else {
                #expect(saved == [nil])
                #expect(store.revision == revision)
                #expect(store.items.isEmpty)
                if history != .imagesUnavailable {
                    let images = store.storageDirectoryURL.appendingPathComponent("Images")
                    #expect(try FileManager.default.contentsOfDirectory(atPath: images.path).isEmpty)
                }
                if history == .insertRejected {
                    // A rejected insert must not seed the deduplication index.
                    try execute("DROP TRIGGER reject_image", in: store)
                    let retry = try #require(store.addImage(pngData: png, width: 8, height: 8))
                    let reopened = ClipboardStore(storageDirectory: store.storageDirectoryURL)
                    #expect(reopened.items.map(\.id) == [retry.id])
                    #expect(await reopened.loadImageData(for: retry) == png)
                }
            }
            if writable {
                #expect(result == .written)
                #expect(board.data(forType: .png) == png)
                // A failed history write must leave the provider backed by the original bytes.
                let tiff = try #require(board.data(forType: .tiff))
                #expect(NSBitmapImageRep(data: tiff)?.pixelsWide == 8)
            }
        }
    }

    @Test("Re-copying a missing screenshot restores the pinned original and its searchable text")
    func restoreMissingScreenshot() async throws {
        try await withMonitor { monitor, store, _ in
            let png = try samplePNG()
            let item = try #require(store.addImage(pngData: png, width: 8, height: 8))
            store.togglePin(id: item.id)
            store.updateVisionMetadata(id: item.id, ocrText: "Gate B12", qrCodes: [])
            let url = try #require(store.imageURL(for: item))
            try FileManager.default.removeItem(at: url)
            // A blocked path must not be reported as a successful history write.
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            #expect(await monitor.writeImagePNGAsync(png, width: 8, height: 8) == nil)
            try FileManager.default.removeItem(at: url)

            let saved = try #require(await monitor.writeImagePNGAsync(png, width: 8, height: 8))
            #expect(saved.id == item.id)
            #expect(await store.loadImageData(for: saved) == png)

            // A partial file is no more usable than a missing one.
            try png.prefix(8).write(to: url)
            _ = try #require(await monitor.writeImagePNGAsync(png, width: 8, height: 8))
            let reopened = ClipboardStore(storageDirectory: store.storageDirectoryURL)
            let restored = try #require(reopened.items.first)
            #expect(reopened.items.count == 1 && restored.isPinned)
            #expect(try await reopened.searchIDs(query: "B12") == [item.id])
            #expect(await reopened.loadImageData(for: restored) == png)
        }
    }

    @Test("Deleting a copied image keeps it pasteable as TIFF but prevents another copy from history",
          .enabled("Requires a writable named pasteboard") { await canWriteTestPasteboard() })
    func storedImageTransfer() async throws {
        try await withMonitor { monitor, store, board in
            let png = try samplePNG()
            let item = try #require(store.addImage(pngData: png, width: 8, height: 8))
            let receipt = try #require(await monitor.writeHistoryItem(item))
            // The receiving app can request TIFF long after the history file is gone.
            let deletion = ClipboardDeletionSession(store: store)
            deletion.remove(ids: [item.id], unpinnedOnly: false)
            await deletion.finish()
            #expect(await store.loadImageData(for: item) == nil)
            let tiff = try #require(board.data(forType: .tiff))
            #expect(board.data(forType: .png) == png)
            let bitmap = try #require(NSBitmapImageRep(data: tiff))
            #expect(bitmap.pixelsWide == 8 && bitmap.pixelsHigh == 8)
            #expect(receipt.isCurrent)

            board.clearContents()
            try #require(board.setString("keep", forType: .string))
            let change = board.changeCount
            #expect(await monitor.writeHistoryItem(item) == nil)
            #expect(board.changeCount == change)
            #expect(board.string(forType: .string) == "keep")
        }
    }

    enum Interruption: CaseIterable {
        case none, switchedBeforeFocus, switchedAfterFocus, permissionRevoked, externalCopy, newIntent, timeout, cancelled
    }

    @Test("Only the intended app receives the selected text and a newer copy is never pasted",
          .enabled("Requires a writable named pasteboard") { await canWriteTestPasteboard() },
          arguments: Interruption.allCases)
    func pasteHandoff(interruption: Interruption) async throws {
        try await withMonitor { monitor, store, board in
            let note = try #require(store.addText("boarding gate C12"))
            let write = try #require(await monitor.writeHistoryItem(note))
            var now = ContinuousClock.now
            var focus = ClipboardPaste.Focus.snapClip
            var authorized = true
            var received: [String] = []
            let sent = await ClipboardPaste.perform(
                write,
                focus: { focus },
                canPaste: { authorized },
                now: { now },
                wait: { duration in
                    now += duration
                    if focus == .snapClip {
                        if interruption == .timeout {
                            now += .seconds(1)
                        }
                        focus = interruption == .switchedBeforeFocus ? .other : .target
                        return
                    }
                    switch interruption {
                    case .switchedAfterFocus: focus = .other
                    case .permissionRevoked: authorized = false
                    case .externalCopy:
                        board.clearContents()
                        try #require(board.setString("private message", forType: .string))
                    case .newIntent: _ = monitor.beginCopy()
                    case .cancelled: throw CancellationError()
                    default: break
                    }
                },
                send: {
                    #expect(focus == .target)
                    received.append(board.string(forType: .string) ?? "")
                }
            )
            if interruption == .none {
                #expect(sent)
                #expect(received == ["boarding gate C12"])
            } else {
                #expect(!sent)
                #expect(received.isEmpty)
            }
            if interruption == .externalCopy {
                #expect(board.string(forType: .string) == "private message")
            }
        }
    }

    @Test("A selection transfers only its own text, without recording or reordering history",
          .enabled("Requires a writable named pasteboard") { await canWriteTestPasteboard() })
    func inlineSelection() async throws {
        try await withMonitor { monitor, store, board in
            let note = try #require(store.addText("取票码 582719"))
            let other = try #require(store.addText("second row"))
            let line = try #require(ClipboardInlineText(item: note, title: note.previewTitle, trait: .plain))
            let fragment = try #require(line.selection((line.text as NSString).range(of: "582719")))
            let superseded = monitor.beginCopy()
            let latest = monitor.beginCopy()
            #expect(await monitor.writeHistoryItem(note, ticket: superseded, selection: fragment) == nil)
            #expect(await monitor.writeHistoryItem(other, ticket: latest, selection: fragment) == nil)
            let receipt = try #require(await monitor.writeHistoryItem(note, ticket: latest, selection: fragment))
            #expect(receipt.isCurrent)
            #expect(board.string(forType: .string) == "582719")
            await store.waitForPendingChanges()
            #expect(store.items.map(\.id) == [other.id, note.id])
            #expect(await store.loadText(for: note) == "取票码 582719")
            #expect(await monitor.writeHistoryItem(note) != nil)
            #expect(board.string(forType: .string) == "取票码 582719")
            #expect(!receipt.isCurrent)
        }
    }

    @Test("Command-2 during search copies the full second text match, not the old second row",
          .enabled("Requires a writable named pasteboard") { await canWriteTestPasteboard() })
    func quickSlotAfterSearch() async throws {
        try await withMonitor { monitor, store, board in
            let original = String(repeating: "📄 report\n", count: 1_000) + "train ticket 582719"
            _ = try #require(store.addText(original))
            _ = try #require(store.addText("train ticket 900123"))
            _ = try #require(store.addText("https://example.org/train"))
            _ = try #require(store.addText("unrelated note"))
            let context = ClipboardSearchCommands.Context(
                query: "train", kind: .text, presentation: 1, revision: store.revision
            )
            var commands = ClipboardSearchCommands()
            let now = ContinuousClock.now
            try #require(commands.whileSearching(.selectQuickSlot(2), context: context, failed: false, now: now) == .refresh)
            _ = commands.whileSearching(.submitPrimary, context: context, failed: false, now: now)

            let ids = try await store.searchIDs(query: context.query)
            let result = ClipboardHistoryIndex(
                items: store.items, revision: store.revision, query: context.query, matches: Set(ids), kind: context.kind
            )
            let ready = now + .milliseconds(749)
            let pending = commands.take(for: context, canSubmit: !result.ids.isEmpty, now: ready)
            guard case .selectQuickSlot(let slot) = pending else {
                Issue.record("The quick-slot action was lost or replaced by Return")
                return
            }
            let id = try #require(result.id(forQuickSlot: slot))
            let item = try #require(store.items.first { $0.id == id })
            _ = try #require(await monitor.writeHistoryItem(item))
            #expect(board.string(forType: .string) == original)
            #expect(commands.take(for: context, canSubmit: true, now: ready) == nil)
        }
    }

    @Test("A late search cannot replace the selected match at the end of a long note",
          .enabled("Requires a writable named pasteboard") { await canWriteTestPasteboard() })
    func copyReaderMatch() async throws {
        try await withMonitor { monitor, store, board in
            let text = "Café\n" + String(repeating: "🥐 Menu\n", count: 1_000) + "末尾 ＣＡＦＥ"
            _ = try #require(store.addText(text))
            let summary = try #require(store.items.first)
            try #require(summary.isTextContentTruncated)
            let note = store.hydratedItem(summary)
            let document = try #require(ClipboardInlineText(completeItem: note))

            var search = ClipboardReaderSearch(query: "Menu")
            let old = search.request
            let oldResults = await ClipboardSearchHighlighter.readerMatches(of: old.query, in: document.text)
            search.update("cafe")
            let current = search.request
            let hits = await ClipboardSearchHighlighter.readerMatches(of: current.query, in: document.text)
            _ = search.finish(hits, for: current)
            _ = search.finish(oldResults, for: old)
            let last = search.step(by: -1)
            let selection = try #require(last.flatMap(document.selection))
            _ = try #require(await monitor.writeHistoryItem(note, selection: selection))
            #expect(board.string(forType: .string) == "ＣＡＦＥ")

            let first = search.step(by: 1)
            let wrapped = try #require(first.flatMap(document.selection))
            _ = try #require(await monitor.writeHistoryItem(note, selection: wrapped))
            #expect(board.string(forType: .string) == "Café")
            await store.waitForPendingChanges()
            #expect(store.items.count == 1)
            #expect(await store.loadText(for: summary) == text)
        }
    }

    @Test("Copying a file ignores its icon and name, but copying its path as plain text records it",
          .enabled("Requires a writable named pasteboard") { await canWriteTestPasteboard() })
    func fileAndPathCopies() async throws {
        try await withMonitor { monitor, store, board in
            let url = store.storageDirectoryURL.appendingPathComponent("notes 计划.txt")
            try Data("personal notes".utf8).write(to: url)
            let file = NSPasteboardItem()
            try #require(file.setString(url.absoluteString, forType: .fileURL))
            try #require(file.setString(url.lastPathComponent, forType: .string))
            try #require(file.setData(try samplePNG(), forType: .png))
            board.clearContents()
            try #require(board.writeObjects([file]))
            monitor.checkPasteboard()
            await store.waitForPendingChanges()
            #expect(store.items.isEmpty)
            #expect(board.string(forType: .fileURL) == url.absoluteString)

            board.clearContents()
            try #require(board.setString(url.path, forType: .string))
            monitor.checkPasteboard()
            await store.waitForPendingChanges()
            #expect(store.items.compactMap(\.textContent) == [url.path])
        }
    }

    @Test("A more recent external copy wins while a long history entry is loading",
          .enabled("Requires a writable named pasteboard") { await canWriteTestPasteboard() })
    func externalCopyDuringLoad() async throws {
        try await withMonitor { monitor, store, board in
            let body = String(repeating: "meeting notes\n", count: 1_000) + "end"
            _ = try #require(store.addText(body))
            let note = try #require(store.items.first)
            try #require(note.isTextContentTruncated)

            // Hold the FIFO ahead of the full-text read. This main-actor task
            // cannot replace the clipboard until writeHistoryItem suspends.
            let release = DispatchSemaphore(value: 0)
            store.enqueueImage(sourceAppName: nil, sourceAppBundleID: nil, prepare: {
                if release.wait(timeout: .now() + 5) == .timedOut { Issue.record("Writer stalled") }
                return nil
            }, completion: { _ in })
            let copy = Task { @MainActor in
                defer { release.signal() }
                board.clearContents()
                return board.setString("copied elsewhere", forType: .string)
            }
            let stale = await monitor.writeHistoryItem(note)
            try #require(await copy.value)
            #expect(stale == nil)
            #expect(board.string(forType: .string) == "copied elsewhere")

            // A deliberate retry must still deliver the complete note.
            _ = try #require(await monitor.writeHistoryItem(note))
            #expect(board.string(forType: .string) == body)
        }
    }

    @Test("Plain text copy rejects a QR-only image and transfers all OCR lines after recognition",
          .enabled("Requires a writable named pasteboard") { await canWriteTestPasteboard() })
    func copyRecognizedText() async throws {
        try await withMonitor { monitor, store, board in
            let png = try samplePNG()
            let image = try #require(store.addImage(pngData: png, width: 8, height: 8))
            let codes = ["https://example.org/ticket", "  seat 1\nseat 2  "]
            store.updateVisionMetadata(id: image.id, ocrText: "  \n ", qrCodes: codes)
            let pending = try #require(await monitor.writeHistoryItem(image))
            let qrOnly = try #require(store.items.first)
            #expect(await monitor.writeHistoryItem(qrOnly, plainText: true) == nil)
            #expect(pending.isCurrent)
            #expect(board.data(forType: .png) == png)

            let code = String(repeating: "    x    = 1\n\n", count: 500) + "        return x\n"
            store.updateVisionMetadata(id: image.id, ocrText: code, qrCodes: codes)
            let summary = try #require(store.items.first)
            try #require(summary.isOCRTextTruncated)
            store.releaseFullTextCache()
            let receipt = try #require(await monitor.writeHistoryItem(summary, plainText: true))
            #expect(!pending.isCurrent && receipt.isCurrent)
            #expect(board.string(forType: .string) == code)
            #expect(board.data(forType: .png) == nil)
            let indexed = try #require(store.items.first)
            try #require(monitor.writeText(indexed.qrCodePayload))
            #expect(board.string(forType: .string) == "https://example.org/ticket\n  seat 1\nseat 2  ")
            await store.waitForPendingChanges()
            #expect(await store.loadOCRText(for: indexed) == code)
        }
    }

    @Test("A newer intent supersedes capture and history loads before the board changes")
    func newestIntentWins() async throws {
        try await withMonitor { monitor, store, board in
            let note = try #require(store.addText("note"))
            let originalChange = board.changeCount
            let capture = monitor.beginCopy()
            let history = monitor.beginCopy()
            var callbackRan = false
            let result = monitor.enqueueImagePNG(Data([1]), width: 1, height: 1, ticket: capture) { _ in
                callbackRan = true
            }
            #expect(result == .superseded)
            #expect(monitor.isCurrent(history))
            let latest = monitor.beginCopy()
            let lateHistory = await monitor.writeHistoryItem(note, ticket: history)
            #expect(lateHistory == nil)
            #expect(monitor.isCurrent(latest))
            #expect(board.changeCount == originalChange)
            await store.waitForPendingChanges()
            #expect(!callbackRan)
            #expect(store.items.map(\.id) == [note.id])
            monitor.stop()
            #expect(!monitor.isCurrent(latest))
        }
    }

    @Test("Copying selected code from a pin preserves indentation and blank lines in history",
          .enabled("Requires a writable named pasteboard") { await canWriteTestPasteboard() })
    func codeWhitespace() async throws {
        try await withMonitor { monitor, store, board in
            let transcript = "start x = 1 return x end"
            let range = try #require(transcript.range(of: "x = 1 return x"))
            let code = "    x    = 1\n\n        return x"
            let selected = PinTextSelection.copyText(
                selected: String(transcript[range]), ranges: [range], in: transcript,
                formatted: "start\n    x    = 1\n\n        return x\nend"
            )
            try #require(monitor.writeText(selected))
            #expect(board.string(forType: .string) == code)
            await store.waitForPendingChanges()
            let saved = try #require(store.items.first)
            #expect(await store.loadText(for: saved) == code)
        }
    }

    @Test("An external copy wins even before the monitor polls",
          .enabled("Requires a writable named pasteboard") { await canWriteTestPasteboard() })
    func externalCopyWins() async throws {
        try await withMonitor { monitor, store, board in
            let note = try #require(store.addText("note"))
            let receipt = try #require(await monitor.writeHistoryItem(note))
            #expect(receipt.isCurrent)
            let capture = monitor.beginCopy()
            #expect(!receipt.isCurrent)
            board.clearContents()
            try #require(board.setString("other app", forType: .string))
            #expect(!monitor.isCurrent(capture))
            #expect(monitor.enqueueImagePNG(Data([1]), width: 1, height: 1, ticket: capture) == .superseded)
            #expect(board.string(forType: .string) == "other app")
            await store.waitForPendingChanges()
            #expect(store.items.map(\.id) == [note.id])
        }
    }
}
