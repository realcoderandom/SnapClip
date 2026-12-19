import AppKit
import CoreVideo
import ImageIO
import ScreenCaptureKit
import Testing
@testable import SnapClipCore

@Suite("Region GIF recording")
struct GIFRecordingTests {
    private let screen = CGSize(width: 1440, height: 900)

    @Test("The stream uses local points and a bounded pixel size, even on a second Retina display")
    @MainActor
    func region() throws {
        let rect = CGRect(x: 122, y: 48, width: 1100, height: 550)
        let area = try #require(GIFCaptureRegion(selection: rect, screenSize: screen, scale: 2))
        #expect(area.rect == rect)
        let config = GIFRegionRecorder.configuration(for: area)
        #expect(config.sourceRect == rect)
        #expect(config.width == 1280 && config.height == 640)
        #expect(config.showsCursor && !config.capturesAudio)
        let display = CGRect(origin: CGPoint(x: -1440, y: -240), size: screen)
        #expect(area.screenRect(in: display) == CGRect(x: -1318, y: 62, width: 1100, height: 550))

        let tiny = CGRect(x: 25.1, y: 21.5, width: 14.3, height: 16)
        let small = try #require(GIFCaptureRegion(selection: tiny, screenSize: screen, scale: 2))
        #expect(tiny.contains(small.rect))
        #expect(small.width == 27 && small.height == 32)
        for invalid in [CGRect.zero, .null, .infinite, rect.offsetBy(dx: -123, dy: 0), rect.offsetBy(dx: 0, dy: 400)] {
            #expect(GIFCaptureRegion(selection: invalid, screenSize: screen, scale: 2) == nil)
        }
    }

