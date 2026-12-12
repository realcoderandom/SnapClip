import AppKit
import SnapClipCore
import SwiftUI

// MARK: - Typography

/// A deliberately small type scale (4 sizes + a micro size for keycaps/badges).
enum ClipboardType {
    static let searchSize: CGFloat = 15
    static let bodySize: CGFloat = 13
    static let calloutSize: CGFloat = 12
    static let captionSize: CGFloat = 11
    static let microSize: CGFloat = 10

    static func search() -> Font { .system(size: searchSize) }
    static func body(_ weight: Font.Weight = .regular) -> Font { .system(size: bodySize, weight: weight) }
    static func callout(_ weight: Font.Weight = .regular) -> Font { .system(size: calloutSize, weight: weight) }
    static func caption(_ weight: Font.Weight = .regular) -> Font { .system(size: captionSize, weight: weight) }
    static func micro(_ weight: Font.Weight = .medium) -> Font { .system(size: microSize, weight: weight) }
    static func mono(_ size: CGFloat = bodySize) -> Font { .system(size: size, design: .monospaced) }
}

// MARK: - Theme

struct ClipboardGlassTheme: Equatable {
    let colorScheme: ColorScheme
    let increasedContrast: Bool
    let reduceTransparency: Bool

    init(colorScheme: ColorScheme, increasedContrast: Bool = false, reduceTransparency: Bool = false) {
        self.colorScheme = colorScheme
        self.increasedContrast = increasedContrast
        self.reduceTransparency = reduceTransparency
    }

    var isDark: Bool { colorScheme == .dark }

    /// Multiplier applied to most strokes/fills when "Increase contrast" is on.
    private var boost: Double { increasedContrast ? 1.8 : 1 }

