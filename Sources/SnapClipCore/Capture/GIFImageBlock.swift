import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Image I/O quantizes and compresses one opaque rectangle at a time. Reuse
/// its LZW sub-blocks verbatim, relocating its palette to this frame.
struct GIFImageBlock {
    let rect: CGRect
    private let data: Data
    private let transparent: UInt8?

    static func header(width: Int, height: Int, loop: Bool) -> Data {
        var bytes = Data("GIF89a".utf8)
        bytes.appendWord(width)
        bytes.appendWord(height)
        bytes.append(contentsOf: [0x70, 0, 0]) // no shared palette
        if loop {
            bytes.append(contentsOf: [0x21, 0xff, 11])
            bytes.append(contentsOf: "NETSCAPE2.0".utf8)
            bytes.append(contentsOf: [3, 1, 0, 0, 0])
        }
        return bytes
    }

    init(image: CGImage, rect: CGRect) throws {
        guard let crop = image.cropping(to: rect) else { throw GIFError.invalidFrame }
        let bytes = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(bytes, UTType.gif.identifier as CFString, 1, nil) else {
            throw GIFError.invalidEncoding
        }
        CGImageDestinationAddImage(output, crop, nil)
        guard CGImageDestinationFinalize(output) else { throw GIFError.invalidEncoding }
        try self.init(encoded: bytes as Data, rect: rect)
    }

    // Accept only a single, internally generated image. Check every variable-length field.
    init(encoded: Data, rect: CGRect) throws {
        var reader = GIFReader(data: encoded)
        let header = try reader.take(13)
        guard (header.starts(with: "GIF89a".utf8) || header.starts(with: "GIF87a".utf8)),
              header.word(6) == Int(rect.width), header.word(8) == Int(rect.height) else {
            throw GIFError.invalidEncoding
        }
        var flags = header[10]
        var palette = try reader.palette(flags)
        var transparent: UInt8?
        while try reader.peek() == 0x21 {
            let ext = try reader.take(2)
            if ext.last == 0xf9 {
                let control = try reader.take(6)
                guard control.first == 4, control.last == 0 else { throw GIFError.invalidEncoding }
                if control[control.startIndex + 1] & 1 != 0 {
                    transparent = control[control.startIndex + 4]
                }
            } else {
                try reader.skipBlocks()
            }
        }
        let descriptor = try reader.take(10)
        guard descriptor.first == 0x2c, descriptor.word(1) == 0, descriptor.word(3) == 0,
              descriptor.word(5) == Int(rect.width), descriptor.word(7) == Int(rect.height) else {
            throw GIFError.invalidEncoding
        }
        let localFlags = descriptor[descriptor.startIndex + 9]
        if localFlags & 0x80 != 0 {
            flags = localFlags
            palette = try reader.palette(flags)
        }
        guard !palette.isEmpty, Int(transparent ?? 0) * 3 < palette.count else { throw GIFError.invalidEncoding }
        let start = reader.index
        guard (2...8).contains(try reader.peek()) else { throw GIFError.invalidEncoding }
        _ = try reader.take(1)
        guard try reader.peek() != 0 else { throw GIFError.invalidEncoding }
        try reader.skipBlocks()
        guard try reader.peek() == 0x3b, reader.index == encoded.endIndex - 1 else {
            throw GIFError.invalidEncoding
        }

        var block = Data([0x2c])
        block.appendWord(Int(rect.minX))
        block.appendWord(Int(rect.minY))
        block.appendWord(Int(rect.width))
        block.appendWord(Int(rect.height))
        block.append(0x80 | (localFlags & 0x40) | (flags & 7))
        block.append(palette)
        block.append(encoded[start..<reader.index])
        self.rect = rect
        self.data = block
        self.transparent = transparent
    }

    func packet(delay: Int) -> Data {
        // Disposal method 1 keeps pixels outside the following update intact.
        var packet = Data([0x21, 0xf9, 4, transparent == nil ? 4 : 5])
        packet.appendWord(delay)
        packet.append(contentsOf: [transparent ?? 0, 0])
        packet.append(data)
        return packet
    }

    /// Decode just this patch without retaining or replaying the preceding animation.
    static func decode(_ packet: Data, rect: CGRect) throws -> CGImage {
        guard packet.count > 18, packet[8] == 0x2c else { throw GIFError.invalidEncoding }
        var image = header(width: Int(rect.width), height: Int(rect.height), loop: false)
        image.append(packet.prefix(9)) // graphic control extension and image separator
        image.append(contentsOf: [0, 0, 0, 0]) // local origin
        image.append(packet.dropFirst(13))
        image.append(0x3b)
        guard let source = CGImageSourceCreateWithData(image as CFData, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil),
              decoded.width == Int(rect.width), decoded.height == Int(rect.height) else {
            throw GIFError.invalidEncoding
        }
        return decoded
    }
}

private struct GIFReader {
    let data: Data
    var index = 0

    func peek() throws -> UInt8 {
        guard data.indices.contains(index) else { throw GIFError.invalidEncoding }
        return data[index]
    }

    mutating func take(_ count: Int) throws -> Data {
        guard index >= data.startIndex, count <= data.endIndex - index else { throw GIFError.invalidEncoding }
        defer { index += count }
        return data[index..<(index + count)]
    }

    mutating func palette(_ flags: UInt8) throws -> Data {
        guard flags & 0x80 != 0 else { return Data() }
        return try take(6 << Int(flags & 7))
    }

    mutating func skipBlocks() throws {
        while true {
            let size = try peek()
            index += 1
            if size == 0 { return }
            _ = try take(Int(size))
        }
    }
}

private extension Data {
    mutating func appendWord(_ value: Int) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
    }

    func word(_ offset: Int) -> Int {
        Int(self[startIndex + offset]) | (Int(self[startIndex + offset + 1]) << 8)
    }
}
