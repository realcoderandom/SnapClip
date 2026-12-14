import CoreGraphics
import Foundation

/// Preserve the original samples, color space and sampling behavior across the
/// process boundary. If we can't represent an input, use the original in-process.
struct VisionBitmap: Codable {
    let width: Int
    let height: Int
    let bitsPerComponent: Int
    let bitsPerPixel: Int
    let bitmapInfo: UInt32
    let colorSpaceName: String
    let interpolate: Bool
    let intent: Int32

    init(_ image: CGImage) throws {
        guard !image.isMask, image.decode == nil, let space = image.colorSpace,
              let name = space.name, CGColorSpace(name: name) == space
        else { throw VisionRecognitionError.invalidImageData }
        width = image.width
        height = image.height
        bitsPerComponent = image.bitsPerComponent
        bitsPerPixel = image.bitsPerPixel
        bitmapInfo = image.bitmapInfo.rawValue
        colorSpaceName = name as String
        interpolate = image.shouldInterpolate
        intent = image.renderingIntent.rawValue
        _ = try byteCount()
    }

    private var rowBytes: Int { width * (bitsPerPixel / 8) }

    func byteCount() throws -> Int {
        let range = 1...VisionRecognitionService.defaultMaxAnalysisDimension
        guard range.contains(width), range.contains(height), [8, 16].contains(bitsPerComponent),
              [8, 16, 24, 32, 48, 64].contains(bitsPerPixel) else { throw VisionRecognitionError.invalidImageData }
        return rowBytes * height
    }

    func makeImage(_ data: CFData) throws -> CGImage {
        guard try byteCount() == CFDataGetLength(data),
              let space = CGColorSpace(name: colorSpaceName as CFString),
              let renderingIntent = CGColorRenderingIntent(rawValue: intent),
              let provider = CGDataProvider(data: data),
              let image = CGImage(
                width: width, height: height, bitsPerComponent: bitsPerComponent, bitsPerPixel: bitsPerPixel,
                bytesPerRow: rowBytes, space: space, bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                provider: provider, decode: nil, shouldInterpolate: interpolate, intent: renderingIntent
              ) else { throw VisionRecognitionError.invalidImageData }
        return image
    }

    /// Transfer a few rows at a time in the original format. Copying the data
    /// provider wholesale can allocate a second full image or include unselected
    /// screen pixels. The receiver consumes exactly width × height samples.
    func sendPixels(of image: CGImage, write: (Data) throws -> Void) throws {
        let rows = min(64, height)
        guard let space = image.colorSpace,
              let context = CGContext(
                data: nil, width: width, height: rows, bitsPerComponent: bitsPerComponent,
                bytesPerRow: rowBytes, space: space, bitmapInfo: bitmapInfo
              ), context.bitsPerPixel == bitsPerPixel, context.bytesPerRow == rowBytes, let bytes = context.data else {
            // Some ImageIO formats can be read but are not drawable bitmap contexts.
            let count = try byteCount()
            guard image.bytesPerRow == rowBytes, let data = image.dataProvider?.data,
                  CFDataGetLength(data) == count else { throw VisionRecognitionError.invalidImageData }
            return try write(data as Data)
        }
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        try withExtendedLifetime(context) {
            for start in stride(from: 0, to: height, by: rows) {
                try Task.checkCancellation()
                context.draw(image, in: CGRect(x: 0, y: rows - height + start, width: width, height: height))
                let count = min(rows, height - start) * rowBytes
                try write(Data(bytesNoCopy: bytes, count: count, deallocator: .none))
            }
        }
    }
}
