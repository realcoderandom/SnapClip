import Accelerate
import CoreGraphics
import CoreImage
import Foundation

/// Renders screenshot annotations (rectangles, arrows, freehand strokes, pixelate mosaic, and Gaussian blur)
/// onto captured `CGImage`s with exact Retina pixel alignment.
public enum CaptureAnnotationRenderer {
    public static let defaultBlockPoints: CGFloat = 9
    public static let defaultBlurRadiusPoints: CGFloat = 11

    /// Produces a pixelated (mosaic) version of `source` using pure CoreGraphics downscale + nearest-neighbor upscale.
    /// Optional `targetSize` allows generating a lighter 1x preview image for the overlay canvas.
    public static func makePixelatedImage(
        from source: CGImage,
        blockSizePixels: Int,
        targetSize: CGSize? = nil
    ) -> CGImage? {
        let outWidth = max(1, Int((targetSize?.width ?? CGFloat(source.width)).rounded()))
        let outHeight = max(1, Int((targetSize?.height ?? CGFloat(source.height)).rounded()))
        let block = max(2, blockSizePixels)

        let smallWidth = max(1, Int((CGFloat(outWidth) / CGFloat(block)).rounded(.up)))
        let smallHeight = max(1, Int((CGFloat(outHeight) / CGFloat(block)).rounded(.up)))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        guard let smallContext = CGContext(
            data: nil,
            width: smallWidth,
            height: smallHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        smallContext.interpolationQuality = .medium
        smallContext.draw(source, in: CGRect(x: 0, y: 0, width: smallWidth, height: smallHeight))
        guard let smallImage = smallContext.makeImage() else { return nil }

        guard let outContext = CGContext(
            data: nil,
            width: outWidth,
            height: outHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        outContext.interpolationQuality = .none
        outContext.draw(smallImage, in: CGRect(x: 0, y: 0, width: outWidth, height: outHeight))
        return outContext.makeImage()
    }

    /// Produces a Gaussian-blurred version of `source`.
    /// Uses `CIGaussianBlur` with edge clamping and falls back to software CIContext / vImage tent blur if GPU is unavailable.
    public static func makeBlurredImage(
        from source: CGImage,
        radiusPixels: CGFloat,
        targetSize: CGSize? = nil
    ) -> CGImage? {
        let baseImage: CGImage
        if let targetSize {
            let outWidth = max(1, Int(targetSize.width.rounded()))
            let outHeight = max(1, Int(targetSize.height.rounded()))
            if outWidth != source.width || outHeight != source.height,
               let resized = resizeImage(source, width: outWidth, height: outHeight) {
                baseImage = resized
            } else {
                baseImage = source
            }
        } else {
            baseImage = source
        }

        let clampedRadius = max(1, radiusPixels)
        if let ciBlurred = makeCIGaussianBlurredImage(from: baseImage, radius: clampedRadius) {
            return ciBlurred
        }

        return makeVImageBlurredImage(from: baseImage, radius: clampedRadius)
    }

    /// Crops `displayImage` to `selectionRectInView` and composites all `annotations` in chronological order.
    public static func render(
        displayImage: CGImage,
        selectionRectInView: CGRect,
        viewSize: CGSize,
        annotations: [CaptureAnnotation]
    ) throws -> CGImage {
        let captureService = ScreenCaptureService()
        let cropped = try captureService.crop(
            displayImage: displayImage,
            selectionRectInView: selectionRectInView,
            viewSize: viewSize
        )
        guard !annotations.isEmpty else {
            return cropped
        }

        let scaleX = CGFloat(displayImage.width) / viewSize.width
        let scaleY = CGFloat(displayImage.height) / viewSize.height
        let pixelOriginX = max(0, selectionRectInView.origin.x * scaleX).rounded(.down)
        let pixelOriginY = max(0, selectionRectInView.origin.y * scaleY).rounded(.down)
        let originInView = CGPoint(x: pixelOriginX / scaleX, y: pixelOriginY / scaleY)

        let avgScale = max(1, (scaleX + scaleY) * 0.5)
        let needsPixelate = annotations.contains { $0.redactMode == .pixelate }
        let needsGaussian = annotations.contains { $0.redactMode == .gaussian }

        let pixelatedCrop = needsPixelate
            ? makePixelatedImage(
                from: cropped,
                blockSizePixels: max(4, Int((defaultBlockPoints * avgScale).rounded()))
            )
            : nil
        let blurredCrop = needsGaussian
            ? makeBlurredImage(
                from: cropped,
                radiusPixels: max(4, defaultBlurRadiusPoints * avgScale)
            )
            : nil

        let colorSpace = cropped.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let pixelBounds = CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height)

        guard let context = CGContext(
            data: nil,
            width: cropped.width,
            height: cropped.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw ScreenCaptureError.captureFailed
        }

        // Base unflipped draw of the cropped screenshot.
        context.draw(cropped, in: pixelBounds)

        // Transform to display-local top-left view coordinates aligned with `cropped`.
        let applyViewTransform: (CGContext) -> Void = { ctx in
            ctx.translateBy(x: 0, y: CGFloat(cropped.height))
            ctx.scaleBy(x: scaleX, y: -scaleY)
            ctx.translateBy(x: -originInView.x, y: -originInView.y)
        }

        for annotation in annotations {
            switch annotation.kind {
            case .rectangle(let rect, let color, let lineWidth):
                guard rect.width >= 1 || rect.height >= 1 else { continue }
                context.saveGState()
                applyViewTransform(context)
                context.setStrokeColor(color.cgColor)
                context.setLineWidth(lineWidth)
                context.setLineJoin(.round)
                context.stroke(rect)
                context.restoreGState()

            case .arrow(let start, let end, let color, let lineWidth):
                guard let arrow = CaptureArrowShape.make(start: start, end: end, lineWidth: lineWidth) else {
                    continue
                }
                context.saveGState()
                applyViewTransform(context)
                context.setStrokeColor(color.cgColor)
                context.setFillColor(color.cgColor)
                context.setLineWidth(lineWidth)
                context.setLineCap(.round)
                context.setLineJoin(.round)

                context.beginPath()
                context.move(to: arrow.shaftStart)
                context.addLine(to: arrow.shaftEnd)
                context.strokePath()

                context.beginPath()
                context.move(to: arrow.tip)
                context.addLine(to: arrow.leftWing)
                context.addLine(to: arrow.rightWing)
                context.closePath()
                context.fillPath()
                context.restoreGState()

            case .freehand(let points, let color, let lineWidth):
                guard let first = points.first else { continue }
                context.saveGState()
                applyViewTransform(context)
                context.setStrokeColor(color.cgColor)
                context.setFillColor(color.cgColor)
                if points.count == 1 {
                    let dot = CGRect(
                        x: first.x - lineWidth / 2,
                        y: first.y - lineWidth / 2,
                        width: lineWidth,
                        height: lineWidth
                    )
                    context.fillEllipse(in: dot)
                } else {
                    context.setLineWidth(lineWidth)
                    context.setLineCap(.round)
                    context.setLineJoin(.round)
                    addSmoothStrokePath(points: points, to: context)
                    context.strokePath()
                }
                context.restoreGState()

            case .redact(let points, let mode, let brushWidth):
                guard let first = points.first else { continue }
                let effectImage = (mode == .pixelate) ? pixelatedCrop : blurredCrop
                guard let effectImage else { continue }

                context.saveGState()
                context.beginTransparencyLayer(auxiliaryInfo: nil)

                // 1. Draw opaque mask stroke in top-left view coordinates.
                context.saveGState()
                applyViewTransform(context)
                context.setFillColor(CGColor(gray: 0, alpha: 1))
                context.setStrokeColor(CGColor(gray: 0, alpha: 1))
                if points.count == 1 {
                    let dot = CGRect(
                        x: first.x - brushWidth / 2,
                        y: first.y - brushWidth / 2,
                        width: brushWidth,
                        height: brushWidth
                    )
                    context.fillEllipse(in: dot)
                } else {
                    context.setLineWidth(brushWidth)
                    context.setLineCap(.round)
                    context.setLineJoin(.round)
                    addSmoothStrokePath(points: points, to: context)
                    context.strokePath()
                }
                context.restoreGState()

                // 2. Composite the unflipped effect image strictly inside the painted mask.
                context.setBlendMode(.sourceIn)
                context.draw(effectImage, in: pixelBounds)

                context.endTransparencyLayer()
                context.restoreGState()
            }
        }

        guard let rendered = context.makeImage() else {
            throw ScreenCaptureError.captureFailed
        }
        return rendered
    }

    // MARK: - Private Helpers

    private static func addSmoothStrokePath(points: [CGPoint], to context: CGContext) {
        guard let first = points.first else { return }
        context.beginPath()
        context.move(to: first)
        if points.count == 2 {
            context.addLine(to: points[1])
            return
        }
        for i in 1..<(points.count - 1) {
            let mid = CGPoint(
                x: (points[i].x + points[i + 1].x) * 0.5,
                y: (points[i].y + points[i + 1].y) * 0.5
            )
            context.addQuadCurve(to: mid, control: points[i])
        }
        if let last = points.last {
            context.addLine(to: last)
        }
    }

    private static func resizeImage(_ source: CGImage, width: Int, height: Int) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func makeCIGaussianBlurredImage(from source: CGImage, radius: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: source)
        let extent = input.extent
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: extent) else { return nil }

