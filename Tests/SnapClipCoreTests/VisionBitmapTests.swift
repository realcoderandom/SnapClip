import CoreGraphics
import Foundation
import Testing
@testable import SnapClipCore

@Suite("Lossless Vision input")
struct VisionBitmapTests {
    @Test("Multi-strip transport preserves translucent pixels, color, orientation and an uneven last row",
          arguments: [true, false])
    func pixels(wideColor: Bool) throws {
        let space = try #require(CGColorSpace(name: wideColor ? CGColorSpace.displayP3 : CGColorSpace.sRGB))
        let flags = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let width = 157, height = 143
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: flags
        ))
        for y in 0..<height {
            context.setFillColor(red: CGFloat(y) / CGFloat(height), green: 0.35, blue: 0.9, alpha: 0.75)
            context.fill(CGRect(x: 0, y: y, width: width, height: 1))
        }
        let image = try #require(context.makeImage())
        let crop = try #require(image.cropping(to: CGRect(x: 9, y: 3, width: 139, height: 135)))
        let header = try VisionBitmap(crop)
        var pixels = Data()
        try header.sendPixels(of: crop) { pixels.append($0) }
        let decoded = try PropertyListDecoder().decode(VisionBitmap.self, from: PropertyListEncoder().encode(header))
        let copy = try decoded.makeImage(pixels as CFData)
        #expect(copy.width == 139 && copy.height == 135)
        #expect(copy.colorSpace == crop.colorSpace)
        #expect(copy.bitmapInfo == crop.bitmapInfo)
        #expect(copy.shouldInterpolate == crop.shouldInterpolate)
        let original = try #require(image.dataProvider?.data) as Data
        var expected = Data()
        for y in 3..<138 {
            let start = y * image.bytesPerRow + 9 * 4
            expected.append(original[start..<(start + 139 * 4)])
        }
        #expect(pixels == expected)
        #expect(throws: VisionRecognitionError.self) { try decoded.makeImage(Data() as CFData) }
    }

    @Test("Large screenshot export gives Vision the same pixels as its existing resize")
    func boundedExport() async throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try #require(CGContext(
            data: nil, width: 3200, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let frame = CGRect(x: 0, y: 0, width: 3200, height: 200)
        context.setFillColor(red: 0.4, green: 0.2, blue: 1, alpha: 1)
        context.fill(frame.insetBy(dx: 37, dy: 9))
        let image = try #require(context.makeImage())
        let output = try await CaptureExportRequest(
            action: .ocr, displayImage: image, screenFrame: frame, selection: frame, annotations: []
        ).prepare()
        guard case .ocr(let bounded) = output else {
            Issue.record("Expected an OCR image")
            return
        }
        let expected = VisionRecognitionService.downscaleIfNeeded(image, maxDimension: 2560)
        #expect(bounded.width == 2560 && bounded.height == 160)
        #expect(bounded.colorSpace == space)
        let header = try VisionBitmap(bounded)
        var pixels = Data()
        try header.sendPixels(of: bounded) { pixels.append($0) }
        let reference = try #require(expected.dataProvider?.data) as Data
        #expect(pixels == reference)
    }
}
