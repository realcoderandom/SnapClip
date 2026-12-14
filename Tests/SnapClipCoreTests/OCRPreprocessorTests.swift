import CoreGraphics
import Foundation
import Testing
@testable import SnapClipCore

@Suite("OCR preprocessing")
struct OCRPreprocessorTests {
    // Integer-aligned strokes avoid font rasterization and language dependencies.
    private func sample(
        width: Int = 128, height: Int = 40, inkHeight: Int = 8,
        background: CGFloat = 0.85, ink: CGFloat = 0.70, striped: Bool = false
    ) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.genericGrayGamma2_2))
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        let bands = striped ? 4 : 1
        for i in 0..<bands {
            context.setFillColor(gray: background - CGFloat(i) * 0.04, alpha: 1)
            context.fill(CGRect(x: 0, y: i * height / bands, width: width, height: height / bands))
        }
        context.setFillColor(gray: ink, alpha: 1)
        for x in stride(from: 8, through: width - 8, by: 12) {
            context.fill(CGRect(x: x, y: (height - inkHeight) / 2, width: 6, height: inkHeight))
        }
        return try #require(context.makeImage())
    }

    @Test("Small faint strokes double in size and gain contrast without reversing polarity", arguments: [true, false])
    func enhance(dark: Bool) throws {
        let image = try sample(background: dark ? 0.15 : 0.85, ink: dark ? 0.30 : 0.70)
        let output = try #require(OCRPreprocessor.enhance(image, maxDimension: 256))
        try #require(output.width == 2 * image.width && output.height == 2 * image.height)
        try #require(output.bitsPerPixel == 8)
        let bytes = try #require(output.dataProvider?.data)
        let data = bytes as Data
        let row = output.height / 2 * output.bytesPerRow
        let contrast = Int(data[row + 22]) - Int(data[row + 4]) // Stroke center and left margin.
        #expect(dark ? contrast > 150 : contrast < -150)
    }

    @Test("Large lettering, solid fills, negligible contrast and varied backgrounds stay unchanged")
    func skipUnsuitableContent() throws {
        for image in try [
            sample(inkHeight: 24, background: 1, ink: 0),
            sample(ink: 0.85), sample(ink: 0.82), sample(striped: true)
        ] {
            #expect(OCRPreprocessor.enhance(image, maxDimension: 2560) == nil)
        }
    }

    @Test("Respect the requested output size, side lengths and pixel budget")
    func sizeLimits() throws {
        let image = try sample()
        #expect(OCRPreprocessor.enhance(image, maxDimension: 255) == nil)
        for image in try [sample(width: 1281), sample(height: 7, inkHeight: 5), sample(width: 1280, height: 782)] {
            #expect(OCRPreprocessor.enhance(image, maxDimension: 4096) == nil)
        }
    }
}
