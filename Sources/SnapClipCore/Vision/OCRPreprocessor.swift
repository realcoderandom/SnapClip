import Accelerate
import CoreGraphics

/// Single-pass preparation for small UI crops. A nil result keeps the original
/// image (including its color channels) for Vision.
enum OCRPreprocessor {
    static func enhance(_ image: CGImage, maxDimension: Int) -> CGImage? {
        let width = image.width, height = image.height
        // Bound the peak cost independently of the decoder limit. At most 4 MP
        // of grayscale output, with no enlargement of an already downsampled image.
        guard max(width, height) <= min(1280, maxDimension / 2), width * height <= 1_000_000,
              min(width, height) >= 8,
              let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
              shouldEnlarge(image, space: space),
              let output = bitmap(width * 2, height * 2, space),
              let data = output.data else { return nil }

        var target = draw(image, in: output, pixels: data)
        // Measure after resampling so the contrast adjustment preserves antialiasing.
        guard let range = inkRange(target, requireFlatBackground: false) else { return nil }
        let table = (0...255).map { UInt8(clamping: ($0 - range.lowerBound) * 255 / range.count) }
        var input = target
        guard vImageTableLookUp_Planar8(&input, &target, table, vImage_Flags(kvImageNoFlags)) == kvImageNoError
        else { return nil }
        return output.makeImage()
    }

    // End the inspection bitmap's lifetime before allocating the 4× larger output.
    private static func shouldEnlarge(_ image: CGImage, space: CGColorSpace) -> Bool {
        guard let gray = bitmap(image.width, image.height, space), let pixels = gray.data else { return false }
        return withExtendedLifetime(gray) {
            let source = draw(image, in: gray, pixels: pixels)
            guard let levels = inkRange(source, requireFlatBackground: true) else { return false }
            return hasSmallLines(source, contrast: levels.count)
        }
    }

    private static func draw(_ image: CGImage, in context: CGContext, pixels: UnsafeMutableRawPointer) -> vImage_Buffer {
        let bounds = CGRect(x: 0, y: 0, width: context.width, height: context.height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.interpolationQuality = .high
        context.draw(image, in: bounds)
        return vImage_Buffer(
            data: pixels, height: vImagePixelCount(context.height), width: vImagePixelCount(context.width),
            rowBytes: context.bytesPerRow
        )
    }

    private static func inkRange(_ buffer: vImage_Buffer, requireFlatBackground: Bool) -> Range<Int>? {
        var source = buffer
        var histogram = [vImagePixelCount](repeating: 0, count: 256)
        let flags = vImage_Flags(kvImageNoFlags)
        guard vImageHistogramCalculation_Planar8(&source, &histogram, flags) == kvImageNoError else { return nil }

        // Prefer flat UI backgrounds. Ignore outlier pixels at either end of
        // the histogram so a cursor or a thin border cannot set the range.
        let count = source.width * source.height
        if requireFlatBackground, (histogram.max() ?? 0) < count / 3 { return nil }
        let tail = max(1, count / 200)
        var low = 0, high = 255
        var sum: vImagePixelCount = 0
        while low < 255 && sum + histogram[low] < tail {
            sum += histogram[low]
            low += 1
        }
        sum = 0
        while high > low && sum + histogram[high] < tail {
            sum += histogram[high]
            high -= 1
        }
        return high - low >= 12 ? low..<high : nil
    }

    private static func bitmap(_ width: Int, _ height: Int, _ space: CGColorSpace) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue)
    }

    /// Estimate ink height from consecutive rows with several horizontal edges.
    /// The dimensions of a crop alone cannot distinguish a large label from tiny text.
    private static func hasSmallLines(_ buffer: vImage_Buffer, contrast: Int) -> Bool {
        let edge = max(5, contrast / 10)
        // Faint strokes can benefit from enhancement even at a slightly larger size.
        let maxInkHeight = contrast < 64 ? 14 : 12
        let width = Int(buffer.width), height = Int(buffer.height)
        var start = 0, small = 0, lines = 0
        for y in 0...height {
            var edges = 0
            if y < height {
                let row = buffer.data.advanced(by: y * buffer.rowBytes).assumingMemoryBound(to: UInt8.self)
                for x in 1..<width where abs(Int(row[x]) - Int(row[x - 1])) >= edge {
                    edges += 1
                    if edges == 4 { break }
                }
            }
            if edges < 4 {
                let inkHeight = y - start
                if inkHeight >= 5 {
                    lines += 1
                    if inkHeight <= maxInkHeight { small += 1 }
                }
                start = y + 1
            }
        }
        return small > 0 && small * 2 >= lines
    }
}