    var windowTintGradient: LinearGradient {
        if reduceTransparency {
            let base = Color(nsColor: .windowBackgroundColor)
            return LinearGradient(colors: [base, base], startPoint: .top, endPoint: .bottom)
        }
        if isDark {
            return LinearGradient(
                colors: [Color(white: 0.13, opacity: 0.30), Color(white: 0.06, opacity: 0.42)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [
                Color(red: 0.985, green: 0.988, blue: 0.995, opacity: 0.50),
                Color(red: 0.945, green: 0.952, blue: 0.968, opacity: 0.60)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    var outerBorder: Color {
        isDark ? Color.black.opacity(0.62) : Color.black.opacity(min(0.4, 0.14 * boost))
    }

    var innerHighlightGradient: LinearGradient {
        if isDark {
            return LinearGradient(
                stops: [
                    .init(color: Color.white.opacity(0.20), location: 0),
                    .init(color: Color.white.opacity(0.05), location: 0.35),
                    .init(color: Color.white.opacity(0.03), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            stops: [
                .init(color: Color.white.opacity(0.95), location: 0),
                .init(color: Color.white.opacity(0.42), location: 0.4),
                .init(color: Color.white.opacity(0.25), location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    var hairline: Color {
        isDark ? Color.white.opacity(0.10 * boost) : Color.black.opacity(0.09 * boost)
    }

    var modalBorder: Color {
        isDark ? Color.white.opacity(0.16 * boost) : Color.black.opacity(0.12 * boost)
    }

    var headerWash: Color {
        isDark ? Color.white.opacity(0.02) : Color.white.opacity(0.16)
    }

    var detailSurface: Color {
        isDark ? Color.white.opacity(0.025) : Color.white.opacity(0.42)
    }

    var listSurface: Color {
        isDark ? Color.black.opacity(0.14) : Color.black.opacity(0.026)
    }

    var footerTint: Color {
        headerWash
    }

    /// ~4.5:1 on the frosted background in both appearances.
    var secondaryText: Color {
        if increasedContrast { return isDark ? Color.white.opacity(0.80) : Color.black.opacity(0.78) }
        return isDark ? Color.white.opacity(0.64) : Color.black.opacity(0.62)
    }

    /// Used for timestamps, hints and other de-emphasised text. Never below ~3:1.
    var tertiaryText: Color {
        if increasedContrast { return isDark ? Color.white.opacity(0.66) : Color.black.opacity(0.64) }
        return isDark ? Color.white.opacity(0.48) : Color.black.opacity(0.50)
    }

    var subtleSurface: Color {
        isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.045)
    }

    var subtleSurfaceHover: Color {
        isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08)
    }

    var selectedSegmentFill: Color {
        isDark ? Color.white.opacity(0.14) : Color.white.opacity(0.88)
    }

    var selectedSegmentBorder: Color {
        isDark ? Color.white.opacity(0.12 * boost) : Color.black.opacity(0.07 * boost)
    }

    // Selection follows the user's system accent colour so it is unmistakable on any
    // backdrop and respects personal preferences.
    var selectedRowFill: Color {
        Color.accentColor.opacity(isDark ? 0.30 : 0.17)
    }

    var selectedRowBorder: Color {
        Color.accentColor.opacity(increasedContrast ? 0.85 : 0.12)
    }

    var hoveredRowFill: Color {
        isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.04)
    }

    var iconTileFill: Color {
        isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.05)
    }

    var iconTileSelectedFill: Color {
        isDark ? Color.white.opacity(0.14) : Color.white.opacity(0.75)
    }

    var cardFill: Color {
        isDark ? Color.white.opacity(0.05) : Color.white.opacity(0.64)
    }

    var cardBorder: Color {
        isDark ? Color.white.opacity(0.09 * boost) : Color.black.opacity(0.08 * boost)
    }

    var imageBackdropFill: Color {
        isDark ? Color.black.opacity(0.28) : Color.black.opacity(0.04)
    }

    var imageFrameBorder: Color {
        isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.09)
    }

    var imageShadow: Color {
        isDark ? Color.black.opacity(0.45) : Color.black.opacity(0.10)
    }

    var keycapFill: Color {
        isDark ? Color.white.opacity(0.08) : Color.white.opacity(0.72)
    }

    var primaryButtonFill: Color {
        isDark ? Color.white.opacity(0.92) : Color(white: 0.12)
    }

    var primaryButtonFillHover: Color {
        isDark ? Color.white : Color(white: 0.04)
    }

    var primaryButtonForeground: Color {
        isDark ? Color(white: 0.08) : Color.white
    }

    var pinTint: Color { .orange }

    var scrim: Color {
        Color.black.opacity(isDark ? 0.44 : 0.18)
    }
}

/// Bundles the environment values that drive the theme so views can build it in one line.
struct ClipboardThemeReader<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder let content: (ClipboardGlassTheme) -> Content

    var body: some View {
        content(
            ClipboardGlassTheme(
                colorScheme: colorScheme,
                increasedContrast: contrast == .increased,
                reduceTransparency: reduceTransparency
            )
        )
    }
}

// MARK: - Shared Card Modifier

extension View {
    func clipboardCard(_ theme: ClipboardGlassTheme, radius: CGFloat = 11, padding: CGFloat = 12) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.cardFill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(theme.cardBorder, lineWidth: 0.5)
            )
    }
}

// MARK: - Controls

struct FilterTabButton: View {
    let title: String
    let count: Int?
    let isSelected: Bool
    let namespace: Namespace.ID
    let theme: ClipboardGlassTheme
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(ClipboardType.callout(isSelected ? .medium : .regular))
                if let count {
                    Text(count, format: .number.locale(L10n.locale))
                        .font(ClipboardType.micro(.regular))
                        .monospacedDigit()
                        .foregroundStyle(count == 0 ? theme.tertiaryText.opacity(0.7) : theme.tertiaryText)
                }
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(theme.selectedSegmentFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(theme.selectedSegmentBorder, lineWidth: 0.5)
                        )
                        .shadow(color: theme.isDark ? .clear : Color.black.opacity(0.05), radius: 2, x: 0, y: 1)
                        .matchedGeometryEffect(id: "ActiveFilterTab", in: namespace, isSource: !reduceMotion)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(theme.hoveredRowFill)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if isHovered != hovering { isHovered = hovering }
        }
        .accessibilityLabel(count.map { L10n.Clipboard.filterSummary(title, count: $0) } ?? title)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var foreground: Color {
        if isSelected { return .primary }
        if count == 0 { return theme.tertiaryText }
        return isHovered ? Color.primary.opacity(0.85) : theme.secondaryText
    }
}

enum MinimalButtonStyleKind {
    case primary
    case secondary
    case subtle
    case destructive
}

struct MinimalButton: View {
    let title: String
    var systemImage: String? = nil
    var keyHint: String? = nil
    var style: MinimalButtonStyleKind = .secondary
    var compact: Bool = false
    var minimumWidth: CGFloat? = nil
    var isDisabled: Bool = false
    let theme: ClipboardGlassTheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: compact ? 4 : 5.5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: compact ? 10 : 11, weight: .medium))
                }
                Text(title)
                    .font(compact ? ClipboardType.caption(weightForStyle) : ClipboardType.callout(weightForStyle))
                if let keyHint {
                    Text(keyHint)
                        .font(ClipboardType.micro(.medium))
                        .opacity(0.62)
                }
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, compact ? 9 : 12)
            .padding(.vertical, compact ? 4 : 6)
            .frame(minWidth: minimumWidth)
            .background(backgroundColor, in: RoundedRectangle(cornerRadius: compact ? 6.5 : 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 6.5 : 8, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 0.5)
            )
            .opacity(isDisabled ? 0.5 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { hovering in
            if isHovered != hovering { isHovered = hovering }
        }
        .accessibilityLabel(title)
    }

    private var weightForStyle: Font.Weight {
        style == .primary || style == .destructive ? .medium : .regular
    }

    private var foregroundColor: Color {
        switch style {
        case .primary: return theme.primaryButtonForeground
        case .secondary: return .primary.opacity(isHovered ? 1 : 0.88)
        case .subtle: return isHovered ? .primary : theme.secondaryText
        case .destructive: return .white
        }
    }

    private var backgroundColor: Color {
        switch style {
        case .primary: return isHovered ? theme.primaryButtonFillHover : theme.primaryButtonFill
        case .secondary, .subtle: return isHovered ? theme.subtleSurfaceHover : theme.subtleSurface
        case .destructive: return isHovered ? Color.red : Color.red.opacity(0.88)
        }
    }

    private var borderColor: Color {
        switch style {
        case .primary, .destructive: return .clear
        case .secondary, .subtle: return theme.hairline
        }
    }
}

