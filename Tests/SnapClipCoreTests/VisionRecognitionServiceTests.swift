import AppKit
import CoreGraphics
import CoreImage
import Testing
@testable import SnapClipCore

@Suite("VisionRecognitionService")
struct VisionRecognitionServiceTests {
    private let service = VisionRecognitionService()

    @Test("Detects QR code payload on-device")
    func detectsQRCode() async throws {
        let expected = "https://snapclip.local/demo-qr"
        let qrImage = try #require(makeQRCodeImage(payload: expected))

        let result = try await service.analyze(cgImage: qrImage)
        #expect(result.barcodes.contains(where: { $0.payload == expected }))
    }

    @Test("Recognizes printed text on-device")
    func recognizesText() async throws {
        let textImage = try #require(makeTextImage("SnapClip OCR 2026"))

        let result = try await service.analyze(cgImage: textImage)
        #expect(result.fullText.localizedCaseInsensitiveContains("SnapClip"))
    }

    private func makeQRCodeImage(payload: String) -> CGImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(payload.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }

        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let paddedExtent = scaled.extent.insetBy(dx: -30, dy: -30)
        let background = CIImage(color: .white).cropped(to: paddedExtent)
        let composited = scaled.composited(over: background)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        return context.createCGImage(composited, from: paddedExtent)
    }

    private func makeTextImage(_ text: String) -> CGImage? {
        let size = NSSize(width: 600, height: 160)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width),
            pixelsHigh: Int(size.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        guard let rep, let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        NSColor.white.setFill()
        NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 44, weight: .bold),
            .foregroundColor: NSColor.black
        ]
        NSString(string: text).draw(at: NSPoint(x: 40, y: 52), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()

        return rep.cgImage
    }
}
