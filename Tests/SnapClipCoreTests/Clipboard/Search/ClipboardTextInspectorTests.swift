import Foundation
import Testing
@testable import SnapClipCore

@Suite("Clipboard text inspection and search")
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

    @Test("Fast classification preserves trimmed colours, contacts and the 64-character limit")
    func fastSingleLineTraits() {
        let red = ClipboardTextTrait.color(ClipboardColorValue(red: 1, green: 0, blue: 0))
        #expect(ClipboardTextInspector.fastTrait(for: " \tRGB(255, 0, 0)\n") == red)
        #expect(ClipboardTextInspector.fastTrait(for: "#f00") == red)
        let address = "MAILTO:hello@example.com"
        #expect(ClipboardTextInspector.fastTrait(for: " \(address) ") == .email(address))
        #expect(ClipboardTextInspector.fastTrait(for: " +86 138-0013-8000 ") == .phone("+86 138-0013-8000"))
        let email = String(repeating: "a", count: 52) + "@example.com"
        #expect(ClipboardTextInspector.fastTrait(for: email) == .email(email))
        #expect(ClipboardTextInspector.fastTrait(for: "a" + email) == .plain)
    }

    @Test("Path candidates require a supported prefix and at most 1024 characters on one line")
    func pathCandidates() {
        let url = " \nfile:///tmp/My%20Report.pdf\t"
        #expect(ClipboardTextInspector.fastTrait(for: url) == .plain)
        #expect(ClipboardTextInspector.candidateFilePath(for: url) == "/tmp/My Report.pdf")
        #expect(ClipboardTextInspector.candidateFilePath(for: " ~/test ") == ("~/test" as NSString).expandingTildeInPath)
        #expect(ClipboardTextInspector.candidateFilePath(for: "relative/path") == nil)
        #expect(ClipboardTextInspector.candidateFilePath(for: "/") == nil)
        #expect(ClipboardTextInspector.candidateFilePath(for: "/tmp/a\u{2028}b") == nil)
        let path = "/" + String(repeating: "图", count: 1023)
        #expect(ClipboardTextInspector.candidateFilePath(for: path) == path)
        #expect(ClipboardTextInspector.candidateFilePath(for: path + "片") == nil)
    }

    @Test("Code scoring needs two nonempty lines within the sample")
    func codeLineBoundaries() {
        let line = "func greeting() { return 42; }"
        #expect(!ClipboardTextInspector.looksLikeCode(line))
        #expect(!ClipboardTextInspector.looksLikeCode("\n\(line)\n\n"))
        #expect(ClipboardTextInspector.fastTrait(for: "let answer = 42\n\nreturn answer;") == .code)
        let longLine = String(repeating: "x", count: 16_384)
        #expect(!ClipboardTextInspector.looksLikeCode(longLine + "\nreturn answer;"))
    }

    @Test("Reader search returns every UTF-16 match without changing the list's highlight budget")
    func readerFindsAllOccurrences() async {
        let prefix = String(repeating: "📎前", count: 30_000)
        let text = prefix + String(repeating: "👩‍💻目标", count: 32)
        let ranges = await ClipboardSearchHighlighter.readerMatches(of: "  目标\n", in: text)
        let expected = (0..<32).map { NSRange(location: 90_005 + 7 * $0, length: 2) }
        #expect(ranges == expected)
        let list = ClipboardSearchHighlighter.matchRanges(of: "目标", in: text)
        #expect(list == Array(expected.prefix(16)))
    }

    @Test("Reader search uses literal, non-overlapping matches and the same folding as list search")
    func readerMatchOptions() async {
        let text = "Café ＣＡＦＥ cafe\u{301}"
        let query = "\tCafe "
        let hits = await ClipboardSearchHighlighter.readerMatches(of: query, in: text)
        #expect(hits.count == 3)
        #expect(hits.map { (text as NSString).substring(with: $0) } == ["Café", "ＣＡＦＥ", "cafe\u{301}"])
        let pairs = await ClipboardSearchHighlighter.readerMatches(of: "..", in: ".....")
        #expect(pairs == [NSRange(location: 0, length: 2), NSRange(location: 2, length: 2)])
        #expect(await ClipboardSearchHighlighter.readerMatches(of: " \n ", in: text).isEmpty)
        #expect(await ClipboardSearchHighlighter.readerMatches(of: "missing", in: text).isEmpty)
    }

    @Test("Returning to an earlier query or opening a different note never revives old matches")
    func readerSearchOrder() async {
        var find = ClipboardReaderSearch(query: "gate")
        let first = find.request
        let hits = await ClipboardSearchHighlighter.readerMatches(of: "gate", in: "🚆 gate 3")
        find.update("time")
        find.update("gate")
        #expect(find.finish(hits, for: first) == nil)
        var other = ClipboardReaderSearch(query: "gate")
        #expect(other.finish(hits, for: find.request) == nil)
        #expect(other.isPending && other.matches.isEmpty)
        find.update("")
        #expect(!find.isPending && find.step(by: 1) == nil)
    }

    @Test("Cancellation while a reader search is running prevents its result from being displayed")
    func readerCancelsInFlight() async {
        let gate = AsyncStream<Void>.makeStream()
        let began = AsyncStream<Void>.makeStream()
        let task = Task {
            var find = ClipboardReaderSearch(query: "doc")
            let request = find.request
            began.continuation.finish()
            for await _ in gate.stream {}
            // A non-cooperative search may still return a complete result.
            _ = find.finish([NSRange(location: 0, length: 3)], for: request)
            return find.matches
        }
        for await _ in began.stream {}
        task.cancel()
        gate.continuation.finish()
        #expect(await task.value.isEmpty)
    }

    @Test("Cancelling reader search discards its results and leaves the next query independent")
    func readerSearchCancellation() async {
        let text = String(repeating: "灯塔", count: 20_000) + "片尾"
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await ClipboardSearchHighlighter.readerMatches(of: "灯塔", in: text)
        }
        #expect(await cancelled.value.isEmpty)
        let next = await ClipboardSearchHighlighter.readerMatches(of: "片尾", in: text)
        #expect(next == [NSRange(location: 40_000, length: 2)])
    }
}