    @Test("The control bar fits on screen and stays out of the crop whenever there is room")
    func controls() throws {
        let display = CGRect(x: -1440, y: 60, width: 1440, height: 900)
        let visible = display.insetBy(dx: 0, dy: 36)
        for crop in [
            CGRect(x: 45, y: 35, width: 350, height: 240),
            CGRect(x: 1270, y: 840, width: 160, height: 60),
            CGRect(x: 400, y: 0, width: 1040, height: 900),
            CGRect(x: 0, y: 0, width: 1040, height: 900),
            CGRect(origin: .zero, size: screen)
        ] {
            let region = try #require(GIFCaptureRegion(selection: crop, screenSize: screen, scale: 1))
            let hud = region.controlFrame(size: CGSize(width: 194, height: 40), screen: display, visible: visible)
            #expect(visible.contains(hud))
            if crop.size != screen { #expect(!hud.intersects(region.screenRect(in: display))) }
        }
    }

    @Test("Recording requires an unmarked stable selection and never confirms text or a redaction")
    @MainActor
    func selection() throws {
        let state = CaptureSelectionState()
        #expect(state.gifSelection == nil)
        let area = CGRect(x: 12, y: 35, width: 620, height: 460)
        state.selectWindow(CapturedWindowInfo(id: 3, frameInDisplay: area, ownerName: "Window"))
        #expect(state.gifSelection == area)
        state.exportingAction = .copy
        #expect(state.gifSelection == nil)
        state.exportingAction = nil
        let point = CGPoint(x: 48, y: 90)
        state.toggleTool(.redact)
        state.dragChanged(startLocation: point, location: point, in: screen)
        #expect(state.gifSelection == nil)
        state.endDrag(location: CGPoint(x: 190, y: 131), in: screen)
        #expect(state.gifSelection == nil && !state.annotations.isEmpty)
        state.editor.clear()
        #expect(state.gifSelection == area)
        state.toggleTool(.text)
        state.dragChanged(startLocation: point, location: point, in: screen)
        state.endDrag(location: point, in: screen)
        #expect(state.gifSelection == nil && state.editor.input != nil)
    }

    private func sample(_ time: Double, pixel: Int? = nil) -> GIFSample {
        var pixels = Data(repeating: 255, count: 16 * 12 * 4)
        if let pixel {
            pixels[pixel * 4] = 0
            pixels[pixel * 4 + 1] = 0
        }
        return GIFSample(pixels: pixels, time: time)
    }

    private func pixels(_ cg: CGImage) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 16, height: 12, bitsPerComponent: 8, bytesPerRow: 64,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(cg, in: CGRect(x: 0, y: 0, width: 16, height: 12))
        return Data(bytes: try #require(context.data), count: 16 * 12 * 4)
    }

    @Test("Cropped updates erase old pixels, idle samples preserve time and preview matches a full GIF decoder")
    func animated() async throws {
        let writer = try GIFStreamWriter(width: 16, height: 12)
        let first = try await writer.append(sample(10))
        #expect(first == 10)
        for s in [sample(10.1, pixel: 18), sample(10.2, pixel: 18), sample(10.25, pixel: 18),
                  sample(11.4, pixel: 191), sample(11.5)] {
            let started = try await writer.append(s)
            #expect(started == nil)
        }
        let file = try await writer.finish(at: 13)
        #expect(file.duration == 3)
        #expect(file.frames.map(\.delay) == [10, 130, 10, 150])
        #expect(file.frames[1].rect == CGRect(x: 2, y: 1, width: 1, height: 1))
        #expect(file.frames[3].rect == CGRect(x: 15, y: 11, width: 1, height: 1))
        let source = try #require(CGImageSourceCreateWithURL(file.file.url as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 4)
        let info = try #require(CGImageSourceCopyProperties(source, nil) as? [CFString: Any])
        let gif = info[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        #expect(gif?[kCGImagePropertyGIFLoopCount] as? Int == 0)
        let decoder = GIFPreviewDecoder(recording: file)
        for i in 0..<8 {
            let index = i % 4
            let full = try #require(CGImageSourceCreateImageAtIndex(source, index, nil))
            let preview = try await decoder.next()
            let decoded = try pixels(full)
            #expect(try pixels(preview.image) == decoded)
            #expect(decoded[18 * 4 + 1] == (index == 1 ? 0 : 255))
            #expect(decoded[191 * 4 + 1] == (index == 2 ? 0 : 255))
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let timing = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = try #require(timing?[kCGImagePropertyGIFDelayTime] as? Double)
            #expect(Int((delay * 100).rounded()) == preview.delay)
        }
    }

    @Test("Short, idle and overlong takes stay within bounds")
    func timing() async throws {
        let still = try GIFStreamWriter(width: 16, height: 12)
        _ = try await still.append(sample(18))
        _ = try await still.append(sample(18.001, pixel: 4))
        let file = try await still.finish(at: 18.04)
        #expect(file.isStill && file.duration == 0.1)
        let writer = try GIFStreamWriter(width: 16, height: 12)
        for i in 0..<380 {
            _ = try await writer.append(sample(Double(i) / 10, pixel: i % 2))
        }
        let long = try await writer.finish(at: 38)
        #expect(long.duration == 30 && long.frames.count == 300)
        let decoder = GIFPreviewDecoder(recording: long)
        for _ in 0..<2 {
            for _ in long.frames { _ = try await decoder.next() }
        }
    }

    @Test("Invalid and truncated frames never produce a partial recording")
    func malformed() async throws {
        let writer = try GIFStreamWriter(width: 16, height: 12)
        await #expect(throws: GIFError.self) { try await writer.finish(at: 1) }
        await #expect(throws: GIFError.self) { try await writer.append(GIFSample(pixels: Data(), time: 0)) }
        let rect = CGRect(x: 0, y: 0, width: 16, height: 12)
        let input = Data("GIF89a".utf8) + Data([16, 0, 12, 0, 0x80, 0, 0, 0, 0, 0, 255, 255, 255, 0x21, 0xf9, 4, 0])
        for count in 0...input.count {
            #expect(throws: GIFError.self) { try GIFImageBlock(encoded: input.prefix(count), rect: rect) }
        }
    }

    @Test("A slow consumer receives just the newest packed pixels, without retaining the screen buffer")
    func backpressure() async throws {
        let crop = CGRect(x: 12, y: 7, width: 17, height: 12)
        let region = try #require(GIFCaptureRegion(selection: crop, screenSize: screen, scale: 1))
        let output = GIFScreenOutput(region: region)
        var buffer: CVPixelBuffer?
        let options = [kCVPixelBufferBytesPerRowAlignmentKey: 128] as CFDictionary
        let status = CVPixelBufferCreate(nil, 17, 12, kCVPixelFormatType_32BGRA, options, &buffer)
        #expect(status == kCVReturnSuccess)
        let image = try #require(buffer)
        for t in 0..<20 {
            CVPixelBufferLockBaseAddress(image, [])
            let address = try #require(CVPixelBufferGetBaseAddress(image))
            memset(address, Int32(t), CVPixelBufferGetBytesPerRow(image) * 12)
            CVPixelBufferUnlockBaseAddress(image, [])
            output.accept(image, time: Double(t))
        }
        output.finish()
        var iterator = output.samples.makeAsyncIterator()
        let latest = try await iterator.next()
        #expect(latest?.time == 19)
        #expect(latest?.pixels == Data(repeating: 19, count: 17 * 12 * 4))
        let end = try await iterator.next()
        #expect(end == nil)
    }

    @Test("A stopped or interrupted stream seals a usable take and tears down its producer exactly once",
          arguments: [false, true])
    @MainActor
    func streamLifecycle(interruption: Bool) async throws {
        let region = try #require(GIFCaptureRegion(
            selection: CGRect(x: 0, y: 0, width: 16, height: 12), screenSize: screen, scale: 1
        ))
        let recorder = GIFRegionRecorder(region: region)
        let writer = try GIFStreamWriter(width: region.width, height: region.height)
        let (samples, producer) = AsyncThrowingStream<GIFSample, Error>.makeStream()
        let now = ProcessInfo.processInfo.systemUptime
        producer.yield(sample(now - 1))
        producer.yield(sample(now - 0.2, pixel: 8))
        if interruption { producer.finish(throwing: ScreenCaptureError.displayNotFound) }
        else { producer.finish() }
        var events: [String] = []
        let result = try await recorder.consume(samples, writer: writer, onFirstFrame: { timestamp in
            events.append("first")
            #expect(timestamp == now - 1)
            if !interruption {
                recorder.stop()
                recorder.stop()
            }
        }, stopStream: { events.append("stop") })
        #expect(events == ["first", "stop"])
        #expect(result.interrupted == interruption)
        #expect(result.recording.duration >= 1)
        #expect(result.recording.frames.count == (interruption ? 2 : 1))
    }

