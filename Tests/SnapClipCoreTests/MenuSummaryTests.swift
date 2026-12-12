import Testing
@testable import SnapClipCore

@Suite("Recent clipboard menu summaries")
struct MenuSummaryTests {
    private func item(_ text: String, kind: ClipboardContentKind = .text, truncated: Bool = false) -> ClipboardItem {
        ClipboardItem(kind: kind, textContent: text, isTextContentTruncated: truncated, contentHash: "example")
    }

    @Test("Plain text collapses whitespace without changing the original clipboard entry")
    func singleLine() {
        let text = "  设计稿\r\n\t准备好   了\u{2028}吗？  "
        let entry = item(text)
        #expect(entry.menuPreview.summary == "设计稿 准备好 了 吗？")
        #expect(entry.textContent == text)
        #expect(item(String(repeating: "字", count: 600)).menuPreview.summary == String(repeating: "字", count: 120) + "…")
        #expect(item("#fff", truncated: true).menuPreview.summary == "#fff…")
        #expect(item("#fff", truncated: true).menuPreview.color == nil)
    }

    @Test("Links keep the host and last path component without user info, query or fragment")
    func links() {
        let link = item("  https://user:password@example.org/r/roadmap/?id=42#private\n", kind: .link)
        #expect(link.menuPreview.summary == "example.org/…/roadmap")
        #expect(link.menuPreview.symbolName == "link")
        #expect(item("https://example.org?q=secret", kind: .link).menuPreview.summary == "example.org")
        #expect(item("https://example.org/a%20b", kind: .link).menuPreview.summary == "example.org/a b")
        #expect(item("https://example.org/a?q=part", kind: .link, truncated: true).menuPreview.summary == "example.org/a")
        #expect(item("https://example.org/part", kind: .link, truncated: true).menuPreview.summary == "example.org/…")
        #expect(item("https://username", kind: .link, truncated: true).menuPreview.summary == ClipboardContentKind.link.displayName)
    }

    @Test("Colors, contacts and paths can be shown using just the stored text")
    func traits() {
        #expect(item("#36A58B").menuPreview.color?.hexString == "#36A58B")
        #expect(item("rgba(255, 0, 0, 0.5)").menuPreview.color?.alpha == 0.5)
        #expect(item("studio@example.org").menuPreview.symbolName == "envelope")
        #expect(item("+86 138 0013 8000").menuPreview.symbolName == "phone")
        let path = item("file:///Users/person/Project/New%20File.md").menuPreview
        #expect(path.symbolName == "folder")
        #expect(path.summary == "…/Project/New File.md")
    }

    @Test("Source code displays its first nonempty line")
    func code() {
        let single = item("let menu = NSMenu()").menuPreview
        let multi = item("\n  func run() {\n    return 42\n}").menuPreview
        #expect(single.symbolName == "chevron.left.forwardslash.chevron.right")
        #expect(single.isCode && multi.isCode)
        #expect(single.summary == "let menu = NSMenu()")
        #expect(multi.symbolName == single.symbolName)
        #expect(multi.summary == "func run() {…")
    }

    @Test("Image summaries do not surface OCR text, QR payloads or backing filenames")
    func image() {
        var image = ClipboardItem(
            kind: .image, imageFileName: "private.png", imageWidth: 1440, imageHeight: 900,
            contentHash: "image", ocrText: "private text", detectedQRCodes: ["private link"]
        )
        #expect(image.menuPreview.summary == "\(image.kind.displayName) 1440 × 900")
        #expect(image.menuPreview.symbolName == "photo")
        image.imageWidth = nil
        #expect(image.menuPreview.summary == image.kind.displayName)
        #expect(image.menuDetailText("private text", truncated: false).isEmpty)
    }

    @Test("Hover details preserve formatting, use the expanded payload and mark incomplete text")
    func textDetails() {
        let entry = item("let", truncated: true)
        let source = "    let message = \"你好\"\n\tprint(message)"
        #expect(entry.menuDetailText(source, truncated: false) == source)
        #expect(entry.menuDetailText(source, truncated: true) == source + "…")
        let limit = String(repeating: "🌻", count: 1_000)
        #expect(entry.menuDetailText(limit, truncated: false) == limit)
        #expect(entry.menuDetailText(limit + "x", truncated: false) == limit + "…")
    }

    @Test("Link details preserve scheme, port and complete path while stripping private fields")
    func linkDetails() {
        let entry = item("https://user", kind: .link, truncated: true)
        let text = " https://user:password@example.org:8443/a/b/c%20d/?token=secret#private\n"
        let safe = "https://example.org:8443/a/b/c%20d/"
        #expect(entry.menuDetailText(text, truncated: false) == safe)
        #expect(entry.menuDetailText(text, truncated: true) == safe)
        #expect(entry.menuDetailText("https://example.org/a/b", truncated: true) == "https://example.org/a/b…")
        #expect(entry.menuDetailText("https://username", truncated: true) == entry.kind.displayName)
        #expect(entry.menuDetailText("https://user:password@", truncated: false) == entry.kind.displayName)
        #expect(entry.menuDetailText("malformed?token=secret", truncated: false) == entry.kind.displayName)
    }
}
