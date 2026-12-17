import CoreGraphics
import Foundation
import Testing
@testable import SnapClipCore

@Suite("OCR code whitespace")
struct OCRCodeLayoutTests {
    // One narrow stroke per character. The layout test is independent of the OCR
    // model, the system font and its language correction on different macOS versions.
    private func raster(_ code: String, dark: Bool = false) throws -> CGImage {
        let lines = code.components(separatedBy: "\n")
        let width = 480, height = lines.count * 24 + 20
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0
        ))
        context.setFillColor(gray: dark ? 0.1 : 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(gray: dark ? 0.9 : 0, alpha: 1)
        for (row, line) in lines.enumerated() {
            for (column, character) in line.enumerated() where !character.isWhitespace {
                context.fill(CGRect(x: 17 + 10 * column, y: height - 30 - 24 * row, width: 6, height: 14))
            }
        }
        return try #require(context.makeImage())
    }

    private func block(_ text: String, x: Int, y: Int) -> RecognizedTextBlock {
        let box = CGRect(x: x, y: y, width: text.count * 10, height: 14)
        return RecognizedTextBlock(
            text: text, confidence: 1, boundingBox: box.applying(CGAffineTransform(scaleX: 1 / 800, y: 1 / 400))
        )
    }

    @Test("Live Text recovers a split function header, nested indentation and two empty lines",
          arguments: [true, false])
    func liveCode(dark: Bool) async throws {
        let code = """
        def total(items):
            sum    = 0
            for item in items:
                sum += item.price


            return sum
        """
        let image = try raster(code, dark: dark)
        let transcript = "def\ntotal (items):\nsum = 0\nfor item in items:\nsum += item. price\nreturn sum"
        let formatted = try #require(await OCRCodeLayout.liveText(transcript, image: image))
        #expect(formatted == code)
        let range = try #require(transcript.range(of: "sum += item. price\nreturn sum"))
        #expect(PinTextSelection.copyText(
            selected: String(transcript[range]), ranges: [range], in: transcript, formatted: formatted
        ) == "        sum += item.price\n\n\n    return sum")
    }

    @Test("A flattened transcript is split only when all rows fit")
    func flattened() async throws {
        let code = "function main() {\n  return 42;\n}"
        let image = try raster(code)
        let text = "function main() { return 42; }"
        #expect(await OCRCodeLayout.liveText(text, image: image) == code)
        #expect(await OCRCodeLayout.liveText(text + " extra", image: image) == nil)
        #expect(await OCRCodeLayout.liveText(text.replacingOccurrences(of: "42", with: "4"), image: image) == nil)
    }

    @Test("Manual OCR groups out-of-order columns, keeps comments and estimates pitch without pixels")
    func positions() {
        let blocks = [
            block("# 备注", x: 300, y: 215), block("return x", x: 60, y: 168),
            block("def f():", x: 20, y: 240), block("= 42", x: 110, y: 216), block("x", x: 60, y: 216)
        ]
        let result = OCRCodeLayout.positionedText(blocks, pitch: nil, size: CGSize(width: 800, height: 400))
        #expect(result == "def f():\n    x    = 42               # 备注\n\n    return x")
    }

    @Test("Manual OCR refines spaces inside the bounding boxes and leaves OCR characters untouched")
    func fullRecognition() throws {
        let code = "func go() {\n  print(\"a   b\")\n}"
        let blocks = [block("func go () {", x: 20, y: 240),
                      block("print (\"a b\")", x: 40, y: 216), block("}", x: 20, y: 192)]
        #expect(try OCRCodeLayout.recognizedText(blocks, image: raster(code)) == code)
        #expect(blocks[1].text == "print (\"a b\")")
    }

    @Test("Insufficient geometry, mismatched words and non-code are left alone")
    func fallback() async throws {
        let image = try raster("let abc = 1")
        #expect(await OCRCodeLayout.liveText("let a bc = 1", image: image) == nil)
        #expect(await OCRCodeLayout.liveText("let abc = 1\nreturn abc", image: try raster("")) == nil)
        let labels = [block("Name:", x: 200, y: 120), block("Alice", x: 20, y: 220),
                      block("Email:", x: 20, y: 120), block("user@example.com", x: 100, y: 220)]
        #expect(OCRCodeLayout.recognizedText(labels, image: image) == "Name:\nAlice\nEmail:\nuser@example.com")
        let unknown = RecognizedTextBlock(text: "return f()", confidence: 1, boundingBox: .zero)
        #expect(OCRCodeLayout.positionedText([unknown], pitch: 10, size: CGSize(width: 480, height: 64)) == nil)
    }
}