    @Test("A missing first frame or an invalid sample stops the producer without creating a take",
          arguments: [false, true])
    @MainActor
    func earlyFailure(invalidFrame: Bool) async throws {
        let region = try #require(GIFCaptureRegion(
            selection: CGRect(x: 0, y: 0, width: 16, height: 12), screenSize: screen, scale: 1
        ))
        let recorder = GIFRegionRecorder(region: region)
        let writer = try GIFStreamWriter(width: region.width, height: region.height)
        let (samples, producer) = AsyncThrowingStream<GIFSample, Error>.makeStream()
        if invalidFrame { producer.yield(GIFSample(pixels: Data(), time: 0)) }
        producer.finish()
        var stops = 0
        do {
            _ = try await recorder.consume(samples, writer: writer, onFirstFrame: { _ in
                Issue.record("Invalid input cannot start the timer")
            }, stopStream: { stops += 1 })
            Issue.record("Invalid take accepted")
        } catch let error as GIFError {
            #expect(error == (invalidFrame ? .invalidFrame : .noFrames))
        }
        #expect(stops == 1)
    }

    @Test("Expiry removes only UUID directories older than a day and never follows links")
    func expiredRecordings() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        func directory(_ name: String = UUID().uuidString, age: TimeInterval) throws -> URL {
            let url = root.appendingPathComponent(name)
            try manager.createDirectory(at: url, withIntermediateDirectories: false)
            try manager.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: url.path)
            return url
        }
        let expired = try directory(age: 86_401)
        let boundary = try directory(age: 86_400)
        let fresh = try directory(age: 60)
        let unrelated = try directory("other", age: 90_000)
        let link = root.appendingPathComponent(UUID().uuidString)
        try manager.createSymbolicLink(at: link, withDestinationURL: unrelated)
        let file = root.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file)
        try manager.setAttributes([.modificationDate: now.addingTimeInterval(-90_000)], ofItemAtPath: file.path)

        GIFTemporaryFile.cleanUpExpired(in: root, now: now)
        #expect(!manager.fileExists(atPath: expired.path))
        for kept in [boundary, fresh, unrelated, link, file] {
            #expect(manager.fileExists(atPath: kept.path))
        }
    }

    @Test("Cancelling a replacement keeps the old file intact and the take can still be saved")
    func retrySave() async throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: directory) }
        let path = directory.appendingPathComponent("recording.gif")
        let previous = Data("existing recording".utf8)
        try previous.write(to: path)

        let temp: URL
        do {
            let writer = try GIFStreamWriter(width: 16, height: 12)
            _ = try await writer.append(sample(10))
            _ = try await writer.append(sample(11, pixel: 15))
            let recording = try await writer.finish(at: 12)
            temp = recording.file.url
            let cancelled = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                try await recording.save(to: path)
            }
            await #expect(throws: CancellationError.self) { try await cancelled.value }
            #expect(try Data(contentsOf: path) == previous)
            #expect(try manager.contentsOfDirectory(atPath: directory.path) == [path.lastPathComponent])

            try await recording.save(to: path)
            #expect(try Data(contentsOf: path) == Data(contentsOf: temp))
        }
        #expect(!manager.fileExists(atPath: temp.path))
        let saved = try #require(CGImageSourceCreateWithURL(path as CFURL, nil))
        #expect(CGImageSourceGetCount(saved) == 2)
        let last = try #require(CGImageSourceCreateImageAtIndex(saved, 1, nil))
        #expect(try pixels(last)[15 * 4 + 1] == 0)
    }
}
