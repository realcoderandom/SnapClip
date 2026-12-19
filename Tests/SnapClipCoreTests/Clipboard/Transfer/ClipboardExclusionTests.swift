import AppKit
import Testing
@testable import SnapClipCore

@Suite("Clipboard application exclusions")
@MainActor
struct ClipboardExclusionTests {
    private let excluded = ClipboardSourceApp(bundleID: "org.example.Private", name: "Private")!
    private let allowed = ClipboardSourceApp(bundleID: "org.example.Editor", name: "Editor")!

    private final class Foreground {
        var app: ClipboardSourceApp?
    }

    private func withMonitor(
        buffer: ClipboardImageBuffer = ClipboardImageBuffer(),
        _ body: @MainActor (ClipboardMonitor, ClipboardStore, AppSettings, NSPasteboard, Foreground) async throws -> Void
    ) async throws {
        let name = "SnapClipTests.Exclusions.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory)
        let settings = AppSettings(defaults: defaults)
        settings.pollingIntervalSeconds = 60
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let front = Foreground()
        front.app = allowed
        let monitor = ClipboardMonitor(store: store, settings: settings, pasteboard: board, imageBuffer: buffer) {
            (front.app?.name, front.app?.bundleID)
        }
        monitor.start()
        defer { monitor.stop() }
        try await body(monitor, store, settings, board, front)
        await store.waitForPendingChanges()
    }

    @Test("Rules persist in order by exact, case-insensitive bundle ID, independently of sensitive types")
    func persistence() throws {
        let name = "SnapClipTests.Exclusions.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.excludedClipboardApps.isEmpty)
        settings.ignoreConcealedPasteboard = false
        let renamed = try #require(ClipboardSourceApp(bundleID: excluded.id, name: "Renamed"))
        let sameName = try #require(ClipboardSourceApp(bundleID: "org.example.Other", name: excluded.name))
        settings.excludeClipboardApps([excluded, renamed, sameName])
        settings.excludeClipboardApps([renamed])
        let restored = AppSettings(defaults: defaults)
        #expect(restored.excludedClipboardApps == [excluded, sameName])
        #expect(restored.excludesClipboardApp("ORG.EXAMPLE.PRIVATE"))
        #expect(!restored.excludesClipboardApp("org.example.Private.helper"))
        #expect(!restored.excludesClipboardApp(nil))
        #expect(!restored.ignoreConcealedPasteboard)
        restored.removeClipboardExclusion(renamed)
        #expect(AppSettings(defaults: defaults).excludedClipboardApps == [sameName])
    }

    @Test("Unknown, invalid and internal sources cannot become rules")
    func invalidSources() {
        for id in [nil, "", " ", "not an ID", "com.snapclip.app", "COM.SNAPCLIP.APP", "org..bad"] as [String?] {
            #expect(ClipboardSourceApp(bundleID: id, name: "Test") == nil)
        }
        #expect(ClipboardSourceApp(bundleID: allowed.id, name: "  ") == nil)
        let internalItem = ClipboardItem(kind: .text, sourceAppName: "SnapClip",
                                         sourceAppBundleID: allowed.id, contentHash: "old")
        #expect(ClipboardSourceApp(sourceOf: internalItem) == nil)
    }

    @Test("Deduplication never joins conflicting names and IDs into an exclusion target")
    func partialMetadata() async throws {
        try await withMonitor { _, store, _, _, _ in
            _ = store.addText("one", sourceAppName: excluded.name)
            _ = store.addText("two", sourceAppBundleID: excluded.bundleID)
            for text in ["one", "two"] {
                let mismatch = try #require(store.addText(text, sourceAppName: allowed.name, sourceAppBundleID: allowed.bundleID))
                #expect(ClipboardSourceApp(sourceOf: mismatch) == nil)
                let match = try #require(store.addText(text, sourceAppName: excluded.name, sourceAppBundleID: excluded.bundleID))
                #expect(ClipboardSourceApp(sourceOf: match) == excluded)
            }
        }
    }

