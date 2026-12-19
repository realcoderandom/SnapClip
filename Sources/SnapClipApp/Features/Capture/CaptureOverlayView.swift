import AppKit
import CoreGraphics
import SnapClipCore
import SwiftUI

extension CaptureAnnotationColor {
    var swiftUIColor: Color {
        let c = rgba
        return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
    }
}

struct CaptureOverlayView: View {
    let snapshot: DisplayCaptureSnapshot
    let screenSize: CGSize
    let state: CaptureSelectionState
    let previews: CapturePreviewCache
    let onAction: (CaptureAction) -> Void
    let onRecordGIF: () -> Void
    let onToolbarHoverChanged: (Bool) -> Void
    let onInteractionCursorChanged: (CaptureOverlayCursor?) -> Void

    @GestureState private var pointerDown = false
    @State private var alternateCorner = false
    @State private var toolbarOrigin: CGPoint?
    @State private var didShowWindowHint = false
    @State private var hintedRegion: Region?

    private struct Region: Equatable {
        let windowID: CGWindowID
        let rect: CGRect
    }

    private var hintCandidate: Region? {
        guard !didShowWindowHint || hintedRegion != nil,
              state.dragMode == nil, !state.canRestoreSelection, state.isPreviewingRegion,
              let window = state.hoveredWindow, let activeRect else { return nil }
        return Region(windowID: window.id, rect: activeRect)
    }

    private var activeRect: CGRect? {
        state.activeRect
    }

    private var windowLabel: String? {
        guard !state.isDraggingSelection else { return nil }
        return state.isPreviewingWindow ? state.hoveredWindow?.ownerName : state.finalizedLabel
    }

    private var restoringSelection: Bool {
        state.finalizedRect == nil && state.canRestoreSelection && state.dragMode == nil
    }

    private var toolbarLayout: CaptureSelectionGeometry.ToolbarLayout? {
        guard let anchor = state.toolbarAnchor, !state.toolbarHidden else { return nil }
        let layout = CaptureSelectionGeometry.toolbarLayout(
            for: anchor, in: screenSize, alternateCorner: alternateCorner
        )
        let placed = toolbarOrigin.map { layout.moved(to: $0, in: screenSize, crop: anchor) } ?? layout
        if let input = state.editor.input, placed.frame.intersects(input.frame) {
            let away = CaptureSelectionGeometry.toolbarLayout(
                for: anchor, in: screenSize, alternateCorner: !alternateCorner
            )
            if !away.frame.intersects(input.frame) { return away }
        }
        return placed
    }

