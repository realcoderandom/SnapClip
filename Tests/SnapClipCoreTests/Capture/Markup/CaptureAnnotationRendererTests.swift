import Carbon
import CoreGraphics
import ImageIO
import Testing
@testable import SnapClipCore

@Suite("CaptureAnnotationRenderer")
struct CaptureAnnotationRendererTests {
    /// Creates an RGBA CGImage where the top half is pure red and the bottom half is pure blue,
    /// with a vertical white stripe down the center for verifying blur/mosaic & coordinate orientation.
    private func makeTestBackdrop(width: Int, height: Int) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        // CoreGraphics origin is bottom-left: y in [height/2, height) is TOP half visually.
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))

        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))

        // Vertical white stripe in the middle to give high-contrast edges for mosaic/blur tests.
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: width / 2 - 4, y: 0, width: 8, height: height))

        return ctx.makeImage()
    }

    /// Reads an RGBA pixel at top-left coordinates (x, y) from `image`.
    private func pixelRGBA(in image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8)? {
        guard x >= 0, y >= 0, x < image.width, y < image.height else { return nil }
        let bytesPerRow = image.width * 4
        var buffer = [UInt8](repeating: 0, count: image.height * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        let ok: Bool = buffer.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: image.width,
                      height: image.height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard ok else { return nil }

        // In memory after unflipped CGContext.draw, row 0 is the TOP row of the image.
        let offset = y * bytesPerRow + x * 4
        return (buffer[offset], buffer[offset + 1], buffer[offset + 2], buffer[offset + 3])
    }

    @Test("Renders rectangle, arrow, and freehand annotations at Retina 2x coordinates without Y-flip")
    func rendersVectorAnnotationsAtRetinaScale() throws {
        // 2x Retina display: viewSize 200x200 -> image 400x400
        guard let backdrop = makeTestBackdrop(width: 400, height: 400) else {
            Issue.record("Failed to create test backdrop")
            return
        }

        let selection = CGRect(x: 20, y: 20, width: 160, height: 160)
        let annotations: [CaptureAnnotation] = [
            // Green rectangle in the top-left quadrant (view y=30..70 -> inside red top half)
            CaptureAnnotation(kind: .rectangle(
                rect: CGRect(x: 30, y: 30, width: 40, height: 40),
                color: .green,
                lineWidth: 6
            )),
            // Yellow arrow in the bottom-right quadrant (view y=130..160 -> inside blue bottom half)
            CaptureAnnotation(kind: .arrow(
                start: CGPoint(x: 110, y: 140),
                end: CGPoint(x: 160, y: 140),
                color: .yellow,
                lineWidth: 6
            )),
            // Blue freehand stroke across top-right (view y=50 -> inside red top half)
            CaptureAnnotation(kind: .freehand(
                points: [CGPoint(x: 120, y: 50), CGPoint(x: 145, y: 50), CGPoint(x: 165, y: 50)],
                color: .blue,
                lineWidth: 6
            ))
        ]

        let rendered = try CaptureAnnotationRenderer.render(
            displayImage: backdrop,
            selectionRectInView: selection,
            viewSize: CGSize(width: 200, height: 200),
            annotations: annotations
        )

        #expect(rendered.width == 320)
        #expect(rendered.height == 320)

        // Check untouched top-left corner inside crop (view (22, 22) -> crop pixel (4, 4)): should be red.
        let untouchedTop = try #require(pixelRGBA(in: rendered, x: 4, y: 4))
        #expect(untouchedTop.r > 230 && untouchedTop.g < 25 && untouchedTop.b < 25)

        // Check untouched bottom-left corner inside crop (view (22, 175) -> crop pixel (4, 310)): should be blue.
        let untouchedBottom = try #require(pixelRGBA(in: rendered, x: 4, y: 310))
        #expect(untouchedBottom.b > 230 && untouchedBottom.r < 25)

        // Check green rectangle top border (view (50, 30) -> crop pixel (60, 20)): should be green!
        let rectStroke = try #require(pixelRGBA(in: rendered, x: 60, y: 20))
        #expect(rectStroke.g > 170 && rectStroke.r < 90)

        // Check yellow arrow shaft (view (130, 140) -> crop pixel (220, 240)): should be yellow!
        let arrowShaft = try #require(pixelRGBA(in: rendered, x: 220, y: 240))
        #expect(arrowShaft.r > 220 && arrowShaft.g > 180 && arrowShaft.b < 40)

        // Both wings should be visible well beyond the width of the shaft.
        for y in [228, 252] {
            let wing = try #require(pixelRGBA(in: rendered, x: 246, y: y))
            #expect(wing.r > 220 && wing.g > 180 && wing.b < 40)
        }

        // Check blue freehand stroke (view (145, 50) -> crop pixel (250, 60)): should be blue!
        let freehandStroke = try #require(pixelRGBA(in: rendered, x: 250, y: 60))
        #expect(freehandStroke.b > 220 && freehandStroke.r < 40)
    }

    @Test("Rendered annotations align with the rounded, clipped crop origin")
    func rendersClippedFractionalSelection() throws {
        let image = try #require(makeTestBackdrop(width: 400, height: 400))
        let selection = CGRect(x: -10.25, y: 90.75, width: 30.5, height: 40.75)
        let dot = CaptureAnnotation(kind: .freehand(
            points: [CGPoint(x: 10.25, y: 100.75)], color: .green, lineWidth: 2
        ))
        let rendered = try CaptureAnnotationRenderer.render(
            displayImage: image,
            selectionRectInView: selection,
            viewSize: CGSize(width: 200, height: 200),
            annotations: [dot]
        )
        #expect(rendered.width == 41)
        #expect(rendered.height == 82)
        // Top edge rounds down to row 181. The red/blue boundary is row 200 of the original.
        let upper = try #require(pixelRGBA(in: rendered, x: 4, y: 18))
        let lower = try #require(pixelRGBA(in: rendered, x: 4, y: 19))
        let stroke = try #require(pixelRGBA(in: rendered, x: 20, y: 20))
        #expect(upper.r > 230 && lower.b > 230)
        #expect(stroke.g > 170 && stroke.r < 90)
    }

    @Test("An unavailable redaction effect blocks the entire export", arguments: CaptureBlurMode.allCases)
    func failsWhenRedactionCannotRender(failingMode: CaptureBlurMode) throws {
        let image = try #require(makeTestBackdrop(width: 100, height: 100))
        let strokes = CaptureBlurMode.allCases.map { mode in
            // The brush overlaps the crop even though its center is outside.
            CaptureAnnotation(kind: .redact(points: [CGPoint(x: 18, y: 50)], mode: mode, brushWidth: 16))
        }
        #expect(throws: ScreenCaptureError.redactionFailed) {
            try CaptureAnnotationRenderer.render(
                displayImage: image,
                selectionRectInView: CGRect(x: 20, y: 20, width: 60, height: 60),
                viewSize: CGSize(width: 100, height: 100),
                annotations: strokes
            ) { mode, source, _, _ in
                mode == failingMode ? nil : source
            }
        }
    }

    @Test("Drawing with 4, undoing and redoing changes the redaction in the copied PNG")
    @MainActor
    func redactWithKeyboard() async throws {
        let source = try #require(makeTestBackdrop(width: 200, height: 200))
        let frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let state = CaptureSelectionState()
        state.selectWindow(CapturedWindowInfo(id: 1, frameInDisplay: frame, ownerName: "Notes"))
        func copiedStripe() async throws -> UInt8 {
            let crop = try #require(state.requestAction(.copy))
            let output = try await CaptureExportRequest(
                action: .copy, displayImage: source, screenFrame: frame, selection: crop, annotations: state.annotations
            ).prepare()
            guard case .copy(let bytes, _, _) = output else { throw ScreenCaptureError.captureFailed }
            let png = try #require(CGImageSourceCreateWithData(bytes as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(png, 0, nil))
            return try #require(pixelRGBA(in: image, x: 100, y: 40)).g
        }
        try state.pressEditingKey(kVK_ANSI_4)
        state.updateStyle { $0.effect = .gaussian; $0.width = 28 }
        let end = CGPoint(x: 130, y: 40)
        state.dragChanged(startLocation: CGPoint(x: 70, y: 40), location: end, in: frame.size)
        state.endDrag(location: end, in: frame.size)
        // The white stripe blends into the red background only where it was obscured.
        let hidden = try await copiedStripe()
        #expect(hidden < 220)
        try state.pressEditingKey(kVK_ANSI_Z, modifiers: cmdKey)
        #expect(try await copiedStripe() == 255)
        try state.pressEditingKey(kVK_ANSI_Z, modifiers: cmdKey | shiftKey)
        #expect(try await copiedStripe() == hidden)
    }

    @Test("When Core Image fails the fallback obscures only the painted part of the stripe")
    func fallbackBlur() throws {
        let source = try #require(makeTestBackdrop(width: 100, height: 100))
        let crop = CGRect(x: 0, y: 0, width: 100, height: 100)
        let mark = CaptureAnnotation(kind: .redact(
            points: [CGPoint(x: 30, y: 25), CGPoint(x: 70, y: 25)], mode: .gaussian, brushWidth: 20
        ))
        let image = try CaptureAnnotationRenderer.render(
            displayImage: source, selectionRectInView: crop, viewSize: crop.size, annotations: [mark]
        ) { _, region, _, radius in
            CaptureAnnotationRenderer.blur(region, radius: radius) { _, _ in nil }
        }
        let inside = try #require(pixelRGBA(in: image, x: 50, y: 25))
        let outside = try #require(pixelRGBA(in: image, x: 50, y: 42))
        #expect(inside.r > 240 && inside.g < 240 && inside.b < 240 && inside.a == 255)
        #expect(outside.r == 255 && outside.g == 255 && outside.b == 255)
    }

    @Test("Redaction strokes fully outside the crop require no effect image")
    func skipsOffscreenRedactions() throws {
        let image = try #require(makeTestBackdrop(width: 100, height: 100))
        let strokes = CaptureBlurMode.allCases.map { mode in
            CaptureAnnotation(kind: .redact(points: [CGPoint(x: 5, y: 5)], mode: mode, brushWidth: 8))
        }
        let rendered = try CaptureAnnotationRenderer.render(
            displayImage: image,
            selectionRectInView: CGRect(x: 20, y: 20, width: 60, height: 60),
            viewSize: CGSize(width: 100, height: 100),
            annotations: strokes
        ) { _, _, _, _ in
            Issue.record("Expected no effect generation outside the crop")
            return nil
        }
        #expect(rendered.width == 60)
        #expect(rendered.height == 60)
    }

    @Test("Renders pixelate mosaic and Gaussian blur strictly within painted brush strokes")
    func rendersMosaicAndGaussianBlur() throws {
        guard let backdrop = makeTestBackdrop(width: 200, height: 200) else {
            Issue.record("Failed to create test backdrop")
            return
        }

        let selection = CGRect(x: 0, y: 0, width: 200, height: 200)
        let annotations: [CaptureAnnotation] = [
            // Pixelate stroke across the vertical white stripe in the RED top half (y = 40)
            CaptureAnnotation(kind: .redact(
                points: [CGPoint(x: 75, y: 40), CGPoint(x: 125, y: 40)],
                mode: .pixelate,
                brushWidth: 28
            )),
            // Gaussian blur stroke across the vertical white stripe in the BLUE bottom half (y = 160)
            CaptureAnnotation(kind: .redact(
                points: [CGPoint(x: 75, y: 160), CGPoint(x: 125, y: 160)],
                mode: .gaussian,
                brushWidth: 28
            ))
        ]

        let rendered = try CaptureAnnotationRenderer.render(
            displayImage: backdrop,
            selectionRectInView: selection,
            viewSize: CGSize(width: 200, height: 200),
            annotations: annotations
        )

        // Top stripe at y=40 was pixelated across red+white, so pure white center pixel (100, 40)
        // must become blended (reddish-pink: r high, g & b reduced from 255) and NOT flipped to blue!
        let pixelatedCenter = try #require(pixelRGBA(in: rendered, x: 100, y: 40))
        #expect(pixelatedCenter.r > 200)
        #expect(pixelatedCenter.g < 240)
        #expect(pixelatedCenter.b < 240)

        // Untouched stripe in top half at y=80 must remain pure white.
        let untouchedTopStripe = try #require(pixelRGBA(in: rendered, x: 100, y: 80))
        #expect(untouchedTopStripe.r == 255 && untouchedTopStripe.g == 255 && untouchedTopStripe.b == 255)

        // Bottom stripe at y=160 was Gaussian-blurred across blue+white, so (100, 160)
        // must become bluish-white (b high, r & g clearly reduced from 255) and NOT flipped to red!
        let blurredCenter = try #require(pixelRGBA(in: rendered, x: 100, y: 160))
        #expect(blurredCenter.b > 200)
        #expect(blurredCenter.r < 220)
        #expect(blurredCenter.g < 220)

        // Untouched stripe in bottom half at y=120 must remain pure white.
        let untouchedBottomStripe = try #require(pixelRGBA(in: rendered, x: 100, y: 120))
        #expect(untouchedBottomStripe.r == 255 && untouchedBottomStripe.g == 255 && untouchedBottomStripe.b == 255)
    }

    @Test("Export covers the sampled tip of a fast redaction reversal", arguments: CaptureBlurMode.allCases)
    func redactionReversal(mode: CaptureBlurMode) throws {
        let backdrop = try #require(makeTestBackdrop(width: 400, height: 400))
        let start = CGPoint(x: 20, y: 60)
        let turn = CGPoint(x: 100, y: 60)
        let annotation = CaptureAnnotation(kind: .redact(points: [start, turn, start], mode: mode, brushWidth: 24))
        let rendered = try CaptureAnnotationRenderer.render(
            displayImage: backdrop,
            selectionRectInView: CGRect(x: 10, y: 10, width: 160, height: 140),
            viewSize: CGSize(width: 200, height: 200),
            annotations: [annotation]
        )
        // The white stripe at x=200 lies at the turn. Before the fix the mask
        // stopped well short of it. The same stripe outside the brush must stay intact.
        let tip = try #require(pixelRGBA(in: rendered, x: 179, y: 100))
        let untouched = try #require(pixelRGBA(in: rendered, x: 179, y: 150))
        #expect(tip.r > 200 && tip.g < 230 && tip.b < 230)
        #expect(untouched.r == 255 && untouched.g == 255 && untouched.b == 255)
    }

    @Test("Solid covers are opaque at fractional edges and scrub the input of overlapping effects",
          arguments: CaptureBlurMode.allCases)
    func solidCover(mode: CaptureBlurMode) throws {
        let image = try #require(makeTestBackdrop(width: 200, height: 200))
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        var cover = CaptureMarkupStyle(for: .redact)
        cover.effect = nil
        cover.opacity = 0.2
        let rect = CGRect(x: 10.4, y: 10.4, width: 19.7, height: 19.7)
        let redactions = [
            CaptureAnnotation(kind: .init(.redactBox(rect), style: cover)),
            CaptureAnnotation(kind: .init(.redact([CGPoint(x: 70, y: 70)]), style: cover))
        ]
        var effect = CaptureMarkupStyle(for: .redact)
        effect.effect = mode
        let filter = CaptureAnnotation(kind: .init(.redactBox(frame), style: effect))
        let rendered = try CaptureAnnotationRenderer.render(
            displayImage: image, selectionRectInView: frame, viewSize: frame.size, annotations: redactions + [filter]
        ) { _, source, _, _ in
            let sample = self.pixelRGBA(in: source, x: 40, y: 40)
            #expect(sample?.r == 0 && sample?.a == 255)
            return source
        }
        for coordinate in [20, 40, 60, 140] {
            let pixel = try #require(pixelRGBA(in: rendered, x: coordinate, y: coordinate))
            #expect(pixel.r == 0 && pixel.g == 0 && pixel.b == 0 && pixel.a == 255)
        }
        let outside = try #require(pixelRGBA(in: rendered, x: 19, y: 19))
        #expect(outside.r > 230)
        let overlapped = try CaptureAnnotationRenderer.render(
            displayImage: image, selectionRectInView: frame, viewSize: frame.size, annotations: redactions + [filter]
        ) { _, _, _, _ in image }
        let protectedEdge = try #require(pixelRGBA(in: overlapped, x: 20, y: 20))
        #expect(protectedEdge.r == 0 && protectedEdge.g == 0 && protectedEdge.b == 0)
        #expect(throws: ScreenCaptureError.redactionFailed) {
            try CaptureAnnotationRenderer.render(
                displayImage: image, selectionRectInView: frame, viewSize: frame.size, annotations: [filter]
            ) { _, _, _, _ in nil }
        }
    }

    @Test("Redactions on opposite sides of a smaller crop do not require an effect")
    func croppedOutBoxes() throws {
        let image = try #require(makeTestBackdrop(width: 100, height: 100))
        let boxes = [0, 90].map { x in
            CaptureAnnotation(kind: .init(.redactBox(CGRect(x: x, y: 20, width: 10, height: 10)), style: .init(for: .redact)))
        }
        let result = try CaptureAnnotationRenderer.render(
            displayImage: image, selectionRectInView: CGRect(x: 20, y: 20, width: 60, height: 60),
            viewSize: CGSize(width: 100, height: 100), annotations: boxes
        ) { _, _, _, _ in
            Issue.record("Offscreen boxes requested an effect")
            return nil
        }
        #expect(result.width == 60)
    }

    @Test("Retracing a highlighter stroke and filling a highlight box use the same opacity")
    func highlighter() throws {
        let image = try #require(makeTestBackdrop(width: 200, height: 200))
        let frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let style = CaptureMarkupStyle(for: .highlight)
        let start = CGPoint(x: 10, y: 20)
        let stroke = CaptureAnnotation(kind: .init(.highlight([start, CGPoint(x: 85, y: 20), start]), style: style))
        let box = CaptureAnnotation(kind: .init(.highlightBox(CGRect(x: 10, y: 50, width: 70, height: 30)), style: style))
        let result = try CaptureAnnotationRenderer.render(
            displayImage: image, selectionRectInView: frame, viewSize: frame.size, annotations: [stroke, box]
        )
        let retraced = try #require(pixelRGBA(in: result, x: 25, y: 20))
        let fill = try #require(pixelRGBA(in: result, x: 25, y: 60))
        #expect(retraced.g > 60 && retraced.g < 130)
        #expect(abs(Int(retraced.g) - Int(fill.g)) < 3)
        let reentered = CaptureAnnotation(groupID: stroke.groupID, kind: stroke.kind)
        let split = try CaptureAnnotationRenderer.render(
            displayImage: image, selectionRectInView: frame, viewSize: frame.size, annotations: [stroke, reentered]
        )
        let overlap = try #require(pixelRGBA(in: split, x: 25, y: 20))
        #expect(abs(Int(overlap.g) - Int(fill.g)) < 3)
        let independent = try CaptureAnnotationRenderer.render(
            displayImage: image, selectionRectInView: frame, viewSize: frame.size,
            annotations: [stroke, CaptureAnnotation(kind: stroke.kind)]
        )
        let secondStroke = try #require(pixelRGBA(in: independent, x: 25, y: 20))
        #expect(secondStroke.g > overlap.g + 25)
    }

    @Test("Text, badges, dashed lines, double arrows and filled shapes render at the original scale")
    func markup() throws {
        let image = try #require(makeTestBackdrop(width: 240, height: 240))
        let frame = CGRect(x: 0, y: 0, width: 240, height: 240)
        var style = CaptureMarkupStyle(for: .text)
        style.color = .white
        style.bold = true
        style.underline = true
        let text = CaptureAnnotation(kind: .init(.text(CGRect(x: 5, y: 5, width: 105, height: 76), "测 Test\nA"), style: style))
        style.filled = true
        style.rounded = true
        style.doubleArrow = true
        style.dashed = true
        let items: [CaptureAnnotation] = [
            text,
            .init(kind: .init(.rectangle(CGRect(x: 150, y: 15, width: 60, height: 60)), style: style)),
            .init(kind: .init(.ellipse(CGRect(x: 150, y: 150, width: 60, height: 60)), style: style)),
            .init(kind: .init(.line(CGPoint(x: 10, y: 90), CGPoint(x: 100, y: 90)), style: style)),
            .init(kind: .init(.arrow(CGPoint(x: 10, y: 190), CGPoint(x: 105, y: 190)), style: style)),
            .init(kind: .init(.number(center: CGPoint(x: 35, y: 145), value: 1, tip: nil), style: .init(for: .number)))
        ]
        let rendered = try CaptureAnnotationRenderer.render(
            displayImage: image, selectionRectInView: frame, viewSize: frame.size, annotations: items
        )
        let behindText = try #require(pixelRGBA(in: rendered, x: 100, y: 10))
        #expect(behindText.r > 230 && behindText.g < 20 && behindText.b < 20)
        for range in [10..<33, 36..<60] {
            let hasGlyph = range.contains { y in (10...30).contains { x in
                (pixelRGBA(in: rendered, x: x, y: y)?.g ?? 0) > 180
            } }
            #expect(hasGlyph)
        }
        for (x, y) in [(180, 40), (180, 180), (14, 90), (24, 195), (91, 195)] {
            let white = try #require(pixelRGBA(in: rendered, x: x, y: y))
            #expect(white.g > 190)
        }
        for (x, y) in [(150, 15), (150, 150), (24, 90)] {
            let unfilled = try #require(pixelRGBA(in: rendered, x: x, y: y))
            #expect(unfilled.g < 20)
        }
        let badge = try #require(pixelRGBA(in: rendered, x: 25, y: 145))
        #expect(badge.r > 220 && badge.b < 90)
        #expect((30...40).contains { x in (pixelRGBA(in: rendered, x: x, y: 145)?.g ?? 0) > 220 })
    }

    @Test("Batches consecutive redact strokes while preserving interleaved vector z-order")
    func batchedRedactAndInterleavedZOrder() throws {
        guard let backdrop = makeTestBackdrop(width: 240, height: 240) else {
            Issue.record("Failed to create test backdrop")
            return
        }

        let selection = CGRect(x: 20, y: 20, width: 200, height: 200)
        let annotations: [CaptureAnnotation] = [
            // Two consecutive pixelate strokes across the top red+white stripe (batched into one layer)
            CaptureAnnotation(kind: .redact(
                points: [CGPoint(x: 90, y: 50), CGPoint(x: 150, y: 50)],
                mode: .pixelate,
                brushWidth: 24
            )),
            CaptureAnnotation(kind: .redact(
                points: [CGPoint(x: 90, y: 74), CGPoint(x: 150, y: 74)],
                mode: .pixelate,
                brushWidth: 24
            )),
            // Green freehand stroke painted ON TOP of the first pixelate stroke at (120, 50)
            CaptureAnnotation(kind: .freehand(
                points: [CGPoint(x: 100, y: 50), CGPoint(x: 140, y: 50)],
                color: .green,
                lineWidth: 8
            ))
        ]

        let rendered = try CaptureAnnotationRenderer.render(
            displayImage: backdrop,
            selectionRectInView: selection,
            viewSize: CGSize(width: 240, height: 240),
            annotations: annotations
        )

        // View (120, 50) -> crop (100, 30): green freehand stroke must remain on top of mosaic
        let overStroke = try #require(pixelRGBA(in: rendered, x: 100, y: 30))
        #expect(overStroke.g > 170 && overStroke.r < 90)

        // View (120, 74) -> crop (100, 54): second batched mosaic stroke blends white+red stripe
        let secondMosaic = try #require(pixelRGBA(in: rendered, x: 100, y: 54))
        #expect(secondMosaic.r > 200 && secondMosaic.g < 245 && secondMosaic.b < 245)

        // Untouched stripe far below at view (120, 180) -> crop (100, 160): pure white
        let untouched = try #require(pixelRGBA(in: rendered, x: 100, y: 160))
        #expect(untouched.r == 255 && untouched.g == 255 && untouched.b == 255)
    }
}
