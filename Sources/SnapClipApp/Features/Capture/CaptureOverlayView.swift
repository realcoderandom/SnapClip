import AppKit
import CoreGraphics
import SnapClipCore
import SwiftUI

private struct CaptureToolbarSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero {
            value = next
        }
    }
}

private extension CaptureAnnotationColor {
    var swiftUIColor: Color {
        let c = rgba
        return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
    }
}

struct CaptureOverlayView: View {
    let snapshot: DisplayCaptureSnapshot
    let screenSize: CGSize
    let state: CaptureSelectionState
    let onAction: (CaptureAction, CGRect) -> Void
    let onCancel: () -> Void
    let onToolbarHoverChanged: (Bool) -> Void
    let onInteractionCursorChanged: (CaptureOverlayCursor?) -> Void
    let onEnsureBlurPreview: (CaptureBlurMode) -> Void

    @State private var measuredToolbarSize = CGSize(width: 520, height: 38)

    private var activeRect: CGRect? {
        state.activeRect
    }

    private var hudLabel: String? {
        guard let rect = activeRect, rect.width > 1, rect.height > 1 else { return nil }
        let dims = "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))"
        if let label = state.finalizedLabel, !label.isEmpty {
            return "\(label) · \(dims)"
        }
        if state.isPreviewingWindow, let window = state.hoveredWindow {
            return "\(window.ownerName) · \(dims)"
        }
        return dims
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Committed annotations canvas (re-renders only when committed list or clip/preview changes,
            // NOT on every pointer move of the active draft stroke).
            if let clipRect = activeRect, clipRect.width > 1, clipRect.height > 1 {
                if !state.annotations.isEmpty {
                    CaptureAnnotationCanvas(
                        annotations: state.annotations,
                        clipRect: clipRect,
                        screenSize: screenSize,
                        pixelatedPreviewImage: state.pixelatedPreviewImage,
                        blurredPreviewImage: state.blurredPreviewImage
                    )
                    .allowsHitTesting(false)
                }

                // Active draft stroke canvas (only draws the single stroke currently being dragged).
                if let draft = state.draftAnnotation {
                    CaptureAnnotationCanvas(
                        annotations: [draft],
                        clipRect: clipRect,
                        screenSize: screenSize,
                        pixelatedPreviewImage: state.pixelatedPreviewImage,
                        blurredPreviewImage: state.blurredPreviewImage
                    )
                    .allowsHitTesting(false)
                }
            }

            // Dimmed mask with cutout for hovered window or active selection.
            // The frozen screenshot backdrop itself is pixel-locked in the underlying CALayer.
            Canvas { context, size in
                var path = Path(CGRect(origin: .zero, size: size))
                if let rect = activeRect, rect.width > 1, rect.height > 1 {
                    path.addRect(rect)
                }
                context.fill(path, with: .color(.black.opacity(0.42)), style: FillStyle(eoFill: true))
            }
            .frame(width: screenSize.width, height: screenSize.height)
            .allowsHitTesting(false)

            // Dedicated interaction layer underneath the floating toolbar
            Color.clear
                .frame(width: screenSize.width, height: screenSize.height)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in
                            handleDragChanged(value)
                        }
                        .onEnded { value in
                            handleDragEnded(value)
                        }
                )

            // Selection / Window highlight frame + resize handles + dimensions HUD
            if let rect = activeRect, rect.width > 1, rect.height > 1 {
                selectionFrameOverlay(
                    rect: rect,
                    isWindowPreview: state.isPreviewingWindow,
                    showResizeHandles: state.finalizedRect != nil && state.activeTool == nil
                )
                .allowsHitTesting(false)

                if let hudLabel {
                    hudBadge(text: hudLabel, for: rect)
                        .allowsHitTesting(false)
                }
            }