    var body: some View {
        let candidate = hintCandidate
        ZStack(alignment: .topLeading) {
            if let clipRect = state.finalizedRect, !state.isDraggingSelection {
                // Crop outside the drawing closures so changing the crop never rebuilds old paths.
                ZStack {
                    CaptureDrawingLayer(state: state, previews: previews, screenSize: screenSize, draft: false)
                    CaptureDrawingLayer(state: state, previews: previews, screenSize: screenSize, draft: true)
                }
                .clipShape(SelectionClip(rect: clipRect))
                .allowsHitTesting(false)
            }
            CaptureDimmingMask(activeRect: activeRect, screenSize: screenSize)
                .equatable()
                .allowsHitTesting(false)

            // Dedicated interaction layer underneath the floating toolbar
            Color.clear
                .frame(width: screenSize.width, height: screenSize.height)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .updating($pointerDown) { _, down, _ in down = true }
                        .onChanged { value in
                            handleDragChanged(value)
                        }
                        .onEnded { value in
                            handleDragEnded(value)
                        }
                )
                .onChange(of: pointerDown) { _, down in
                    // SwiftUI also resets GestureState when a gesture is interrupted.
                    if !down, state.dragMode != nil {
                        state.cancelDrag(waitForRelease: false)
                        onInteractionCursorChanged(nil)
                    }
                }

            // Selection / Window highlight frame + resize handles + dimensions HUD
            if let rect = activeRect, rect.width > 1, rect.height > 1 {
                if let x = state.snapGuides.x {
                    snapGuide(from: CGPoint(x: x, y: 0), to: CGPoint(x: x, y: screenSize.height))
                }
                if let y = state.snapGuides.y {
                    snapGuide(from: CGPoint(x: 0, y: y), to: CGPoint(x: screenSize.width, y: y))
                }
                selectionFrameOverlay(
                    rect: rect,
                    isWindowPreview: state.isPreviewingWindow,
                    showResizeHandles: state.finalizedRect != nil && state.activeTool == nil &&
                        !state.editor.hasSelection && state.editor.input == nil && !state.isDraggingSelection && !state.toolbarHidden
                )
                .allowsHitTesting(false)

                if !state.toolbarHidden, state.editor.input == nil, state.dragMode != .annotating, let pixels = ScreenCaptureService.pixelRect(
                    displayImage: snapshot.image, selectionRectInView: rect, viewSize: screenSize
                ) {
                    hudBadge(pixels: pixels.size, for: rect, showWindowHint: candidate != nil && hintedRegion == candidate)
                        .allowsHitTesting(false)
                }
            }

            if let crop = state.finalizedRect, !state.isDraggingSelection {
                if !state.toolbarHidden, !state.isExporting {
                    CaptureEditHandles(state: state)
                        .frame(width: screenSize.width, height: screenSize.height)
                        .clipShape(SelectionClip(rect: crop.insetBy(dx: -5, dy: -5)))
                        .allowsHitTesting(false)
                }
                if let input = state.editor.input {
                    let frame = input.frame
                    CaptureLabelField(draft: input, editor: state.editor)
                        .id(input.id)
                        .frame(width: frame.width, height: frame.height)
                        .background(input.isNumber ? Color(cgColor: input.style.color.contrastColor) : Color.clear)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.accentColor, lineWidth: 1).allowsHitTesting(false))
                        .position(x: frame.midX, y: frame.midY)
                }
            }

            if restoringSelection {
                let frame = CaptureSelectionGeometry.restoreHintFrame(in: screenSize)
                Text(L10n.Capture.restore)
                    .accessibilityLabel(L10n.Capture.reselectHelp)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.75), in: Capsule())
                    .position(x: frame.midX, y: frame.midY)
                    .allowsHitTesting(false)
            }

            if let layout = toolbarLayout {
                CaptureToolbar(
                    state: state, previews: previews,
                    layout: layout,
                    onMove: { toolbarOrigin = $0 },
                    onResetPosition: {
                        if toolbarOrigin == nil { alternateCorner.toggle() }
                        toolbarOrigin = nil
                    },
                    onAction: onAction,
                    onRecordGIF: onRecordGIF,
                    refreshCursor: { onInteractionCursorChanged(nil) }
                )
                .onHover(perform: onToolbarHoverChanged)
                .onDisappear { onToolbarHoverChanged(false) }
                .allowsHitTesting(state.dragMode == nil)
                .modifier(CaptureToolbarVisibility(state: state, layout: layout))
                .frame(width: layout.frame.width, height: layout.frame.height,
                       alignment: layout.optionsAbove ? .bottomTrailing : .topTrailing)
                .position(x: layout.frame.midX, y: layout.frame.midY)
            }

            if state.finalizedRect != nil {
                CaptureFeedback(state: state, previews: previews)
                    .frame(maxWidth: min(460, screenSize.width - 16))
                    .position(x: screenSize.width / 2, y: 46)
            }
        }
        .frame(width: screenSize.width, height: screenSize.height, alignment: .topLeading)
        .ignoresSafeArea(.all)
        .allowsHitTesting(!state.isExporting)
        // Key by the target, not pointer events. Passing over a card never consumes the hint.
        .task(id: candidate) {
            hintedRegion = nil
            guard let candidate, !didShowWindowHint else { return }
            do {
                try await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled, hintCandidate == candidate else { return }
                hintedRegion = candidate
                didShowWindowHint = true
                try await Task.sleep(for: .milliseconds(1500))
                if !Task.isCancelled { hintedRegion = nil }
            } catch { return }
        }
        .onChange(of: state.finalizedRect == nil) { _, empty in
            if empty { toolbarOrigin = nil }
        }
        .onChange(of: state.styleTool == .redact ? state.style.effect : nil) { _, effect in
            if let effect { previews.ensure(effect) }
        }
        .onChange(of: state.dragMode == .annotating) { _, drawing in
            previews.setDrawing(drawing)
        }
        .transaction { transaction in
            transaction.animation = nil
        }
    }

    // MARK: - Drag / Move / Resize / Annotate Handling

    private func handleDragChanged(_ value: DragGesture.Value) {
        let starting = state.dragMode == nil
        state.dragChanged(startLocation: value.startLocation, location: value.location, in: screenSize)
        guard starting else { return }
        switch state.dragMode {
        case .moving: onInteractionCursorChanged(.closedHand)
        case .resizing(let handle): onInteractionCursorChanged(.resize(handle))
        case .editing: onInteractionCursorChanged(.closedHand)
        case .annotating:
            if (state.activeTool == .redact || state.activeTool == .highlight) && !state.style.box {
                onInteractionCursorChanged(.brush(state.selectedBrushSize))
            } else {
                onInteractionCursorChanged(.crosshair)
            }
        case .ignoredUntilRelease: onInteractionCursorChanged(nil)
        default: onInteractionCursorChanged(.crosshair)
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value) {
        let action = state.endDrag(location: value.location, in: screenSize)
        onInteractionCursorChanged(nil)
        if let action {
            onAction(action)
        }
    }

    // MARK: - Subviews

    private func snapGuide(from start: CGPoint, to end: CGPoint) -> some View {
        Path { path in
            path.move(to: start)
            path.addLine(to: end)
        }
        .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func selectionFrameOverlay(
        rect: CGRect,
        isWindowPreview: Bool,
        showResizeHandles: Bool
    ) -> some View {
        let localRect = CGRect(origin: .zero, size: rect.size)
        let handlesToDraw: [CaptureResizeHandle] = (rect.width >= 24 && rect.height >= 24)
            ? CaptureResizeHandle.allCases
            : [.topLeft, .topRight, .bottomRight, .bottomLeft]

        ZStack(alignment: .topLeading) {
            if isWindowPreview {
                Rectangle()
                    .fill(Color.accentColor.opacity(0.08))
                    .frame(width: rect.width, height: rect.height)
            }

            Rectangle()
                .stroke(Color.white.opacity(0.65), lineWidth: isWindowPreview ? 3 : 2.5)
                .frame(width: rect.width, height: rect.height)

            Rectangle()
                .stroke(Color.accentColor, lineWidth: isWindowPreview ? 2 : 1.5)
                .frame(width: rect.width, height: rect.height)

            if showResizeHandles {
                ForEach(handlesToDraw, id: \.self) { handle in
                    let anchor = handle.anchorPoint(in: localRect)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 8, height: 8)
                        .overlay(
                            Circle()
                                .stroke(Color.accentColor, lineWidth: 1.5)
                        )
                        .shadow(color: .black.opacity(0.28), radius: 1.5, y: 0.5)
                        .position(x: anchor.x, y: anchor.y)
                }
            }
        }
        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
        .offset(x: rect.minX, y: rect.minY)
    }

    private func hudBadge(pixels: CGSize, for rect: CGRect, showWindowHint: Bool) -> some View {
        let badge = CaptureSelectionGeometry.sizeBadgeFrame(
            for: rect, in: screenSize, toolbar: toolbarLayout?.frame, restoring: restoringSelection
        )

        return HStack(spacing: 10) {
            Text(verbatim: "\(Int(pixels.width)) × \(Int(pixels.height)) px")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .fixedSize()
            if showWindowHint {
                Text(L10n.Capture.fullWindow)
                    .font(.system(size: 11, weight: .medium))
                    .fixedSize()
                    .accessibilityLabel(L10n.Capture.fullWindowHelp)
            }
            if let windowLabel, !windowLabel.isEmpty {
                Text(verbatim: windowLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.82))
            }
        }
        .foregroundStyle(.white)
        .lineLimit(1)
        .truncationMode(.tail)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.black.opacity(0.78))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .frame(maxWidth: badge.width, alignment: .leading)
        .offset(x: badge.minX, y: badge.minY)
    }
}