        let gpuContext = CIContext(options: [.cacheIntermediates: false])
        if let image = gpuContext.createCGImage(output, from: extent) {
            return image
        }

        let softwareContext = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
        return softwareContext.createCGImage(output, from: extent)
    }

    private static func makeVImageBlurredImage(from source: CGImage, radius: CGFloat) -> CGImage? {
        let width = source.width
        let height = source.height
        let bytesPerRow = width * 4
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        var srcData = [UInt8](repeating: 0, count: height * bytesPerRow)
        var dstData = [UInt8](repeating: 0, count: height * bytesPerRow)

        let drawn: Bool = srcData.withUnsafeMutableBytes { rawBuf in
            guard let base = rawBuf.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            ctx.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        var kernel = UInt32(max(3, Int((radius * 2).rounded())))
        if kernel % 2 == 0 { kernel += 1 }

        let status: vImage_Error = srcData.withUnsafeMutableBytes { srcPtr in
            dstData.withUnsafeMutableBytes { dstPtr in
                var srcBuffer = vImage_Buffer(
                    data: srcPtr.baseAddress,
                    height: vImagePixelCount(height),
                    width: vImagePixelCount(width),
                    rowBytes: bytesPerRow
                )
                var dstBuffer = vImage_Buffer(
                    data: dstPtr.baseAddress,
                    height: vImagePixelCount(height),
                    width: vImagePixelCount(width),
                    rowBytes: bytesPerRow
                )
                return vImageTentConvolve_ARGB8888(
                    &srcBuffer,
                    &dstBuffer,
                    nil,
                    0,
                    0,
                    kernel,
                    kernel,
                    nil,
                    vImage_Flags(kvImageEdgeExtend)
                )
            }
        }
        guard status == kvImageNoError else { return nil }

        return dstData.withUnsafeMutableBytes { dstPtr in
            guard let base = dstPtr.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else {
                return nil
            }
            return ctx.makeImage()
        }
    }
}
