import AppKit
import SnapClipCore
import SwiftUI

struct CaptureToolbar: View {
    let state: CaptureSelectionState
    let previews: CapturePreviewCache
    let layout: CaptureSelectionGeometry.ToolbarLayout
    let onMove: (CGPoint) -> Void
    let onResetPosition: () -> Void
    let onAction: (CaptureAction) -> Void
    let onRecordGIF: () -> Void
    let refreshCursor: () -> Void
    @State private var gripStart: CGPoint?
    @State private var customColor: ColorDraft?

    private typealias Labels = L10n.Capture
    private var editor: CaptureAnnotationEditor { state.editor }
    private var style: CaptureMarkupStyle { state.style }
    private var compact: Bool { layout.stacked }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if layout.optionsAbove { properties }
            mainBar
            if !layout.optionsAbove { properties }
        }
        .fixedSize()
        .onChange(of: state.styleTool) { _, _ in customColor = nil }
        .onChange(of: editor.selected) { _, _ in customColor = nil }
    }

    private var mainBar: some View {
        VStack(spacing: 4) {
            if compact {
                tools
                Divider().frame(width: 234, height: 1)
                commands
            } else {
                HStack(spacing: 0) {
                    tools
                    separator
                    commands
                }
            }
        }
        .frame(width: layout.mainSize.width, height: layout.mainSize.height)
        .modifier(CaptureBarSurface(radius: 12))
    }

    private var tools: some View {
        HStack(spacing: 0) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .medium))
                .rotationEffect(.degrees(90))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 28)
                .contentShape(Rectangle())
                .help(Labels.move)
                .accessibilityLabel(Labels.move)
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { value in
                        let start = gripStart ?? layout.frame.origin
                        gripStart = start
                        onMove(CGPoint(x: start.x + value.translation.width, y: start.y + value.translation.height))
                    }
                    .onEnded { _ in gripStart = nil })
                .onTapGesture(count: 2, perform: onResetPosition)
            HStack(spacing: 2) {
                icon("hand.point.up.left", Labels.select, selected: state.activeTool == nil && editor.input == nil) {
                    state.selectTool()
                    refreshCursor()
                }
                tool(.rectangle, "rectangle", Labels.rectangle)
                if !compact {
                    tool(.ellipse, "circle", Labels.ellipse)
                    tool(.line, "line.diagonal", Labels.line)
                }
                tool(.arrow, "arrow.up.right", Labels.arrow)
                tool(.freehand, "pencil", Labels.freehand)
                tool(.highlight, "highlighter", Labels.highlight)
                icon(Labels.text, selected: state.activeTool == .text || editor.input?.isNumber == false) {
                    state.toggleTool(.text)
                    refreshCursor()
                } label: {
                    Text(verbatim: "T").font(.system(size: 16, weight: .semibold, design: .serif))
                }
                tool(.number, "1.circle", Labels.number)
                tool(.redact, "checkerboard.rectangle", Labels.redact)
            }
        }
    }

    private var commands: some View {
        HStack(spacing: 0) {
            HStack(spacing: 2) {
                icon("arrow.uturn.backward", Labels.undo) { state.undoLastAnnotation(); refreshCursor() }
                    .disabled(!editor.canUndo || editor.input != nil)
                icon("arrow.uturn.forward", Labels.redo) { editor.redo(); refreshCursor() }
                    .disabled(!editor.canRedo || editor.input != nil)
                dropdown("ellipsis", Labels.more) {
                    Button(action: onRecordGIF) {
                        Label(L10n.GIF.command, systemImage: "record.circle")
                    }
                    .disabled(state.gifSelection == nil)
                    .help(editor.items.isEmpty ? L10n.GIF.command : L10n.GIF.clearMarks)
                    Divider()
                    if compact {
                        Button(Labels.ellipse) { state.toggleTool(.ellipse) }
                        Button(Labels.line) { state.toggleTool(.line) }
                        Divider()
                    }
                    if editor.input == nil {
                        if let item = editor.selectedItem, item.tool == .number || item.tool == .text {
                            Button(Labels.edit) { state.editLabel(item) }
                        }
                        if editor.hasSelection, let crop = state.finalizedRect {
                            Button(Labels.duplicate) { editor.duplicate(in: crop) }
                            Button(Labels.front) { editor.reorder(front: true) }
                            Button(Labels.back) { editor.reorder(front: false) }
                            Button(L10n.Common.delete, role: .destructive) { editor.deleteSelected() }
                            Divider()
                        }
                        Button(Labels.selectAll) { state.selectTool(); editor.selectAll() }.disabled(editor.items.isEmpty)
                        Button(Labels.clear, role: .destructive) { editor.clear() }.disabled(editor.items.isEmpty)
                        Divider()
                        Button(Labels.reselect) { state.beginReselection(); refreshCursor() }
                        Button(Labels.hide) { state.toolbarHidden = true }
                    }
                    Button(Labels.reset, action: onResetPosition)
                }
            }
            separator
            HStack(spacing: 2) {
                icon("text.viewfinder", Labels.recognizeText) { onAction(.ocr) }
                icon("qrcode", Labels.recognizeCodes) { onAction(.qrCode) }
                icon("square.and.arrow.down", Labels.savePNG) { onAction(.save) }
                icon("pin", Labels.pin) { onAction(.pin) }
                icon("doc.on.doc", Labels.copyHelp, primary: true) { onAction(.copy) }
            }
        }
    }

    private var separator: some View { Divider().frame(width: 10, height: 16) }

    private func tool(_ tool: CaptureAnnotationTool, _ symbol: String, _ title: String) -> some View {
        icon(symbol, title, selected: state.activeTool == tool || (editor.input != nil && state.styleTool == tool)) {
            state.toggleTool(tool)
            refreshCursor()
        }
    }

    private func icon(_ symbol: String, _ title: String, selected: Bool = false, primary: Bool = false,
                      action: @escaping () -> Void) -> some View {
        icon(title, selected: selected, primary: primary, action: action) {
            Image(systemName: symbol)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 14, weight: .medium))
        }
    }

    private func icon<Label: View>(_ title: String, selected: Bool = false, primary: Bool = false,
                                   action: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        Button(action: action) { label().frame(width: 26, height: 26) }
        .buttonStyle(CaptureButtonStyle(primary ? .primary : selected ? .selected : .plain))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(title)
    }

    private func dropdown<Content: View>(_ symbol: String, _ title: String,
                                         @ViewBuilder content: () -> Content) -> some View {
        Menu(content: content) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                .frame(width: 26, height: 26)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 26, height: 26)
        .accessibilityLabel(title)
        .help(title)
    }

    @ViewBuilder
    private var properties: some View {
        if state.styleTool != nil || state.sharesOnlyColor {
            HStack(spacing: 2) {
                if let customColor {
                    colorSliders(customColor)
                } else if editor.input?.isNumber == true {
                    icon("checkmark", Labels.done, primary: true) { editor.finishInput(commit: true) }
                } else if let tool = state.styleTool {
                    options(for: tool)
                    if tool != .redact || style.effect == nil {
                        separator
                        colors
                    }
                    if editor.input != nil {
                        separator
                        icon("checkmark", Labels.done, primary: true) { editor.finishInput(commit: true) }
                    }
                } else {
                    colors
                }
            }
            .padding(.horizontal, 6)
            .frame(height: 34)
            .modifier(CaptureBarSurface(radius: 10))
        }
    }

    @ViewBuilder
    private func options(for tool: CaptureAnnotationTool) -> some View {
        switch tool {
        case .text:
            textOptions
        case .number:
            numberOptions
        case .redact:
            if !editor.hasSelection {
                shapeMode
                if !compact { separator }
            }
            redactionMode
            if !style.box { widths(for: tool) }
        case .highlight:
            if !editor.hasSelection { shapeMode }
            if !style.box { widths(for: tool) }
            opacity
        case .rectangle, .ellipse, .line, .arrow, .freehand:
            if !style.filled { widths(for: tool) }
            if tool == .rectangle || tool == .ellipse {
                property("paintbrush.fill", Labels.fill, \.filled)
                if tool == .rectangle { property("rectangle.roundedtop", Labels.round, \.rounded) }
            }
            if tool == .arrow { property("arrow.left.and.right", Labels.doubleArrow, \.doubleArrow) }
            if tool == .line {
                icon(Labels.dashed, selected: style.dashed) {
                    let dashed = !style.dashed
                    state.updateStyle { $0.dashed = dashed }
                } label: {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 12))
                        path.addLine(to: CGPoint(x: 12, y: 0))
                    }
                    .stroke(style: StrokeStyle(lineWidth: 1.6, dash: [4.3, 2]))
                    .frame(width: 12, height: 12)
                }
            }
            opacity
        }
    }

    private func property(_ symbol: String, _ title: String, _ key: WritableKeyPath<CaptureMarkupStyle, Bool>) -> some View {
        icon(symbol, title, selected: style[keyPath: key]) {
            let next = !style[keyPath: key]
            state.updateStyle { $0[keyPath: key] = next }
        }
    }

    private var shapeMode: some View {
        HStack(spacing: 1) {
            icon("paintbrush.pointed", Labels.brush, selected: !style.box) {
                state.updateStyle { $0.box = false }
                refreshCursor()
            }
            icon("rectangle.dashed", Labels.box, selected: style.box) {
                state.updateStyle { $0.box = true }
                refreshCursor()
            }
        }
    }

    private var redactionMode: some View {
        HStack(spacing: 1) {
            ForEach(CaptureBlurMode.allCases, id: \.self) { mode in
                icon(mode == .pixelate ? "checkerboard.rectangle" : "drop.halffull",
                     mode.displayName, selected: style.effect == mode) {
                    state.updateStyle { $0.effect = mode }
                    previews.ensure(mode)
                }
                .overlay(alignment: .bottomTrailing) {
                    if style.effect == mode, previews.image(for: mode) == nil, !previews.failed(mode) {
                        CaptureProgress { phase in
                            if phase != .hidden {
                                ProgressView()
                                    .controlSize(.mini)
                                    .accessibilityLabel(Labels.loadingPreview(mode.displayName))
                            }
                        }
                        .allowsHitTesting(false)
                    }
                }
            }
            icon("square.fill", Labels.cover, selected: style.effect == nil) {
                state.updateStyle { $0.effect = nil }
            }
        }
    }

    private func widths(for tool: CaptureAnnotationTool) -> some View {
        let widths = CaptureMarkupStyle.widths(for: tool)
        let brush = tool == .redact || tool == .highlight
        return Group {
            if compact {
                dropdown("line.3.horizontal.decrease", Labels.size) {
                    ForEach(widths, id: \.self) { width in
                        Button(L10n.Capture.strokeSize(width, brush: brush)) { setWidth(width) }
                    }
                }
            } else {
                HStack(spacing: 1) {
                    ForEach(widths, id: \.self) { width in
                        let dot = brush || tool == .number
                        let diameter = min(16, width * 0.4)
                        let name = Labels.strokeSize(width, brush: dot)
                        Button { setWidth(width) } label: {
                            Capsule().frame(width: dot ? diameter : 15, height: dot ? diameter : width)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(CaptureButtonStyle(style.width == width ? .selected : .plain))
                        .accessibilityLabel(name)
                        .help(name)
                    }
                }
            }
        }
    }

    private func setWidth(_ width: CGFloat) {
        state.updateStyle { $0.width = width }
        refreshCursor()
    }

    private var opacity: some View {
        dropdown("circle.lefthalf.filled", Labels.opacity) {
            ForEach([20, 30, 40, 50, 60, 80, 100], id: \.self) { percent in
                Toggle("\(percent)%", isOn: Binding(
                    get: { Int(style.opacity * 100) == percent },
                    set: { _ in state.updateStyle { $0.opacity = CGFloat(percent) / 100 } }
                ))
            }
        }
    }

    private var textOptions: some View {
        Group {
            if compact {
                dropdown("textformat", Labels.text) {
                    flag(Labels.bold, \.bold)
                    flag(Labels.italic, \.italic)
                    flag(Labels.underline, \.underline)
                }
            } else {
                property("bold", Labels.bold, \.bold)
                property("italic", Labels.italic, \.italic)
                property("underline", Labels.underline, \.underline)
            }
            fontSizePicker.padding(.leading, 4)
        }
    }

    private var fontSizePicker: some View {
        // Resizing a text box can produce a size between presets.
        let current = Int(style.fontSize)
        let sizes = Set([8, 10, 12, 14, 16, 18, 20, 22, 24, 28, 32, 36, 40, 48, 56, 64, 72, 96, 120, 144, current])
        return Picker(Labels.fontSize, selection: Binding(
            get: { current },
            set: { size in state.updateStyle { $0.fontSize = CGFloat(size) } }
        )) {
            ForEach(sizes.sorted(), id: \.self) { size in
                Text(verbatim: String(size)).tag(size)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.small)
        .frame(width: 56, height: 26)
        .help(Labels.fontSize)
    }

    private func flag(_ title: String, _ key: WritableKeyPath<CaptureMarkupStyle, Bool>) -> some View {
        Toggle(title, isOn: Binding(get: { style[keyPath: key] },
                                    set: { value in state.updateStyle { $0[keyPath: key] = value } }))
    }

    private var currentNumber: Int {
        if case .number(_, let value, _) = editor.selectedItem?.geometry { return value }
        return editor.nextNumber
    }

    private var numberOptions: some View {
        Group {
            if editor.selected.count <= 1 {
                numberPicker
            }
            dropdown("number", Labels.numberStyle) {
                ForEach(CaptureNumberStyle.allCases, id: \.self) { kind in
                    let names = [CaptureNumberStyle.circle: Labels.circle, .ring: Labels.ring, .square: Labels.square, .letters: Labels.letters]
                    Toggle(names[kind] ?? "", isOn: Binding(
                        get: { style.numberStyle == kind },
                        set: { _ in state.updateStyle { $0.numberStyle = kind } }
                    ))
                }
            }
            widths(for: .number)
        }
    }

    private var numberPicker: some View {
        let value = currentNumber
        let format = style.numberStyle
        return HStack(spacing: 0) {
            icon("minus", Labels.smaller) { editor.setNumber(value - 1) }.disabled(value <= 1)
            Menu {
                ForEach([1, 2, 3, 4, 5, 10, 20, 50, 100], id: \.self) { n in
                    Button(n == 1 && format != .letters ? Labels.restart : format.label(n)) { editor.setNumber(n) }
                }
            } label: {
                Text(verbatim: format.label(value)).font(.system(size: 12).monospacedDigit())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 36, height: 26)
            .accessibilityLabel(Labels.number)
            .help(Labels.number)
            icon("plus", Labels.larger) { editor.setNumber(value + 1) }.disabled(value >= 9999)
        }
    }

    @ViewBuilder
    private var colors: some View {
        if compact {
            dropdown("paintpalette", Labels.color) {
                ForEach(CaptureAnnotationColor.allCases + state.recentColors, id: \.self) { color in
                    Button(color.displayName) { state.selectedColor = color }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Circle().fill(style.color.swiftUIColor)
                    .overlay(Circle().strokeBorder(.primary.opacity(0.2)))
                    .frame(width: 9, height: 9)
                    .allowsHitTesting(false)
            }
        } else {
            HStack(spacing: 0) {
                ForEach(CaptureAnnotationColor.allCases + state.recentColors.prefix(2), id: \.self) { color in
                    let selected = style.color == color
                    Button { state.selectedColor = color } label: {
                        Circle()
                            .fill(color.swiftUIColor)
                            .overlay(Circle().strokeBorder(.primary.opacity(0.18), lineWidth: 0.75))
                            .frame(width: 15, height: 15)
                            .frame(width: 21, height: 21)
                            .overlay {
                                if selected { Circle().strokeBorder(Color.primary.opacity(0.8), lineWidth: 1.5) }
                            }
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(CaptureButtonStyle(.plain))
                    .accessibilityLabel(color.displayName)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help(color.displayName)
                }
            }
        }
        icon("plus.circle", Labels.custom) { customColor = ColorDraft(style.color) }
    }

    private struct ColorDraft {
        var values: [Double]

        init(_ color: CaptureAnnotationColor) {
            let c = color.rgba
            values = [c.red, c.green, c.blue].map { ($0 * 255).rounded() }
        }

        var color: CaptureAnnotationColor {
            .custom(UInt32(values[0]) << 16 | UInt32(values[1]) << 8 | UInt32(values[2]))
        }
    }

    private func colorSliders(_ draft: ColorDraft) -> some View {
        HStack(spacing: 5) {
            Circle().fill(draft.color.swiftUIColor).frame(width: 16, height: 16)
            if !compact {
                Text(verbatim: draft.color.displayName)
                    .font(.system(size: 11, design: .monospaced))
            }
            ForEach(0..<3, id: \.self) { index in
                Slider(value: Binding(get: { draft.values[index] }, set: { customColor?.values[index] = $0 }),
                       in: 0...255, step: 1)
                    .controlSize(.small)
                    .tint([Color.red, .green, .blue][index])
                    .frame(width: compact ? 44 : 82)
                    .accessibilityLabel(["R", "G", "B"][index])
            }
            icon("xmark", L10n.Common.cancel) { customColor = nil }
            icon("checkmark", Labels.done, primary: true) {
                state.selectedColor = draft.color
                customColor = nil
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
    enum Kind { case plain, selected, primary }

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
        default: .primary
        }
    }

    private var background: Color {
        switch kind {
        case .primary: .accentColor
        case .selected: Color.accentColor.opacity(scheme == .dark ? 0.25 : 0.13)
        default: hovered && enabled ? .primary.opacity(0.08) : .clear
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let pressed = configuration.isPressed
        configuration.label
            .foregroundStyle(foreground)
            .background(background, in: shape)
            .overlay {
                if pressed || (hovered && kind == .primary) { shape.fill(.black.opacity(pressed ? 0.15 : 0.07)) }
                if contrast == .increased && kind == .selected {
                    shape.strokeBorder(Color.primary, lineWidth: 1)
                }
            }
            .opacity(enabled ? 1 : 0.3)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: hovered)
            .onHover { hovered = $0 }
    }
}
