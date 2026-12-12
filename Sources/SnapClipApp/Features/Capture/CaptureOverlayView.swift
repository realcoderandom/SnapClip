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
    let previews: CapturePreviewCache
    let onAction: (CaptureAction) -> Void
    let onCancel: () -> Void
    let onToolbarHoverChanged: (Bool) -> Void
    let onInteractionCursorChanged: (CaptureOverlayCursor?) -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @GestureState private var pointerDown = false
    @State private var alternateCorner = false
    @State private var measuredToolbarSize = CGSize(width: 550, height: 38)

    private var activeRect: CGRect? {
        state.activeRect
    }

    private var hudLabel: String? {
        guard let rect = activeRect, let pixels = ScreenCaptureService.pixelRect(
            displayImage: snapshot.image, selectionRectInView: rect, viewSize: screenSize
        ) else { return nil }
        let dims = "\(Int(pixels.width)) × \(Int(pixels.height)) px"
        if !state.isDraggingSelection, let label = state.finalizedLabel, !label.isEmpty {
            return "\(dims) · \(label)"
        }
        if state.isPreviewingWindow, let window = state.hoveredWindow {
            return "\(dims) · \(window.ownerName)"
        }
        return dims
    }

    private var toolbarLayout: CaptureSelectionGeometry.ToolbarLayout? {
        guard let anchor = state.toolbarAnchor else { return nil }
        return CaptureSelectionGeometry.toolbarLayout(
            for: anchor, mainSize: measuredToolbarSize, in: screenSize, alternateCorner: alternateCorner
        )
    }

    var body: some View {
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
                selectionFrameOverlay(
                    rect: rect,
                    isWindowPreview: state.isPreviewingWindow,
                    showResizeHandles: state.finalizedRect != nil && state.activeTool == nil && !state.isDraggingSelection
                )
                .allowsHitTesting(false)

                if let hudLabel, state.dragMode != .annotating {
                    hudBadge(text: hudLabel, for: rect)
                        .allowsHitTesting(false)
                }
            }

            // Hint pill while picking window or before dragging
            if state.finalizedRect == nil && !state.isDraggingSelection {
                Text(state.canRestoreSelection ? "拖动重新框选 · ⌘Z 恢复原选区 · Esc 退出" : state.hoveredWindow != nil
                     ? "单击锁定窗口 · 拖动框选 · 锁定后按回车复制 · Esc 退出"
                     : "拖动框选 · 移到窗口上单击锁定 · Esc 退出")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.black.opacity(0.75))
                    .clipShape(Capsule())
                    .position(x: screenSize.width / 2, y: 46)
                    .allowsHitTesting(false)
            }

            if let layout = toolbarLayout {
                toolbarStack(layout: layout)
                    .onHover(perform: onToolbarHoverChanged)
                    .onDisappear { onToolbarHoverChanged(false) }
                    .allowsHitTesting(state.dragMode == nil)
                    .modifier(CaptureToolbarVisibility(state: state, layout: layout, mainHeight: measuredToolbarSize.height))
                    .frame(width: layout.frame.width, height: layout.frame.height,
                           alignment: layout.optionsAbove ? .bottomLeading : .topLeading)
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
        case .annotating:
            if state.activeTool == .redact {
                previews.ensure(state.selectedBlurMode)
                onInteractionCursorChanged(.brush(state.selectedBrushSize))
            } else {
                onInteractionCursorChanged(.crosshair)
            }
        case .ignoredUntilRelease: onInteractionCursorChanged(nil)
        default: onInteractionCursorChanged(.crosshair)
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value) {
        let window = state.dragMode == .pending ? snapshot.topWindow(at: value.location) : nil
        let action = state.endDrag(location: value.location, in: screenSize, window: window)
        onInteractionCursorChanged(nil)
        if let action {
            onAction(action)
        } else if state.activeTool == .redact {
            previews.ensure(state.selectedBlurMode)
        }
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
        let xPos = max(8, min(screenSize.width - maxBadgeWidth - 8, rect.minX))
        let top = rect.minY >= 30 ? rect.minY - 26 : min(screenSize.height - 28, rect.minY + 8)
        let badge = CGRect(x: xPos, y: top, width: maxBadgeWidth, height: 22)
        let yPos: CGFloat
        if let toolbar = toolbarLayout?.frame, toolbar.intersects(badge) {
            yPos = toolbar.minY > 32 ? toolbar.minY - 26 : toolbar.maxY + 6
        } else {
            yPos = top
        }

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

    private func toolbarStack(layout: CaptureSelectionGeometry.ToolbarLayout) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if layout.optionsAbove, let tool = state.activeTool {
                annotationOptionsBar(for: tool)
            }

            captureToolbar(inside: layout.inside)
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: CaptureToolbarSizeKey.self, value: proxy.size)
                    }
                }
                .onPreferenceChange(CaptureToolbarSizeKey.self) { size in
                    guard size.width > 0, size.height > 0, size != measuredToolbarSize else { return }
                    measuredToolbarSize = size
                }

            if !layout.optionsAbove, let tool = state.activeTool {
                annotationOptionsBar(for: tool)
            }
        }
        .fixedSize()
    }

    private var toolbarBackground: AnyShapeStyle {
        if reduceTransparency || contrast == .increased { return AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) }
        return AnyShapeStyle(.ultraThickMaterial)
    }

    private func captureToolbar(inside: Bool) -> some View {
        let narrow = screenSize.width < 460
        return HStack(spacing: narrow ? 3 : 5) {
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
                systemImage: "pencil",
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
            .accessibilityLabel("撤销标注")
            .help("撤销标注 (⌘Z)")

            Divider()
                .frame(height: 16)
                .padding(.horizontal, 1)

            if inside {
                Button { alternateCorner.toggle() } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right.square")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("移动工具栏")
                .help(alternateCorner ? "移动工具栏到右下角" : "移动工具栏到左上角")
            }
            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("放弃并退出截屏")
            .help("放弃当前截屏并退出")

            if narrow {
                Menu {
                    Button("重新框选", action: reselect)
                    Button("保存为 PNG (S)") { onAction(.save) }
                    Button("识别文字与二维码 (O)") { onAction(.ocr) }
                    Button("贴图到桌面 (P)") { onAction(.pin) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 24, height: 24)
                .accessibilityLabel("更多截屏操作")
            } else {
                Button(action: reselect) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("重新框选")
                .help("重新框选，按 ⌘Z 可恢复")

                Divider().frame(height: 16)
                toolbarButton(title: "保存", systemImage: "square.and.arrow.down", help: "保存为 PNG (S)") {
                    onAction(.save)
                }
                toolbarButton(title: "OCR", systemImage: "text.viewfinder", help: "本地识别文字与二维码 (O)") {
                    onAction(.ocr)
                }
                toolbarButton(title: "贴图", systemImage: "pin", help: "贴图到桌面 (P)") {
                    onAction(.pin)
                }
            }
            toolbarButton(title: "复制", systemImage: "doc.on.doc", prominent: true, help: "复制到剪贴板 (↵)") {
                onAction(.copy)
            }
        }
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(toolbarBackground)
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(Color.primary.opacity(contrast == .increased ? 0.65 : 0.18), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.32), radius: 12, y: 4)
    }

    private func reselect() {
        state.beginReselection()
        onInteractionCursorChanged(nil)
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
                            previews.ensure(mode)
                        } label: {
                            Text(mode.displayName)
                                .font(.system(size: 11.5, weight: .medium))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(isSelected ? Color.accentColor : Color.primary.opacity(0.08))
                                .foregroundStyle(isSelected ? Color.white : Color.primary)
                                .clipShape(Capsule())
                                .overlay {
                                    if isSelected { Capsule().strokeBorder(Color.primary.opacity(0.6)) }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .help("仅对新笔画使用" + mode.displayName)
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
                        .accessibilityLabel(color.displayName)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .help(color.displayName)
                    }
                }
            }
        }
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(toolbarBackground)
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(Color.primary.opacity(contrast == .increased ? 0.65 : 0.18), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.26), radius: 10, y: 3)
    }

    private func strokeSizePicker(isBrush: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(CaptureStrokeSize.allCases, id: \.self) { size in
                let isSelected = (isBrush ? state.selectedBrushSize : state.selectedStrokeSize) == size
                let width = isBrush ? size.redactBrushWidth : size.strokeWidth
                let label = (isBrush ? "笔刷直径 " : "线宽 ") + width.formatted() + " pt"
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
                    if isBrush {
                        state.selectedBrushSize = size
                        onInteractionCursorChanged(nil)
                    } else {
                        state.selectedStrokeSize = size
                    }
                } label: {
                    Circle()
                        .fill(isSelected ? Color.white : Color.primary.opacity(0.75))
                        .frame(width: dotSize, height: dotSize)
                        .frame(width: 22, height: 22)
                        .background(isSelected ? Color.accentColor : Color.primary.opacity(0.08))
                        .clipShape(Circle())
                        .overlay { if isSelected { Circle().strokeBorder(Color.primary.opacity(0.6)) } }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .help(label)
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
                previews.ensure(state.selectedBlurMode)
            }
            onInteractionCursorChanged(nil)
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isActive ? Color.white : Color.primary)
                .frame(width: 26, height: 26)
                .background(isActive ? Color.accentColor : Color.primary.opacity(0.08))
                .clipShape(Circle())
                .overlay { if isActive { Circle().strokeBorder(Color.primary.opacity(0.6)) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isActive ? .isSelected : [])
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
            Group {
                if screenSize.width < 600 {
                    Image(systemName: systemImage).frame(width: 16)
                } else {
                    Label(title, systemImage: systemImage)
                }
            }
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(prominent ? Color.accentColor : Color.primary.opacity(0.08))
                .foregroundStyle(prominent ? Color.white : Color.primary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(help)
    }
}

