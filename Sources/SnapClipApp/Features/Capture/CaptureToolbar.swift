import AppKit
import SnapClipCore
import SwiftUI

struct CaptureToolbar: View {
    let state: CaptureSelectionState
    let previews: CapturePreviewCache
    let screenWidth: CGFloat
    let layout: CaptureSelectionGeometry.ToolbarLayout
    @Binding var alternateCorner: Bool
    let onAction: (CaptureAction) -> Void
    let onCancel: () -> Void
    let refreshCursor: () -> Void

    @State private var menuHovered = false

    private var compact: Bool { screenWidth < 440 }
    private var buttonWidth: CGFloat { compact ? 28 : 30 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if layout.optionsAbove, let tool = state.activeTool { options(for: tool) }
            mainBar
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: CaptureToolbarSizeKey.self, value: proxy.size)
                    }
                }
            if !layout.optionsAbove, let tool = state.activeTool { options(for: tool) }
        }
        .fixedSize()
    }

    private var mainBar: some View {
        HStack(spacing: compact ? 1 : 2) {
            tool(.rectangle, "rectangle", L10n.Capture.rectangle)
            tool(.arrow, "arrow.up.right", L10n.Capture.arrow)
            tool(.freehand, "pencil", L10n.Capture.freehand)
            tool(.redact, "checkerboard.rectangle", L10n.Capture.redact)
            icon("arrow.uturn.backward", L10n.Capture.undo) {
                _ = state.undoLastAnnotation()
            }
            .disabled(state.annotations.isEmpty)

            separator
            if layout.inside {
                icon("arrow.up.left.and.arrow.down.right.square",
                     alternateCorner ? L10n.Capture.moveBottomRight : L10n.Capture.moveTopLeft) {
                    alternateCorner.toggle()
                }
            }
            moreMenu
            icon("xmark", L10n.Capture.discard, style: .cancel, action: onCancel)

            separator
            if !compact {
                icon("square.and.arrow.down", L10n.Capture.savePNG) { onAction(.save) }
                icon("pin", L10n.Capture.pin) { onAction(.pin) }
            }
            Button { onAction(.copy) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "doc.on.doc")
                    if screenWidth >= 360 { Text(L10n.Common.copy) }
                }
                .font(.system(size: 12, weight: .semibold))
                .frame(width: screenWidth >= 360 ? 66 : buttonWidth, height: 28)
            }
            .buttonStyle(CaptureButtonStyle(.primary))
            .accessibilityLabel(L10n.Capture.copy)
            .help(L10n.Capture.copyHelp)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .modifier(CaptureBarSurface(radius: 12))
    }

    private var separator: some View {
        Divider().frame(height: 16).padding(.horizontal, 4)
    }

    private func tool(_ tool: CaptureAnnotationTool, _ symbol: String, _ title: String) -> some View {
        let selected = state.activeTool == tool
        return icon(symbol, title, style: selected ? .selected : .plain) {
            state.toggleTool(tool)
            if state.activeTool == .redact { previews.ensure(state.selectedBlurMode) }
            refreshCursor()
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func icon(
        _ symbol: String, _ title: String, style: CaptureButtonStyle.Kind = .plain,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .medium))
                .frame(width: buttonWidth, height: 28)
        }
        .buttonStyle(CaptureButtonStyle(style))
        .accessibilityLabel(title)
        .help(title)
    }

    private var moreMenu: some View {
        Menu {
            Button(L10n.Capture.reselect, systemImage: "rectangle.dashed") {
                state.beginReselection()
                refreshCursor()
            }
            .help(L10n.Capture.reselectHelp)
            Button(L10n.Capture.recognize, systemImage: "text.viewfinder") { onAction(.ocr) }
            if compact {
                Divider()
                Button(L10n.Capture.savePNG, systemImage: "square.and.arrow.down") { onAction(.save) }
                Button(L10n.Capture.pin, systemImage: "pin") { onAction(.pin) }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: buttonWidth, height: 28)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: buttonWidth, height: 28)
        .background(Color.primary.opacity(menuHovered ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onHover { menuHovered = $0 }
        .accessibilityLabel(L10n.Capture.more)
        .help(compact ? L10n.Capture.moreCompactHelp : L10n.Capture.moreHelp)
    }

    // Keep the entire row plus the 6 pt gap within the 42 pt reserved by toolbarLayout.
    private func options(for tool: CaptureAnnotationTool) -> some View {
        HStack(spacing: 7) {
            if tool == .redact {
                modePicker
                Divider().frame(height: 14)
                sizePicker(brush: true)
            } else {
                sizePicker(brush: false)
                Divider().frame(height: 14)
                colorPicker
            }
        }
        .padding(.horizontal, 5)
        .frame(height: 34)
        .modifier(CaptureBarSurface(radius: 10))
    }

    private var modePicker: some View {
        HStack(spacing: 1) {
            ForEach(CaptureBlurMode.allCases, id: \.self) { mode in
                let selected = state.selectedBlurMode == mode
                Button {
                    state.selectedBlurMode = mode
                    previews.ensure(mode)
                } label: {
                    modeLabel(mode, selected: selected)
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(width: 60, height: 22)
                }
                .buttonStyle(CaptureButtonStyle(selected ? .segment : .plain))
                .accessibilityLabel(mode.accessibilityName)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(L10n.Capture.applyMode(mode.accessibilityName))
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func modeLabel(_ mode: CaptureBlurMode, selected: Bool) -> some View {
        if selected, !state.isExporting, !previews.failed(mode), previews.image(for: mode) == nil {
            CaptureProgress { phase in
                if phase == .hidden {
                    Text(mode.displayName)
                } else {
                    HStack(spacing: 3) {
                        ProgressView().controlSize(.mini)
                        if phase == .detail {
                            Text(L10n.Common.loading)
                                .font(.system(size: 10.5))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L10n.Capture.loadingPreview(mode.accessibilityName))
                }
            }
        } else {
            Text(mode.displayName)
        }
    }

    private func sizePicker(brush: Bool) -> some View {
        HStack(spacing: 1) {
            ForEach(CaptureStrokeSize.allCases, id: \.self) { size in
                let selected = (brush ? state.selectedBrushSize : state.selectedStrokeSize) == size
                let width = brush ? size.redactBrushWidth : size.strokeWidth
                let label = L10n.Capture.strokeSize(width, brush: brush)
                Button {
                    if brush {
                        state.selectedBrushSize = size
                        refreshCursor()
                    } else {
                        state.selectedStrokeSize = size
                    }
                } label: {
                    let diameter = 14 * width / CaptureStrokeSize.large.redactBrushWidth
                    Capsule()
                        .frame(width: brush ? diameter : 15, height: brush ? diameter : width)
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(CaptureButtonStyle(selected ? .selected : .plain))
                .accessibilityLabel(label)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(label)
            }
        }
    }

    private var colorPicker: some View {
        HStack(spacing: 1) {
            ForEach(CaptureAnnotationColor.allCases, id: \.self) { color in
                let selected = state.selectedColor == color
                Button { state.selectedColor = color } label: {
                    Circle()
                        .fill(color.swiftUIColor)
                        .overlay(Circle().strokeBorder(.black.opacity(0.15), lineWidth: 0.75))
                        .frame(width: 15, height: 15)
                        .frame(width: 21, height: 21)
                        .overlay {
                            if selected { Circle().strokeBorder(Color.primary.opacity(0.8), lineWidth: 1.5) }
                        }
                        .frame(width: 25, height: 24)
                }
                .buttonStyle(CaptureButtonStyle(.plain))
                .accessibilityLabel(color.displayName)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(color.displayName)
            }
        }
    }
}

private struct CaptureBarSurface: ViewModifier {
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let opaque = reduceTransparency || contrast == .increased
        let background = opaque ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.thickMaterial)
        content.background {
            shape.fill(background)
                .overlay(shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.6 : 0.14), lineWidth: 0.75))
                .shadow(color: .black.opacity(scheme == .dark ? 0.30 : 0.17), radius: 8, y: 3)
        }
    }
}

private struct CaptureButtonStyle: ButtonStyle {
    enum Kind { case plain, selected, segment, primary, cancel }

    let kind: Kind
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    init(_ kind: Kind) { self.kind = kind }

    private var foreground: Color {
        switch kind {
        case .primary: .white
        case .selected where contrast == .increased: .primary
        case .selected where scheme == .dark:
            Color(nsColor: NSColor.controlAccentColor.blended(withFraction: 0.42, of: .white) ?? .controlAccentColor)
        case .selected: .accentColor
        case .cancel where hovered: .red
        default: .primary
        }
    }

    private var background: Color {
        switch kind {
        case .primary: .accentColor
        case .selected: Color.accentColor.opacity(scheme == .dark ? 0.25 : 0.13)
        case .segment: scheme == .dark ? .white.opacity(0.16) : .white
        case .cancel where hovered: .red.opacity(0.12)
        default: hovered && enabled ? .primary.opacity(0.08) : .clear
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: kind == .segment ? 6 : 7, style: .continuous)
        let pressed = configuration.isPressed
        configuration.label
            .foregroundStyle(foreground)
            .background(background, in: shape)
            .overlay {
                if pressed || (hovered && kind == .primary) { shape.fill(.black.opacity(pressed ? 0.15 : 0.07)) }
                if contrast == .increased && (kind == .selected || kind == .segment) {
                    shape.strokeBorder(Color.primary, lineWidth: 1)
                }
            }
            .opacity(enabled ? 1 : 0.3)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: hovered)
            .onHover { hovered = $0 }
    }
}