            // Hint pill while picking window or before dragging
            if state.finalizedRect == nil && !state.isDraggingSelection {
                Text(state.hoveredWindow != nil
                     ? "单击捕获当前窗口 / 拖拽自由框选  Esc 取消"
                     : "拖拽自由框选 / 移动鼠标捕获窗口  Esc 取消")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.black.opacity(0.75))
                    .clipShape(Capsule())
                    .position(x: screenSize.width / 2, y: 46)
                    .allowsHitTesting(false)
            }

            // Floating action toolbar + contextual annotation options anchored at bottom-right
            if let rect = state.finalizedRect, !state.isManipulatingSelection {
                let toolbarOrigin = CaptureSelectionGeometry.bottomRightToolbarOrigin(
                    for: rect,
                    toolbarSize: measuredToolbarSize,
                    in: screenSize
                )
                let placesAbove = toolbarOrigin.y < rect.minY

                toolbarStack(for: rect, placesAbove: placesAbove)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: CaptureToolbarSizeKey.self, value: proxy.size)
                        }
                    )
                    .onPreferenceChange(CaptureToolbarSizeKey.self) { size in
                        guard size.width > 0, size.height > 0, size != measuredToolbarSize else { return }
                        measuredToolbarSize = size
                    }
                    .position(
                        x: toolbarOrigin.x + measuredToolbarSize.width / 2,
                        y: toolbarOrigin.y + measuredToolbarSize.height / 2
                    )
                    .onHover { hovering in
                        onToolbarHoverChanged(hovering)
                    }
                    .onDisappear {
                        onToolbarHoverChanged(false)
                    }
            }
        }
        .frame(width: screenSize.width, height: screenSize.height, alignment: .topLeading)
        .ignoresSafeArea(.all)
        .transaction { transaction in
            transaction.animation = nil
        }
    }

    // MARK: - Drag / Move / Resize / Annotate Handling

    private func handleDragChanged(_ value: DragGesture.Value) {
        let current = clampPoint(value.location)

        if state.dragMode == nil && state.pendingDragStart == nil {
            let start = clampPoint(value.startLocation)
            if let finalized = state.finalizedRect {
                if let tool = state.activeTool {
                    // Start annotating if pointer begins inside (or right on the border of) the selection.
                    guard finalized.insetBy(dx: -4, dy: -4).contains(start) else { return }
                    let clampedStart = clampPoint(start, to: finalized)
                    state.pendingDragStart = clampedStart
                    state.dragMode = .annotating
                    beginAnnotationDraft(tool: tool, at: clampedStart)
                    onInteractionCursorChanged(.crosshair)
                    return
                }

                switch CaptureSelectionGeometry.hitTest(point: start, in: finalized) {
                case .resize(let handle):
                    state.dragMode = .resizing(handle: handle, initialRect: finalized)
                    onInteractionCursorChanged(.resize(handle))
                case .move:
                    state.dragMode = .moving(initialRect: finalized, start: start)
                    onInteractionCursorChanged(.closedHand)
                case .outside:
                    state.pendingDragStart = start
                }
            } else {
                state.pendingDragStart = start
            }
        }

        switch state.dragMode {
        case .annotating:
            guard let finalized = state.finalizedRect, let tool = state.activeTool else { return }
            let clamped = clampPoint(current, to: finalized)
            updateAnnotationDraft(tool: tool, to: clamped)

        case .moving(let initialRect, let start):
            let translation = CGSize(width: current.x - start.x, height: current.y - start.y)
            if max(abs(translation.width), abs(translation.height)) > 0.5 {
                state.finalizedRect = CaptureSelectionGeometry.movedRect(
                    from: initialRect,
                    translation: translation,
                    within: screenSize
                )
                state.finalizedLabel = nil
            }

        case .resizing(let handle, let initialRect):
            state.finalizedRect = CaptureSelectionGeometry.resizedRect(
                from: initialRect,
                handle: handle,
                to: current,
                within: screenSize
            )
            state.finalizedLabel = nil

        case .creating(let start, _):
            state.dragMode = .creating(start: start, current: current)

        case .none:
            guard let start = state.pendingDragStart else { return }
            let dx = abs(current.x - start.x)
            let dy = abs(current.y - start.y)
            if max(dx, dy) >= 5 {
                state.clearSelection()
                state.dragMode = .creating(start: start, current: current)
                onInteractionCursorChanged(.crosshair)
            }
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value) {
        let end = clampPoint(value.location)
        let activeMode = state.dragMode
        let hadFinalizedBeforeClick = state.finalizedRect != nil

        state.dragMode = nil
        state.pendingDragStart = nil

        switch activeMode {
        case .annotating:
            commitAnnotationDraft()

        case .creating(let start, _):
            let rect = CGRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: abs(end.x - start.x),
                height: abs(end.y - start.y)
            )
            if rect.width >= 6, rect.height >= 6 {
                state.finalizedRect = rect
                state.finalizedLabel = nil
            }

        case .moving, .resizing:
            break

        case .none:
            // Single click before selection is locked: snap and lock the window under cursor.
            if !hadFinalizedBeforeClick, let window = snapshot.topWindow(at: end) {
                state.hoveredWindow = window
                state.finalizedRect = window.frameInDisplay
                state.finalizedLabel = window.ownerName
            }
        }

        onInteractionCursorChanged(nil)
    }

    private func beginAnnotationDraft(tool: CaptureAnnotationTool, at point: CGPoint) {
        let color = state.selectedColor
        let strokeWidth = state.selectedStrokeSize.strokeWidth
        let brushWidth = state.selectedStrokeSize.redactBrushWidth

        switch tool {
        case .rectangle:
            state.draftAnnotation = CaptureAnnotation(
                kind: .rectangle(rect: CGRect(origin: point, size: .zero), color: color, lineWidth: strokeWidth)
            )
        case .arrow:
            state.draftAnnotation = CaptureAnnotation(
                kind: .arrow(start: point, end: point, color: color, lineWidth: strokeWidth)
            )
        case .freehand:
            state.draftAnnotation = CaptureAnnotation(
                kind: .freehand(points: [point], color: color, lineWidth: strokeWidth)
            )
        case .redact:
            onEnsureBlurPreview(state.selectedBlurMode)
            state.draftAnnotation = CaptureAnnotation(
                kind: .redact(points: [point], mode: state.selectedBlurMode, brushWidth: brushWidth)
            )
        }
    }

    private func updateAnnotationDraft(tool: CaptureAnnotationTool, to point: CGPoint) {
        guard var draft = state.draftAnnotation else { return }

        switch (tool, draft.kind) {
        case (.rectangle, .rectangle(_, let color, let lineWidth)):
            guard let start = state.pendingDragStart else { return }
            let rect = CGRect(
                x: min(start.x, point.x),
                y: min(start.y, point.y),
                width: abs(point.x - start.x),
                height: abs(point.y - start.y)
            )
            draft.kind = .rectangle(rect: rect, color: color, lineWidth: lineWidth)
            state.draftAnnotation = draft

        case (.arrow, .arrow(let start, _, let color, let lineWidth)):
            draft.kind = .arrow(start: start, end: point, color: color, lineWidth: lineWidth)
            state.draftAnnotation = draft

        case (.freehand, .freehand(var points, let color, let lineWidth)):
            if let last = points.last, hypot(point.x - last.x, point.y - last.y) < 1.5 {
                return
            }
            points.append(point)
            draft.kind = .freehand(points: points, color: color, lineWidth: lineWidth)
            state.draftAnnotation = draft

        case (.redact, .redact(var points, let mode, let brushWidth)):
            if let last = points.last, hypot(point.x - last.x, point.y - last.y) < 2.0 {
                return
            }
            points.append(point)
            draft.kind = .redact(points: points, mode: mode, brushWidth: brushWidth)
            state.draftAnnotation = draft

        default:
            break
        }
    }

    private func commitAnnotationDraft() {
        guard let draft = state.draftAnnotation else { return }
        state.draftAnnotation = nil

        switch draft.kind {
        case .rectangle(let rect, _, _):
            guard rect.width >= 3 || rect.height >= 3 else { return }
        case .arrow(let start, let end, _, _):
            guard hypot(end.x - start.x, end.y - start.y) >= 4 else { return }
        case .freehand(let points, _, _):
            guard !points.isEmpty else { return }
        case .redact(let points, _, _):
            guard !points.isEmpty else { return }
        }

        state.annotations.append(draft)
    }

    // MARK: - Subviews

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

    private func hudBadge(text: String, for rect: CGRect) -> some View {
        let maxBadgeWidth: CGFloat = min(280, max(120, screenSize.width - 16))
        let placeInsideTop = rect.minY < 30
        let yPos = placeInsideTop
            ? min(screenSize.height - 28, rect.minY + 8)
            : max(6, rect.minY - 26)
        let xPos = max(8, min(screenSize.width - maxBadgeWidth - 8, rect.minX))

        return Text(text)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.black.opacity(0.78))
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .frame(maxWidth: maxBadgeWidth, alignment: .leading)
            .offset(x: xPos, y: yPos)
    }

    private func clampPoint(_ point: CGPoint) -> CGPoint {
        CaptureSelectionGeometry.clampPoint(point, to: screenSize)
    }

    private func clampPoint(_ point: CGPoint, to rect: CGRect) -> CGPoint {
        CGPoint(
            x: max(rect.minX, min(rect.maxX, point.x)),
            y: max(rect.minY, min(rect.maxY, point.y))
        )
    }

    @ViewBuilder
    private func toolbarStack(for rect: CGRect, placesAbove: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if placesAbove, let tool = state.activeTool {
                annotationOptionsBar(for: tool)
            }

            captureToolbar(for: rect)

            if !placesAbove, let tool = state.activeTool {
                annotationOptionsBar(for: tool)
            }
        }
        .fixedSize()
    }

    private func captureToolbar(for rect: CGRect) -> some View {
        HStack(spacing: 5) {
            // Annotation tools
            toolIconButton(
                tool: .rectangle,
                systemImage: "rectangle",
                help: "矩形框标注 (1)"
            )
            toolIconButton(
                tool: .arrow,
                systemImage: "arrow.up.right",
                help: "箭头标注 (2)"
            )
            toolIconButton(
                tool: .freehand,
                systemImage: "pencil.tip",
                help: "自由画笔标注 (3)"
            )
            toolIconButton(
                tool: .redact,
                systemImage: "checkerboard.rectangle",
                help: "马赛克 / 高斯模糊 (4)"
            )

            Button {
                _ = state.undoLastAnnotation()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(state.annotations.isEmpty ? Color.secondary.opacity(0.45) : Color.primary)
                    .frame(width: 26, height: 26)
                    .background(Color.primary.opacity(state.annotations.isEmpty ? 0.0 : 0.06))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(state.annotations.isEmpty)
            .help("撤销标注 (⌘Z)")

            Divider()
                .frame(height: 16)
                .padding(.horizontal, 1)

            // Cancel & Reset
            Button {
                onCancel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("取消截屏")

            Button {
                state.clearSelection()
                onInteractionCursorChanged(nil)
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("重新选择 (Esc)")

            Divider()
                .frame(height: 16)
                .padding(.horizontal, 1)

            // Quick flow actions (Copy anchored at far right)
            toolbarButton(title: "保存", systemImage: "square.and.arrow.down", help: "保存为 PNG (S)") {
                onAction(.save, rect)
            }
            toolbarButton(title: "OCR", systemImage: "text.viewfinder", help: "端侧识别文字与二维码 (O)") {
                onAction(.ocr, rect)
            }
            toolbarButton(title: "贴图", systemImage: "pin", help: "贴图到桌面 (P)") {
                onAction(.pin, rect)
            }
            toolbarButton(title: "复制", systemImage: "doc.on.doc", prominent: true, help: "复制到剪贴板 (↵)") {
                onAction(.copy, rect)
            }
        }
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThickMaterial)
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(Color.primary.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.32), radius: 12, y: 4)
    }

    private func annotationOptionsBar(for tool: CaptureAnnotationTool) -> some View {
        HStack(spacing: 8) {
            if tool == .redact {
                // Mosaic / Gaussian Blur switcher
                HStack(spacing: 4) {
                    ForEach(CaptureBlurMode.allCases, id: \.self) { mode in
                        let isSelected = state.selectedBlurMode == mode
                        Button {
                            state.selectedBlurMode = mode
                            onEnsureBlurPreview(mode)
                        } label: {
                            Text(mode.displayName)
                                .font(.system(size: 11.5, weight: .medium))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(isSelected ? Color.accentColor : Color.primary.opacity(0.08))
                                .foregroundStyle(isSelected ? Color.white : Color.primary)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider()
                    .frame(height: 14)

                strokeSizePicker(isBrush: true)
            } else {
                strokeSizePicker(isBrush: false)

                Divider()
                    .frame(height: 14)

                // 5 basic colors: Red / Yellow / Blue / Green / White
                HStack(spacing: 6) {
                    ForEach(CaptureAnnotationColor.allCases, id: \.self) { color in
                        let isSelected = state.selectedColor == color
                        Button {
                            state.selectedColor = color
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(color.swiftUIColor)
                                    .frame(width: 16, height: 16)
                                    .overlay(
                                        Circle()
                                            .stroke(
                                                color == .white ? Color.black.opacity(0.28) : Color.white.opacity(0.45),
                                                lineWidth: 1
                                            )
                                    )

                                if isSelected {
                                    Circle()
                                        .stroke(Color.accentColor, lineWidth: 2)
                                        .frame(width: 22, height: 22)
                                }
                            }
                            .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .help(color.displayName)
                    }
                }
            }
        }
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.ultraThickMaterial)
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(Color.primary.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.26), radius: 10, y: 3)
    }

    private func strokeSizePicker(isBrush: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(CaptureStrokeSize.allCases, id: \.self) { size in
                let isSelected = state.selectedStrokeSize == size
                let dotSize: CGFloat = {
                    switch (size, isBrush) {
                    case (.small, false): return 5
                    case (.medium, false): return 8
                    case (.large, false): return 11
                    case (.small, true): return 6
                    case (.medium, true): return 9.5
                    case (.large, true): return 13
                    }
                }()

                Button {
                    state.selectedStrokeSize = size
                } label: {
                    Circle()
                        .fill(isSelected ? Color.white : Color.primary.opacity(0.75))
                        .frame(width: dotSize, height: dotSize)
                        .frame(width: 22, height: 22)
                        .background(isSelected ? Color.accentColor : Color.primary.opacity(0.08))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help(isBrush ? "笔刷大小" : "线条粗细")
            }
        }
    }

    private func toolIconButton(
        tool: CaptureAnnotationTool,
        systemImage: String,
        help: String
    ) -> some View {
        let isActive = state.activeTool == tool
        return Button {
            state.toggleTool(tool)
            if state.activeTool == .redact {
                onEnsureBlurPreview(state.selectedBlurMode)
            }
            onInteractionCursorChanged(nil)
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isActive ? Color.white : Color.primary)
                .frame(width: 26, height: 26)
                .background(isActive ? Color.accentColor : Color.primary.opacity(0.08))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func toolbarButton(
        title: String,
        systemImage: String,
        prominent: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(prominent ? Color.accentColor : Color.primary.opacity(0.08))
                .foregroundStyle(prominent ? Color.white : Color.primary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct CaptureAnnotationCanvas: View, Equatable {
    let annotations: [CaptureAnnotation]
    let clipRect: CGRect
    let screenSize: CGSize
    let pixelatedPreviewImage: CGImage?
    let blurredPreviewImage: CGImage?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.annotations == rhs.annotations
            && lhs.clipRect == rhs.clipRect
            && lhs.screenSize == rhs.screenSize
            && lhs.pixelatedPreviewImage === rhs.pixelatedPreviewImage
            && lhs.blurredPreviewImage === rhs.blurredPreviewImage
    }

    var body: some View {
        Canvas { context, _ in
            context.clip(to: Path(clipRect))
            drawAnnotations(annotations, in: &context)
        }
        .frame(width: screenSize.width, height: screenSize.height)
    }

    private func drawAnnotations(_ items: [CaptureAnnotation], in context: inout GraphicsContext) {
        var index = 0
        while index < items.count {
            let annotation = items[index]
            switch annotation.kind {
            case .rectangle(let rect, let color, let lineWidth):
                index += 1
                guard rect.width >= 1 || rect.height >= 1 else { continue }
                context.stroke(
                    Path(rect),
                    with: .color(color.swiftUIColor),
                    style: StrokeStyle(lineWidth: lineWidth, lineJoin: .round)
                )

            case .arrow(let start, let end, let color, let lineWidth):
                index += 1
                guard let arrow = CaptureArrowShape.make(start: start, end: end, lineWidth: lineWidth) else {
                    continue
                }
                let swiftColor = color.swiftUIColor
                var shaft = Path()
                shaft.move(to: arrow.shaftStart)
                shaft.addLine(to: arrow.shaftEnd)
                context.stroke(
                    shaft,
                    with: .color(swiftColor),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                )

                var head = Path()
                head.move(to: arrow.tip)
                head.addLine(to: arrow.leftWing)
                head.addLine(to: arrow.rightWing)
                head.closeSubpath()
                context.fill(head, with: .color(swiftColor))

            case .freehand(let points, let color, let lineWidth):
                index += 1
                guard let first = points.first else { continue }
                let swiftColor = color.swiftUIColor
                if points.count == 1 {
                    let dot = CGRect(
                        x: first.x - lineWidth / 2,
                        y: first.y - lineWidth / 2,
                        width: lineWidth,
                        height: lineWidth
                    )
                    context.fill(Path(ellipseIn: dot), with: .color(swiftColor))
                } else {
                    context.stroke(
                        smoothStrokePath(points: points),
                        with: .color(swiftColor),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                    )
                }

            case .redact(_, let mode, _):
                var batch: [(points: [CGPoint], brushWidth: CGFloat)] = []
                var batchBounds = CGRect.null
                while index < items.count,
                      case .redact(let pts, let nextMode, let width) = items[index].kind,
                      nextMode == mode {
                    index += 1
                    guard !pts.isEmpty else { continue }
                    batch.append((pts, width))
                    let bounds = strokeBounds(points: pts, brushWidth: width).intersection(clipRect)
                    if !bounds.isEmpty {
                        batchBounds = batchBounds.union(bounds)
                    }
                }

                let backdrop: CGImage? = (mode == .pixelate)
                    ? pixelatedPreviewImage
                    : blurredPreviewImage
                guard !batch.isEmpty, let backdrop, !batchBounds.isNull, !batchBounds.isEmpty else {
                    continue
                }

                var clippedContext = context
                clippedContext.clip(to: Path(batchBounds))
                clippedContext.drawLayer { layerContext in
                    for stroke in batch {
                        guard let first = stroke.points.first else { continue }
                        if stroke.points.count == 1 {
                            let dot = CGRect(
                                x: first.x - stroke.brushWidth / 2,
                                y: first.y - stroke.brushWidth / 2,
                                width: stroke.brushWidth,
                                height: stroke.brushWidth
                            )
                            layerContext.fill(Path(ellipseIn: dot), with: .color(.black))
                        } else {
                            layerContext.stroke(
                                smoothStrokePath(points: stroke.points),
                                with: .color(.black),
                                style: StrokeStyle(lineWidth: stroke.brushWidth, lineCap: .round, lineJoin: .round)
                            )
                        }
                    }
                    layerContext.blendMode = .sourceIn
                    layerContext.draw(
                        Image(decorative: backdrop, scale: 1.0, orientation: .up),
                        in: CGRect(origin: .zero, size: screenSize)
                    )
                }
            }
        }
    }

    private func strokeBounds(points: [CGPoint], brushWidth: CGFloat) -> CGRect {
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
        let pad = brushWidth * 0.5 + 2
        return CGRect(
            x: minX - pad,
            y: minY - pad,
            width: (maxX - minX) + pad * 2,
            height: (maxY - minY) + pad * 2
        )
    }

    private func smoothStrokePath(points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }
        for i in 1..<(points.count - 1) {
            let mid = CGPoint(
                x: (points[i].x + points[i + 1].x) * 0.5,
                y: (points[i].y + points[i + 1].y) * 0.5
            )
            path.addQuadCurve(to: mid, control: points[i])
        }
        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }
}
