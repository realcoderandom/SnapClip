import CoreGraphics
import Darwin
import Foundation

protocol VisionWorkerProcess: AnyObject {
    func analyze(
        _ image: CGImage, bitmap: VisionBitmap, work: VisionWork, maxDimension: Int
    ) throws -> VisionAnalysisResult
    func terminate()
}

/// A private, local connection to a headless copy of SnapClip. Closing the
/// connection ends the helper, including any model caches retained by Vision.
final class VisionProcess: VisionWorkerProcess {
    private struct Request: Codable {
        let bitmap: VisionBitmap
        let maxDimension: Int
        let work: VisionWork
    }

    private enum Response: Codable {
        case success(VisionAnalysisResult)
        case failure(String)
    }

    struct RecognitionFailure: LocalizedError {
        let errorDescription: String?
    }

    private static let argument = "--snapclip-vision-worker"
    private let child = Process()
    private let channel: Channel

    init(executable: URL) throws {
        var sockets = [Int32](repeating: -1, count: 2)
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else { throw POSIXError(.EIO) }
        let host = FileHandle(fileDescriptor: sockets[0], closeOnDealloc: true)
        let peer = FileHandle(fileDescriptor: sockets[1], closeOnDealloc: true)
        defer { try? peer.close() }
        channel = try Channel(host)
        child.executableURL = executable
        child.arguments = [Self.argument]
        child.standardInput = peer
        child.standardOutput = FileHandle.nullDevice
        try child.run()
    }

    deinit {
        try? channel.handle.close()
    }

    func terminate() {
        if child.isRunning { child.terminate() }
    }

    func analyze(
        _ image: CGImage, bitmap: VisionBitmap, work: VisionWork, maxDimension: Int
    ) throws -> VisionAnalysisResult {
        let start = CFAbsoluteTimeGetCurrent()
        try autoreleasepool {
            try Task.checkCancellation()
            try channel.write(Request(bitmap: bitmap, maxDimension: maxDimension, work: work))
            try bitmap.sendPixels(of: image) { try channel.handle.write(contentsOf: $0) }
        }
        switch try channel.read(Response.self) {
        case .success(let result):
            return VisionAnalysisResult(
                fullText: result.fullText, textBlocks: result.textBlocks, barcodes: result.barcodes,
                processingTimeMs: (CFAbsoluteTimeGetCurrent() - start) * 1000
            )
        case .failure(let message): throw RecognitionFailure(errorDescription: message)
        }
    }

    static func runIfRequested() -> Bool {
        guard CommandLine.arguments.dropFirst().elementsEqual([argument]) else { return false }
        do {
            let channel = try Channel(.standardInput)
            while true {
                try autoreleasepool {
                    let request = try channel.read(Request.self)
                    let image = try channel.readImage(request)
                    let response: Response
                    do {
                        response = .success(try VisionRecognitionService.performAnalysis(
                            on: image, work: request.work, maxDimension: request.maxDimension
                        ))
                    } catch {
                        response = .failure(error.localizedDescription)
                    }
                    try channel.write(response)
                }
            }
        } catch {
            // EOF on normal idle shutdown, parent exit, or an incomplete request.
            return true
        }
    }

    /// Only the small control messages are encoded. Pixel rows go directly
    /// between the two bitmaps over the inherited, bidirectional descriptor.
    private struct Channel {
        let handle: FileHandle
        init(_ handle: FileHandle) throws {
            self.handle = handle
            let fd = handle.fileDescriptor
            var yes: Int32 = 1
            var timeout = timeval(tv_sec: 60, tv_usec: 0)
            let size = socklen_t(MemoryLayout<timeval>.size)
            guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0,
                  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, size) == 0,
                  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, size) == 0 else { throw POSIXError(.EIO) }
        }

        func write<T: Encodable>(_ message: T) throws {
            let data = try PropertyListEncoder().encode(message)
            guard data.count <= 16_777_216 else { throw POSIXError(.EMSGSIZE) }
            let length = UInt32(data.count)
            try handle.write(contentsOf: withUnsafeBytes(of: length) { Data($0) })
            try handle.write(contentsOf: data)
        }

        func readImage(_ request: Request) throws -> CGImage {
            let count = try request.bitmap.byteCount()
            guard let pixels = NSMutableData(length: count) else { throw VisionRecognitionError.invalidImageData }
            try readInto(pixels.mutableBytes, count: count)
            return try request.bitmap.makeImage(pixels as CFData)
        }

        func read<T: Decodable>(_ type: T.Type) throws -> T {
            var length: UInt32 = 0
            try readInto(&length, count: 4)
            guard (1...16_777_216).contains(length) else { throw POSIXError(.EMSGSIZE) }
            var data = Data(count: Int(length))
            try data.withUnsafeMutableBytes { buffer in
                try readInto(buffer.baseAddress!, count: buffer.count)
            }
            return try PropertyListDecoder().decode(type, from: data)
        }

        func readInto(_ bytes: UnsafeMutableRawPointer, count: Int) throws {
            var offset = 0
            while offset < count {
                let n = Darwin.read(handle.fileDescriptor, bytes.advanced(by: offset), count - offset)
                if n < 0 && errno == EINTR { continue }
                if n < 0 && (errno == EAGAIN || errno == ETIMEDOUT) { throw POSIXError(.ETIMEDOUT) }
                guard n > 0 else { throw POSIXError(.EIO) }
                offset += n
            }
        }
    }
}

extension VisionRecognitionService {
    /// Called before creating NSApplication, clipboard observers, or menu bar items.
    public static func runWorkerIfRequested() -> Bool {
        VisionProcess.runIfRequested()
    }
}