/// Observe draft changes only here, so avoiding a stroke does not relayout the whole overlay.
private struct CaptureToolbarVisibility: ViewModifier {
    let state: CaptureSelectionState
    let layout: CaptureSelectionGeometry.ToolbarLayout
    let mainHeight: CGFloat

    private var obscured: Bool {
        guard state.isManipulatingSelection else { return false }
        var bar = layout.frame
        if state.activeTool == nil {
            if layout.optionsAbove { bar.origin.y = bar.maxY - mainHeight }
            bar.size.height = mainHeight
        }
        if state.dragMode != .annotating { return state.activeRect?.intersects(bar) == true }
        guard layout.inside else { return false }
        return state.previewDrafts.contains { item in
            switch item.kind {
            case .rectangle(let rect, _, let width):
                return rect.insetBy(dx: -width, dy: -width).intersects(bar)
            case .arrow(let start, let end, _, _):
                return CGRect(origin: start, size: .zero).union(CGRect(origin: end, size: .zero))
                    .insetBy(dx: -12, dy: -12).intersects(bar)
            case .freehand, .redact:
                return state.draftPaths[item.id]?.bounds.intersects(bar) == true
            }
        }
    }

    func body(content: Content) -> some View {
        content.opacity(obscured ? 0.12 : 1)
    }
}

