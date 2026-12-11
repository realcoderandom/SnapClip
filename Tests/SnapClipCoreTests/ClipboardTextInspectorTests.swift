import Foundation
import Testing
@testable import SnapClipCore

@Suite("ClipboardTextInspector & Undo Store")
@MainActor
struct ClipboardTextInspectorTests {
    @Test("Recognises hex and rgb/rgba colour strings")
    func parsesColors() throws {
        if case .color(let hex6) = ClipboardTextInspector.trait(for: "#3B82F6") {
            #expect(hex6.hexString == "#3B82F6")
            #expect(hex6.rgbString == "rgb(59, 130, 246)")
        } else {
            Issue.record("Expected 6-digit hex colour")
        }

        if case .color(let hex3) = ClipboardTextInspector.trait(for: "#0f8") {
            #expect(hex3.hexString == "#00FF88")
        } else {
            Issue.record("Expected 3-digit hex colour")
        }

        if case .color(let rgba) = ClipboardTextInspector.trait(for: "rgba(255, 0, 128, 0.5)") {
            #expect(rgba.red == 1)
            #expect(rgba.green == 0)
            #expect(abs(rgba.alpha - 0.5) < 0.001)
            #expect(rgba.hexString == "#FF008080")
        } else {
            Issue.record("Expected rgba colour")
        }

        #expect(ClipboardTextInspector.trait(for: "#GGGGGG") == .plain)
    }

    @Test("Classifies email, phone, file path, and code snippets")
    func classifiesTraits() {
        #expect(ClipboardTextInspector.trait(for: "hello@example.com") == .email("hello@example.com"))
        #expect(ClipboardTextInspector.trait(for: "+86 138-0013-8000") == .phone("+86 138-0013-8000"))
        #expect(ClipboardTextInspector.trait(for: "12345678") == .plain)

        let pathTrait = ClipboardTextInspector.trait(
            for: "/Users/demo/report.pdf",
            fileExists: { $0 == "/Users/demo/report.pdf" }
        )
        #expect(pathTrait == .filePath("/Users/demo/report.pdf"))

        let missingPathTrait = ClipboardTextInspector.trait(
            for: "/Users/demo/missing.pdf",
            fileExists: { _ in false }
        )
        #expect(missingPathTrait == .plain)

        let swiftCode = """
        import Foundation
        func greet(_ name: String) -> String {
            return "Hello, \\(name)"
        }
        """
        #expect(ClipboardTextInspector.trait(for: swiftCode) == .code)
        #expect(ClipboardTextInspector.fastTrait(for: swiftCode) == .code)
        #expect(ClipboardTextInspector.fastTrait(for: "/Users/demo/report.pdf") == .plain)
        #expect(ClipboardTextInspector.candidateFilePath(for: "/Users/demo/report.pdf") == "/Users/demo/report.pdf")
        #expect(ClipboardTextInspector.candidateFilePath(for: "plain text") == nil)
    }

    @Test("Highlights matches and builds centred snippets")
    func highlightsAndSnippets() {
        let ranges = ClipboardSearchHighlighter.matchRanges(of: "clip", in: "SnapClip clipboard clip")
        #expect(ranges.count == 3)

        let longText = String(repeating: "前面内容 ", count: 15) + "关键目标词在这里" + String(repeating: " 后面内容", count: 15)
        let snippet = ClipboardSearchHighlighter.snippet(in: longText, query: "关键目标词")
        #expect(snippet != nil)
        #expect(snippet?.text.hasPrefix("…") == true)
        #expect(snippet?.text.contains("关键目标词") == true)
        #expect(snippet?.matchRanges.count == 1)
    }

    @Test("Undoable removal keeps images until finalized and restores cleanly")
    func undoableRemovalAndRestore() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapClipUndoTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ClipboardStore(storageDirectory: dir, maxItems: 20)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let img = try #require(store.addImage(pngData: png, width: 100, height: 80))
        let pinned = try #require(store.addText("keep pinned"))
        store.togglePin(id: pinned.id)
        let text = try #require(store.addText("temporary note"))

        let imgURL = try #require(store.imageURL(for: img))
        #expect(FileManager.default.fileExists(atPath: imgURL.path))

        // Remove unpinned with undo support
        let removed = store.removeUnpinned()
        #expect(removed.count == 2)
        #expect(store.items.map(\.id) == [pinned.id])
        // Image file must still exist during undo window
        #expect(FileManager.default.fileExists(atPath: imgURL.path))

        // Restore brings items back in memory and SQLite
        store.restore(removed)
        #expect(store.items.count == 3)
        #expect(store.items.contains(where: { $0.id == img.id }))
        #expect(store.items.contains(where: { $0.id == text.id }))

        // Removing again and discarding cleans disk file
        let removedAgain = store.remove(ids: [img.id])
        store.discardImageFiles(of: removedAgain)
        #expect(!FileManager.default.fileExists(atPath: imgURL.path))
    }

    @Test("AppSettings persists return action, placement, and custom panel size")
    func settingsPersistence() throws {
        let suiteName = "SnapClipSettingsTest-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.clipboardReturnAction == .paste)
        #expect(settings.clipboardPanelPlacement == .screenCenter)
        #expect(settings.clipboardPanelSize == nil)

        settings.clipboardReturnAction = .copy
        settings.clipboardPanelPlacement = .nearMouse
        settings.clipboardPanelSize = CGSize(width: 900, height: 640)

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.clipboardReturnAction == .copy)
        #expect(reloaded.clipboardPanelPlacement == .nearMouse)
        #expect(reloaded.clipboardPanelSize == CGSize(width: 900, height: 640))
    }
}