/// Observe draft changes only here, so avoiding a stroke does not relayout the whole overlay.
private struct CaptureToolbarVisibility: ViewModifier {
    let state: CaptureSelectionState
    let layout: CaptureSelectionGeometry.ToolbarLayout

    private var obscured: Bool {
        guard state.isManipulatingSelection else { return false }
        var bar = layout.frame
        if state.styleTool == nil && !state.sharesOnlyColor {
            if layout.optionsAbove { bar.origin.y = bar.maxY - layout.mainSize.height }
            bar.size.height = layout.mainSize.height
        }
        if state.dragMode != .annotating { return state.activeRect?.intersects(bar) == true }
        guard layout.inside else { return false }
        return state.previewDrafts.contains { item in
            let bounds = state.draftPaths[item.id]?.bounds ?? item.bounds.insetBy(dx: -12, dy: -12)
            return bounds.intersects(bar)
        }
    }

    func body(content: Content) -> some View {
        content.opacity(obscured ? 0.12 : 1)
    }
}

enum CaptureProgressPhase { case hidden, spinner, detail }

/// Mounted only during an operation. Each operation owns its delay and cancels it on removal.
struct CaptureProgress<Content: View>: View {
    @ViewBuilder let content: (CaptureProgressPhase) -> Content
    @State private var phase: CaptureProgressPhase = .hidden

