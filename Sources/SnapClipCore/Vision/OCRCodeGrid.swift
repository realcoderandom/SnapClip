import Accelerate
import CoreGraphics
import Foundation

/// Live Text provides a transcript without bounding boxes. For a flat, monospaced
/// screenshot, measure the occupied cells in each line without running OCR again.
struct OCRCodeGrid {
    struct Line {
        let center: Double
        let columns: [Int]
    }

    let lines: [Line]
    let pitch: Double

    init?(_ image: CGImage) {
        let width = image.width, height = image.height
        let limit = VisionRecognitionService.defaultMaxAnalysisDimension
        guard width >= 24, height >= 10, max(width, height) <= 4096, width * height <= limit * limit,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
              let data = context.data else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let grid = withExtendedLifetime(context, {
            Self.measure(data: data, width: width, height: height)
        }) else { return nil }
        self = grid
    }

    private init(lines: [Line], pitch: Double) {
        self.lines = lines
        self.pitch = pitch
    }

    private static func measure(data: UnsafeMutableRawPointer, width: Int, height: Int) -> OCRCodeGrid? {
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var shades = [Int](repeating: 0, count: 256)
        let sampleStride = max(1, width * height / 8192)
        for index in stride(from: 0, to: width * height, by: sampleStride) {
            shades[Int(pixels[index])] += 1
        }
        guard let background = shades.indices.max(by: { shades[$0] < shades[$1] }),
              shades[background] >= width * height / sampleStride / 3 else { return nil }

        // Reuse the grayscale buffer for a binary ink mask. Work by scanline so
        // even a large pin doesn't spend a Swift loop iteration on every pixel.
        let mask: [UInt8] = shades.indices.map { abs($0 - background) >= 42 ? 1 : 0 }
        var input = vImage_Buffer(data: data, height: vImagePixelCount(height),
                                  width: vImagePixelCount(width), rowBytes: width)
        var output = input
        guard vImageTableLookUp_Planar8(&input, &output, mask, vImage_Flags(kvImageNoFlags)) == kvImageNoError
        else { return nil }

        var projection = [Double](repeating: 0, count: width)
        var scanline = projection
        var bands = [Range<Int>]()
        var start = 0
        for y in 0...height {
            guard !Task.isCancelled else { return nil }
            let row = pixels.advanced(by: y * width)
            if y < height, memchr(row, 1, width) != nil {
                vDSP_vfltu8D(row, 1, &scanline, 1, vDSP_Length(width))
                projection.withUnsafeMutableBufferPointer { buffer in
                    vDSP_vaddD(scanline, 1, buffer.baseAddress!, 1, buffer.baseAddress!, 1, vDSP_Length(width))
                }
            } else {
                if y - start >= 3 { bands.append(start..<y) }
                start = y + 1
            }
        }
        guard !bands.isEmpty else { return nil }
        let inkHeight = Double(bands.map(\.count).sorted()[bands.count / 2])
        guard let (pitch, origin) = Self.spacing(in: projection, inkHeight: inkHeight) else { return nil }

        var lines = [Line]()
        for band in bands {
            guard !Task.isCancelled else { return nil }
            var columns = [Int]()
            for (index, left) in stride(from: origin, to: Double(width), by: pitch).enumerated() {
                // Ignore side bearings and antialiasing at the cell edges.
                let lower = max(0, Int((left + 0.13 * pitch).rounded()))
                let upper = min(width, Int((left + 0.87 * pitch).rounded()))
                guard lower < upper else { continue }
                if band.contains(where: { memchr(pixels.advanced(by: $0 * width + lower), 1, upper - lower) != nil }) {
                    columns.append(index)
                }
            }
            if !columns.isEmpty {
                lines.append(Line(center: Double(band.lowerBound + band.upperBound) / 2, columns: columns))
            }
        }
        guard !lines.isEmpty else { return nil }
        return OCRCodeGrid(lines: lines, pitch: pitch)
    }

    /// Monospaced glyphs leave repeated vertical gaps. The strongest frequency near
    /// one glyph width gives the character advance, and its phase gives the first cell.
    private static func spacing(in projection: [Double], inkHeight: Double) -> (Double, Double)? {
        let count = 1 << Int(ceil(log2(Double(projection.count) * 6)))
        guard let transform = try? vDSP.DiscreteFourierTransform(
            count: count, direction: .forward, transformType: .complexComplex, ofType: Double.self
        ) else { return nil }
        let padded = projection + [Double](repeating: 0, count: count - projection.count)
        let spectrum = transform.transform(real: padded, imaginary: [Double](repeating: 0, count: count))
        let low = max(1, Int(Double(count) / (inkHeight * 1.15)))
        let high = Int(Double(count) / max(4, inkHeight * 0.48))
        func amplitude(_ i: Int) -> Double { hypot(spectrum.real[i], spectrum.imaginary[i]) }
        guard low < high, let peak = (low...high).max(by: { amplitude($0) < amplitude($1) }),
              amplitude(peak) > 0.18 * spectrum.real[0] else { return nil }
        let pitch = Double(count) / Double(peak)
        let phase = atan2(spectrum.imaginary[peak], spectrum.real[peak])
        return (pitch, (-phase / (2 * .pi) - 0.5) * pitch)
    }
}
