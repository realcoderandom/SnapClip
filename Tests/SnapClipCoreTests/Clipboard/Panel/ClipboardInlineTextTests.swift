import Foundation
import Testing
@testable import SnapClipCore

@Suite("Clipboard history inline selection")
struct ClipboardInlineTextTests {
    private func item(_ text: String) -> ClipboardItem {
        ClipboardItem(kind: .text, textContent: text, contentHash: "sample")
    }

    @Test("Only a verbatim single-line title can stand in for the entire record")
    func eligibility() {
        let short = item("取票码 582719")
        #expect(ClipboardInlineText(item: short, title: short.previewTitle, trait: .plain) != nil)
        #expect(ClipboardInlineText(item: short, title: "582719", trait: .plain) == nil)
        for raw in ["", " a", "a ", "a\nb", "a\rb", "a\tb", String(repeating: "中", count: 121)] {
            let original = item(raw)
            #expect(ClipboardInlineText(item: original, title: original.previewTitle, trait: .plain) == nil)
        }
        var prefix = short
        prefix.isTextContentTruncated = true
        #expect(ClipboardInlineText(item: prefix, title: prefix.previewTitle, trait: .plain) == nil)
        for kind in [ClipboardContentKind.image, .link] {
            let other = ClipboardItem(kind: kind, textContent: "x", contentHash: "other")
            #expect(ClipboardInlineText(item: other, title: "x", trait: .plain) == nil)
        }
        let color = item("#123456")
        #expect(ClipboardInlineText(item: color, title: color.previewTitle, trait: .color(.init(red: 0, green: 0, blue: 0))) == nil)
    }

    @Test("A reader selection uses the full document and cannot be applied to its list prefix")
    func readerSelection() throws {
        let tail = "末尾👩🏽‍💻\n\t缩进"
        let text = String(repeating: "正文\n", count: 1_000) + tail
        let original = item(text)
        let prefix = original.compactedForMemory()
        #expect(ClipboardInlineText(completeItem: prefix) == nil)
        let source = try #require(ClipboardInlineText(completeItem: original))
        let selection = try #require(source.selection((text as NSString).range(of: tail)))
        #expect(selection.value(for: original) == tail)
        #expect(selection.value(for: prefix) == nil)
    }

    @Test("AppKit ranges are UTF-16, cannot split a grapheme or follow a different item")
    func selection() throws {
        let text = "👩🏽‍💻 Café  票号 582719"
        let original = item(text)
        let line = try #require(ClipboardInlineText(item: original, title: text, trait: .plain))
        let range = (text as NSString).range(of: "  票号 582719")
        let selection = try #require(line.selection(range))
        #expect(selection.value(for: original) == "  票号 582719")
        #expect(line.entireSelection.value(for: original) == text)
        #expect(selection.value(for: item(text)) == nil)
        var changed = original
        changed.textContent = text.decomposedStringWithCanonicalMapping
        #expect(selection.value(for: changed) == nil)
        #expect(line.selection(NSRange(location: NSNotFound, length: 0)) == nil)
        #expect(line.selection(NSRange(location: 0, length: 0)) == nil)
        #expect(line.selection(NSRange(location: 0, length: 1)) == nil)
        #expect(line.selection(NSRange(location: 0, length: 2)) == nil)
        #expect(line.selection(NSRange(location: 2, length: Int.max)) == nil)
    }
}