    var body: some View {
        // The task needs a stable host even when the first phase has no content.
        ZStack { content(phase) }
            .task {
                let start = ContinuousClock.now
                do {
                    try await Task.sleep(until: start + .milliseconds(300), clock: .continuous)
                    guard !Task.isCancelled else { return }
                    phase = .spinner
                    try await Task.sleep(until: start + .seconds(1), clock: .continuous)
                    if !Task.isCancelled { phase = .detail }
                } catch { return }
            }
    }
}

private struct CaptureFeedback: View {
    let state: CaptureSelectionState
    let previews: CapturePreviewCache

    private func label(for action: CaptureAction) -> String {
        switch action {
        case .copy: L10n.Capture.copying
        case .save: L10n.Capture.preparingSave
        case .pin: L10n.Capture.creatingPin
        case .ocr, .qrCode: L10n.Capture.preparingRecognition
        }
    }

    var body: some View {
        if let feedback = state.feedback {
            Text(feedback)
                .lineLimit(2)
                .modifier(CaptureFeedbackStyle())
                .allowsHitTesting(false)
                .task(id: feedback) {
                    guard feedback == L10n.GIF.clearMarks else { return }
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    if state.feedback == feedback { state.feedback = nil }
                }
        } else if let action = state.exportingAction {
            CaptureProgress { phase in
                if phase != .hidden {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).accessibilityLabel(label(for: action))
                        if phase == .detail {
                            Text(label(for: action))
                            Text(L10n.Capture.cancel).foregroundStyle(.secondary)
                        }
                    }
                    .modifier(CaptureFeedbackStyle())
                }
            }
            .id(action)
            .allowsHitTesting(false)
        } else if let failed = state.failedPreview(in: previews) {
            HStack {
                Text(L10n.Capture.previewFailed(failed.accessibilityName))
                Button(L10n.Common.retry) { previews.ensure(failed) }
            }
            .modifier(CaptureFeedbackStyle())
        }
    }
}

private struct CaptureFeedbackStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule())
    }
}

private struct SelectionClip: Shape {
    let rect: CGRect
    func path(in bounds: CGRect) -> Path { Path(rect) }
}

private struct CaptureDimmingMask: View, Equatable {
    let activeRect: CGRect?
    let screenSize: CGSize

    var body: some View {
        Canvas { context, size in
            var path = Path(CGRect(origin: .zero, size: size))
            if let rect = activeRect, rect.width > 1, rect.height > 1 { path.addRect(rect) }
            context.fill(path, with: .color(.black.opacity(0.42)), style: FillStyle(eoFill: true))
        }
        .frame(width: screenSize.width, height: screenSize.height)
    }
}

private struct CaptureDrawingLayer: View {
    let state: CaptureSelectionState
    let previews: CapturePreviewCache
    let screenSize: CGSize
    let draft: Bool

