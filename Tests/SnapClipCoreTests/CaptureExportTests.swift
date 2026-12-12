import CoreGraphics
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

    @Test("All four actions deliver the marked retina crop, including OCR",
          arguments: [CaptureAction.copy, .save, .pin, .ocr])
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