struct ClipboardSubmitButton: View {
    let item: ClipboardItem
    let coordinator: AppCoordinator
    let theme: ClipboardGlassTheme

    var body: some View {
        let action = coordinator.effectiveClipboardReturnAction
        MinimalButton(
            title: L10n.Clipboard.submit(action, kind: item.kind),
            keyHint: "↵",
            style: .primary,
            minimumWidth: 96,
            theme: theme
        ) {
            coordinator.performClipboardReturnAction(item)
        }
    }
}

struct MinimalIconButton: View {
    let systemImage: String
    let accessibilityTitle: String
    var activeColor: Color? = nil
    var destructiveOnHover: Bool = false
    var size: CGFloat = 28
    var iconSize: CGFloat = 12
    var isDisabled: Bool = false
    let theme: ClipboardGlassTheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(iconColor)
                .frame(width: size, height: size)
                .background(backgroundColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .opacity(isDisabled ? 0.4 : 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { hovering in
            if isHovered != hovering { isHovered = hovering }
        }
        .help(accessibilityTitle)
        .accessibilityLabel(accessibilityTitle)
    }

    private var iconColor: Color {
        if let activeColor { return activeColor }
        if destructiveOnHover && isHovered { return Color.red.opacity(0.92) }
        return isHovered ? .primary : theme.secondaryText
    }

    private var backgroundColor: Color {
        if destructiveOnHover && isHovered {
            return Color.red.opacity(theme.isDark ? 0.16 : 0.10)
        }
        return isHovered ? theme.subtleSurfaceHover : Color.clear
    }
}

/// A borderless "…" style menu button that matches `MinimalIconButton`.
struct MinimalMenuButton<MenuContent: View>: View {
    let systemImage: String
    let accessibilityTitle: String
    var size: CGFloat = 28
    var iconSize: CGFloat = 12
    let theme: ClipboardGlassTheme
    @ViewBuilder let content: () -> MenuContent

    @State private var isHovered = false

    var body: some View {
        Menu {
            content()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(isHovered ? Color.primary : theme.secondaryText)
                .frame(width: size, height: size)
                .background(isHovered ? theme.subtleSurfaceHover : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering in
            if isHovered != hovering { isHovered = hovering }
        }
        .help(accessibilityTitle)
        .accessibilityLabel(accessibilityTitle)
    }
}

struct KeycapLabel: View {
    let key: String
    let theme: ClipboardGlassTheme

    var body: some View {
        Text(key)
            .font(.system(size: ClipboardType.microSize, weight: .medium, design: .rounded))
            .foregroundStyle(theme.secondaryText)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .frame(minWidth: 18)
            .background(theme.keycapFill, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(theme.hairline, lineWidth: 0.5)
            )
    }
}

// MARK: - Glyphs

enum ClipboardGlyph {
    /// "Pin to screen" (floating sticker window) – deliberately different from the
    /// "pin to top" pushpin so the two concepts never share an icon.
    static let pinToScreen = "macwindow.on.rectangle"
    static let pinToTop = "pin"
    static let pinToTopActive = "pin.fill"
}

extension ClipboardColorValue {
    var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}