    var body: some View {
        let hidden = state.editor.input?.id
        let items = draft ? state.previewDrafts : (hidden == nil ? state.annotations : state.annotations.filter { $0.id != hidden })
        if !items.isEmpty {
            // Only read the preview images used in this layer. A newly warmed
            // Gaussian image must not invalidate a history of mosaic strokes.
            let pixelated = items.contains { $0.redactMode == .pixelate }
            let blurred = items.contains { $0.redactMode == .gaussian }
            CaptureAnnotationCanvas(
                annotations: items,
                covers: pixelated || blurred ? state.annotations.filter(\.isSolidCover) : [],
                paths: draft ? state.draftPaths : state.committedPaths,
                draftRevision: draft ? state.draftRevision : 0,
                screenSize: screenSize,
                pixelatedPreviewImage: pixelated ? previews.image(for: .pixelate) : nil,
                blurredPreviewImage: blurred ? previews.image(for: .gaussian) : nil
            )
            .equatable()
        }
    }
}

private struct CaptureAnnotationCanvas: View, Equatable {
    let annotations: [CaptureAnnotation]
    let covers: [CaptureAnnotation]
    let paths: [UUID: CaptureStrokeGeometry]
    let draftRevision: UInt
    let screenSize: CGSize
    let pixelatedPreviewImage: CGImage?
    let blurredPreviewImage: CGImage?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.draftRevision == rhs.draftRevision
            && lhs.annotations == rhs.annotations
            && lhs.covers == rhs.covers
            && lhs.screenSize == rhs.screenSize
            && lhs.pixelatedPreviewImage === rhs.pixelatedPreviewImage
            && lhs.blurredPreviewImage === rhs.blurredPreviewImage
    }

    var body: some View {
        Canvas { context, _ in
            drawAnnotations(annotations, in: &context)
        }
        .frame(width: screenSize.width, height: screenSize.height)
    }

    private func drawAnnotations(_ items: [CaptureAnnotation], in context: inout GraphicsContext) {
        var index = 0
        while index < items.count {
            let batch = CaptureMarkupLayer(items, startingAt: index)
            index = batch.marks.endIndex
            if let mode = batch.effect {
                let bounds = batch.bounds(paths: paths)
                let image = mode == .pixelate ? pixelatedPreviewImage : blurredPreviewImage
                var clipped = context
                clipped.clip(to: Path(bounds.insetBy(dx: -1, dy: -1)))
                clipped.drawLayer { layer in
                    layer.withCGContext { batch.draw(in: $0, paths: paths) }
                    // An opaque mask remains in place until the effect is ready.
                    if let image {
                        layer.blendMode = .sourceIn
                        layer.draw(Image(decorative: image, scale: 1, orientation: .up),
                                   in: CGRect(origin: .zero, size: screenSize))
                        // Cached effects come from the snapshot. Keep existing solid covers opaque.
                        if !covers.isEmpty {
                            layer.blendMode = .sourceAtop
                            layer.withCGContext { cg in
                                for cover in covers where cover.bounds.intersects(bounds) {
                                    cover.draw(in: cg, path: paths[cover.id])
                                }
                            }
                        }
                    }
                }
            } else {
                context.withCGContext { batch.draw(in: $0, paths: paths) }
            }
        }
    }
}

private struct CaptureEditHandles: View {
    let state: CaptureSelectionState

    var body: some View {
        let editor = state.editor
        if editor.hasSelection {
            let frame = editor.selectedBounds
            let controls = editor.controls
            Canvas { context, _ in
                if controls.count != 2 {
                    context.stroke(Path(frame), with: .color(.white), lineWidth: 2)
                    context.stroke(Path(frame), with: .color(.accentColor), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                for control in controls {
                    let circle = Path(ellipseIn: CGRect(origin: control.point, size: .zero).insetBy(dx: -4, dy: -4))
                    context.fill(circle, with: .color(.white))
                    context.stroke(circle, with: .color(.accentColor), lineWidth: 1.5)
                }
            }
        } else if let item = state.previewDrafts.first, case .text(let rect, _) = item.geometry {
            Canvas { context, _ in
                context.stroke(Path(rect), with: .color(.accentColor), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
    }
}
