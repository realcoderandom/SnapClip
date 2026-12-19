import CoreGraphics
import Foundation
import ImageIO

/// Tightly packed sRGB BGRA. No IOSurface or WindowServer buffer survives the callback.
struct GIFSample: Sendable {
    let pixels: Data
    let time: TimeInterval
}

actor GIFStreamWriter {
    private let file: GIFTemporaryFile
    private let output: FileHandle
    private let width: Int
    private let height: Int
    private var previous: Data?
    private var pending: GIFImageBlock?
    private var frames: [GIFRecording.Frame] = []
    private var firstTime: TimeInterval?
    private var pendingStart = 0
    private static let end = GIFCaptureRegion.maximumDuration * 100
    private static let interval = 100 / GIFCaptureRegion.framesPerSecond

    init(width: Int, height: Int) throws {
        guard (1...1280).contains(width), (1...1280).contains(height) else { throw GIFError.invalidFrame }
        self.width = width
        self.height = height
        let file = try GIFTemporaryFile()
        self.file = file
        try GIFImageBlock.header(width: width, height: height, loop: true).write(to: file.url)
        output = try FileHandle(forWritingTo: file.url)
        try output.seekToEnd()
    }

    /// Return the first accepted frame's timestamp once. Use cumulative timestamps
    /// so a slow encoder, idle desktop or discarded sample doesn't speed up playback.
    func append(_ sample: GIFSample) throws -> TimeInterval? {
        guard sample.pixels.count == width * height * 4, sample.time.isFinite else { throw GIFError.invalidFrame }
        let tick = ticks(sample.time)
        if firstTime != nil && (tick < pendingStart + Self.interval || tick > Self.end - Self.interval) { return nil }
        guard let rect = changes(in: sample.pixels) else { return nil }
        let image = try autoreleasepool {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let provider = CGDataProvider(data: sample.pixels as CFData),
                  let cgImage = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                    bytesPerRow: width * 4, space: space,
                    bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)],
                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
                throw GIFError.invalidFrame
            }
            return try GIFImageBlock(image: cgImage, rect: rect)
        }
        try flush(until: tick)
        pendingStart = tick
        pending = image
        previous = sample.pixels
        if firstTime == nil {
            firstTime = sample.time
            return sample.time
        }
        return nil
    }

    func finish(at time: TimeInterval) throws -> GIFRecording {
        guard pending != nil, time.isFinite else { throw GIFError.noFrames }
        try flush(until: max(pendingStart + Self.interval, ticks(time)))
        previous = nil
        try output.write(contentsOf: Data([0x3b]))
        let size = try output.offset()
        try output.close()
        try validateFile(size: size)
        return GIFRecording(file: file, frames: frames, width: width, height: height, byteCount: Int64(size))
    }

    /// Image I/O scans the whole animation even when asked for just the first
    /// image. Verify the assembled header, first frame and trailer in bounded space.
    private func validateFile(size: UInt64) throws {
        guard let first = frames.first, let last = frames.last,
              last.offset + UInt64(last.length) + 1 == size else { throw GIFError.invalidEncoding }
        let reader = try FileHandle(forReadingFrom: file.url)
        defer { try? reader.close() }
        let length = Int(first.offset) + first.length
        guard var bytes = try reader.read(upToCount: length), bytes.count == length else {
            throw GIFError.invalidEncoding
        }
        try reader.seek(toOffset: size - 1)
        guard try reader.read(upToCount: 1) == Data([0x3b]) else { throw GIFError.invalidEncoding }
        bytes.append(0x3b)
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == width, image.height == height else { throw GIFError.invalidEncoding }
    }

    private func ticks(_ time: TimeInterval) -> Int {
        guard let firstTime else { return 0 }
        return Int(min(Double(Self.end), max(0, (time - firstTime) * 100)).rounded())
    }

    private func flush(until end: Int) throws {
        guard let pending else { return }
        let delay = end - pendingStart
        try autoreleasepool {
            let packet = pending.packet(delay: delay)
            let offset = try output.offset()
            try output.write(contentsOf: packet)
            frames.append(.init(rect: pending.rect, offset: offset, length: packet.count, delay: delay))
        }
        self.pending = nil
    }

    private func changes(in pixels: Data) -> CGRect? {
        guard let previous else { return CGRect(x: 0, y: 0, width: width, height: height) }
        return pixels.withUnsafeBytes { (current: UnsafeRawBufferPointer) -> CGRect? in
            previous.withUnsafeBytes { (old: UnsafeRawBufferPointer) -> CGRect? in
                guard let a = current.baseAddress, let b = old.baseAddress else { return nil }
                var left = width, right = -1, top = height, bottom = -1
                for y in 0..<height {
                    let row = y * width * 4
                    if memcmp(a + row, b + row, width * 4) == 0 { continue }
                    top = min(top, y)
                    bottom = y
                    for x in 0..<left where memcmp(a + row + x * 4, b + row + x * 4, 4) != 0 {
                        left = x
                        break
                    }
                    for x in stride(from: width - 1, through: right + 1, by: -1)
                        where memcmp(a + row + x * 4, b + row + x * 4, 4) != 0 {
                        right = x
                        break
                    }
                }
                guard bottom >= 0 else { return nil }
                return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
            }
        }
    }
}

/// A single compositing surface and the currently displayed image. No NSImage
/// animation cache, even when the user leaves the preview looping indefinitely.
public actor GIFPreviewDecoder {
    private let recording: GIFRecording
    private var input: FileHandle?
    private var canvas: CGContext?
    private var index = 0

    public init(recording: GIFRecording) {
        self.recording = recording
    }

    public func next() throws -> (image: CGImage, delay: Int) {
        try Task.checkCancellation()
        return try autoreleasepool {
            if input == nil { input = try FileHandle(forReadingFrom: recording.file.url) }
            if canvas == nil, let space = CGColorSpace(name: CGColorSpace.sRGB) {
                canvas = CGContext(data: nil, width: recording.width, height: recording.height,
                                   bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
                canvas?.interpolationQuality = .none
                canvas?.setBlendMode(.copy)
            }
            guard let canvas, let input else { throw GIFError.invalidEncoding }
            let frame = recording.frames[index]
            try input.seek(toOffset: frame.offset)
            guard let packet = try input.read(upToCount: frame.length), packet.count == frame.length else {
                throw GIFError.invalidEncoding
            }
            let patch = try GIFImageBlock.decode(packet, rect: frame.rect)
            var target = frame.rect
            target.origin.y = CGFloat(recording.height) - target.maxY
            canvas.draw(patch, in: target)
            guard let image = canvas.makeImage() else { throw GIFError.invalidEncoding }
            index = (index + 1) % recording.frames.count
            return (image, frame.delay)
        }
    }
}
