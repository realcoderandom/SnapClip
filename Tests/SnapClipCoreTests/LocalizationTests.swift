import Foundation
import Testing
@testable import SnapClipCore

@Suite("SnapClip localization")
struct LocalizationTests {
    // The test runner is not an app bundle. Select one translation explicitly
    // without changing the process language or the user's preferences.
    private func strings(_ language: String) throws -> L10n {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/\(language).lproj")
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

    @Test("Menu titles, count forms and missing-key fallbacks are readable")
    func localizedMessages() throws {
        let en = try strings("en")
        let zh = try strings("zh-Hans")
        #expect(en.string("menu.recent", "") == "Recently Copied")
        #expect(zh.string("menu.recent", "") == "最近复制")
        #expect(en.string("clipboard.copyAndClose", "") == "Copy and Close")
        #expect(zh.string("clipboard.copyAndClose", "") == "复制并关闭")
        #expect(en.string("clipboard.copyAndKeepOpen", "") == "Copy and Keep Open")
        #expect(zh.string("clipboard.copyAndKeepOpen", "") == "复制并保留窗口")
        #expect(en.string("clipboard.clearUnpinned", "") == "Clear Unpinned Items…")
        #expect(zh.string("clipboard.clearUnpinned", "") == "清空未置顶记录…")
        for count: Int64 in [0, 1, 2] {
            let confirmation = count == 1 ? "Clear 1 unpinned item?" : "Clear \(count) unpinned items?"
            #expect(en.string("settings.confirmClear", "\(count)") == confirmation)
            #expect(zh.string("settings.confirmClear", "\(count)") == "清空 \(count) 条未置顶记录？")
            let expected = count == 1 ? "Deleted 1 item" : "Deleted \(count) items"
            #expect(en.string("history.deleted", "\(count)") == expected)
            #expect(zh.string("history.deleted", "\(count)") == "已删除 \(count) 条")
            #expect(en.string("exclusions.count", "\(count)") == (count == 1 ? "1 app" : "\(count) apps"))
            #expect(zh.string("exclusions.count", "\(count)") == "\(count) 个")
            #expect(en.string("clipboard.qrCount", "\(count)") == (count == 1 ? "1 QR code" : "\(count) QR codes"))
            #expect(zh.string("clipboard.qrCount", "\(count)") == "\(count) 个二维码")
        }
        let name = "新建 100%.png"
        #expect(en.string("test.missing", "已保存到 \(name)") == "已保存到 \(name)")
    }

    @Test("Clipboard history uses the full search label and whitespace between details", arguments: ["zh-Hans", "en"])
    func clipboardPresentation(language: String) throws {
        let local = try strings(language)
        let placeholder = local.string("clipboard.searchPlaceholder", "")
        #expect(placeholder == (language == "en" ? "Search clipboard history" : "搜索剪贴板历史"))
        #expect(placeholder == local.string("clipboard.searchLabel", ""))
        let app = "Notes", time = "10:00"
        let sourceTime = local.string("clipboard.sourceTime", "\(app)\(time)")
        let fields = sourceTime.split(whereSeparator: \.isWhitespace).map(String.init)
        #expect(fields == [app, time])
    }
}