    @Test("Excluded foreground and declared sources skip all payload reads and preserve existing items")
    func noPayloadReads() async throws {
        try await withMonitor { monitor, store, settings, _, _ in
            _ = store.addText("prior", sourceAppName: excluded.name, sourceAppBundleID: excluded.bundleID)
            _ = store.addText("other")
            let snapshot = store.items
            let revision = store.revision
            monitor.excludeClipboardApps([excluded])
            var reads = 0
            var images = 0
            monitor.onNewImageItem = { _ in images += 1 }
            func files() -> Bool { reads += 1; return false }
            func bytes() -> Data? { reads += 1; return nil }
            for filter in [true, false] {
                settings.ignoreConcealedPasteboard = filter
                for (source, marker) in [(excluded, allowed), (allowed, excluded)] {
                    let result = monitor.processPasteboardContent(
                        types: [.fileURL, .string, .png, .tiff], hasFileURLs: files(),
                        pngData: bytes, tiffData: bytes, text: { reads += 1; return "prior" },
                        sourceAppName: source.name, sourceAppBundleID: source.bundleID, declaredSource: marker.id
                    )
                    #expect(result == nil)
                }
            }
            await store.waitForPendingChanges()
            #expect(reads == 0)
            #expect(images == 0)
            #expect(monitor.imageQueueStats.peakResidentBytes == 0)
            #expect(store.items == snapshot)
            #expect(store.revision == revision)
        }
    }

    @Test("Other apps, unknown sources, sensitive markers and mid-read replacements remain independent")
    func independentFilters() async throws {
        try await withMonitor { monitor, store, settings, _, _ in
            monitor.excludeClipboardApps([excluded])
            let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
            @MainActor func copy(_ value: String, from app: ClipboardSourceApp?, sensitive: Bool = false, replaced: Bool = false) {
                var current = true
                monitor.processPasteboardContent(
                    types: sensitive ? [.string, concealed] : [.string], hasFileURLs: false, pngData: { nil },
                    text: { current = !replaced; return value }, sourceAppName: app?.name,
                    sourceAppBundleID: app?.bundleID, isCurrent: { current }
                )
            }
            copy("unknown", from: nil)
            copy("link", from: allowed)
            copy("race", from: allowed, replaced: true)
            copy("hidden", from: allowed, sensitive: true)
            settings.ignoreConcealedPasteboard = false
            copy("still excluded", from: excluded, sensitive: true)
            copy("visible", from: allowed, sensitive: true)
            monitor.resumeClipboardRecording(for: excluded)
            settings.ignoreConcealedPasteboard = true
            copy("still hidden", from: excluded, sensitive: true)
            await store.waitForPendingChanges()
            #expect(store.items.compactMap(\.textContent) == ["visible", "link", "unknown"])
        }
    }

    @Test("A marked copy remains pasteable without entering history or triggering the image callback",
          .enabled("Requires a writable named pasteboard") { await canWriteTestPasteboard() })
    func protectedCopies() async throws {
        try await withMonitor { monitor, store, settings, board, _ in
            let image = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 40, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0
            ))
            let png = try #require(image.representation(using: .png, properties: [:]))
            var offered: [UUID] = []
            monitor.onNewImageItem = { offered.append($0.id) }

