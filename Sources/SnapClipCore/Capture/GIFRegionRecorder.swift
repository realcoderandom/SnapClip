import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import ScreenCaptureKit

/// A one-shot screen stream. Only the selected display region crosses into the encoder.
@MainActor
public final class GIFRegionRecorder {
    public struct Result: Sendable {
        public let recording: GIFRecording
        public let interrupted: Bool
    }

    private let output: GIFScreenOutput
    private let region: GIFCaptureRegion
    private var stoppedAt: TimeInterval?
    private var started = false

    public init(region: GIFCaptureRegion) {
        self.region = region
        self.output = GIFScreenOutput(region: region)
    }

    public func stop() {
        guard stoppedAt == nil else { return }
        stoppedAt = ProcessInfo.processInfo.systemUptime
        output.finish()
    }

    public func record(
        displayID: CGDirectDisplayID, pinnedWindows: Set<CGWindowID>,
        onFirstFrame: @MainActor (TimeInterval) -> Void
    ) async throws -> Result {
        guard !started, stoppedAt == nil else { throw CancellationError() }
        started = true
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        try Task.checkCancellation()
        guard stoppedAt == nil else { throw CancellationError() }
        guard let display = content.displays.first(where: { $0.displayID == displayID }),
              display.frame.size == region.screenSize else { throw ScreenCaptureError.displayNotFound }
        let pid = ProcessInfo.processInfo.processIdentifier
        guard let app = content.applications.first(where: { $0.processID == pid }) else {
            throw ScreenCaptureError.captureFailed
        }
        let pins = content.windows.filter { $0.owningApplication?.processID == pid && pinnedWindows.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingApplications: [app], exceptingWindows: pins)
        let stream = SCStream(filter: filter, configuration: Self.configuration(for: region), delegate: output)
        let queue = DispatchQueue(label: "SnapClip.GIF.frames", qos: .userInitiated, autoreleaseFrequency: .workItem)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: queue)
        defer { try? stream.removeStreamOutput(output, type: .screen) }
        let writer = try GIFStreamWriter(width: region.width, height: region.height)
        try await stream.startCapture()
        return try await consume(
            output.samples, writer: writer, onFirstFrame: onFirstFrame,
            stopStream: { try? await stream.stopCapture() }
        )
    }

    /// Stop the producer before finalizing the file. An interruption can still leave
    /// a usable take, whereas cancellation or a failed write must discard it.
    func consume(
        _ samples: AsyncThrowingStream<GIFSample, Error>, writer: GIFStreamWriter,
        onFirstFrame: @MainActor (TimeInterval) -> Void,
        stopStream: @MainActor () async -> Void
    ) async throws -> Result {
        var receivedFrame = false
        var interruption: Error?
        do {
            var iterator = samples.makeAsyncIterator()
            while stoppedAt == nil {
                let sample: GIFSample?
                do { sample = try await iterator.next() }
                catch { interruption = error; break }
                guard let sample, stoppedAt == nil else { break }
                try Task.checkCancellation()
                if let start = try await writer.append(sample) {
                    receivedFrame = true
                    onFirstFrame(start)
                }
            }
        } catch {
            stop()
            await stopStream()
            throw error
        }
        stop()
        await stopStream()
        try Task.checkCancellation()
        guard receivedFrame, let stoppedAt else { throw interruption ?? GIFError.noFrames }
        let recording = try await writer.finish(at: stoppedAt)
        return Result(recording: recording, interrupted: interruption != nil)
    }

    static func configuration(for region: GIFCaptureRegion) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.sourceRect = region.rect
        config.width = region.width
        config.height = region.height
        config.scalesToFit = true
        config.preservesAspectRatio = false // Output dimensions already preserve the aspect ratio to the nearest pixel.
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(GIFCaptureRegion.framesPerSecond))
        config.queueDepth = 3
        config.showsCursor = true
        config.capturesAudio = false
        return config
    }
}

/// AsyncStream drops obsolete work under load. Copy the visible pixels before
/// returning to ScreenCaptureKit so slow storage can never exhaust its surface pool.
final class GIFScreenOutput: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    private let region: GIFCaptureRegion
    private let channel = AsyncThrowingStream<GIFSample, Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
    var samples: AsyncThrowingStream<GIFSample, Error> { channel.stream }

    init(region: GIFCaptureRegion) { self.region = region }

    func finish() { channel.continuation.finish() }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        channel.continuation.finish(throwing: error)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return }
        switch status {
        case .blank, .suspended, .stopped:
            channel.continuation.finish(throwing: ScreenCaptureError.captureFailed)
        case .complete:
            guard let image = sampleBuffer.imageBuffer else { return }
            accept(image, time: ProcessInfo.processInfo.systemUptime)
        default: break
        }
    }

    func accept(_ image: CVPixelBuffer, time: TimeInterval) {
        let rowBytes = region.width * 4
        guard CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetWidth(image) == region.width, CVPixelBufferGetHeight(image) == region.height,
              CVPixelBufferGetBytesPerRow(image) >= rowBytes,
              CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else {
            channel.continuation.finish(throwing: GIFError.invalidFrame)
            return
        }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(image) else { return }
        let stride = CVPixelBufferGetBytesPerRow(image)
        var pixels = Data(count: rowBytes * region.height)
        pixels.withUnsafeMutableBytes { buffer in
            guard let address = buffer.baseAddress else { return }
            if rowBytes == stride {
                memcpy(address, base, buffer.count)
            } else {
                for y in 0..<region.height { memcpy(address + y * rowBytes, base + y * stride, rowBytes) }
            }
        }
        channel.continuation.yield(GIFSample(pixels: pixels, time: time))
    }
}
