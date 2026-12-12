import AppKit
import Testing
@testable import SnapClipCore

@Suite("Clipboard permission fallback")
struct ClipboardPermissionTests {
    @Test("Only recognized text enables the plain text action on an image")
    func plainTextAvailability() {
        var image = ClipboardItem(kind: .image, contentHash: "image", detectedQRCodes: ["https://example.com"])
        #expect(!image.canSubmitText)
        image.ocrText = "  \n "
        #expect(!image.canSubmitText)
        image.ocrText = "识别结果"
        #expect(image.canSubmitText)
        #expect(ClipboardItem(kind: .text, textContent: "example", contentHash: "text").canSubmitText)
        #expect(ClipboardItem(kind: .link, textContent: "https://example.com", contentHash: "url").canSubmitText)
    }

    @Test("Paste needs both accessibility and a target, including the alternate action")
    func effectiveActions() {
        for screenRecording in [false, true] {
            let denied = PermissionStatus(screenRecording: screenRecording, accessibility: false)
            let granted = PermissionStatus(screenRecording: screenRecording, accessibility: true)
            for preference in ClipboardReturnAction.allCases {
                #expect(denied.clipboardAction(preference) == .copy)
                #expect(denied.clipboardAction(preference, alternate: true) == .copy)
                #expect(granted.clipboardAction(preference) == preference)
                #expect(granted.clipboardAction(preference, alternate: true) == preference.alternate)
                #expect(granted.clipboardAction(preference, hasTarget: false) == .copy)
                #expect(granted.clipboardAction(preference, alternate: true, hasTarget: false) == .copy)
            }
        }
    }

    @Test("A text-only command cannot send an image, and a newer copy invalidates the pending paste",
          .enabled("Requires a writable named pasteboard") { await canWriteTestPasteboard() })
    @MainActor
    func pendingPaste() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let store = ClipboardStore(storageDirectory: directory)
        let monitor = ClipboardMonitor(store: store, settings: AppSettings(), pasteboard: board)
        let image = try #require(store.addImage(pngData: Data([1]), width: 1, height: 1))
        let text = try #require(store.addText("first"))
        let initial = await monitor.writeHistoryItem(text)
        let write = try #require(initial)
        #expect(write.isCurrent)
        let unavailable = await monitor.copyItemToPasteboardAsync(image, plainText: true)
        #expect(!unavailable)
        #expect(write.isCurrent)
        #expect(board.string(forType: .string) == "first")

        store.updateVisionMetadata(id: image.id, ocrText: "recognized", qrCodes: [])
        let recognized = try #require(store.items.first { $0.id == image.id })
        let next = await monitor.writeHistoryItem(recognized, plainText: true)
        let ocrWrite = try #require(next)
        #expect(!write.isCurrent)
        #expect(ocrWrite.isCurrent)
        #expect(board.string(forType: .string) == "recognized")
        board.clearContents()
        #expect(!ocrWrite.isCurrent)
    }
}

@MainActor
private func canWriteTestPasteboard() -> Bool {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.clearContents()
    return board.setString("SnapClip test", forType: .string)
}
