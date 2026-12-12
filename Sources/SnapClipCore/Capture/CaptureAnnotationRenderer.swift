import Accelerate
import CoreGraphics
import CoreImage
import Foundation

/// Renders screenshot annotations (rectangles, arrows, freehand strokes, pixelate mosaic, and Gaussian blur)
/// onto captured `CGImage`s with exact Retina pixel alignment.
public enum CaptureAnnotationRenderer {
    public static let defaultBlockPoints: CGFloat = 9
    public static let defaultBlurRadiusPoints: CGFloat = 11

    // CIContext supports concurrent renders, but the macOS 15 SDK lacks its Sendable
    // annotation. Only the immutable contexts are shared. Filters stay local to each render.
    private struct SharedContext: @unchecked Sendable {
        let context: CIContext

        static let gpu = SharedContext(context: CIContext(options: [.cacheIntermediates: false]))
        static let software = SharedContext(context: CIContext(options: [
            .useSoftwareRenderer: true,
            .cacheIntermediates: false
        ]))
    }

    private struct RedactEffectRegion {
        let image: CGImage
        let bottomLeftRect: CGRect
    }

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
        try render(
            displayImage: displayImage,
            selectionRectInView: selectionRectInView,
            viewSize: viewSize,
            annotations: annotations
        ) { mode, source, blockSize, radius in
            switch mode {
            case .pixelate:
                return makePixelatedImage(from: source, blockSizePixels: blockSize)
            case .gaussian:
                return makeBlurredImage(from: source, radiusPixels: radius)
            }
        }
    }

    typealias RedactionEffect = (
        _ mode: CaptureBlurMode, _ source: CGImage, _ blockSizePixels: Int, _ blurRadiusPixels: CGFloat
    ) -> CGImage?

    static func render(
        displayImage: CGImage,
        selectionRectInView: CGRect,
        viewSize: CGSize,
        annotations: [CaptureAnnotation],
        makeEffect: RedactionEffect
    ) throws -> CGImage {
        let (cropped, pixelRect) = try ScreenCaptureService.cropWithPixelRect(
            displayImage: displayImage,
            selectionRectInView: selectionRectInView,
            viewSize: viewSize
        )
        guard !annotations.isEmpty else {
            return cropped
        }

        let scaleX = CGFloat(displayImage.width) / viewSize.width
        let scaleY = CGFloat(displayImage.height) / viewSize.height
        let originInView = CGPoint(x: pixelRect.minX / scaleX, y: pixelRect.minY / scaleY)

        let avgScale = max(1, (scaleX + scaleY) * 0.5)
        let pixelBounds = CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height)

        let pixelateBlockSize = max(4, Int((defaultBlockPoints * avgScale).rounded()))
        let gaussianRadius = max(4, defaultBlurRadiusPoints * avgScale)

        let pixelatedRegion = makeRedactEffectRegion(
            mode: .pixelate,
            annotations: annotations,
            cropped: cropped,
            pixelBounds: pixelBounds,
            originInView: originInView,
            scaleX: scaleX,
            scaleY: scaleY,
            blockSizePixels: pixelateBlockSize,
            blurRadiusPixels: gaussianRadius,
            makeEffect: makeEffect
        )
        let blurredRegion = makeRedactEffectRegion(
            mode: .gaussian,
            annotations: annotations,
            cropped: cropped,
            pixelBounds: pixelBounds,
            originInView: originInView,
            scaleX: scaleX,
            scaleY: scaleY,
            blockSizePixels: pixelateBlockSize,
            blurRadiusPixels: gaussianRadius,
            makeEffect: makeEffect
        )

        let colorSpace = cropped.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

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

        var index = 0
        while index < annotations.count {
            let annotation = annotations[index]
            switch annotation.kind {
            case .rectangle(let rect, let color, let lineWidth):
                index += 1
                guard rect.width >= 1 || rect.height >= 1 else { continue }
                context.saveGState()
                applyViewTransform(context)
                context.setStrokeColor(color.cgColor)
                context.setLineWidth(lineWidth)
                context.setLineJoin(.round)
                context.stroke(rect)
                context.restoreGState()

            case .arrow(let start, let end, let color, let lineWidth):
                index += 1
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
                index += 1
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

            case .redact(_, let mode, _):
                // Batch consecutive same-mode redact strokes into a single bounded transparency layer
                // to avoid allocating full-image offscreen buffers per stroke while preserving z-order.
                var batch: [(points: [CGPoint], brushWidth: CGFloat)] = []
                var batchTopLeftRect = CGRect.null
                while index < annotations.count,
                      case .redact(let pts, let nextMode, let width) = annotations[index].kind,
                      nextMode == mode {
                    index += 1
                    guard !pts.isEmpty else { continue }
                    batch.append((pts, width))
                    let strokePixelRect = topLeftPixelBounds(
                        for: pts,
                        brushWidth: width,
                        originInView: originInView,
                        scaleX: scaleX,
                        scaleY: scaleY,
                        clampedTo: pixelBounds
                    )
                    if !strokePixelRect.isEmpty {
                        batchTopLeftRect = batchTopLeftRect.union(strokePixelRect)
                    }
                }

                // Only strokes outside the crop may be skipped. A missing effect for a visible
                // stroke must abort the entire export so the underlying pixels are never exposed.
                guard !batchTopLeftRect.isEmpty else { continue }
                guard let effectRegion = (mode == .pixelate) ? pixelatedRegion : blurredRegion else {
                    throw ScreenCaptureError.redactionFailed
                }

                let batchBottomLeftRect = CGRect(
                    x: batchTopLeftRect.minX,
                    y: CGFloat(cropped.height) - batchTopLeftRect.maxY,
                    width: batchTopLeftRect.width,
                    height: batchTopLeftRect.height
                )

                context.saveGState()
                context.clip(to: batchBottomLeftRect)
                context.beginTransparencyLayer(in: batchBottomLeftRect, auxiliaryInfo: nil)

                // 1. Draw opaque mask strokes in top-left view coordinates.
                context.saveGState()
                applyViewTransform(context)
                context.setFillColor(CGColor(gray: 0, alpha: 1))
                context.setStrokeColor(CGColor(gray: 0, alpha: 1))
                context.setLineCap(.round)
                context.setLineJoin(.round)
                for stroke in batch {
                    guard let first = stroke.points.first else { continue }
                    if stroke.points.count == 1 {
                        let dot = CGRect(
                            x: first.x - stroke.brushWidth / 2,
                            y: first.y - stroke.brushWidth / 2,
                            width: stroke.brushWidth,
                            height: stroke.brushWidth
                        )
                        context.fillEllipse(in: dot)
                    } else {
                        context.setLineWidth(stroke.brushWidth)
                        addSmoothStrokePath(points: stroke.points, to: context, redactionWidth: stroke.brushWidth)
                        context.strokePath()
                    }
                }
                context.restoreGState()

                // 2. Composite the unflipped effect sub-image strictly inside the painted mask.
                context.setBlendMode(.sourceIn)
                context.draw(effectRegion.image, in: effectRegion.bottomLeftRect)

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

    private static func topLeftPixelBounds(
        for points: [CGPoint],
        brushWidth: CGFloat,
        originInView: CGPoint,
        scaleX: CGFloat,
        scaleY: CGFloat,
        clampedTo pixelBounds: CGRect
    ) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for point in points.dropFirst() {
            if point.x < minX { minX = point.x }
            if point.x > maxX { maxX = point.x }
            if point.y < minY { minY = point.y }
            if point.y > maxY { maxY = point.y }
        }
        let padX = (brushWidth * 0.5 + 2) * scaleX
        let padY = (brushWidth * 0.5 + 2) * scaleY
        let pxMinX = (minX - originInView.x) * scaleX - padX
        let pxMaxX = (maxX - originInView.x) * scaleX + padX
        let pxMinY = (minY - originInView.y) * scaleY - padY
        let pxMaxY = (maxY - originInView.y) * scaleY + padY
        let rect = CGRect(
            x: floor(pxMinX),
            y: floor(pxMinY),
            width: ceil(pxMaxX) - floor(pxMinX),
            height: ceil(pxMaxY) - floor(pxMinY)
        )
        return rect.intersection(pixelBounds)
    }

    private static func makeRedactEffectRegion(
        mode: CaptureBlurMode,
        annotations: [CaptureAnnotation],
        cropped: CGImage,
        pixelBounds: CGRect,
        originInView: CGPoint,
        scaleX: CGFloat,
        scaleY: CGFloat,
        blockSizePixels: Int,
        blurRadiusPixels: CGFloat,
        makeEffect: RedactionEffect
    ) -> RedactEffectRegion? {
        var unionTopLeft = CGRect.null
        for annotation in annotations {
            guard case .redact(let points, let redactMode, let brushWidth) = annotation.kind,
                  redactMode == mode,
                  !points.isEmpty else {
                continue
            }
            let rect = topLeftPixelBounds(
                for: points,
                brushWidth: brushWidth,
                originInView: originInView,
                scaleX: scaleX,
                scaleY: scaleY,
                clampedTo: pixelBounds
            )
            if !rect.isEmpty {
                unionTopLeft = unionTopLeft.union(rect)
            }
        }
        guard !unionTopLeft.isNull, !unionTopLeft.isEmpty else {
            return nil
        }

        let regionTopLeft: CGRect
        switch mode {
        case .pixelate:
            let block = CGFloat(max(2, blockSizePixels))
            let alignedMinX = floor(unionTopLeft.minX / block) * block
            let alignedMinY = floor(unionTopLeft.minY / block) * block
            let alignedMaxX = ceil(unionTopLeft.maxX / block) * block
            let alignedMaxY = ceil(unionTopLeft.maxY / block) * block
            regionTopLeft = CGRect(
                x: alignedMinX,
                y: alignedMinY,
                width: alignedMaxX - alignedMinX,
                height: alignedMaxY - alignedMinY
            ).intersection(pixelBounds)

        case .gaussian:
            // Pad by 3-sigma so Gaussian kernel edge falloff matches full-image blur inside strokes.
            let pad = ceil(blurRadiusPixels * 3)
            regionTopLeft = unionTopLeft.insetBy(dx: -pad, dy: -pad).integral.intersection(pixelBounds)
        }

        guard regionTopLeft.width >= 1, regionTopLeft.height >= 1 else {
            return nil
        }

        let sourceSubImage: CGImage
        let targetTopLeft: CGRect
        if regionTopLeft == pixelBounds {
            sourceSubImage = cropped
            targetTopLeft = pixelBounds
        } else if let sub = cropped.cropping(to: regionTopLeft) {
            sourceSubImage = sub
            targetTopLeft = regionTopLeft
        } else {
            sourceSubImage = cropped
            targetTopLeft = pixelBounds
        }

        let effectImage = autoreleasepool {
            makeEffect(mode, sourceSubImage, blockSizePixels, blurRadiusPixels)
        }
        guard let effectImage else { return nil }

        let bottomLeftRect = CGRect(
            x: targetTopLeft.minX,
            y: CGFloat(cropped.height) - targetTopLeft.maxY,
            width: targetTopLeft.width,
            height: targetTopLeft.height
        )
        return RedactEffectRegion(image: effectImage, bottomLeftRect: bottomLeftRect)
    }

    private static func addSmoothStrokePath(
        points: [CGPoint], to context: CGContext, redactionWidth: CGFloat? = nil
    ) {
        guard let first = points.first else { return }
        context.beginPath()
        context.move(to: first)
        if points.count == 2 {
            context.addLine(to: points[1])
            return
        }
        var start = first
        for i in 1..<(points.count - 1) {
            let join = CaptureStrokeJoin(
                start: start, control: points[i], next: points[i + 1], redactionWidth: redactionWidth
            )
            if join.preserveCorner {
                context.addLine(to: points[i])
                context.addLine(to: join.midpoint)
            } else {
                context.addQuadCurve(to: join.midpoint, control: points[i])
            }
            start = join.midpoint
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
        autoreleasepool {
            let input = CIImage(cgImage: source)
            let extent = input.extent
            guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
            filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
            filter.setValue(radius, forKey: kCIInputRadiusKey)
            guard let output = filter.outputImage?.cropped(to: extent) else { return nil }

            if let image = SharedContext.gpu.context.createCGImage(output, from: extent) {
                return image
            }
            return SharedContext.software.context.createCGImage(output, from: extent)
        }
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
