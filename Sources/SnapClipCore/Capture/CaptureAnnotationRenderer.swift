import Accelerate
import CoreGraphics
import CoreImage
import Foundation

/// Composites display-local markup at the captured pixel scale.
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

        return blur(baseImage, radius: max(1, radiusPixels), primary: makeCIGaussianBlurredImage)
    }

    static func blur(
        _ source: CGImage, radius: CGFloat, primary: (CGImage, CGFloat) -> CGImage?
    ) -> CGImage? {
        primary(source, radius) ?? makeVImageBlurredImage(from: source, radius: radius)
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

        // Burn opaque covers into the source before sampling neighboring blur or mosaic pixels.
        let covers = annotations.filter(\.isSolidCover)
        let effectSource: CGImage
        if !covers.isEmpty && annotations.contains(where: { $0.redactMode != nil }) {
            context.saveGState()
            applyViewTransform(context)
            for cover in covers { cover.draw(in: context) }
            context.restoreGState()
            guard let covered = context.makeImage() else { throw ScreenCaptureError.redactionFailed }
            effectSource = covered
        } else {
            effectSource = cropped
        }
        let pixelatedRegion = makeRedactEffectRegion(
            mode: .pixelate,
            annotations: annotations,
            cropped: effectSource,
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
            cropped: effectSource,
            pixelBounds: pixelBounds,
            originInView: originInView,
            scaleX: scaleX,
            scaleY: scaleY,
            blockSizePixels: pixelateBlockSize,
            blurRadiusPixels: gaussianRadius,
            makeEffect: makeEffect
        )

        var index = 0
        while index < annotations.count {
            let layer = CaptureMarkupLayer(annotations, startingAt: index)
            index = layer.marks.endIndex
            guard let mode = layer.effect else {
                context.saveGState()
                applyViewTransform(context)
                layer.draw(in: context)
                context.restoreGState()
                continue
            }

            var rect = CGRect.null
            for mark in layer.marks {
                let part = pixelRegion(mark.bounds, origin: originInView,
                                       scaleX: scaleX, scaleY: scaleY, clip: pixelBounds)
                if !part.isEmpty { rect = rect.union(part) }
            }
            guard !rect.isEmpty else { continue }
            guard let effect = mode == .pixelate ? pixelatedRegion : blurredRegion else {
                throw ScreenCaptureError.redactionFailed
            }
            let clip = CGRect(x: rect.minX, y: pixelBounds.height - rect.maxY, width: rect.width, height: rect.height)
            context.saveGState()
            context.clip(to: clip)
            context.beginTransparencyLayer(in: clip, auxiliaryInfo: nil)
            context.saveGState()
            applyViewTransform(context)
            layer.draw(in: context)
            context.restoreGState()
            context.setBlendMode(.sourceIn)
            context.draw(effect.image, in: effect.bottomLeftRect)
            if !covers.isEmpty {
                context.saveGState()
                context.setBlendMode(.sourceAtop)
                applyViewTransform(context)
                let area = context.boundingBoxOfClipPath
                for cover in covers where cover.bounds.intersects(area) { cover.draw(in: context) }
                context.restoreGState()
            }
            context.endTransparencyLayer()
            context.restoreGState()
        }

        guard let rendered = context.makeImage() else {
            throw ScreenCaptureError.captureFailed
        }
        return rendered
    }

    // MARK: - Private Helpers

    private static func pixelRegion(
        _ bounds: CGRect, origin: CGPoint, scaleX: CGFloat, scaleY: CGFloat, clip: CGRect
    ) -> CGRect {
        guard !bounds.isNull else { return .null }
        return bounds.insetBy(dx: -2, dy: -2).offsetBy(dx: -origin.x, dy: -origin.y)
            .applying(CGAffineTransform(scaleX: scaleX, y: scaleY)).integral.intersection(clip)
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
        for annotation in annotations where annotation.redactMode == mode {
            let rect = pixelRegion(annotation.bounds, origin: originInView, scaleX: scaleX, scaleY: scaleY, clip: pixelBounds)
            if !rect.isEmpty { unionTopLeft = unionTopLeft.union(rect) }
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
