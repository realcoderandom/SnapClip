import AppKit
import Foundation
import Testing
@testable import SnapClipCore

// Keep the byte-budget tests runnable even when macOS denies pasteboard service access.
@MainActor
private func canUseNamedImagePasteboard() -> Bool {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.clearContents()
    return board.setString("SnapClip test", forType: .string)
}

@Suite("Clipboard image backlog")
struct ClipboardImageBufferTests {
    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("Spilling preserves the bytes, bounds disk usage and leaves no named files")
    func spillAndRelease() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = Data(repeating: 42, count: 8192)
        let buffer = ClipboardImageBuffer(targetBytes: 0, hardLimit: data.count, fileLimit: data.count, directory: directory)
        var inputs: [ClipboardImageBuffer.Input] = []
        inputs.append(try #require(buffer.stage(data)))
        #expect(inputs[0].read() == data)
        #expect(buffer.stats.residentBytes == 0)
        #expect(buffer.stats.pendingFiles == 1)
        #expect(buffer.stats.pendingFileBytes == data.count)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        inputs.append(try #require(buffer.stage(data)))
        #expect(inputs[1].read() == data)
        #expect(buffer.stats.residentBytes == data.count)
        #expect(buffer.stage(data) == nil)
        #expect(buffer.stats.deferredCount == 1)
        #expect(buffer.stats.peakResidentBytes == data.count)
        inputs.removeAll()
        #expect(buffer.stats.residentBytes == 0)
        #expect(buffer.stats.pendingFiles == 0)
        #expect(buffer.stats.pendingFileBytes == 0)
    }

    @Test("One oversized image progresses even when the temporary directory is unavailable")
    func failedSpill() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let buffer = ClipboardImageBuffer(targetBytes: 4, hardLimit: 8, directory: missing)
        let data = Data(repeating: 7, count: 1024)
        var input = buffer.stage(data)
        #expect(input?.read() == data)
        #expect(buffer.stats.failedSpills == 1)
        #expect(buffer.stats.pendingFiles == 0)
        #expect(buffer.stats.residentBytes == data.count)
        #expect(!buffer.canAccept(1))
        input = nil
        #expect(buffer.canAccept(data.count))
        #expect(buffer.stats.residentBytes == 0)
    }

    @MainActor
    private func bitmap(width: Int) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: width, height: 10, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try #require(context.makeImage())
    }

    @Test("PNG, TIFF, invalid input and text share the same FIFO while the writer is busy")
    @MainActor
    func orderedIngestion() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let store = ClipboardStore(storageDirectory: directory)
        let buffer = ClipboardImageBuffer(targetBytes: 0, hardLimit: 1_048_576)
        let monitor = ClipboardMonitor(store: store, settings: AppSettings(), pasteboard: board, imageBuffer: buffer)
        let png = try #require(ScreenCaptureService().pngData(from: bitmap(width: 20)))
        let tiff = try #require(NSBitmapImageRep(cgImage: bitmap(width: 30)).representation(using: .tiff, properties: [:]))
        let resume = DispatchSemaphore(value: 0)
        store.enqueueImage(sourceAppName: nil, sourceAppBundleID: nil, prepare: {
            _ = resume.wait(timeout: .now() + 5)
            return nil
        }, completion: { _ in })

        func enqueue(_ png: Data?, _ tiff: Data? = nil) {
            let required = monitor.processPasteboardContent(
                types: [.png, .tiff], hasFileURLs: false, pngData: { png }, tiffData: { tiff },
                text: { nil }, sourceAppName: "Preview", sourceAppBundleID: nil
            )
            #expect(required == nil)
        }
        enqueue(png, tiff)
        store.enqueueText("first")
        enqueue(nil, tiff)
        enqueue(Data(repeating: 0, count: 80))
        store.enqueueText("second")
        enqueue(png)
        #expect(monitor.imageQueueStats.pendingFiles == 4)
        resume.signal()
        await store.waitForPendingChanges()
        #expect(store.items.map(\.kind) == [.image, .text, .image, .text])
        #expect(store.items.compactMap(\.imageWidth) == [20, 30])
        #expect(store.items.compactMap(\.textContent) == ["second", "first"])
        #expect(monitor.imageQueueStats.spilledCount == 4)
        #expect(monitor.imageQueueStats.pendingFiles == 0)
        #expect(monitor.imageQueueStats.residentBytes == 0)
    }

    @Test("A deferred pasteboard change is retried once capacity returns, without re-reading on each poll",
          .enabled("Requires a writable named pasteboard") { await canUseNamedImagePasteboard() })
    @MainActor
    func retryAfterPressure() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let store = ClipboardStore(storageDirectory: directory)
        let png = try #require(ScreenCaptureService().pngData(from: bitmap(width: 40)))
        let buffer = ClipboardImageBuffer(targetBytes: png.count, hardLimit: png.count)
        let monitor = ClipboardMonitor(store: store, settings: AppSettings(), pasteboard: board, imageBuffer: buffer)
        var active = buffer.stage(Data([1]))
        #expect(active != nil)
        board.clearContents()
        try #require(board.setData(png, forType: .png))
        for _ in 0..<3 { monitor.checkPasteboard() }
        #expect(monitor.imageQueueStats.deferredCount == 1)
        #expect(store.items.isEmpty)
        active = nil
        monitor.checkPasteboard()
        await store.waitForPendingChanges()
        #expect(store.items.compactMap(\.imageWidth) == [40])
        #expect(monitor.imageQueueStats.residentBytes == 0)
    }

    @Test("At capacity the active screenshot remains available and a replaced capture reports failure",
          .enabled("Requires a writable named pasteboard") { await canUseNamedImagePasteboard() })
    @MainActor
    func captureAtCapacity() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let store = ClipboardStore(storageDirectory: directory)
        let buffer = ClipboardImageBuffer(targetBytes: 1, hardLimit: 1)
        let monitor = ClipboardMonitor(store: store, settings: AppSettings(), pasteboard: board, imageBuffer: buffer)
        let first = try #require(ScreenCaptureService().pngData(from: bitmap(width: 20)))
        let second = try #require(ScreenCaptureService().pngData(from: bitmap(width: 30)))
        var active = buffer.stage(Data([1]))
        #expect(active != nil)
        let resume = DispatchSemaphore(value: 0)
        store.enqueueImage(sourceAppName: nil, sourceAppBundleID: nil, prepare: {
            _ = resume.wait(timeout: .now() + 5)
            return nil
        }, completion: { _ in })
        var results: [Int?] = []
        monitor.enqueueImagePNG(first, width: 20, height: 10) { results.append($0?.imageWidth) }
        monitor.enqueueImagePNG(second, width: 30, height: 10) { results.append($0?.imageWidth) }
        #expect(monitor.imageQueueStats.deferredCount == 2)
        #expect(monitor.imageQueueStats.residentBytes == 1)
        active = nil
        resume.signal()
        await store.waitForPendingChanges()
        #expect(results == [nil, 30])
        #expect(store.items.compactMap(\.imageWidth) == [30])
        #expect(monitor.imageQueueStats.residentBytes == 0)
    }
}
