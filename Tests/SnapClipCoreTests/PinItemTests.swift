import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import SnapClipCore

@Suite("Pin image reuse")
struct PinItemTests {
    private func fixture(width: Int = 96) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try #require(CGContext(
            data: nil, width: width, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 0.9, green: 0.1, blue: 0.2, alpha: 0.7)
        context.fill(CGRect(x: 0, y: 8, width: width, height: 24))
        return try #require(context.makeImage())
    }

    @Test("Screenshot keeps the exact rendered pixels even beyond the manual OCR limit")
    func captureIdentity() throws {
        let captured = try fixture(width: VisionRecognitionService.defaultMaxAnalysisDimension + 1)
        let pin = PinItem(content: .cgImage(captured))
        #expect(pin.image === captured)
        #expect(!pin.needsNativePresentation)
        #expect(pin.canReuseImageForManualRecognition)
    }

    @Test("Copies of a history pin share one full-size image and keep original PNG bytes",
          arguments: [96, 2560, 2561])
    func sharedHistory(width: Int) throws {
        let original = try fixture(width: width)
        let data = try #require(ScreenCaptureService().pngData(from: original))
        let pin = PinItem(content: .image(data: data, pixelSize: .zero))
        let image = try #require(pin.image)
        let otherReference = pin
        #expect(otherReference.image === image)
        #expect(!pin.needsNativePresentation)
        #expect(pin.canReuseImageForManualRecognition == (width <= VisionRecognitionService.defaultMaxAnalysisDimension))
        #expect(image.width == width && image.height == original.height)
        #expect(image.colorSpace?.name == CGColorSpace.displayP3)
        #expect(image.bitsPerComponent == original.bitsPerComponent)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let reference = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.alphaInfo == reference.alphaInfo)
        let actualBytes = try #require(image.dataProvider?.data) as Data
        let expectedBytes = try #require(reference.dataProvider?.data) as Data
        for row in 0..<image.height {
            let start = row * image.bytesPerRow
            let expected = row * reference.bytesPerRow
            let count = image.width * image.bitsPerPixel / 8
            #expect(actualBytes[start..<(start + count)] == expectedBytes[expected..<(expected + count)])
        }
        guard case .image(let stored, _) = pin.content else {
            Issue.record("PNG payload lost")
            return
        }
        #expect(stored == data)
    }

    @Test("Corrupt history data and text have no analysis pixels")
    func invalidAndText() {
        let invalid = PinItem(content: .image(data: Data([7, 8, 9]), pixelSize: CGSize(width: 100, height: 40)))
        #expect(invalid.image == nil)
        #expect(invalid.needsNativePresentation)
        #expect(!invalid.canReuseImageForManualRecognition)
        let text = PinItem(content: .text("ordinary text"))
        #expect(text.image == nil)
        #expect(!text.canReuseImageForManualRecognition)
    }

    @Test("Orientation and multiple frames keep AppKit presentation", arguments: [1, 2])
    func nonstandardImages(frames: Int) throws {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.tiff" as CFString, frames, nil))
        let input = try fixture()
        let orientation: CGImagePropertyOrientation = frames == 1 ? .right : .up
        for _ in 0..<frames {
            CGImageDestinationAddImage(destination, input, [kCGImagePropertyOrientation: orientation.rawValue] as CFDictionary)
        }
        try #require(CGImageDestinationFinalize(destination))
        let item = PinItem(content: .image(data: data as Data, pixelSize: .zero))
        #expect(item.image != nil)
        #expect(item.imageOrientation == orientation)
        #expect(item.hasMultipleFrames == (frames > 1))
        #expect(item.needsNativePresentation)
        #expect(!item.canReuseImageForManualRecognition)
    }
}
