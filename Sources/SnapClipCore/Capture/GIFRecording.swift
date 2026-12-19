import CoreGraphics
import Foundation

/// The source rectangle uses display-local points. Only the output size is in pixels.
public struct GIFCaptureRegion: Sendable {
    public static let maximumDuration = 30
    public static let framesPerSecond = 10
    public let rect: CGRect
    public let screenSize: CGSize
    public let width: Int
    public let height: Int

    public init?(selection: CGRect, screenSize: CGSize, scale: CGFloat) {
        guard !selection.isEmpty, selection.width >= CaptureSelectionGeometry.minimumSelectionSide,
              selection.height >= CaptureSelectionGeometry.minimumSelectionSide,
              CGRect(origin: .zero, size: screenSize).contains(selection),
              scale.isFinite, scale > 0 else { return nil }
        // Round inward so no partially selected edge can expose neighboring pixels.
        let left = ceil(selection.minX * scale), top = ceil(selection.minY * scale)
        let w = floor(selection.maxX * scale) - left, h = floor(selection.maxY * scale) - top
        guard w.isFinite, h.isFinite, w >= 1, h >= 1 else { return nil }
        rect = CGRect(x: left / scale, y: top / scale, width: w / scale, height: h / scale)
        self.screenSize = screenSize
        let ratio = min(1, 1280 / max(w, h))
        width = max(1, Int((w * ratio).rounded()))
        height = max(1, Int((h * ratio).rounded()))
    }

    public func screenRect(in frame: CGRect) -> CGRect {
        CGRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    /// AppKit coordinates. Keep an actionable stop button even for a full-display selection.
    public func controlFrame(size: CGSize, screen: CGRect, visible: CGRect) -> CGRect {
        let area = visible.insetBy(dx: 8, dy: 8)
        let crop = screenRect(in: screen)
        let x = max(area.minX, min(crop.midX - size.width / 2, area.maxX - size.width))
        let y = max(area.minY, min(crop.midY - size.height / 2, area.maxY - size.height))
        let locations = [
            CGPoint(x: x, y: crop.minY - 10 - size.height),
            CGPoint(x: x, y: crop.maxY + 10),
            CGPoint(x: crop.maxX + 10, y: y),
            CGPoint(x: crop.minX - 10 - size.width, y: y)
        ]
        for origin in locations {
            let frame = CGRect(origin: origin, size: size)
            if area.contains(frame) { return frame.integral }
        }
        return CGRect(origin: CGPoint(x: area.maxX - size.width, y: area.minY), size: size).integral
    }
}

enum GIFError: Error {
    case invalidFrame, invalidEncoding, noFrames
}

/// The encoder, preview and save task share ownership. No file outlives its final consumer.
final class GIFTemporaryFile: Sendable {
    private static var root: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("SnapClip-GIF", isDirectory: true)
    }

    let url: URL

    init() throws {
        let directory = Self.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        url = directory.appendingPathComponent("recording.gif")
    }

    deinit {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    static func cleanUpExpired(in root: URL = root, now: Date = Date()) {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey]
        guard let children = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys)) else { return }
        let cutOff = now.addingTimeInterval(-24 * 3600)
        for child in children where UUID(uuidString: child.lastPathComponent) != nil {
            guard let values = try? child.resourceValues(forKeys: keys), values.isDirectory == true,
                  values.isSymbolicLink != true, let date = values.contentModificationDate, date < cutOff else { continue }
            try? manager.removeItem(at: child)
        }
    }
}

public struct GIFRecording: Sendable {
    struct Frame: Sendable {
        let rect: CGRect
        let offset: UInt64
        let length: Int
        let delay: Int
    }

    let file: GIFTemporaryFile
    let frames: [Frame]
    public let width: Int
    public let height: Int
    public let byteCount: Int64
    public var isStill: Bool { frames.count == 1 }
    public var duration: TimeInterval { Double(frames.reduce(0) { $0 + $1.delay }) / 100 }

    public func save(to destination: URL) async throws {
        guard destination.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let manager = FileManager.default
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".SnapClip-\(UUID()).gif")
        defer { try? manager.removeItem(at: staging) }
        try manager.copyItem(at: file.url, to: staging)
        try Task.checkCancellation()
        // Replace only after the entire copy succeeds, including across volumes.
        if rename(staging.path, destination.path) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    public static func cleanUpExpiredFiles() async {
        GIFTemporaryFile.cleanUpExpired()
    }
}