private struct CaptureFeedback: View {
    let state: CaptureSelectionState
    let previews: CapturePreviewCache
    private enum Work: Equatable {
        case export(CaptureAction)
        case preview(CaptureBlurMode)

        var label: String {
            switch self {
            case .export(.copy): "正在复制 · Esc 取消"
            case .export(.save): "正在准备保存 · Esc 取消"
            case .export(.pin): "正在生成贴图 · Esc 取消"
            case .export(.ocr): "正在准备识别 · Esc 取消"
            case .preview(let mode): "正在准备" + mode.displayName + "预览"
            }
        }
    }

    @State private var visibleWork: Work?

    private var pending: Work? {
        if let action = state.exportingAction { return .export(action) }
        guard state.activeTool == .redact else { return nil }
        let mode = state.selectedBlurMode
        guard !previews.failed(mode), previews.image(for: mode) == nil else { return nil }
        return .preview(mode)
    }

    var body: some View {
        let work = pending
        let failed = CaptureBlurMode.allCases.first { previews.failed($0) }
        // Keep a stable host even while empty. A task attached to conditional
        // Group children cannot start the timer before those children appear.
        ZStack {
            Group {
                if let feedback = state.feedback {
                    Text(feedback).lineLimit(2)
                } else if let work, work == visibleWork {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(work.label)
                    }
                } else if work == nil, !state.isManipulatingSelection, let failed {
                    HStack {
                        Text(failed.displayName + "预览失败，暂以实色覆盖")
                        Button("重试") { previews.ensure(failed) }
                    }
                }
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule())
        }
        .allowsHitTesting(failed != nil && state.feedback == nil && work == nil)
        .task(id: work) {
            visibleWork = nil
            guard let work else { return }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            if !Task.isCancelled { visibleWork = work }
        }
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
        let items = draft ? state.previewDrafts : state.annotations
        if !items.isEmpty {
            // Only read the preview images used in this layer. A newly warmed
            // Gaussian image must not invalidate a history of mosaic strokes.
            let pixelated = items.contains { $0.redactMode == .pixelate }
            let blurred = items.contains { $0.redactMode == .gaussian }
            CaptureAnnotationCanvas(
                annotations: items,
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
    let paths: [UUID: CaptureStrokeGeometry]
    let draftRevision: UInt
    let screenSize: CGSize
    let pixelatedPreviewImage: CGImage?
    let blurredPreviewImage: CGImage?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.draftRevision == rhs.draftRevision
            && lhs.annotations == rhs.annotations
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
            let annotation = items[index]
            switch annotation.kind {
            case .rectangle(let rect, let color, let lineWidth):
                index += 1
                guard annotation.hasVisibleGeometry else { continue }
                context.stroke(
                    Path(rect),
                    with: .color(color.swiftUIColor),
                    style: StrokeStyle(lineWidth: lineWidth, lineJoin: .round)
                )

            case .arrow(let start, let end, let color, let lineWidth):
                index += 1
                guard annotation.hasVisibleGeometry, let arrow = CaptureArrowShape.make(start: start, end: end, lineWidth: lineWidth) else {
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
                drawStroke(id: annotation.id, points: points, width: lineWidth,
                           color: color.swiftUIColor, in: &context)

            case .redact(_, let mode, _):
                let start = index
                var bounds = CGRect.null
                while index < items.count, items[index].redactMode == mode {
                    if let geometry = paths[items[index].id] {
                        bounds = bounds.union(geometry.bounds)
                    }
                    index += 1
                }
                let image = mode == .pixelate ? pixelatedPreviewImage : blurredPreviewImage
                var clipped = context
                if !bounds.isEmpty { clipped.clip(to: Path(bounds)) }
                clipped.drawLayer { layer in
                    for item in items[start..<index] {
                        guard case .redact(let points, _, let width) = item.kind else { continue }
                        drawStroke(id: item.id, points: points, width: width, color: .black, in: &layer)
                    }
                    // While loading or after a failure, leave an opaque mask visible
                    // in both the draft and the committed layer.
                    if let image {
                        layer.blendMode = .sourceIn
                        layer.draw(
                            Image(decorative: image, scale: 1, orientation: .up),
                            in: CGRect(origin: .zero, size: screenSize)
                        )
                    }
                }
            }
        }
    }

    private func drawStroke(
        id: UUID, points: [CGPoint], width: CGFloat, color: Color, in context: inout GraphicsContext
    ) {
        guard let first = points.first else { return }
        if points.count == 1 {
            let dot = CGRect(x: first.x - width / 2, y: first.y - width / 2, width: width, height: width)
            context.fill(Path(ellipseIn: dot), with: .color(color))
        } else if let geometry = paths[id] {
            let style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
            geometry.forEachPath { path in
                context.stroke(Path(path), with: .color(color), style: style)
            }
        }
    }
}
