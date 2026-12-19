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
        #expect(try await first.value.fullText == "shared")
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

    @Test("QR scanning still reads the original payload when the helper cannot launch")
    func detectsQRCode() async throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let service = VisionRecognitionService(workerExecutable: missing)
        let expected = "https://snapclip.local/demo-qr"
        let qrImage = try #require(makeQRCodeImage(payload: expected))

        let result = try await service.analyze(cgImage: qrImage, mode: .qrCode)
        #expect(result.barcodes.contains(where: { $0.payload == expected }))
        #expect(result.fullText.isEmpty && result.textBlocks.isEmpty)
    }

    @Test("Covering one of two QR codes hides only that code in a pin and in a direct scan")
    func redactedCodes() async throws {
        let left = try #require(makeQRCodeImage(payload: "left-secret"))
        let right = try #require(makeQRCodeImage(payload: "right-entry"))
        let context = try #require(CGContext(
            data: nil, width: 840, height: 440, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 840, height: 440))
        context.interpolationQuality = .none
        context.draw(left, in: CGRect(x: 80, y: 85, width: 270, height: 270))
        context.draw(right, in: CGRect(x: 490, y: 85, width: 270, height: 270))
        let source = try #require(context.makeImage())
        let control = try await service.analyze(cgImage: source, mode: .qrCode)
        try #require(Set(control.barcodes.map(\.payload)) == ["left-secret", "right-entry"])

        var cover = CaptureMarkupStyle(for: .redact)
        cover.effect = nil
        let box = CGRect(x: 40, y: 42, width: 135, height: 136)
        for action in [CaptureAction.pin, .qrCode] {
            let output = try await CaptureExportRequest(
                action: action, displayImage: source,
                screenFrame: CGRect(x: -420, y: 0, width: 420, height: 220),
                selection: CGRect(x: 20, y: 15, width: 380, height: 190),
                annotations: [CaptureAnnotation(kind: .init(.redactBox(box), style: cover))]
            ).prepare()
            let image: CGImage
            switch output {
            case .pin(let rendered, _):
                image = try #require(PinItem(content: .cgImage(rendered)).image)
            case .qrCode(let rendered):
                image = rendered
            default:
                Issue.record("Expected a pin or a QR scan")
                return
            }
            let result = try await service.analyze(cgImage: image, mode: .qrCode)
            #expect(result.barcodes.map(\.payload) == ["right-entry"])
        }
    }

    @Test("After a corrupt history image is restored, scanning the same file can succeed")
    func scanRepairedImage() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("broken image".utf8).write(to: url)
        await #expect(throws: VisionRecognitionError.invalidImageData) {
            try await service.analyze(imageURL: url, mode: .qrCode)
        }

        let image = try #require(makeQRCodeImage(payload: "recovered ticket"))
        let data = try #require(ScreenCaptureService().pngData(from: image))
        try data.write(to: url, options: .atomic)
        let result = try await service.analyze(imageURL: url, mode: .qrCode)
        #expect(result.barcodes.map(\.payload) == ["recovered ticket"])
    }

    @Test("Printed text is recognized by OCR and returns an empty QR scan")
    func recognizesText() async throws {
        let textImage = try #require(makeTextImage("SnapClip OCR 2026"))

        let result = try await service.analyze(cgImage: textImage, mode: .text)
        #expect(result.fullText.localizedCaseInsensitiveContains("SnapClip"))
        let scan = try await service.analyze(cgImage: textImage, mode: .qrCode)
        #expect(scan.isEmpty && scan.textBlocks.isEmpty)
    }

    @Test("Manual scans stay separate but the same image is searchable by both OCR and QR after indexing")
    @MainActor
    func mixedImage() async throws {
        let payload = "https://example.com/check-in"
        let qr = try #require(makeQRCodeImage(payload: payload))
        let image = try #require(makeTextImage("SnapClip OCR 2026", alongside: qr))
        let data = try #require(ScreenCaptureService().pngData(from: image))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory)
        let item = try #require(await store.addImageAsync(pngData: data, width: image.width, height: image.height))
        let url = try #require(store.imageURL(for: item))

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

        #expect(try await store.searchIDs(query: "SnapClip").isEmpty)
        #expect(try await store.searchIDs(query: "check-in").isEmpty)
        let indexer = ClipboardVisionIndexer(visionService: service) { id, result in
            store.enqueueMissingVisionMetadata(
                id: id, ocrText: result.fullText, qrCodes: result.barcodes.map(\.payload)
            )
        }
        defer { indexer.cancelAll() }
        try #require(indexer.enqueue(item: item, imageURL: url))
        let deadline = ContinuousClock.now + .seconds(10)
        while indexer.pendingCount > 0 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        await store.finishPendingChanges()

        let reopened = ClipboardStore(storageDirectory: directory)
        #expect(try await reopened.searchIDs(query: "SnapClip") == [item.id])
        #expect(try await reopened.searchIDs(query: "check-in") == [item.id])
        let indexed = try #require(reopened.items.first)
        #expect(indexed.qrCodePayload == payload)
        #expect(indexed.previewTitle == item.previewTitle)
        #expect(!indexer.enqueue(item: indexed, imageURL: url))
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

    func makeQRCodeImage(payload: String) -> CGImage? {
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
