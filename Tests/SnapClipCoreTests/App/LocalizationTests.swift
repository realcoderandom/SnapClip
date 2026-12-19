import Foundation
import Testing
@testable import SnapClipCore

@Suite("SnapClip localization")
struct LocalizationTests {
    // The test runner is not an app bundle. Select one translation explicitly
    // without changing the process language or the user's preferences.
    private func strings(_ language: String) throws -> L10n {
        var root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: root.appendingPathComponent("Package.swift").path) {
            let parent = root.deletingLastPathComponent()
            try #require(parent != root, "Could not locate the SnapClip package")
            root = parent
        }
        let folder = root.appendingPathComponent("Resources/\(language).lproj")
        return L10n(bundle: try #require(Bundle(url: folder)), locale: Locale(identifier: language))
    }

    @Test("Only placeholders and labels are translated", arguments: ["zh-Hans", "en"])
    func summaries(language: String) throws {
        let local = try strings(language)
        let english = language == "en"
        let image = ClipboardItem(
            kind: .image, imageWidth: 1440, imageHeight: 900,
            contentHash: "image", ocrText: "OCR 内容", detectedQRCodes: ["QR payload"]
        )
        #expect(image.previewTitle(using: local) == (english ? "Image (1440 × 900)" : "图片 (1440 × 900)"))
        #expect(image.menuPreview(using: local).summary == (english ? "Image 1440 × 900" : "图片 1440 × 900"))

        let link = ClipboardItem(kind: .link, textContent: "https://name@", contentHash: "link")
        let fallback = english ? "Link" : "链接"
        #expect(link.menuPreview(using: local).summary == fallback)
        #expect(link.menuDetailText("https://name", truncated: true, using: local) == fallback)

        let original = "menu.recent 100% 中文"
        var text = ClipboardItem(kind: .text, textContent: original, contentHash: "text")
        #expect(text.previewTitle(using: local) == original)
        #expect(text.menuPreview(using: local).summary == original)
        for empty in ["  \n", "\u{200B}"] {
            text.textContent = empty
            #expect(text.previewTitle(using: local) == (english ? "Empty Text" : "空文本"))
        }
    }

    @Test("Clear confirmation and undo feedback agree on the number of affected records")
    func deletionCounts() throws {
        let en = try strings("en")
        let zh = try strings("zh-Hans")
        for key: StaticString in ["settings.confirmClear", "history.deleted"] {
            let single = en.string(key, "\(1)").split { !$0.isLetter && !$0.isNumber }
            let multiple = en.string(key, "\(23)").split { !$0.isLetter && !$0.isNumber }
            #expect(single.contains("1") && single.contains("item"))
            #expect(multiple.contains("23") && multiple.contains("items"))
            #expect(zh.string(key, "\(23)").contains("23 条"))
        }
    }
}
