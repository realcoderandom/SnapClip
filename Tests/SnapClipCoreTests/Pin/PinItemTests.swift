import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import SnapClipCore

@Suite("Pinning clipboard history")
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

    @Test("Pinning a paged row preserves the entire note or URL, including whitespace and the tail")
    @MainActor
    func pinFullText() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory, usePagedSummaries: true)
        let note = "  🌏 Trip\n" + String(repeating: "\tcheck in\n", count: 500) + "\nGate B12\n"
        let url = "https://example.org/" + String(repeating: "section/", count: 50) + "?id=42"
        store.enqueueText(note)
        store.enqueueText(url)
        await store.finishPendingChanges()
        let reopened = ClipboardStore(storageDirectory: directory, usePagedSummaries: true)
        try #require(reopened.items.map(\.kind) == [.link, .text])
        for (row, expected) in zip(reopened.items, [url, note]) {
            try #require(row.isTextContentTruncated)
            let pin = try #require(await reopened.loadPin(for: row))
            guard case .text(let content) = pin.content else {
                Issue.record("Missing text pin")
                return
            }
            #expect(content == expected)
        }
    }

    @Test("An open pin keeps the full P3 image and original PNG after its history entry is removed",
          arguments: [96, 3200])
    @MainActor
    func pinAfterDeletion(width: Int) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(storageDirectory: directory)
        let original = try fixture(width: width)
        let data = try #require(ScreenCaptureService().pngData(from: original))
        let row = try #require(await store.addImageAsync(pngData: data, width: width, height: original.height))
        let pin = try #require(await store.loadPin(for: row))
        let deletion = ClipboardDeletionSession(store: store)
        deletion.remove(ids: [row.id], unpinnedOnly: false)
        await deletion.finish()
        #expect(await store.loadPin(for: row) == nil)

        guard case .image(let stored, let size) = pin.content else {
            Issue.record("PNG payload lost")
            return
        }
        #expect(stored == data)
        #expect(size == CGSize(width: width, height: original.height))
        let image = try #require(pin.image)
        #expect(image.width == width && image.height == original.height)
        #expect(image.colorSpace?.name == CGColorSpace.displayP3)
        let pixels = try #require(CGContext(
            data: nil, width: 1, height: 48, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        pixels.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 48))
        let rgba = try #require(pixels.data).assumingMemoryBound(to: UInt8.self)
        #expect(rgba[3] == 0)
        #expect((175...182).contains(rgba[24 * 4 + 3]))
        #expect(rgba[24 * 4] > rgba[24 * 4 + 1])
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
