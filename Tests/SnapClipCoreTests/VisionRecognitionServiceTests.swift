import AppKit
import CoreGraphics
import CoreImage
import Testing
import Vision
@testable import SnapClipCore

@Suite("VisionRecognitionService", .serialized)
struct VisionRecognitionServiceTests {
    private let service = VisionRecognitionService()

    @Test("Only concurrent requests with the same work and dimensions share a file analysis")
    func coalescedAnalysis() async throws {
        let requests = VisionFileRequests()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let (gate, signal) = AsyncStream<Void>.makeStream()
        let first = await requests.request(url: url, maxDimension: 2560, work: .manual(.text), priority: .utility) {
            for await _ in gate {}
            return VisionAnalysisResult(fullText: "shared", textBlocks: [], barcodes: [], processingTimeMs: 0)
        }
        let manual = await requests.request(url: url, maxDimension: 2560, work: .manual(.text), priority: .userInitiated) {
            throw VisionRecognitionError.invalidImageData
        }
        let smaller = await requests.request(url: url, maxDimension: 640, work: .manual(.text), priority: .utility) {
            return VisionAnalysisResult(fullText: "small", textBlocks: [], barcodes: [], processingTimeMs: 0)
        }
        let scan = await requests.request(url: url, maxDimension: 2560, work: .manual(.qrCode), priority: .utility) {
            return VisionAnalysisResult(fullText: "", textBlocks: [], barcodes: [], processingTimeMs: 0)
        }
        let index = await requests.request(url: url, maxDimension: 2560, work: .clipboardIndex, priority: .utility) {
            return VisionAnalysisResult(fullText: "index", textBlocks: [], barcodes: [], processingTimeMs: 0)
        }
        signal.finish()
        #expect(first == manual)
        #expect(first != smaller)
        #expect(first != scan)
        #expect(first != index)
        #expect(scan != index)
        #expect(try await manual.value.fullText == "shared")
        #expect(try await smaller.value.fullText == "small")
        #expect(try await scan.value.isEmpty)
        #expect(try await index.value.fullText == "index")
        let refresh = await requests.request(url: url, maxDimension: 2560, work: .manual(.text), priority: .userInitiated) {
            return VisionAnalysisResult(fullText: "fresh", textBlocks: [], barcodes: [], processingTimeMs: 0)
        }
        #expect(try await refresh.value.fullText == "fresh")
    }

    @Test("Pre-cancelled image requests stop before decoding or recognition")
    func cancelledInputs() async throws {
        let encoded = Task { [service] in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await service.analyze(imageData: Data(), mode: .text)
        }
        await #expect(throws: CancellationError.self) { try await encoded.value }

        let image = try #require(makeTextImage("SnapClip"))
        let captured = Task { [service] in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await service.analyze(cgImage: image, mode: .text)
        }
        await #expect(throws: CancellationError.self) { try await captured.value }
    }

    @Test("Detects QR code payload on-device")
    func detectsQRCode() async throws {
        let expected = "https://snapclip.local/demo-qr"
        let qrImage = try #require(makeQRCodeImage(payload: expected))

        let result = try await service.analyze(cgImage: qrImage, mode: .qrCode)
        #expect(result.barcodes.contains(where: { $0.payload == expected }))
        #expect(result.fullText.isEmpty && result.textBlocks.isEmpty)
    }

    @Test("Printed text is recognized by OCR and returns an empty QR scan")
    func recognizesText() async throws {
        let textImage = try #require(makeTextImage("SnapClip OCR 2026"))

        let result = try await service.analyze(cgImage: textImage, mode: .text)
        #expect(result.fullText.localizedCaseInsensitiveContains("SnapClip"))
        let scan = try await service.analyze(cgImage: textImage, mode: .qrCode)
        #expect(scan.isEmpty && scan.textBlocks.isEmpty)
    }

    @Test("On one mixed image only the background index returns both text and QR codes")
    func mixedImage() async throws {
        let payload = "https://example.com/check-in"
        let qr = try #require(makeQRCodeImage(payload: payload))
        let image = try #require(makeTextImage("SnapClip OCR 2026", alongside: qr))
        let data = try #require(ScreenCaptureService().pngData(from: image))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let textResults = [
            try await service.analyze(cgImage: image, mode: .text),
            try await service.analyze(imageData: data, mode: .text),
            try await service.analyze(imageURL: url, mode: .text)
        ]
        for result in textResults {
            #expect(result.fullText.localizedCaseInsensitiveContains("SnapClip"))
            #expect(!result.textBlocks.isEmpty)
            #expect(result.barcodes.isEmpty)
        }

        let qrResults = [
            try await service.analyze(cgImage: image, mode: .qrCode),
            try await service.analyze(imageData: data, mode: .qrCode),
            try await service.analyze(imageURL: url, mode: .qrCode)
        ]
        for result in qrResults {
            #expect(result.fullText.isEmpty && result.textBlocks.isEmpty)
            #expect(result.barcodes.map(\.payload) == [payload])
            #expect(result.barcodes.first?.symbology == VNBarcodeSymbology.qr.rawValue)
        }

        let indexed = try await service.analyze(imageURL: url, work: .clipboardIndex, priority: .utility)
        #expect(indexed.fullText.localizedCaseInsensitiveContains("SnapClip"))
        #expect(indexed.barcodes.map(\.payload) == [payload])
    }

    @Test("A readable Code 128 barcode is not a QR code")
    func excludesLinearBarcode() async throws {
        let payload = "123456789012"
        let generator = try #require(CIFilter(name: "CICode128BarcodeGenerator"))
        generator.setValue(Data(payload.utf8), forKey: "inputMessage")
        generator.setValue(64, forKey: "inputBarcodeHeight")
        generator.setValue(16, forKey: "inputQuietSpace")
        let image = try #require(renderCode(generator, scale: 4))

        // Verify the negative fixture can actually be read by Vision.
        let control = VNDetectBarcodesRequest()
        control.symbologies = [.code128]
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([control])
        try #require(control.results?.contains(where: { $0.payloadStringValue == payload }) == true)

        let scan = try await service.analyze(cgImage: image, mode: .qrCode)
        #expect(scan.isEmpty && scan.textBlocks.isEmpty)
    }

    private func makeQRCodeImage(payload: String) -> CGImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(payload.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        return renderCode(filter, scale: 10)
    }

    private func renderCode(_ filter: CIFilter, scale: CGFloat) -> CGImage? {
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let paddedExtent = scaled.extent.insetBy(dx: -30, dy: -30)
        let background = CIImage(color: .white).cropped(to: paddedExtent)
        let composited = scaled.composited(over: background)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        return context.createCGImage(composited, from: paddedExtent)
    }

    private func makeTextImage(_ text: String, alongside code: CGImage? = nil) -> CGImage? {
        let size = NSSize(width: 600 + (code?.width ?? 0), height: max(160, code?.height ?? 0))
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
        NSString(string: text).draw(at: NSPoint(x: 40, y: size.height / 2 - 28), withAttributes: attrs)
        if let code {
            ctx.cgContext.draw(code, in: CGRect(x: 600, y: 0, width: code.width, height: code.height))
        }
        NSGraphicsContext.restoreGraphicsState()

        return rep.cgImage
    }
}