            for marker in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                           "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"] {
                let item = NSPasteboardItem()
                try #require(item.setString("private note", forType: .string))
                try #require(item.setData(png, forType: .png))
                try #require(item.setData(Data(), forType: .init(marker)))
                board.clearContents()
                try #require(board.writeObjects([item]))
                monitor.checkPasteboard()
                #expect(board.string(forType: .string) == "private note")
                #expect(board.data(forType: .png) == png)
            }
            settings.ignoreConcealedPasteboard = false
            monitor.checkPasteboard()
            await store.waitForPendingChanges()
            #expect(offered.isEmpty)
            #expect(store.items.isEmpty)

            // The same PNG without a marker must still be offered for indexing.
            settings.ignoreConcealedPasteboard = true
            board.clearContents()
            try #require(board.setData(png, forType: .png))
            monitor.checkPasteboard()
            await store.waitForPendingChanges()
            let reopened = ClipboardStore(storageDirectory: store.storageDirectoryURL)
            let saved = try #require(reopened.items.first)
            #expect(saved.imageWidth == 40 && saved.imageHeight == 40)
            #expect(offered == [saved.id])
            #expect(reopened.items.count == 1)
            #expect(await reopened.loadImageData(for: saved) == png)
        }
    }

    @Test("Excluded copies remain available to paste, without replay after resuming recording or restarting",
          .enabled("Requires a writable named pasteboard") { await canWriteTestPasteboard() })
    func foregroundCopies() async throws {
        try await withMonitor { monitor, store, _, board, front in
            monitor.excludeClipboardApps([excluded])
            front.app = excluded
            for value in ["private text", "https://example.org/"] {
                board.clearContents()
                try #require(board.setString(value, forType: .string))
                let change = board.changeCount
                monitor.checkPasteboard()
                #expect(board.changeCount == change)
                #expect(board.string(forType: .string) == value)
            }
            front.app = allowed
            monitor.checkPasteboard()
            monitor.resumeClipboardRecording(for: excluded)
            monitor.checkPasteboard()
            monitor.stop()
            monitor.start()
            monitor.checkPasteboard()
            await store.waitForPendingChanges()
            #expect(store.items.isEmpty)
            front.app = excluded
            board.clearContents()
            try #require(board.setString("https://example.org/", forType: .string))
            monitor.checkPasteboard()
            await store.waitForPendingChanges()
            #expect(store.items.map(\.kind) == [.link])
            #expect(store.items.first?.sourceAppBundleID == excluded.bundleID)
        }
    }

    @Test("Polling, deactivation and resuming consume only the excluded version",
          .enabled("Requires a writable named pasteboard") { await canWriteTestPasteboard() })
    func switchingApps() async throws {
        try await withMonitor { monitor, store, _, board, front in
            func copy(_ value: String) throws {
                board.clearContents()
                try #require(board.setString(value, forType: .string))
            }
            monitor.excludeClipboardApps([excluded])
            front.app = excluded
            try copy("switched before poll")
            let version = board.changeCount
            monitor.applicationDidDeactivate(excluded.bundleID)
            front.app = allowed
            monitor.checkPasteboard()
            #expect(board.changeCount == version)
            #expect(board.string(forType: .string) == "switched before poll")
            try copy("first after switch")
            monitor.checkPasteboard()
            front.app = excluded
            monitor.checkPasteboard()
            try copy("poll before notification")
            front.app = allowed
            monitor.checkPasteboard()
            monitor.applicationDidDeactivate(excluded.bundleID)
            front.app = excluded
            monitor.checkPasteboard()
            monitor.applicationDidDeactivate(excluded.bundleID)
            front.app = allowed
            try copy("no change at switch")
            monitor.checkPasteboard()
            try copy("declared")
            try #require(board.setString(excluded.bundleID, forType: .init("org.nspasteboard.source")))
            monitor.checkPasteboard()
            front.app = excluded
            try copy("before resume")
            monitor.resumeClipboardRecording(for: excluded)
            monitor.checkPasteboard()
            try copy("after resume")
            monitor.checkPasteboard()
            monitor.excludeClipboardApps([excluded])
            try #require(monitor.writeText("explicit SnapClip copy"))
            monitor.checkPasteboard()
            await store.waitForPendingChanges()
            #expect(store.items.compactMap(\.textContent) == [
                "explicit SnapClip copy", "after resume", "no change at switch", "first after switch"
            ])
        }
    }

    @Test("Deferred images retain their original source and respect changes to the list",
          .enabled("Requires a writable named pasteboard") { await canWriteTestPasteboard() },
          arguments: [false, true])
    func deferredCopy(excludeOriginal: Bool) async throws {
        let buffer = ClipboardImageBuffer(targetBytes: 1, hardLimit: 1)
        try await withMonitor(buffer: buffer) { monitor, store, _, board, front in
            let context = try #require(CGContext(
                data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            let image = try #require(context.makeImage())
            let png = try #require(ScreenCaptureService().pngData(from: image))
            var block = buffer.stage(Data([1]))
            #expect(block != nil)
            monitor.excludeClipboardApps([excluded])
            board.clearContents()
            try #require(board.setData(png, forType: .png))
            monitor.checkPasteboard()
            #expect(store.items.isEmpty)
            front.app = excluded
            monitor.applicationDidDeactivate(excluded.bundleID)
            if excludeOriginal {
                monitor.excludeClipboardApps([allowed])
                monitor.resumeClipboardRecording(for: allowed)
            }
            block = nil
            monitor.checkPasteboard()
            await store.waitForPendingChanges()
            #expect(store.items.count == (excludeOriginal ? 0 : 1))
            if !excludeOriginal { #expect(store.items.first?.sourceAppBundleID == allowed.bundleID) }
        }
    }
}
