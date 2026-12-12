import AppKit
import Testing
@testable import SnapClipCore

@Suite("Screenshot copy ordering")
@MainActor
struct ClipboardCopyTicketTests {
    private func withMonitor(
        blockHistory: Bool = false,
        _ body: @MainActor (ClipboardMonitor, ClipboardStore, NSPasteboard) async throws -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        if blockHistory {
            // A regular file at the expected directory path forces only the history write to fail.
            try Data().write(to: directory.appendingPathComponent("Images"))
        }
        let store = ClipboardStore(storageDirectory: directory)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let settings = AppSettings(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        let monitor = ClipboardMonitor(store: store, settings: settings, pasteboard: board)
        try await body(monitor, store, board)
    }

    @Test("Publish result follows the named pasteboard independently of history", arguments: [false, true])
    func independentResults(blockHistory: Bool) async throws {
        try await withMonitor(blockHistory: blockHistory) { monitor, store, board in
            let context = try #require(CGContext(
                data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            let image = try #require(context.makeImage())
            let png = try #require(ScreenCaptureService().pngData(from: image))
            let ticket = monitor.beginCopy()
            var saved: [Bool] = []
            let result = monitor.enqueueImagePNG(png, width: 8, height: 8, ticket: ticket) {
                saved.append($0 != nil)
            }
            // Some test sandboxes deny named pasteboard writes. The result must match the actual board.
            let published = board.data(forType: .png) == png
            #expect(result == (published ? .written : .failed))
            #expect(!monitor.isCurrent(ticket))
            #expect(monitor.enqueueImagePNG(png, width: 8, height: 8, ticket: ticket) == .superseded)
            await store.waitForPendingChanges()
            #expect(saved == [!blockHistory])
            #expect(store.items.isEmpty == blockHistory)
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

    @Test("An external copy wins even before the monitor polls",
          .enabled("Requires a writable named pasteboard") { await canWriteNamedBoard() })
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

@MainActor
private func canWriteNamedBoard() -> Bool {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.clearContents()
    return board.setString("test", forType: .string)
}
