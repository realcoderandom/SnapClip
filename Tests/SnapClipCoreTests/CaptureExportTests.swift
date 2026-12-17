import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import SnapClipCore

@Suite("Screenshot export")
struct CaptureExportTests {
    private func request(_ action: CaptureAction) throws -> CaptureExportRequest {
        let context = try #require(CGContext(
            data: nil, width: 200, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 160))
        let image = try #require(context.makeImage())
        return CaptureExportRequest(
            action: action,
            displayImage: image,
            screenFrame: CGRect(x: -100, y: 50, width: 100, height: 80),
            selection: CGRect(x: 10, y: 20, width: 60, height: 40),
            annotations: [CaptureAnnotation(kind: .freehand(points: [CGPoint(x: 40, y: 40)], color: .blue, lineWidth: 10))]
        )
    }

    @Test("All actions deliver the marked retina crop, including both recognition modes",
          arguments: [CaptureAction.copy, .save, .pin, .ocr, .qrCode])
    func markedOutput(action: CaptureAction) async throws {
        let output = try await request(action).prepare()
        let image: CGImage
        switch output {
        case .copy(let data, let width, let height):
            #expect(action == .copy)
            #expect(width == 120 && height == 80)
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        case .save(let rendered):
            #expect(action == .save)
            image = rendered
        case .pin(let rendered, let rect):
            #expect(action == .pin)
            #expect(rect == CGRect(x: -90, y: 70, width: 60, height: 40))
            image = rendered
        case .ocr(let rendered):
            #expect(action == .ocr)
            image = rendered
        case .qrCode(let rendered):
            #expect(action == .qrCode)
            image = rendered
        }
        #expect(image.width == 120 && image.height == 80)
        let center = try #require(image.cropping(to: CGRect(x: 60, y: 40, width: 1, height: 1)))
        let pixel = try #require(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        pixel.draw(center, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = try #require(pixel.data).assumingMemoryBound(to: UInt8.self)
        #expect(bytes[0] < 80 && bytes[2] > 180)
    }

    @Test("Pins and recognition detach through half the display area and preserve every P3 pixel",
          arguments: [CaptureAction.ocr, .qrCode, .pin, .save], [15, 32, 33, 64])
    func unmarkedCropLifetime(action: CaptureAction, width: Int) async throws {
        let display = CGRect(x: 0, y: 0, width: 64, height: 32)
        let x = width == 64 ? 0 : 4
        let crop = CGRect(x: x, y: 0, width: width, height: 32)
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        var rgba = Data(capacity: 64 * 32 * 4)
        for row in 0..<32 {
            for column in 0..<64 {
                let alpha: UInt8 = row.isMultiple(of: 2) ? 128 : 255
                let pixel = [UInt8(column), UInt8(row), UInt8(column + row), alpha]
                rgba.append(contentsOf: row == 0 ? [0, 0, 0, 0] : pixel)
            }
        }
        weak var displayPixels: NSMutableData?

        func makeRequest() throws -> CaptureExportRequest {
            let pixels = NSMutableData(data: rgba)
            displayPixels = pixels
            let provider = try #require(CGDataProvider(
                dataInfo: Unmanaged.passRetained(pixels).toOpaque(), data: pixels.bytes, size: pixels.length
            ) { info, _, _ in
                Unmanaged<NSMutableData>.fromOpaque(info!).release()
            })
            let image = try #require(CGImage(
                width: 64, height: 32, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 64 * 4,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
            ))
            return CaptureExportRequest(
                action: action, displayImage: image, screenFrame: display, selection: crop, annotations: []
            )
        }

        let output = try await autoreleasepool { try makeRequest() }.prepare()
        let image: CGImage
        switch output {
        case .ocr(let result), .qrCode(let result), .pin(let result, _), .save(let result): image = result
        default:
            Issue.record("Unexpected export")
            return
        }
        let detached = width <= 32 && action != .save
        #expect((displayPixels == nil) == detached)
        try #require(image.width == Int(crop.width) && image.height == Int(crop.height))
        #expect(image.colorSpace == space)
        #expect(image.bitsPerComponent == 8 && image.alphaInfo == .premultipliedLast)
        if detached {
            let data = try #require(image.dataProvider?.data) as Data
            // A narrow crop can have trailing padding on every row.
            for row in 0..<image.height {
                let source = (row * 64 + x) * 4
                let target = row * image.bytesPerRow
                #expect(data[target..<(target + width * 4)] == rgba[source..<(source + width * 4)])
            }
        }
    }

    @Test("A narrow Retina pin keeps its full resolution and screen position beyond the Vision limit")
    func longPin() async throws {
        let width = VisionRecognitionService.defaultMaxAnalysisDimension + 128
        let context = try #require(CGContext(
            data: nil, width: width, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ))
        for row in 0..<64 {
            context.setFillColor(red: CGFloat(row) / 64, green: 0.3, blue: 0.7, alpha: 0.75)
            context.fill(CGRect(x: row, y: row, width: width - row, height: 1))
        }
        let image = try #require(context.makeImage())
        let frame = CGRect(x: -1500, y: 100, width: width / 2, height: 32)
        let crop = CGRect(x: 8.25, y: 6.25, width: CGFloat(width / 2 - 16), height: 8)
        let output = try await CaptureExportRequest(
            action: .pin, displayImage: image, screenFrame: frame, selection: crop, annotations: []
        ).prepare()
        guard case .pin(let pin, let rect) = output else {
            Issue.record("Expected a pin")
            return
        }
        // The window keeps point coordinates, but the pixel crop rounds outwards.
        #expect(rect == CGRect(x: -1491.75, y: 117.75, width: crop.width, height: 8))
        try #require(pin.width == width - 31 && pin.height == 17)
        try #require(pin.bitmapInfo == image.bitmapInfo && pin.bitsPerPixel == 32)
        let source = try #require(image.dataProvider?.data) as Data
        let result = try #require(pin.dataProvider?.data) as Data
        for row in 0..<pin.height {
            let start = (12 + row) * image.bytesPerRow + 16 * 4
            let target = row * pin.bytesPerRow
            #expect(result[target..<(target + pin.width * 4)] == source[start..<(start + pin.width * 4)])
        }
    }

    @Test("Cancellation before dispatch cannot publish an image")
    func cancelledExport() async throws {
        let job = try request(.copy)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await job.prepare()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
