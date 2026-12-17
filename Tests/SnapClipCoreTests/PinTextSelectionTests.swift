import Foundation
import Testing
@testable import SnapClipCore

@Suite("Pin text selection")
struct PinTextSelectionTests {
    @Test("Selecting everything copies the complete layout")
    func fullSelection() {
        let source = "标题 甲 乙 第二段"
        let formatted = "标题\n    甲\t乙\n\n第二段"
        let whole = source.startIndex..<source.endIndex
        #expect(PinTextSelection.copyText(selected: source, ranges: [whole], in: source, formatted: formatted) == formatted)
        #expect(PinTextSelection.copyText(selected: source, ranges: [], in: source, formatted: formatted) == formatted)
    }

    @Test("The selected occurrence determines indentation even after a composed emoji", arguments: ["log(x)", " log(x)"])
    func repeatedLines(selected: String) throws {
        let source = "👩🏽‍💻 log(x) log(x) done"
        let formatted = "👩🏽‍💻\n  log(x)\n    log(x)\ndone"
        let second = try #require(source.range(of: selected, options: .backwards))
        #expect(PinTextSelection.copyText(
            selected: selected, ranges: [second], in: source, formatted: formatted
        ) == "    log(x)")
    }

    @Test("Partial selections keep interior line and column gaps without copying adjacent words")
    func multipleLines() throws {
        let source = "标题 甲 乙 下一行 结尾"
        let formatted = "标题\n  甲\t乙\n\n    下一行\n结尾"
        let range = try #require(source.range(of: "甲 乙 下一"))
        #expect(PinTextSelection.copyText(
            selected: "甲 乙\n下一", ranges: [range], in: source, formatted: formatted
        ) == "  甲\t乙\n\n    下一")
    }

    @Test("A word or line fragment gets no additional indentation", arguments: ["let", "let ", "value", "value = 1"])
    func fragments(selected: String) throws {
        let source = "start let value = 1 end"
        let range = try #require(source.range(of: selected))
        #expect(PinTextSelection.copyText(
            selected: selected, ranges: [range], in: source, formatted: "start\n    let value = 1\nend"
        ) == selected)
    }

    @Test("Unverified layouts, selections and indices fall back to the original selection")
    func fallback() throws {
        let source = "A B C D"
        let formatted = "A\n  B\tC\nD"
        let range = try #require(source.range(of: "B C"))
        let b = try #require(source.range(of: "B"))
        let c = try #require(source.range(of: "C"))
        let other = "A B C D E"
        func check(_ selected: String, _ ranges: [Range<String.Index>], _ layout: String) {
            #expect(PinTextSelection.copyText(
                selected: selected, ranges: ranges, in: source, formatted: layout
            ) == selected)
        }
        check("B C", [range], "A\n  B\tC\nE")
        check("B C", [range], "A\n  B\tC\nD!")
        check("B X", [range], formatted)
        check("B C", [], formatted)
        check("B C", [b, c], formatted)
        check(source, [other.startIndex..<other.endIndex], formatted)
    }
}
